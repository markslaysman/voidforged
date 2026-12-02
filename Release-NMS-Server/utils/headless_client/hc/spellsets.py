"""Spell sets: the bot builds its own bars from its spell book.

Three sets, like the client's saved spell sets (the server has none: a client
"load spell set" is just one memorise per gem, Handle_OP_LoadSpellSet):

  damage   the combat bar, loaded before a pull and kept up in fights
  buff     buffs we keep up (self and group): cast out of combat from a borrowed
           gem, they never hold a gem of their own
  pet      summons and pet buffs: hc/pets.py picks them, also from a borrowed gem

What was on the bar at login, and the gem layout of a Triune loadout, don't
count.  A loadout still tunes a spell it names (its "when", pct, min_xtar); every
other spell gets a rule from its job.

Jobs come from the spell data (data/spells_full.tsv): nuke, ae (area nuke),
dot, slow, debuff, mez, heal, hot, group heal, buff, pet, petbuff.  Within a job
the best spell wins: nukes by damage per second of casting, DoTs by total
damage, heals by amount per second, slows and debuffs by strength; one spell
per spell line (spellgroup), its highest rank.

The server lets us cast right after a memorise (only the spell's own reuse
timer counts, zone/spells.cpp), so a set loads in about half a second a gem;
memorises are spaced so the MQFastMem check (two in one millisecond) never fires.
"""

import json
import logging
import os
import time

log = logging.getLogger("hc.sets")

SUMMON = {33, 71, 106}
ST_PET = 14
SINGLE = {5}                     # target types: single target
AE = {2, 4, 8, 20, 40, 44, 45}   # PB AE, targeted AE, rain, directional...
GROUP = {3, 41}
SELF = {6}
HEAL_SLOTS = {"healer": 4, "hybrid": 2}  # gems a role keeps for heals (single, fast, group, HoT)

# a damage bar by role: how many gems each job may take (the rest goes to damage)
ROLE_PLAN = {
    "caster": {"slow": 1, "debuff": 1, "mez": 1, "ae": 2},
    "healer": {"heal": 2, "hot": 1, "groupheal": 1, "slow": 1, "debuff": 1},
    "hybrid": {"heal": 1, "groupheal": 1, "slow": 1, "ae": 1},
    "melee": {"heal": 1, "slow": 1, "ae": 1},
    "selfheal": {"heal": 2},  # a healer class among damage classes
}
# a buff worth keeping up: one of these effects, none of the bad ones (hc/spellbar.py)
from .spellbar import BAD, USEFUL  # noqa: E402
BUFF_TARGETS = {3, 5, 6, 41}       # group, single, self, group v2

BORROW = 1  # gems left free for buffs and pet work
OBSOLETE_LEVELS = 20  # a buff this many levels under us is not worth a buff slot
RUNES = {55, 78, 161, 162, 163, 450}  # absorb until used up, then fade: not worth keeping up
RUNE_FILLER = {10}                     # SE_CHA 0: a blank slot some runes carry
TRIGGERS = {340, 374}  # SE_SpellTrigger, SE_ApplyEffect: limit is the spell they cast


def buff_ticks(level, formula, duration):
    """CalcBuffDuration_formula (zone/spells.cpp); -1 for permanent."""
    f = {1: level // 2 if level > 3 else 1, 2: level // 2 + 5 if level > 3 else 6, 3: 30 * level,
         4: 50, 5: 2, 6: level // 2 + 2, 7: level, 8: level + 10, 9: 2 * level + 10,
         10: 3 * level + 10, 11: 30 * (level + 3), 12: level // 4 if level > 7 else 1,
         13: 4 * level + 10, 14: 5 * (level + 2), 15: 10 * (level + 10)}
    if formula in (50, 51):
        return -1
    if formula in f:
        t = f[formula]
    elif formula >= 200:
        t = formula
    else:
        return 0
    return min(t, duration) if duration else t


