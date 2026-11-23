"""Gear scoring: how much an item is worth to us, from the stats it actually has
(dynamic items arrive with their rolls), the augments in it, and the armor set
bonuses it keeps or breaks.  Used to pick upgrades from our bags and to judge loot.

Scores are in "HP-equivalent" points.  The weights come from our classes (all of a
multiclass character's classes count: each stat takes the best weight any of them
gives it), tilted by the Triune loadout style.

Deliberately left out for now (decisions for later):
  - weapons, range and ammo: weapon choice depends on procs, skills and dual wield
  - power source: the Void's power sources carry server-side effects
  - attuneable items that are not attuned yet: wearing one binds it
"""

import logging
import os

from .inventory import SLOT_NAMES, WORN_END, GENERAL, NO_SUB

log = logging.getLogger("hc.gear")

WEAPON_SLOTS = {11, 13, 14, 22}
SKIP_SLOTS = WEAPON_SLOTS | {21}
PAIRS = {1: 4, 4: 1, 9: 10, 10: 9, 15: 16, 16: 15}

# class id -> role
ROLE = {1: "tank", 2: "priest", 3: "tank", 4: "melee", 5: "tank", 6: "priest", 7: "melee", 8: "hybrid",
        9: "melee", 10: "priest", 11: "caster", 12: "caster", 13: "caster", 14: "caster", 15: "melee",
        16: "melee"}
HYBRID_CASTERS = {3, 4, 5, 8, 15}  # melee classes that also cast
WIS_CLASSES = {2, 3, 4, 6, 10, 15}
INT_CLASSES = {5, 8, 11, 12, 13, 14}
CHA_CLASSES = {8, 14}
BACKSTAB_CLASSES = {9}

BASE = {  # stat -> weight per point, by role
    "HP": {"tank": 1, "melee": 1, "hybrid": 1, "priest": 1, "caster": 1},
    "Mana": {"priest": 1, "caster": 1, "hybrid": 0.5},
    "Endur": {"tank": 0.3, "melee": 0.3, "hybrid": 0.3},
    "AC": {"tank": 3, "melee": 1.5, "hybrid": 1.5, "priest": 1, "caster": 0.8},
    "STR": {"tank": 0.5, "melee": 0.6, "hybrid": 0.4},
    "DEX": {"tank": 0.3, "melee": 0.6, "hybrid": 0.4},
    "AGI": {"tank": 0.6, "melee": 0.5, "hybrid": 0.4, "priest": 0.2, "caster": 0.2},
    "STA": {"tank": 0.7, "melee": 0.5, "hybrid": 0.5, "priest": 0.4, "caster": 0.4},
    "atk": {"tank": 1.2, "melee": 2, "hybrid": 1.5},
    "regen": {"tank": 8, "melee": 8, "hybrid": 8, "priest": 6, "caster": 6},
    "mana_regen": {"priest": 12, "caster": 12, "hybrid": 6},
    "end_regen": {"tank": 3, "melee": 4, "hybrid": 3},
    "CombatEffects": {"tank": 1, "melee": 2, "hybrid": 1.5},
    "Accuracy": {"tank": 1, "melee": 2, "hybrid": 1.5},
    "StrikeThrough": {"tank": 1, "melee": 2, "hybrid": 1.5},
    "Avoidance": {"tank": 2.5, "melee": 1.5, "hybrid": 1.5, "priest": 1, "caster": 1},
    "Shielding": {"tank": 2.5, "melee": 1.5, "hybrid": 1.5, "priest": 1, "caster": 1},
    "StunResist": {"tank": 1.5, "melee": 1, "hybrid": 1, "priest": 1, "caster": 1},
    "SpellShield": {"tank": 1, "melee": 1, "hybrid": 1, "priest": 1.5, "caster": 1.5},
    "dotshield": {"tank": 1, "melee": 1, "hybrid": 1, "priest": 1, "caster": 1},
    "damage_shield": {"tank": 1.5, "melee": 0.8, "hybrid": 0.8},
    "heal_amt": {"priest": 2.5, "hybrid": 1},
    "spell_dmg": {"caster": 2.5, "hybrid": 1},
}
RESISTS = ("CR", "DR", "PR", "MR", "FR", "SVCorruption")
RESIST_WEIGHT = 0.15
HEROIC = {"hSTR": "STR", "hSTA": "STA", "hAGI": "AGI", "hDEX": "DEX", "hWIS": "WIS", "hINT": "INT",
          "hCHA": "CHA"}
