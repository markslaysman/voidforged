"""Will a buff land, and is it worth casting?  A Python copy of the server's
stacking check (zone/spells.cpp Mob::CheckStackConflict), close enough to plan
buffs before casting them:

  returns -1  the new spell is blocked by the old one (it will not land)
           0  they stack
           1  the new spell overwrites the old one

Rules copied: same spell (refresh), Custom:BypassMulticlassStackConflict (self
buffs from classes that share no class stack), Spells:AlwaysStackSpells, bard
song vs non-song, stacking commands 148/149 and the A-D stackers (446-449),
then the slot-by-slot compare: same effect in the same slot, skipping blank and
ignored effects; the lower value is blocked, an equal or higher value
overwrites.  Values use the spell's formula at the caster's level
(an approximation of CalcSpellEffectValue_formula: the common level formulas,
capped at max).

What is not copied: resurrection sickness, charm/familiar special cases,
Screech, detrimental-vs-beneficial HP effects on NPCs.  Those don't come up for
self and group buffs.
"""

import csv
import os

EFFECTS = 12
SE_CURRENT_HP, SE_AC, SE_MOVE, SE_CHA, SE_HASTE, SE_HASTE2, SE_HASTE3 = 0, 1, 3, 10, 11, 98, 119
SE_COMPLETE_HEAL, SE_BLOCK, SE_OVERWRITE, SE_BLANK, SE_ACV2 = 101, 148, 149, 254, 416
SE_ASTACK, SE_BSTACK, SE_CSTACK, SE_DSTACK = 446, 447, 448, 449
IGNORED = {79, 116, 35, 133, 124, 125, 129, 128, 127, 65, 57, 137, 134, 135, 136, 36, 132, 131, 13,
           130, 126, 66}

BARD = 8  # class index (1-based) for "is a bard song"


class SpellData:
    """Rows of data/spells_full.tsv as ints where possible."""

    def __init__(self, path):
        self.rows = {}
        if not os.path.exists(path):
            return
        with open(path, encoding="utf-8", errors="replace", newline="") as f:
            for row in csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE):
                try:
                    self.rows[int(row["id"])] = row
                except (KeyError, ValueError):
                    pass

    def get(self, sid):
        return self.rows.get(sid)

    @staticmethod
    def i(row, col, default=0):
        try:
            return int(float(row[col]))
        except (KeyError, ValueError, TypeError):
            return default

    def effects(self, sid):
        r = self.get(sid)
        if not r:
            return []
        return [(self.i(r, f"effectid{n}", SE_BLANK), self.i(r, f"effect_base_value{n}"),
                 self.i(r, f"effect_limit_value{n}"), self.i(r, f"max{n}"), self.i(r, f"formula{n}", 100))
                for n in range(1, EFFECTS + 1)]

    def class_mask(self, sid, max_level=65):
        r = self.get(sid)
        if not r:
            return 0
        m = 0
        for c in range(1, 17):
            if self.i(r, f"classes{c}", 255) <= max_level:
                m |= 1 << (c - 1)
        return m

    def is_bard_song(self, sid):
        r = self.get(sid)
        if not r:
            return False
        if self.i(r, f"classes{BARD}", 255) > 254:
            return False
        return all(self.i(r, f"classes{c}", 255) > 254 for c in range(1, 17) if c != BARD)

    def detrimental(self, sid):
        r = self.get(sid)
        return bool(r) and self.i(r, "goodEffect", 1) == 0


def _value(base, mx, formula, level):
    """Rough CalcSpellEffectValue_formula for buffs."""
    per_level = {101: 0.5, 102: 1, 103: 2, 104: 3, 105: 4, 107: 1, 108: 2, 109: 0.25, 110: 1 / 6}
    if formula == 100 or formula == 0:
        v = base
    elif formula in per_level:
        v = base + int(level * per_level[formula]) * (1 if base >= 0 else -1)
    else:
        v = mx if mx else base
    if mx:
        v = min(v, mx) if base >= 0 else max(v, -abs(mx))
    return v


def keep_strongest(sids, stacking, level=65):
    """Drop every buff that fights a stronger one in the list (order kept otherwise)."""
    if stacking is None:
        return list(sids)
    keep = []
    for sid in sids:
        rival = next((k for k in keep if stacking.fights(k, sid, level)), None)
        if rival is None:
            keep.append(sid)
        elif stacking.stronger(rival, sid, level) == sid:
            keep[keep.index(rival)] = sid
    return keep


