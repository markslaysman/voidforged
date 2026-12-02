"""The bot keeps its own spell bar (no one sets it up for it).

Out of combat, one change at a time:

1. Loadout first: a Triune rule's spell that is in the book but not on the
   bar goes onto the rule's gem (or any gem doing nothing useful).  A buff
   rule is skipped when the buff planner says it would be blocked or add
   nothing right now.
2. Useless gems get replaced: a buff that can't land (blocked, or covered by
   an equal buff) or a spell no rule uses.  When a buff is blocked by
   something we have in our own book, that blocker takes the gem (it is the
   better buff, and now we keep it up).  Otherwise the best self buff in the
   book that would stack with what we have goes in.  Each new spell gets its
   own "missing buff" rule.

"Best self buff" for now: a beneficial buff we can put on ourselves, with
at least one useful effect (stats, AC, attack, haste, regen, resists, damage
shield, procs, crits...), none of the bad ones (illusion, invisibility,
divine aura, gate...), not too costly; the newest (highest level) wins.
"""

import logging
import time

from .buffplan import SE_BLANK

log = logging.getLogger("hc.bar")

# effects that make a buff worth a gem
USEFUL = {0, 1, 2, 4, 5, 6, 7, 8, 9, 11, 15, 46, 47, 48, 49, 50, 55, 59, 69, 85, 92, 98, 119, 161, 162,
          163, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185,
          186, 189, 190, 200, 201, 216, 220, 227, 258, 266, 273, 274, 279, 280, 286, 294, 323, 330, 339,
          340, 360, 361, 365, 383, 405, 406, 419, 427, 428, 450, 451, 452}
# effects we never want on ourselves from a buff gem
BAD = {12, 13, 14, 18, 20, 22, 23, 26, 28, 29, 31, 40, 57, 58, 64, 68, 83, 86, 88, 104, 113, 154, 156,
       209, 236, 315, 371}
SELF_TARGETTYPES = {3, 5, 6, 41}
MEM_SECONDS = 0.6  # the server casts from a gem right after a memorise (zone/spells.cpp)


def _rule_when(rule):
    return (rule.get("when") or "").strip()