HEROIC_MULT = 3      # heroic stats go past the caps, so they count for more
HASTE_PER_PCT = 4    # only the best haste item counts
EFFECT_VALUE = {"worn": 60, "focus": 80, "click": 15}
PET_CLASSES = {11, 13, 14, 15}   # necromancer, magician, enchanter, beastlord
PET_FOCUS_VALUE = 0              # pet power focus (SE_PetPowerIncrease) only counts while a pet is
                                 # summoned: we wear it for the summon only (pets.focus_for_summon)
STYLE_TILT = {"melee": {"STR": 1.2, "DEX": 1.2, "atk": 1.2, "Accuracy": 1.2, "CombatEffects": 1.2},
              "caster": {"Mana": 1.2, "INT": 1.2, "WIS": 1.2, "mana_regen": 1.2, "spell_dmg": 1.2}}

# armor_set_bonuses stat_id -> our stat name (zone/client.cpp CheckArmorSetBonuses)
SET_STATS = {1: "HP", 2: "Mana", 3: "AC", 4: "atk", 5: "mana_regen", 6: "regen", 7: "haste", 8: "damage_shield",
             20: "STR", 21: "STA", 22: "DEX", 23: "AGI", 24: "WIS", 25: "INT", 26: "CHA",
             30: "hSTR", 31: "hSTA", 32: "hDEX", 33: "hAGI", 34: "hWIS", 35: "hINT", 36: "hCHA",
             60: "MR", 61: "FR", 62: "CR", 63: "PR", 64: "DR"}
SET_AFFIX_PER_POINT = 4
SET_SPELL_VALUE = 80

# Player race id -> races bitmask bit (common/races.cpp GetPlayerRaceBit)
RACE_BITS = {1: 1, 2: 2, 3: 4, 4: 8, 5: 16, 6: 32, 7: 64, 8: 128, 9: 256, 10: 512, 11: 1024, 12: 2048,
             128: 4096, 130: 8192, 330: 16384, 522: 32768}


class ArmorSets:
    """data/armor_sets.tsv: 'I' item_id set_id class_mask / 'B' set_id min_pieces class_mask
    stat_id stat_value affix spell_id spell_type (a read-only export of the live tables)."""

    def __init__(self, path):
        self.items = {}    # item id -> (set id, class mask)
        self.bonuses = {}  # set id -> [(min pieces, class mask, stat id, value, affix, spell)]
        if not os.path.exists(path):
            return
        with open(path, encoding="utf-8") as f:
            for line in f:
                p = line.rstrip("\n").split("\t")
                try:
                    if p[0] == "I":
                        self.items[int(p[1])] = (int(p[2]), int(p[3]))
                    elif p[0] == "B":
                        self.bonuses.setdefault(int(p[1]), []).append(
                            (int(p[2]), int(p[3]), int(p[4] or 0), int(p[5] or 0), p[6], int(p[7] or 0)))
                except (ValueError, IndexError):
                    continue


