"""Combat decisions from the user's Triune loadout (config/triune_loadout__<Name>.lua).

Each gem rule says what to cast, on whom and when:
  target:   "E: Current Target", "F: Myself", "F: Me, then Group"
  when:     "target HP <=", "my HP <=", "HP <=", "my Mana <=", "missing buff",
            "always", "in combat", "has Poison", "has Corruption"
  pct:      the threshold for the HP/mana conditions
  burn_only / boss_only, min_xtar (mobs on us), max_casts, enabled

The rules run heals first ("my HP <="), then cures, mana, buffs, then the
rest, in gem order inside each group; the first one ready and wanted is cast.  Solo for now: "group" targets mean us.

The spell bar is the bot's own (hc/spellbar.py): it memorises loadout spells
that are missing and swaps out buffs that can't land.

Not done yet (parked, see PLAN.md): discs, AAs and clickies (other opcodes),
"has Poison/Corruption" (needs debuff counters), group targets, and when to
burn (for now: only on a named mob).
"""

import logging
import math
import os
import time

from . import lua_table
from .buffplan import SpellData, Stacking
from .spellbar import SpellBar

log = logging.getLogger("hc.brain")

SELF_TARGETS = ("F: Myself", "F: Me, then Group", "F: Me")
CURES = {"has Poison": 35, "has Disease": 36, "has Curse": 116, "has Corruption": 369}


class AATable:
    """data/aa.tsv (export of aa_ranks + aa_ability): rank id -> row."""

    def __init__(self, path):
        self.rows = {}
        if not os.path.exists(path):
            return
        with open(path, encoding="utf-8", errors="replace") as f:
            head = f.readline().rstrip("\n").split("\t")
            for line in f:
                v = dict(zip(head, line.rstrip("\n").split("\t")))
                try:
                    self.rows[int(v["rank_id"])] = {
                        "name": v["name"], "spell": int(v["spell"]), "recast": int(v["recast_time"]),
                        "effects": int(v["effects"]), "aa_id": int(v["aa_id"])}
                except (KeyError, ValueError):
                    pass

    def get(self, rank_id):
        return self.rows.get(rank_id)


def load_loadout(path, character):
    if not path or not os.path.exists(path):
        return None
    data = lua_table.load(path)
    for key, val in data.items():
        if isinstance(key, str) and key.lower() == character.lower():
            return val
    return None


def is_named(spawn):
    """Triune-style "boss": a named mob (not "a_..."/"an_..."/lowercase)."""
    n = spawn.name
    return bool(n) and n[0].isupper() and not n.startswith(("A_", "An_"))