class Stacking:
    def __init__(self, data: SpellData, always_stack=(), multiclass_bypass=True, max_level=65):
        self.d = data
        self.always = set(always_stack)
        self.bypass = multiclass_bypass
        self.max_level = max_level

    def check(self, old, new, old_level=65, new_level=65, self_cast=True):
        d = self.d
        if old == new:
            return -1 if old_level > new_level else 1
        if self.bypass and self_cast:
            m1, m2 = d.class_mask(old, self.max_level), d.class_mask(new, self.max_level)
            if m1 != m2 and not (m1 & m2):
                return 0
        if old in self.always or new in self.always:
            return 0
        if d.is_bard_song(old) != d.is_bard_song(new) and not d.detrimental(old) and not d.detrimental(new):
            return 0
        e1, e2 = d.effects(old), d.effects(new)
        if not e1 or not e2:
            return 0
        effect_match = all(a[0] == b[0] for a, b in zip(e1, e2))
        if not effect_match:
            for i in range(EFFECTS):
                eff2, base2, limit2, max2, form2 = e2[i]
                if eff2 == SE_OVERWRITE:
                    slot = form2 - 201
                    if 0 <= slot < EFFECTS and e1[slot][0] == base2:
                        v1 = _value(*e1[slot][1:2], e1[slot][3], e1[slot][4], old_level)
                        if v1 < max2:
                            return 1
                elif eff2 == SE_BLOCK:
                    # new spell's block command only matters when it is the old spell; see below
                    pass
                eff1, base1, limit1, max1, form1 = e1[i]
                if eff1 == SE_BLOCK:
                    slot = form1 - 201
                    if 0 <= slot < EFFECTS and e2[slot][0] == base1:
                        v2 = _value(e2[slot][1], e2[slot][3], e2[slot][4], new_level)
                        if v2 < max1:
                            return -1
                if eff1 in (SE_ASTACK, SE_BSTACK, SE_CSTACK, SE_DSTACK) and eff2 == eff1 and base2 <= base1:
                    return -1
        will_overwrite = False
        values_equal = True
        for i in range(EFFECTS):
            eff1, base1, _, max1, form1 = e1[i]
            eff2, base2, _, max2, form2 = e2[i]
            if eff1 != eff2 or eff1 == SE_BLANK or eff1 in (SE_BLOCK, SE_OVERWRITE):
                continue
            if eff1 == SE_CHA and base1 == 0 and form1 == 100:
                continue
            if eff1 in IGNORED:
                continue
            if eff1 in (SE_AC, SE_ACV2) and base2 < 0:
                continue
            if eff1 == SE_COMPLETE_HEAL:
                return -1
            v1 = _value(base1, max1, form1, old_level)
            v2 = _value(base2, max2, form2, new_level)
            if eff1 == SE_MOVE:
                if v1 < 0 < v2:
                    return -1
                if v2 < 0 < v1:
                    continue
            if eff1 in (SE_HASTE, SE_HASTE2):
                v1, v2 = v1 - 100, v2 - 100
            v1, v2 = abs(v1), abs(v2)
            if v2 < v1:
                return -1
            if v2 != v1:
                values_equal = False
            will_overwrite = True
        if will_overwrite:
            return 1
        return 0

    def plan(self, new, current, level=65, self_cast=True):
        """What casting `new` would do against the buffs on us now.

        current: {slot: (spell id, caster name or "", tics left)}
        Returns ("blocked", by), ("refresh", slot), ("overwrite", spell ids it
        replaces), ("stacks", None), or ("covered", by) when it would only
        overwrite equal values from a different spell (no gain).
        """
        replaces = []
        for slot, (old, caster, tics) in current.items():
            if old == new:
                return ("refresh", slot)
            own = self_cast and (not caster or caster == "self")
            r = self.check(old, new, level, level, self_cast=own)
            if r == -1:
                return ("blocked", old)
            if r == 1:
                replaces.append(old)
        if replaces:
            if all(self._equal(old, new, level) for old in replaces):
                return ("covered", replaces[0])
            return ("overwrite", replaces)
        return ("stacks", None)

    def stronger(self, a, b, level=65):
        """Of two buffs that fight over a slot, the one worth keeping: the one with the
        bigger value on more of the effects they share (each at our level), then the
        one with more useful effects, then a; a lower-level spell can win
        (Ancient: Burnout Blaze beats Burnout V)."""
        def vals(sid):
            out = {}
            for e, base, _lim, mx, formula in self.d.effects(sid):
                if e in IGNORED or e in (SE_BLANK, SE_BLOCK, SE_OVERWRITE):
                    continue
                out[e] = out.get(e, 0) + abs(_value(base, mx, formula, level))
            return out
        va, vb = vals(a), vals(b)
        shared = va.keys() & vb.keys()
        wins = sum((va[e] > vb[e]) - (va[e] < vb[e]) for e in shared)
        if wins == 0:
            wins = len(va) - len(vb)
        return b if wins < 0 else a

    def fights(self, a, b, level=65):
        """True if the two buffs can't both be on one target."""
        return self.check(a, b, level, level) != 0 or self.check(b, a, level, level) != 0

    def _equal(self, old, new, level):
        e1, e2 = self.d.effects(old), self.d.effects(new)
        for a, b in zip(e1, e2):
            if a[0] == b[0] and a[0] not in IGNORED and a[0] not in (SE_BLANK, SE_BLOCK, SE_OVERWRITE):
                if abs(_value(a[1], a[3], a[4], level)) != abs(_value(b[1], b[3], b[4], level)):
                    return False
        return True