class GearScorer:
    def __init__(self, class_bits, race, level, style="", sets=None, pet_focus=None):
        self.class_bits = class_bits
        self.classes = [c for c in range(1, 17) if class_bits & (1 << (c - 1))]
        # pet_focus(spell id) -> True for a pet power focus; only counts for a pet class
        self.pet_focus = pet_focus if set(self.classes) & PET_CLASSES else None
        self.race_bit = RACE_BITS.get(race, 0)
        self.level = level
        self.sets = sets or ArmorSets("")
        self.weights = self._weights((style or "").lower())

    # ------------------------------------------------------------ weights
    def _weights(self, style):
        w = {}
        for cls in self.classes:
            role = ROLE.get(cls, "melee")
            for stat, by_role in BASE.items():
                w[stat] = max(w.get(stat, 0), by_role.get(role, 0))
            if cls in HYBRID_CASTERS:
                w["Mana"] = max(w.get("Mana", 0), 0.5)
            if cls in WIS_CLASSES:
                w["WIS"] = max(w.get("WIS", 0), 0.8 if role == "priest" else 0.3)
            if cls in INT_CLASSES:
                w["INT"] = max(w.get("INT", 0), 0.8 if role == "caster" else 0.3)
            if cls in CHA_CLASSES:
                w["CHA"] = max(w.get("CHA", 0), 0.4)
            if cls in BACKSTAB_CLASSES:
                w["backstab"] = 2
        for stat, mult in STYLE_TILT.get(style, {}).items():
            if stat in w:
                w[stat] *= mult
        for h, base in HEROIC.items():
            w[h] = w.get(base, 0) * HEROIC_MULT
        for r in RESISTS:
            w[r] = RESIST_WEIGHT
        return w

    # ------------------------------------------------------------ rules
    def can_wear(self, it, slot):
        """Whether this item can go in that worn slot for us, and why not."""
        st = it.stats
        if not st.get("slots", 0) & (1 << slot):
            return False, "wrong slot"
        if self.class_bits and not st.get("classes", 0) & self.class_bits:
            return False, "not our class"
        if self.race_bit and st.get("races", 0) not in (0, 65535) and not st["races"] & self.race_bit:
            return False, "not our race"
        if st.get("req_level", 0) > self.level:
            return False, f"needs level {st['req_level']}"
        if st.get("item_type") == 54:  # augmentation
            return False, "augment"
        return True, ""

    def binds(self, it):
        """Wearing it would attune (bind) a tradeable item."""
        return bool(it.stats.get("attune")) and not it.attuned

    # ------------------------------------------------------------ scoring
    def score(self, it, haste_floor=0):
        """Points for an item and its augments.  haste_floor: the best haste we'd still
        have without it (haste does not add up across items)."""
        total, haste = 0.0, it.stats.get("haste", 0)
        for part in [it] + [a for a in it.subs.values() if a.stats.get("item_type") == 54]:
            st = part.stats
            for stat, wt in self.weights.items():
                v = st.get(stat, 0)
                if v and wt:
                    total += v * wt
            haste = max(haste, st.get("haste", 0))
            if part.worn:
                total += EFFECT_VALUE["worn"]
            if part.focus:
                pet = self.pet_focus is not None and self.pet_focus(part.focus)
                total += PET_FOCUS_VALUE if pet else EFFECT_VALUE["focus"]
            if part.click and part is it:
                total += EFFECT_VALUE["click"]
        total += max(0, haste - haste_floor) * HASTE_PER_PCT
        return total

    def set_value(self, worn_ids):
        """Points from the armor set bonuses that these worn item ids reach."""
        counts = {}
        for iid in worn_ids:
            s = self.sets.items.get(iid)
            if s and (s[1] == 0 or s[1] & self.class_bits):
                counts[s[0]] = counts.get(s[0], 0) + 1
        total = 0.0
        for set_id, n in counts.items():
            for min_pieces, cmask, stat_id, value, affix, spell in self.sets.bonuses.get(set_id, ()):
                if n < min_pieces or (cmask and not cmask & self.class_bits):
                    continue
                if affix:
                    total += value * SET_AFFIX_PER_POINT
                elif spell:
                    total += SET_SPELL_VALUE
                else:
                    name = SET_STATS.get(stat_id)
                    total += value * (HASTE_PER_PCT if name == "haste" else self.weights.get(name, 0))
        return total

    # ------------------------------------------------------------ weapons
    @staticmethod
    def ratio(it):
        st = it.stats
        if st.get("damage", 0) <= 0 or st.get("delay", 0) <= 0:
            return 0.0
        return st["damage"] / st["delay"]

    def better_weapon(self, worn, cand, margin=1.05):
        """The weapon slot name where cand would hit harder than what's there now
        (damage per delay; shields by score), or None."""
        for slot in sorted(WEAPON_SLOTS):
            if not self.can_wear(cand, slot)[0]:
                continue
            cur = worn.get(slot)
            if cand.stats.get("item_type") == 8:  # shield
                if slot == 14 and (cur is None or self.score(cand) > self.score(cur) * margin):
                    return SLOT_NAMES[slot]
                continue
            if cur is not None and cur.stats.get("item_type") == 8:
                continue  # shield in the offhand: not one to swap for a weapon
            if slot == 22:  # ammo has no delay: damage alone
                r, now = cand.stats.get("damage", 0), (cur.stats.get("damage", 0) if cur else 0)
            else:
                r, now = self.ratio(cand), (self.ratio(cur) if cur else 0)
            if r <= 0:
                continue
            if cur is None or r > now * margin:
                return SLOT_NAMES[slot]
        return None

    # ------------------------------------------------------------ choices
    def _haste_without(self, worn, slot):
        best = 0
        for s, it in worn.items():
            if s != slot:
                best = max(best, it.stats.get("haste", 0),
                           *(a.stats.get("haste", 0) for a in it.subs.values()))
        return best

    def gain(self, worn, slot, cand):
        """How many points putting cand into slot would add (negative: a downgrade)."""
        cur = worn.get(slot)
        floor = self._haste_without(worn, slot)
        before_ids = [it.id for it in worn.values()]
        after_ids = [it.id for s, it in worn.items() if s != slot] + [cand.id]
        g = self.score(cand, floor) - (self.score(cur, floor) if cur else 0)
        return g + self.set_value(after_ids) - self.set_value(before_ids)

    def best_slot(self, worn, cand):
        """(slot, gain) for the worn slot where cand helps most, or (None, why not)."""
        best, why = (None, 0.0), "wrong slot"
        for slot in range(WORN_END + 1):
            if slot in SKIP_SLOTS:
                continue
            ok, reason = self.can_wear(cand, slot)
            if not ok:
                if reason != "wrong slot":
                    why = reason
                continue
            g = self.gain(worn, slot, cand)
            if best[0] is None or g > best[1]:
                best = (slot, g)
        return best if best[0] is not None else (None, "no slot for us" if why == "wrong slot" else why)

    def upgrades(self, inv, margin=10, pct=0.03):
        """[(gain, item, slot)] for bag items worth wearing, best first.  An upgrade
        must beat the current item by margin points and pct of its score."""
        worn = {s: it for s, it in inv.worn().items()}
        out = []
        for it in self._carried(inv):
            slot, g = self.best_slot(worn, it)
            if slot is None or g <= 0:
                continue
            cur = worn.get(slot)
            need = margin + (pct * self.score(cur) if cur else 0)
            if g >= need:
                out.append((g, it, slot))
        out.sort(key=lambda t: -t[0])
        return out

    def _carried(self, inv):
        for it in inv.items:
            if it.slot_type != 0 or it.slot not in GENERAL:
                continue
            if it.bag_slots:
                yield from it.subs.values()
            else:
                yield it

    def report(self, inv):
        """Log what we wear and what each slot scores."""
        worn = inv.worn()
        for slot in range(WORN_END + 1):
            it = worn.get(slot)
            if it is not None:
                log.debug("gear: %-10s %6.0f  %s", SLOT_NAMES[slot], self.score(it), it.name)
        total = sum(self.score(it) for s, it in worn.items() if s not in SKIP_SLOTS)
        log.info("gear: %d worn items score %.0f (sets %.0f); %d upgrade(s) in the bags",
                 len(worn), total, self.set_value([it.id for it in worn.values()]), len(self.upgrades(inv)))


def slot_name(slot, sub=NO_SUB):
    if sub == NO_SUB and slot <= WORN_END:
        return SLOT_NAMES[slot]
    return f"{slot}" + ("" if sub == NO_SUB else f"/{sub}")