class Classifier:
    def __init__(self, data, level):
        self.d = data
        self.level = level

    def _row(self, sid):
        return self.d.get(sid)

    def num(self, sid, col, default=0):
        r = self._row(sid)
        return self.d.i(r, col, default) if r else default

    def effects(self, sid):
        return [(e, b, lim) for e, b, lim, _, _ in self.d.effects(sid) if e != 254]

    def ticks(self, sid):
        return buff_ticks(self.level, self.num(sid, "buffdurationformula"), self.num(sid, "buffduration"))

    def job(self, sid):
        """What the spell is for, or None (utility, travel, illusions...)."""
        eff = self.effects(sid)
        ids = {e for e, _, _ in eff}
        tt = self.num(sid, "targettype")
        if ids & SUMMON:
            return "pet"
        bad = not self.num(sid, "goodEffect", 1)
        ticks = self.ticks(sid)
        hp = sum(b for e, b, _ in eff if e == 0)
        if bad:
            if ids & {22, 23}:           # charm, fear: not ours to run
                return None
            if 31 in ids:
                return "mez" if tt in SINGLE else None
            if hp < 0:
                if ticks:
                    return "dot" if tt in SINGLE else None
                return "ae" if tt in AE else "nuke" if tt in SINGLE else None
            if any(e == 11 and b < 100 for e, b, _ in eff):  # attack speed under 100%: slow
                return "slow" if tt in SINGLE else None
            if any(e in (46, 47, 48, 49, 50, 116, 1, 2) and b < 0 for e, b, _ in eff) and tt in SINGLE:
                return "debuff"
            return None
        if tt == ST_PET:
            return "petbuff"
        if hp > 0:
            if ticks:
                return "hot"
            return "groupheal" if tt in GROUP else "heal"
        if ticks:
            return "buff"
        return None

    def line(self, sid, name):
        """Spells of one line: the same spellgroup, or the same name less "Fabled"."""
        g = self.num(sid, "spellgroup")
        return ("g", g) if g else ("n", name.lower().replace("fabled ", "").strip())

    def score(self, sid, job):
        """Bigger is better, within one job."""
        eff = self.effects(sid)
        cast = max(self.num(sid, "cast_time"), 500) + max(self.num(sid, "recovery_time"), 1500)
        recast = self.num(sid, "recast_time")
        hp = abs(sum(b for e, b, _ in eff if e == 0))
        if job in ("nuke", "ae"):
            return hp * 1000.0 / max(cast, recast or 0)
        if job in ("dot", "hot"):
            return hp * max(self.ticks(sid), 1)
        if job in ("heal", "groupheal"):
            return hp * 1000.0 / cast
        if job == "slow":
            return max((100 - b for e, b, _ in eff if e == 11), default=0) * 100 + self.ticks(sid)
        if job == "debuff":
            return sum(-b for e, b, _ in eff if e in (46, 47, 48, 49, 50, 116, 1, 2) and b < 0)
        if job == "mez":
            return self.num(sid, "spell_level", self.level) * 100 + self.ticks(sid)
        return float(self.ticks(sid))