class Brain:
    def __init__(self, client, loadout):
        self.c = client
        self.lo = loadout or {}
        self.control = self.lo.get("control", {})
        rules = [g for g in self.lo.get("gems", []) if g.get("enabled", True) and g.get("spell")]
        # heals and cures before buffs before damage; gem order inside each group
        rank = {"my HP <=": 0, "HP <=": 0, "has Poison": 1, "has Corruption": 1, "my Mana <=": 2,
                "missing buff": 3}
        self.rules = sorted(rules, key=lambda g: (rank.get((g.get("when") or "").strip(), 4), g.get("gem") or 99))
        # discs and AAs: {name: rule} in the loadout
        self.ability_rules = []
        for kind, sec in (("disc", "discs"), ("aa", "aas")):
            for name, r in (self.lo.get(sec) or {}).items():
                if isinstance(r, dict) and r.get("enabled", True):
                    self.ability_rules.append(dict(r, spell=name, kind=kind))
        for r in self.lo.get("clickies") or []:
            if isinstance(r, dict) and r.get("enabled", True) and r.get("name"):
                self.ability_rules.append(dict(r, spell=r["name"], kind="item"))
        self.auto_clicky_inv = None  # inventory we last scanned for clicky buffs
        self.ability_rules.sort(key=lambda g: (rank.get((g.get("when") or "").strip(), 4), g.get("priority") or 50))
        self.aa_table = AATable(client.cfg.get("aa_file") or os.path.join(
            os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "aa.tsv"))
        self._known = (None, {}, {})  # (profile, discs by name, aas by name)
        self.gem_ready = {}       # gem -> monotonic time it can cast again
        self.global_ready = 0.0
        self.casts = {}           # (fight id, gem) -> count, for max_casts
        self.fight_id = 0
        self.burning = False
        self.warned = set()
        self.blocked = {}         # spell id -> monotonic time: landed but never showed (won't stack)
        self.pending_buff = {}    # spell id -> time we expect to see it
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        full = client.cfg.get("spells_full_file") or os.path.join(here, "data", "spells_full.tsv")
        self.stacking = None
        if os.path.exists(full):
            self.stacking = Stacking(SpellData(full), client.cfg.get("always_stack_spells", []),
                                     bool(client.cfg.get("multiclass_stack_bypass", True)),
                                     int(client.cfg.get("max_level", 65)))
        self.plan_said = {}       # spell id -> last plan logged
        self.refresh_tics = int(client.cfg.get("refresh_buff_tics", 3))  # recast when this few tics are left
        self.bar = SpellBar(self)

    @property
    def downtime_buffing(self):
        return bool(self.control.get("downtime_buffing", False))

    def new_fight(self, mob):
        self.fight_id += 1
        self.burning = bool(mob and is_named(mob))
        if self.burning:
            log.info("brain: %s is named: burning", mob.name)

    # ------------------------------------------------------------ checks
    def _gem_for(self, rule):
        """The gem actually holding this rule's spell (the bar may differ from the loadout)."""
        c = self.c
        want = rule["spell"].lower()
        g = rule.get("gem")
        if g and c.spells.name(c.gems.get(g, 0)).lower() == want:
            return g, c.gems[g]
        for gem, sid in c.gems.items():
            if c.spells.name(sid).lower() == want:
                return gem, sid
        if want not in self.warned:
            self.warned.add(want)
            retired = self.c.spell_id(rule["spell"]) in getattr(getattr(self, "bar", None), "retired", ())
            log.info("brain: %s %s; rule skipped", rule["spell"],
                     "was taken off the bar" if retired else "is not memorised")
        return None, None

    def _abilities(self):
        """({disc name: spell id}, {aa name: (rank id, spell id, recast s)}) we own."""
        p = self.c.profile
        key = (id(p), tuple(self.c.combat.disciplines))
        if self._known[0] != key:
            discs, aas = {}, {}
            if p is not None:
                for sid in self.c.combat.disciplines:
                    discs[self.c.spells.name(sid).lower()] = sid
                for rank_id in getattr(p, "aa_ranks", {}):
                    row = self.aa_table.get(rank_id)
                    if row and row["spell"] > 0 and not row["effects"]:
                        aas[row["name"].lower()] = (rank_id, row["spell"], row["recast"])
            self._known = (key, discs, aas)
            log.info("brain: %d disciplines and %d activatable AAs known", len(discs), len(aas))
        return self._known[1], self._known[2]

    def _find_item(self, name):
        want = name.lower()
        for it in self.c.inventory.clickies():
            if it.name.lower() == want:
                return it
        return None

    def _auto_clickies(self):
        """Clicky buffs we carry that no rule mentions: keep them up too (unlimited
        charges only, so nothing gets used up), once per inventory we receive."""
        inv = self.c.inventory
        if self.auto_clicky_inv == (id(inv), inv.version) or not inv.items or self.stacking is None or not self.c.combat.buffs_seen:
            return
        self.auto_clicky_inv = (id(inv), inv.version)
        named = {r["spell"].lower() for r in self.ability_rules if r.get("kind") == "item"}
        for it in inv.clickies():
            sid = it.click["spell"]
            unlimited = it.charges in (-1, 0) or it.click["max_charges"] in (-1, 0)
            if it.name.lower() in named or not unlimited or it.click["type"] not in (1, 4, 5):
                continue
            if not self.bar._good_buff(sid):
                continue
            self.ability_rules.append({"spell": it.name, "kind": "item", "when": "missing buff",
                                       "target": "F: Myself", "pct": 100, "_auto": True})
            log.info("brain: will keep %s up from %s (%s)", self.c.spells.name(sid), it.name, it.where)

    def _resolve(self, rule):
        """(key, spell id) for a rule we can use now: key is the gem number,
        ("disc", spell id) or ("aa", rank id).  (None, None) if we can't."""
        kind = rule.get("kind", "gem")
        if kind == "gem":
            return self._gem_for(rule)
        if kind == "item":
            it = self._find_item(rule["spell"])
            if it is not None:
                return ("item", it.slot, it.sub), it.click["spell"]
            if ("item", rule["spell"]) not in self.warned and self.c.inventory.items:
                self.warned.add(("item", rule["spell"]))
                log.info("brain: clicky %s is not in our bags or gear; rule skipped", rule["spell"])
            return None, None
        discs, aas = self._abilities()
        name = rule["spell"].lower()
        if kind == "disc" and name in discs:
            return ("disc", discs[name]), discs[name]
        if kind == "aa" and name in aas:
            return ("aa", aas[name][0]), aas[name][1]
        if kind == "disc" and not self.c.combat.disciplines:
            return None, None  # the disc list hasn't arrived yet
        if (kind, name) not in self.warned:
            self.warned.add((kind, name))
            log.info("brain: %s %s is not one we have; rule skipped", kind, rule["spell"])
        return None, None

    def has_counter(self, effect):
        """A detrimental buff on us with this counter effect (35 disease... see CURES)."""
        if self.stacking is None:
            return False
        d = self.stacking.d
        for slot, (sid, caster, tics) in self.c.combat.current_buffs().items():
            if d.detrimental(sid) and any(e[0] == effect and e[1] > 0 for e in d.effects(sid)):
                return True
        return False

    def _wanted(self, rule, mob, in_combat, chasing=False):
        cb = self.c.combat
        when = (rule.get("when") or "").strip()
        pct = float(rule.get("pct", 100))
        target = rule.get("target", "")
        if rule.get("burn_only") and not self.burning:
            return False
        if rule.get("boss_only") and not (mob and is_named(mob)):
            return False
        mobs_on_us = len([1 for t in cb.attackers.values() if time.monotonic() - t < 12])
        on_xtarget = max(mobs_on_us, 1 if mob is not None else 0)
        if in_combat and when != "missing buff" and on_xtarget < int(rule.get("min_xtar", 1) or 0):
            return False
        if when == "target HP <=":
            # the mob's HP even when the spell goes on us (e.g. a self burn at "target HP <= 100")
            return mob is not None and cb.mob_hp.get(mob.spawn_id, 100.0) <= pct
        if when in ("my HP <=", "HP <="):
            return cb.hp_pct() <= pct
        if when == "my Mana <=":
            return cb.mana_pct() <= pct
        if when == "missing buff":
            if not in_combat and not self.downtime_buffing:
                return False
            if chasing:
                return False
            sid = self._resolve(rule)[1]
            if time.monotonic() < self.blocked.get(sid, 0):
                return False
            due = self.pending_buff.get(sid)
            if due is not None:
                if cb.has_buff_from(sid):
                    self.pending_buff.pop(sid, None)
                elif time.monotonic() > due:
                    self.pending_buff.pop(sid, None)
                    self.blocked[sid] = time.monotonic() + 600
                    log.info("brain: %s landed but is not on us (does not stack?); "
                             "not casting it for 10 minutes", self.c.spells.name(sid))
                    return False
                else:
                    return False  # just cast it; give the buff packet time
            if self.stacking is None:
                return not cb.has_buff_from(sid)
            level = self.c.profile.level if self.c.profile else 65
            current = cb.current_buffs()
            verdict, other = self.stacking.plan(sid, current, level)
            if verdict == "refresh":
                want = current[other][2] <= self.refresh_tics
            else:
                want = verdict in ("stacks", "overwrite")
            if self.plan_said.get(sid) != verdict:
                self.plan_said[sid] = verdict
                if verdict in ("blocked", "covered"):
                    log.info("brain: %s is %s by %s; not casting it", self.c.spells.name(sid), verdict,
                             self.c.spells.name(other))
            return want
        if when in ("always", "in combat"):
            return in_combat
        if when in CURES:
            return self.has_counter(CURES[when])
        return False  # unknown condition

    def _ready(self, gem, sid, mob, target_self):
        c, cb = self.c, self.c.combat
        now = time.monotonic()
        if now < self.global_ready or now < self.gem_ready.get(gem, 0.0) or cb.casting:
            return False
        if isinstance(gem, int) and cb.mana < c.spells.num(sid, "mana", 0):
            return False
        if not isinstance(gem, int) and cb.endurance and cb.endurance < c.spells.num(sid, "EndurCost", 0):
            return False
        if not target_self and mob is not None:
            rng = c.spells.num(sid, "range", 200) or 200
            if math.dist(c.pos[:2], (mob.x, mob.y)) > rng * 0.95:
                return False
        return True

    # ------------------------------------------------------------ choose
    def next_cast(self, mob, in_combat=True, chasing=False):
        """(gem, spell id, target id, rule) for the first rule to fire, or None."""
        rank = {"my HP <=": 0, "HP <=": 0, "has Poison": 1, "has Corruption": 1, "my Mana <=": 2,
                "missing buff": 3}
        self._auto_clickies()
        merged = sorted(self.rules + self.ability_rules,
                        key=lambda g: (rank.get((g.get("when") or "").strip(), 4), g.get("kind", "gem") != "gem"))
        for rule in merged:
            gem, sid = self._resolve(rule)
            if gem is None:
                continue
            target_self = rule.get("target", "").startswith(SELF_TARGETS) or rule.get("target", "").startswith("F")
            if not self._wanted(rule, mob, in_combat, chasing):
                continue
            mx = int(rule.get("max_casts", 0) or 0)
            if mx and self.casts.get((self.fight_id, gem), 0) >= mx:
                continue
            if not self._ready(gem, sid, mob, target_self):
                continue
            tid = self.c.me.spawn_id if target_self else (mob.spawn_id if mob else 0)
            return gem, sid, tid, rule
        return None

    def cast_done(self, gem, sid, landed):
        c = self.c
        now = time.monotonic()
        self.global_ready = now + max(c.spells.num(sid, "recovery_time", 1500), 1500) / 1000.0
        recast = c.spells.num(sid, "recast_time", 0) / 1000.0
        if isinstance(gem, tuple) and gem[0] == "item":
            it = next((i for i in self.c.inventory.clickies() if (i.slot, i.sub) == gem[1:]), None)
            recast = max(recast, float(it.click["recast"]) if it else 0.0)
        if isinstance(gem, tuple) and gem[0] == "aa":
            row = self.aa_table.get(gem[1])
            recast = max(recast, float(row["recast"]) if row else 0.0)
        # a fizzle or interrupt still costs the global recovery, not the recast;
        # a disc/AA the server ignored waits a while before we try again
        fail_wait = 1.0 if isinstance(gem, int) else 30.0
        self.gem_ready[gem] = now + (recast if landed is True else fail_wait)
        if not isinstance(gem, int):
            self.global_ready = now + 0.5  # discs/AAs don't share the spell recovery
        if landed is True:
            rule_buff = any((r.get("when") or "").strip() == "missing buff" and self._resolve(r)[1] == sid
                            for r in self.rules + self.ability_rules)
            if rule_buff:
                self.pending_buff[sid] = now + 4.0
            key = (self.fight_id, gem)
            self.casts[key] = self.casts.get(key, 0) + 1