class SpellBar:
    def __init__(self, brain):
        self.b = brain
        self.c = brain.c
        self.retired = set()      # spell ids we took off the bar for good this session
        self.said = set()
        self.next_check = 0.0

    # ------------------------------------------------------------ helpers
    def _gem_count(self):
        p = self.c.profile
        n = len(p.mem_spells) if p and p.mem_spells else 8
        return max(1, min(n, int(self.c.cfg.get("gem_count", 12))))

    def _book(self):
        p = self.c.profile
        return set(p.spell_book) if p else set()

    def _rule_sid(self, rule):
        return self.c.spell_id(rule["spell"])

    def _verdict(self, sid):
        """The buff planner's verdict for casting sid on us now."""
        b = self.b
        if time.monotonic() < b.blocked.get(sid, 0):
            return "blocked", None
        if b.stacking is None:
            return "stacks", None
        level = self.c.profile.level if self.c.profile else 65
        return b.stacking.plan(sid, self.c.combat.current_buffs(), level)

    def _useless(self, sid, rule_sids):
        """Why the spell on a gem is doing nothing (None if it is useful)."""
        if sid in self.retired:
            return "retired"
        buff_rules = rule_sids.get(sid)
        if buff_rules is None:
            if self._good_buff(sid):
                # a buff on the bar with no rule (we put it there last time): keep it up
                self._add_rule(sid, self.c.gem_of(sid))
                log.info("bar: keeping %s (gem %s) up as a buff", self.c.spells.name(sid), self.c.gem_of(sid))
                return None
            return "unused"
        if buff_rules == "buff":
            v, by = self._verdict(sid)
            if v in ("blocked", "covered") and self._lasting(by):
                return v
        return None

    def _lasting(self, sid):
        """A buff on us that isn't going away soon: our own, or 10+ minutes left.
        (Another player's short buff blocking ours is no reason to drop ours.)"""
        if sid is None:
            return True  # learned block, no buff to point at
        for slot, (bsid, caster, tics) in self.c.combat.current_buffs().items():
            if bsid == sid:
                return caster in ("", "self") or tics >= 100
        return False

    def _rule_sids(self):
        """{spell id: "buff" | "other"} for every rule we have."""
        out = {}
        for r in self.b.rules:
            sid = self._rule_sid(r)
            if sid is None or sid in self.retired:
                continue
            kind = "buff" if _rule_when(r) == "missing buff" else "other"
            if out.get(sid) != "other":
                out[sid] = kind
        return out

    def _good_buff(self, sid):
        d = self.b.stacking.d if self.b.stacking else None
        if d is None:
            return False
        r = d.get(sid)
        if not r:
            return False
        if d.i(r, "goodEffect") != 1 or d.i(r, "buffduration") <= 0 or d.is_bard_song(sid):
            return False
        if d.i(r, "targettype") not in SELF_TARGETTYPES:
            return False
        if d.i(r, "mana") > max(self.c.combat.max_mana, 1) * 0.4:
            return False
        effs = {e[0] for e in d.effects(sid) if e[0] != SE_BLANK}
        if effs & BAD or not effs & USEFUL:
            return False
        return True

    def _spell_level(self, sid):
        d = self.b.stacking.d
        r = d.get(sid)
        return min((d.i(r, f"classes{n}", 255) for n in range(1, 17)), default=255) if r else 255

    def _best_buff(self, exclude):
        best = None
        for sid in self._book():
            if sid in exclude or sid in self.retired or not self._good_buff(sid):
                continue
            v, _ = self._verdict(sid)
            if v not in ("stacks", "overwrite"):
                continue
            key = (self._spell_level(sid), -self.c.spells.num(sid, "mana", 0))
            if best is None or key > best[0]:
                best = (key, sid)
        return best[1] if best else None

    def _add_rule(self, sid, gem):
        rule = {"spell": self.c.spells.name(sid), "when": "missing buff", "target": "F: Myself",
                "gem": gem, "pct": 100, "_auto": True}
        b = self.b
        b.rules.append(rule)
        rank = {"my HP <=": 0, "HP <=": 0, "has Poison": 1, "has Corruption": 1, "my Mana <=": 2,
                "missing buff": 3}
        b.rules.sort(key=lambda g: (rank.get(_rule_when(g), 4), g.get("gem") or 99))

    def spare_gem(self):
        """A gem to borrow for a one-off cast (a pet or pet buff): empty, else doing
        nothing useful, else the last one (its spell goes back on later)."""
        gems = self.c.gems
        n = self._gem_count()
        from . import build
        if self.b.sets is not None or build.for_client(self.c).keep_bar:
            return n  # spell sets (and a kept bar) keep the last gem for borrowing
        free = [g for g in range(1, n + 1) if g not in gems]
        if free:
            return free[0]
        rule_sids = self._rule_sids()
        useless = [g for g, s in gems.items() if g <= n and s not in rule_sids]
        if useless:
            return useless[-1]
        # a gem whose pet spell is still there from the last pet cast, then a buff
        # we already wear (not needed again for a while), else the last gem
        pets = getattr(self.c, "pets", None)
        if pets is not None:
            held = [g for g, s in gems.items() if g <= n and s in pets.table]
            if held:
                return held[-1]
        worn = set(self.c.combat.buffs.values())
        on_us = [g for g, s in gems.items() if g <= n and s in worn]
        return on_us[-1] if on_us else n

    # ------------------------------------------------------------ deciding
    def next_change(self):
        """(gem, spell id, why) for the one change to make now, or None."""
        c = self.c
        if c.profile is None or self.b.stacking is None or not c.combat.buffs_seen:
            return None  # decide only once we know what is on us
        now = time.monotonic()
        if now < self.next_check:
            return None
        self.next_check = now + 5.0
        b = self.b
        if b.sets is None or b.sets_builder is None or b.sets_builder.key is None or                 b.sets_builder.build() is not b.sets:
            b.apply_sets()
        gems = dict(c.gems)
        on_bar = set(gems.values())
        book = self._book()
        rule_sids = self._rule_sids()
        n = self._gem_count()
        if b.sets is not None:
            return self._set_change(gems, n, book)
        free = [g for g in range(1, n + 1) if g not in gems]
        useless = {g: why for g, s in gems.items() if g <= n and (why := self._useless(s, rule_sids))}

        # 1. loadout spells missing from the bar
        for r in self.b.rules:
            sid = self._rule_sid(r)
            if sid is None or sid not in book or sid in on_bar or sid in self.retired:
                continue
            if _rule_when(r) == "missing buff" and self._verdict(sid)[0] in ("blocked", "covered"):
                continue
            want = r.get("gem")
            if want and want <= n and (want in free or want in useless):
                return want, sid, f"loadout gem {want}"
            spot = (free or sorted(useless, key=lambda g: useless[g] != "unused"))
            if spot:
                return spot[0], sid, "loadout spell, gem was " + (useless.get(spot[0]) or "empty")

        # 2. swap useless gems for something better
        for g in sorted(set(free) | set(useless)):
            old = gems.get(g)
            cand = None
            if old is not None and useless.get(g) == "blocked":
                _, by = self._verdict(old)
                if by and by in book and by not in on_bar and self._good_buff(by):
                    cand = by
            if cand is None:
                cand = self._best_buff(on_bar)
            if cand is None:
                key = ("nothing", g)
                if key not in self.said:
                    self.said.add(key)
                    log.info("bar: gem %d (%s, %s): nothing better in the book", g,
                             c.spells.name(old) if old else "empty", useless.get(g, "empty"))
                continue
            if old is not None:
                self.retired.add(old)
            return g, cand, ("replaces " + c.spells.name(old) + f" ({useless[g]})") if old else "empty gem"
        return None

    def _set_change(self, gems, n, book):
        """Spell sets: gem g holds the damage set's g-th spell; the last gem is borrowed."""
        for g, sid in enumerate(self.b.sets["damage"], start=1):
            if g > n:
                break  # (gem n is in the set only when the bar list gives it a home spell)
            if gems.get(g) != sid and sid in book:
                old = gems.get(g)
                return g, sid, "damage set" + (f", was {self.c.spells.name(old)}" if old else "")
        return None

    def applied(self, gem, sid, why):
        """We memorised sid into gem: track it and give it a rule if it has none."""
        c, b = self.c, self.b
        c.gems[gem] = sid
        b.gem_ready[gem] = time.monotonic() + MEM_SECONDS
        if sid not in self._rule_sids():
            self._add_rule(sid, gem)
        b.warned.discard(c.spells.name(sid).lower())
        log.info("bar: gem %d = %s (%s)", gem, c.spells.name(sid), why)
