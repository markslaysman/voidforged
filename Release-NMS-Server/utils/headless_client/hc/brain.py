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
            return mob is not None and target.startswith("E") and cb.mob_hp.get(mob.spawn_id, 100.0) <= pct
        if when in ("my HP <=", "HP <="):
            return cb.hp_pct() <= pct
        if when == "my Mana <=":
            return cb.mana_pct() <= pct
        if when == "missing buff":
            if not in_combat and not self.downtime_buffing:
                return False
            if chasing:
                return False
            sid = self._gem_for(rule)[1]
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
        return False  # has Poison / has Corruption / unknown: not yet

    def _ready(self, gem, sid, mob, target_self):
        c, cb = self.c, self.c.combat
        now = time.monotonic()
        if now < self.global_ready or now < self.gem_ready.get(gem, 0.0) or cb.casting:
            return False
        if cb.mana < c.spells.num(sid, "mana", 0):
            return False
        if not target_self and mob is not None:
            rng = c.spells.num(sid, "range", 200) or 200
            if math.dist(c.pos[:2], (mob.x, mob.y)) > rng * 0.95:
                return False
        return True

    # ------------------------------------------------------------ choose
    def next_cast(self, mob, in_combat=True, chasing=False):
        """(gem, spell id, target id, rule) for the first rule to fire, or None."""
        for rule in self.rules:
            gem, sid = self._gem_for(rule)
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
        # a fizzle or interrupt still costs the global recovery, not the recast
        self.gem_ready[gem] = now + (recast if landed is True else 1.0)
        if landed is True:
            rule_buff = any((r.get("when") or "").strip() == "missing buff" and self._gem_for(r)[1] == sid
                            for r in self.rules)
            if rule_buff:
                self.pending_buff[sid] = now + 4.0
            key = (self.fight_id, gem)
            self.casts[key] = self.casts.get(key, 0) + 1