class SpellSets:
    """Builds and saves the sets for one character."""

    def __init__(self, client, data, stacking=None):
        self.c = client
        self.d = data
        self.stacking = stacking
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.path = os.path.join(here, "data", f"spellsets_{client.cfg['character']}.json")
        self.sets = None
        self.key = None
        self.login_bar = None  # {gem: spell id} as we logged in (build keep_bar)

    # ------------------------------------------------------------ what we can cast
    def _classes(self):
        g = self.c.gear()
        return list(getattr(g, "classes", []) or [])

    def _castable(self, sid, classes, level):
        r = self.d.get(sid)
        return bool(r) and any(self.d.i(r, f"classes{cl}", 255) <= level for cl in classes)

    def _level_for_us(self, sid, classes):
        r = self.d.get(sid)
        return min((self.d.i(r, f"classes{cl}", 255) for cl in classes), default=255) if r else 255

    def _good_buff(self, sid, cl):
        r = self.d.get(sid)
        if not r or self.d.is_bard_song(sid) or cl.num(sid, "targettype") not in BUFF_TARGETS:
            return False
        mana = max(getattr(self.c.combat, "max_mana", 0) if getattr(self.c, "combat", None) else 0, 1)
        if mana > 1 and cl.num(sid, "mana") > mana * 0.4:
            return False
        if self._level_for_us(sid, self._classes()) < self.c.profile.level - OBSOLETE_LEVELS:
            return False  # an old line (Strengthen at 65): a slot is worth more
        effs = {e for e, _, _ in cl.effects(sid)}
        if not effs & USEFUL or effs & BAD:
            return False
        if effs - RUNE_FILLER <= RUNES:
            return False  # only a rune: gone once it soaks its amount (Protection of Calrena)
        # a spell it triggers counts too (Night's Dark Terror brings an illusion)
        for e, _, lim in cl.effects(sid):
            if e in TRIGGERS and lim and {t for t, _, _ in cl.effects(lim)} & BAD:
                return False
        return True

    def _stacked(self, buffs, classes):
        """Highest-level first; drop a buff that would fight one we already keep."""
        keep = []
        for sid in sorted(buffs, key=lambda s: -self._level_for_us(s, classes)):
            if self.stacking is None or all(self.stacking.check(k, sid) == 0 for k in keep):
                keep.append(sid)
        return keep

    def _roles(self):
        from .gear import ROLE
        out = set()
        for cl in self._classes():
            role = ROLE.get(cl, "melee")
            out.add({"priest": "healer", "tank": "melee"}.get(role, role))
        return out or {"caster"}

    # ------------------------------------------------------------ building
    def build(self):
        """{"damage": [sid...], "buff": [...], "jobs": {sid: job}}, rebuilt when the book
        or our level changes."""
        p = self.c.profile
        if p is None:
            return None
        key = (p.level, len(p.spell_book), tuple(self._classes()))
        if self.sets is not None and self.key == key:
            return self.sets
        classes, level = self._classes(), p.level
        cl = Classifier(self.d, level)
        from . import build as build_mod
        bld, resists = build_mod.for_client(self.c), build_mod.resist_types()
        best = {}  # (job, line) -> (score, sid)
        for sid in set(p.spell_book):
            if not self._castable(sid, classes, level):
                continue
            job = cl.job(sid)
            if job is None or job in ("pet", "petbuff"):
                continue
            if job == "buff" and not self._good_buff(sid, cl):
                continue
            line = cl.line(sid, self.c.spells.name(sid))
            lvl = self._level_for_us(sid, classes)
            sc = lvl * 1000 + cl.ticks(sid) if job in ("mez", "buff") else cl.score(sid, job)
            if job in ("nuke", "ae", "dot"):
                sc *= bld.school(resists.get(sid, 0))  # the build's schools (Sylvie: magic, cold)
            s = (sc, lvl, sid)
            k = (job, line)
            if k not in best or s > best[k]:
                best[k] = s
        by_job = {}
        for (job, _), s in best.items():
            by_job.setdefault(job, []).append(s)
        for v in by_job.values():
            v.sort(reverse=True)

        gems = self.c.brain.bar._gem_count() if self.c.brain else 8
        room = gems - BORROW
        plan = {}
        roles = self._roles()
        if "healer" in roles and len(roles) > 1:
            # a healer class next to damage classes (Sylvie): damage is the job, two heals
            # in reserve for ourselves (as her own loadout plays it), no HoT or group heal
            roles = (roles - {"healer"}) | {"selfheal"}
        for role in roles:
            for job, n in ROLE_PLAN.get(role, {}).items():
                plan[job] = max(plan.get(job, 0), n)
        damage = []
        jobs = {}
        # the player's own loadout comes first: its gem spells are picks, not suggestions
        # (Sylvie's Triune loadout); buffs among them go to the buff set
        picked_buffs = []
        taken_lines = set()
        if self.login_bar is None:
            # the bar from the login profile, before we memorised anything
            self.login_bar = p.gems() if hasattr(p, "gems") else dict(self.c.gems)
        if bld.keep_bar and bld.bar:
            self.login_bar = {g: sid for g, name in enumerate(bld.bar, start=1)
                              if (sid := self.c.spell_id(name)) is not None}
        if bld.keep_bar:
            # the player set this bar by hand: gems 1..n-1 exactly as they are (buffs too); a bar
            # list naming all n gems gives the borrowed last gem a home spell (Sylvie's Remedy):
            # it holds that in fights and goes back to it after a borrowed buff
            for g in range(1, gems + (1 if len(bld.bar) >= gems else 0)):
                sid = self.login_bar.get(g)
                if sid is None or sid not in p.spell_book or sid in damage:
                    continue
                damage.append(sid)
                jobs[sid] = cl.job(sid) or "loadout"
                taken_lines.add(cl.line(sid, self.c.spells.name(sid)))
            log.info("sets: keeping the bar we logged in with (%d gems)", len(damage))
            room = len(damage)  # nothing for the builder to fill on the bar
            plan = {}
        rules = [] if bld.keep_bar else (getattr(self.c.brain, "loadout_rules", None) or [])
        for r in sorted(rules, key=lambda r: r.get("gem") or 99):
            if r.get("kind", "gem") != "gem" or r.get("enabled") is False:
                continue
            sid = self.c.spell_id(r.get("spell", ""))
            if sid is None or sid not in p.spell_book or not self._castable(sid, classes, level):
                continue
            taken_lines.add(cl.line(sid, self.c.spells.name(sid)))
            if (r.get("when") or "").strip() == "missing buff":
                if sid not in picked_buffs:
                    picked_buffs.append(sid)
            elif len(damage) < room and sid not in damage:
                damage.append(sid)
                jobs[sid] = cl.job(sid) or "loadout"
        if damage and not bld.keep_bar:
            log.info("sets: %d gems from the loadout", len(damage))
            # the loadout already holds the heals and control it wants: fill only with damage
            plan = {}

        def fresh(sid):
            return cl.line(sid, self.c.spells.name(sid)) not in taken_lines

        def take(job, n):
            for s in [s for s in by_job.get(job, []) if fresh(s[2])][:n]:
                if len(damage) < room and s[2] not in damage:
                    damage.append(s[2])
                    jobs[s[2]] = job
        # heals first for a healer, then control, then the rest damage
        for job in ("heal", "groupheal", "hot", "slow", "debuff", "mez", "ae"):
            take(job, plan.get(job, 0))
        # the rest: nukes and DoTs, the best of either by score rank
        pool = [(i, "nuke", s) for i, s in enumerate(by_job.get("nuke", []))] + \
               [(i, "dot", s) for i, s in enumerate(by_job.get("dot", []))]
        pool.sort(key=lambda x: x[0])  # alternate: best nuke, best DoT, second nuke...
        for _, job, s in pool:
            if len(damage) >= room:
                break
            if s[2] not in damage and fresh(s[2]):
                damage.append(s[2])
                jobs[s[2]] = job
        buffs = picked_buffs + [b for b in self._stacked([s[2] for s in by_job.get("buff", [])], classes)
                                if b not in picked_buffs and fresh(b) and
                                (self.stacking is None or
                                 all(self.stacking.check(k, b) == 0 for k in picked_buffs))]
        for sid in buffs:
            jobs[sid] = "buff"
        # damage per second of casting: the order damage spells are tried in a fight
        # (Gelidin Comet before Black Ice, whatever their gems); an AE counts for the
        # three mobs it waits for
        prio = {}
        for sid in damage:
            job = jobs.get(sid)
            if job in ("nuke", "ae", "dot"):
                v = cl.score(sid, "nuke" if job == "ae" else job)
                if job == "dot":
                    cycle = max(cl.num(sid, "cast_time"), 500) + max(cl.num(sid, "recovery_time"), 1500)
                    v = v * 1000.0 / max(cycle, cl.num(sid, "recast_time"))
                prio[sid] = v * (3 if job == "ae" else 1)
        self.sets = {"damage": damage, "buff": buffs, "jobs": jobs, "prio": prio,
                     "built": time.strftime("%Y-%m-%d %H:%M"), "level": level}
        self.key = key
        self._save()
        sp = self.c.spells
        log.info("sets: damage bar %s", ", ".join(f"{sp.name(s)} ({jobs[s]})" for s in damage))
        log.info("sets: %d buffs to keep up from a borrowed gem", len(buffs))
        return self.sets

    def _save(self):
        try:
            with open(self.path, "w", encoding="utf-8") as f:
                json.dump({k: v for k, v in self.sets.items() if k not in ("jobs", "prio")} |
                          {"jobs": {str(k): v for k, v in self.sets["jobs"].items()},
                           "prio": {str(k): round(v) for k, v in self.sets["prio"].items()}}, f, indent=1)
        except OSError as e:
            log.warning("sets: could not save %s: %s", self.path, e)
