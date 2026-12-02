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
from . import spellsets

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


_SHARED = {}


def _shared(cls, path):
    """One copy of a read-only data table per process: a party runs several clients in
    one process, and spells_full.tsv alone is about 220 MB in memory."""
    key = (cls, os.path.abspath(path))
    if key not in _SHARED:
        _SHARED[key] = cls(path)
    return _SHARED[key]


def load_loadout(path, character):
    if not path or not os.path.exists(path):
        return None
    data = lua_table.load(path)
    for key, val in data.items():
        if isinstance(key, str) and key.lower() == character.lower():
            return val
    return None


# rift trash is capitalised but not named: "Gnarled_Treant_Executioner000" (the Guardian,
# "Anachronism_of_...", is the rift's boss and stays named)
RIFT_ROLES = ("_vanguard", "_evoker", "_dominator", "_executioner", "_defender")


def is_named(spawn):
    """Triune-style "boss": a named mob (not "a_..."/"an_..."/lowercase, not rift trash)."""
    n = spawn.name
    if not n or not n[0].isupper() or n.startswith(("A_", "An_")):
        return False
    low = n.lower().rstrip("0123456789")
    return not low.endswith(RIFT_ROLES)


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
        # the player's own AA/disc rules from data/build_<name>.json ("aas"/"discs"), e.g. Mana Blaze
        from . import build
        b = build.for_client(client)
        for kind, extra in (("aa", b.aas), ("disc", b.discs)):
            for name, r in extra.items():
                if isinstance(r, dict) and r.get("enabled", True):
                    self.ability_rules = [g for g in self.ability_rules if g["spell"].lower() != name.lower()]
                    self.ability_rules.append(dict(r, spell=name, kind=kind))
        for r in self.lo.get("clickies") or []:
            if isinstance(r, dict) and r.get("enabled", True) and r.get("name"):
                self.ability_rules.append(dict(r, spell=r["name"], kind="item"))
        self.auto_clicky_inv = None  # inventory we last scanned for clicky buffs
        self.ability_rules.sort(key=lambda g: (rank.get((g.get("when") or "").strip(), 4), g.get("priority") or 50))
        self.aa_table = _shared(AATable, client.cfg.get("aa_file") or os.path.join(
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
        self.aim = {}             # id(rule) -> spawn id of the party member a rule picked
        self.auto_dropped = set() # clicky spells we stopped keeping up (they never show as a buff)
        self.friend_cooldown = {} # (spell id, spawn id) -> time we may buff that member again
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        full = client.cfg.get("spells_full_file") or os.path.join(here, "data", "spells_full.tsv")
        self.stacking = None
        if os.path.exists(full):
            self.stacking = Stacking(_shared(SpellData, full), client.cfg.get("always_stack_spells", []),
                                     bool(client.cfg.get("multiclass_stack_bypass", True)),
                                     int(client.cfg.get("max_level", 65)))
        self.plan_said = {}       # spell id -> last plan logged
        self.refresh_tics = int(client.cfg.get("refresh_buff_tics", 3))  # recast when this few tics are left
        self.bar = SpellBar(self)
        self.loadout_rules = list(self.rules)
        self.sets = None          # spell sets (hc/spellsets.py), once built
        self.sets_builder = None
        self.on_mob = {}          # (mob spawn id, spell id) -> time our DoT/slow/debuff runs out

    # ------------------------------------------------------------ spell sets
    RULE_FOR_JOB = {
        "nuke": {"when": "target HP <=", "pct": 98, "target": "E: Current Target", "min_xtar": 1},
        "ae": {"when": "target HP <=", "pct": 98, "target": "E: Current Target", "min_xtar": 3},
        "dot": {"when": "target HP <=", "pct": 98, "target": "E: Current Target", "min_xtar": 1},
        "slow": {"when": "target HP <=", "pct": 100, "target": "E: Current Target", "min_xtar": 1},
        "debuff": {"when": "target HP <=", "pct": 100, "target": "E: Current Target", "min_xtar": 1},
        "heal": {"when": "HP <=", "pct": 75, "target": "F: Me, then Group"},
        "groupheal": {"when": "HP <=", "pct": 55, "target": "F: Myself"},
        "hot": {"when": "HP <=", "pct": 85, "target": "F: Me, then Group"},
        "mez": {"when": "never", "target": "E: Current Target"},  # needs add control: later
        "buff": {"when": "missing buff", "pct": 100, "target": "F: Myself"},  # a buff kept on the bar
    }
    ON_TARGET_JOBS = ("dot", "slow", "debuff")

    def apply_sets(self):
        """Build (or rebuild) our spell sets and make them the rules: the damage set owns
        gems 1..n-1, buffs are cast from the borrowed last gem."""
        if self.stacking is None or not self.c.cfg.get("spell_sets", True):
            return False
        if self.sets_builder is None:
            self.sets_builder = spellsets.SpellSets(self.c, self.stacking.d, self.stacking)
        sets = self.sets_builder.build()
        if sets is None or sets is self.sets:
            return sets is not None
        self.sets = sets
        sp = self.c.spells
        by_name = {r["spell"].lower(): r for r in self.loadout_rules}
        rules = []
        for gem, sid in enumerate(sets["damage"], start=1):
            name, job = sp.name(sid), sets["jobs"][sid]
            base = by_name.get(name.lower())
            rule = dict(base) if base else dict(self.RULE_FOR_JOB.get(job, {"when": "never"}))
            rule.update(spell=name, gem=gem, _job=job, enabled=True, _prio=sets.get("prio", {}).get(sid, 0))
            rules.append(rule)
        d = self.stacking.d
        for sid in sets["buff"]:
            name = sp.name(sid)
            base = by_name.get(name.lower())
            tt = d.i(d.get(sid), "targettype") if d.get(sid) else 6
            rule = dict(base) if base else {"when": "missing buff", "pct": 100,
                                            "target": "F: Me, then Group" if tt in (3, 5, 41) else "F: Myself"}
            rule.update(spell=name, gem=None, _job="buff", _borrow=True, enabled=True)
            rules.append(rule)
        rank = {"my HP <=": 0, "HP <=": 0, "has Poison": 1, "has Corruption": 1, "my Mana <=": 2,
                "missing buff": 3}
        self.rules = sorted(rules, key=lambda g: (rank.get((g.get("when") or "").strip(), 4), g.get("gem") or 99))
        self.control = dict(self.control, downtime_buffing=True)
        self.bar.retired.clear()
        log.info("brain: spell sets in use: %d damage gems, %d buffs from a borrowed gem",
                 len(sets["damage"]), len(sets["buff"]))
        return True

    def next_borrowed_buff(self):
        """(spell id, target id, rule) of a buff to cast now from the borrowed gem, or None."""
        if self.sets is None:
            return None
        cb = self.c.combat
        # keep a few buff slots for other people's buffs (a full window drops new ones)
        full = len(cb.buffs) >= int(self.c.cfg.get("buff_slots", 25)) - 3
        for rule in self.rules:
            if not rule.get("_borrow"):
                continue
            sid = self.c.spell_id(rule["spell"])
            if sid is None or self.c.gem_of(sid) is not None:
                continue  # memorised already: the normal rules cast it
            if cb.mana < self.c.spells.num(sid, "mana", 0):
                continue
            if full and not cb.has_buff_from(sid):
                continue  # no room: only refresh what we already wear
            if not self._wanted(rule, None, in_combat=False):
                continue
            aim = self.aim.pop(id(rule), None)
            return sid, aim or self.c.me.spawn_id, rule
        return None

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
        if rule.get("_borrow"):
            return None, None  # a set buff: cast from the borrowed gem (next_borrowed_buff)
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
        auto_spells = {self._resolve(r)[1] for r in self.ability_rules if r.get("_auto")}
        for it in inv.clickies():
            sid = it.click["spell"]
            if sid in auto_spells or sid in self.auto_dropped:
                continue  # one rule per spell, whichever copy of the item we carry
            unlimited = it.charges in (-1, 0) or it.click["max_charges"] in (-1, 0)
            if it.name.lower() in named or not unlimited or it.click["type"] not in (1, 4, 5):
                continue
            if not self.bar._good_buff(sid):
                continue
            auto_spells.add(sid)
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
        if rule.get("_job") in self.ON_TARGET_JOBS and mob is not None:
            sid = self._resolve(rule)[1]
            if sid is not None and time.monotonic() < self.on_mob.get((mob.spawn_id, sid), 0):
                return False  # still running on this mob
        if when == "target HP <=":
            # the mob's HP even when the spell goes on us (e.g. a self burn at "target HP <= 100")
            return mob is not None and cb.mob_hp.get(mob.spawn_id, 100.0) <= pct
        if when in ("my HP <=", "HP <="):
            sid = self._resolve(rule)[1]
            if self.c.party and self._single_friendly(sid):
                aim = self._lowest_friend(sid, pct)
                self.aim[id(rule)] = aim
                return aim is not None
            return cb.hp_pct() <= pct
        if when == "my Mana <=":
            return cb.mana_pct() <= pct
        if when == "missing buff":
            if not in_combat and not self.downtime_buffing:
                return False
            if chasing:
                return False
            sid = self._resolve(rule)[1]
            if sid is None and rule.get("_borrow"):
                sid = self.c.spell_id(rule["spell"])  # a set buff holds no gem
            if sid is None:
                return False
            self.aim.pop(id(rule), None)
            if self._self_buff_wanted(sid):
                return True
            if self.c.party and target.startswith("F: Me, then Group") and self._single_friendly(sid):
                aim = self._friend_missing(sid)
                if aim is not None:
                    self.aim[id(rule)] = aim
                    return True
            return False
        if when in ("always", "in combat"):
            return in_combat
        if when == "never":
            return False
        if when in CURES:
            return self.has_counter(CURES[when])
        return False  # unknown condition

    def _drop_auto(self, sid):
        """An automatic clicky rule whose buff never shows: stop using it for good."""
        before = len(self.ability_rules)
        self.ability_rules = [r for r in self.ability_rules
                              if not (r.get("_auto") and self._resolve(r)[1] == sid)]
        if len(self.ability_rules) < before:
            self.auto_dropped.add(sid)
            log.info("brain: no longer keeping %s up (it is not a lasting buff)", self.c.spells.name(sid))

    # ------------------------------------------------------------ party targets
    def _single_friendly(self, sid):
        """A beneficial spell cast on one target we pick (not self-only or group-wide)."""
        return self.c.spells.num(sid, "targettype", 0) == 5 and self.c.spells.num(sid, "goodEffect", 0) == 1

    def _friends(self, sid):
        """(client, spawn) for us and our party members in range of the spell."""
        rng = self.c.spells.num(sid, "range", 100) or 100
        out = [(self.c, self.c.me)]
        for other in self.c.party.others(self.c):
            sp = self.c.spawns.get(other.me.spawn_id)
            if sp is None or other.combat.me_dead:
                continue
            if math.dist(self.c.pos[:2], (sp.x, sp.y)) <= rng * 0.9:
                out.append((other, sp))
        return out

    def _guests(self, sid):
        """(hp %, spawn) for grouped players who aren't our clients (a real player along
        with the party): the server sends us their HP as group members."""
        if not self.c.group.members:
            return []
        ours = {o.cfg["character"].lower() for o in self.c.party.clients} if self.c.party else set()
        rng = self.c.spells.num(sid, "range", 100) or 100
        out = []
        for name in self.c.group.members:
            if name.lower() in ours:
                continue
            sp = self.c.spawn_by_name(name)
            hp = self.c.combat.mob_hp.get(sp.spawn_id) if sp else None
            if sp is None or hp is None or hp <= 0:
                continue
            if math.dist(self.c.pos[:2], (sp.x, sp.y)) <= rng * 0.9:
                out.append((hp, sp))
        return out

    def _lowest_friend(self, sid, pct):
        """Spawn id of whoever in range is lowest on HP, if at or under pct."""
        best = None
        cands = [(cl.combat.hp_pct(), sp) for cl, sp in self._friends(sid)] + self._guests(sid)
        # a heal over time is still running on whoever we gave it to in the last 30 s: don't recast
        hot = self.c.spells.num(sid, "buffduration", 0) > 0
        now = time.monotonic()
        for hp, sp in cands:
            if hot and sp.spawn_id != self.c.me.spawn_id and now < self.friend_cooldown.get((sid, sp.spawn_id), 0):
                continue
            if hp <= pct and (best is None or hp < best[0]):
                best = (hp, sp.spawn_id)
        return best[1] if best else None

    def _friend_missing(self, sid):
        """Spawn id of a party member in range who'd take this buff, or None."""
        now = time.monotonic()
        level = self.c.profile.level if self.c.profile else 65
        for cl, sp in self._friends(sid):
            if cl is self.c or now < self.friend_cooldown.get((sid, sp.spawn_id), 0):
                continue
            if not cl.combat.buffs_seen or cl.combat.has_buff_from(sid):
                continue
            if self.stacking is not None:
                verdict, _ = self.stacking.plan(sid, cl.combat.current_buffs(), level)
                if verdict not in ("stacks", "overwrite"):
                    continue
            return sp.spawn_id
        return None

    def _self_buff_wanted(self, sid):
        cb = self.c.combat
        if time.monotonic() < self.blocked.get(sid, 0):
            return False
        due = self.pending_buff.get(sid)
        if due is not None:
            if cb.has_buff_from(sid):
                self.pending_buff.pop(sid, None)
            elif time.monotonic() > due:
                self.pending_buff.pop(sid, None)
                self.blocked[sid] = time.monotonic() + 600
                self._drop_auto(sid)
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
                        key=lambda g: (rank.get((g.get("when") or "").strip(), 4), g.get("kind", "gem") != "gem",
                                       -g.get("_prio", 0)))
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
            aim = self.aim.pop(id(rule), None)
            if aim is not None:
                tid = aim
                if aim != self.c.me.spawn_id:
                    self.friend_cooldown[(sid, aim)] = time.monotonic() + 30
            return gem, sid, tid, rule
        return None

    def cast_done(self, gem, sid, landed, target_id=None):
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
        miss = getattr(c.combat, "missing_component", None)
        if landed == "interrupted" and miss and now - miss[1] < 10:
            # no reagent for it: an hour before we try again (we may have bought one by then)
            c.combat.missing_component = None
            self.blocked[sid] = now + 3600
            log.info("brain: %s needs %s, which we don't carry; not casting it for an hour",
                     c.spells.name(sid), miss[0])
        self.gem_ready[gem] = now + (recast if landed is True else fail_wait)
        if not isinstance(gem, int):
            self.global_ready = now + 0.5  # discs/AAs don't share the spell recovery
        if landed is True and target_id and self.c.me and target_id != self.c.me.spawn_id:
            d = self.stacking.d if self.stacking else None
            r = d.get(sid) if d else None
            lvl = c.profile.level if c.profile else 65
            ticks = spellsets.buff_ticks(lvl, d.i(r, "buffdurationformula"), d.i(r, "buffduration")) if r else 0
            if ticks > 0 and not d.i(r, "goodEffect", 1):
                self.on_mob[(target_id, sid)] = now + ticks * 6 - 3
        if landed is True:
            rule_buff = any((r.get("when") or "").strip() == "missing buff" and self._resolve(r)[1] == sid
                            for r in self.rules + self.ability_rules)
            if rule_buff and (target_id is None or target_id == self.c.me.spawn_id):
                self.pending_buff[sid] = now + 4.0
            key = (self.fight_id, gem)
            self.casts[key] = self.casts.get(key, 0) + 1
