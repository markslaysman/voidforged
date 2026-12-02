"""A character's build: what its gear, AAs and spell picks lean towards.

data/build_<name>.json (gitignored, set by the player), for example:

  {"resists": ["magic", "cold"], "focus": ["twincast", "spell_crit"]}

resists  spell schools the build is about: nukes and DoTs of these resists rank
         higher, and a focus limited to them (SE_LimitResist) counts in full
focus    effect groups weighted up (BOOST) when AAs (and later gear) are scored
"""

import json
import os

RESISTS = {"magic": 1, "fire": 2, "cold": 3, "ice": 3, "poison": 4, "disease": 5, "chromatic": 6,
           "prismatic": 7, "physical": 8, "corruption": 9}
FOCUS = {
    "twincast": {399},                 # SE_FcTwincast
    "spell_crit": {170, 294, 155},     # SpellCritChance, CriticalSpellChance, SpellCritDmgIncrease
    "dot_crit": {273, 375},
    "spell_damage": {124, 461, 286, 302, 303},
    "heal_crit": {274, 319},
    "melee_crit": {169, 330, 496},
}
BOOST = 3.0          # weight multiplier for a focus effect
SCHOOL_BONUS = 1.5   # nuke/DoT score multiplier for a build resist
SE_LIMIT_RESIST = 135


class Build:
    def __init__(self, name):
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.path = os.path.join(here, "data", f"build_{name}.json")
        raw = {}
        self._keys = set()
        try:
            with open(self.path, encoding="utf-8") as f:
                raw = json.load(f)
        except (OSError, ValueError):
            pass
        self._keys = set(raw)
        self.resists = {RESISTS[r.lower()] for r in raw.get("resists", []) if r.lower() in RESISTS}
        self.spend_aa = bool(raw.get("spend_aa", True))
        # keep_bar: the bar we log in with is the player's pick (gems 1..n-1 stay as set)
        self.keep_bar = bool(raw.get("keep_bar", False))
        # bar: the spell names for gems 1.. (optional); without it, the bar at login
        self.bar = [str(x) for x in raw.get("bar", []) if x]
        # no_pets: classes whose pet we never summon ("shadow knight": Sylvie's doesn't work)
        self.no_pets = {str(x).lower() for x in raw.get("no_pets", [])}
        # aas / discs: extra ability rules in the Triune format, {"Mana Blaze": {"boss_only": true, ...}}
        self.aas = raw.get("aas") if isinstance(raw.get("aas"), dict) else {}
        self.discs = raw.get("discs") if isinstance(raw.get("discs"), dict) else {}
        self.boosted = set()
        for f in raw.get("focus", []):
            self.boosted |= FOCUS.get(f.lower(), set())

    def raw_has(self, key):
        return key in self._keys

    def __bool__(self):
        return bool(self.resists or self.boosted)

    def weight(self, effect):
        return BOOST if effect in self.boosted else 1.0

    def school(self, resist_type):
        return SCHOOL_BONUS if resist_type in self.resists else 1.0

    def limit_ok(self, effects):
        """A focus limited by resist (SE_LimitResist) to one of our schools: counts in full."""
        lim = [b for e, b, *_ in effects if e == SE_LIMIT_RESIST]
        return bool(lim) and all(b > 0 for b in lim) and {b for b in lim} <= self.resists


_cache = {}


def for_client(c):
    name = c.cfg["character"]
    if name not in _cache:
        b = Build(name)
        if c.cfg.get("companion") and not b.raw_has("keep_bar"):
            b.keep_bar = True  # a companion's owner sets its bar
        _cache[name] = b
    return _cache[name]


def resist_types():
    """{spell id: resist type} from data/spell_resist.tsv (a read-only export of spells_new)."""
    if "_resist" not in _cache:
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        out = {}
        try:
            with open(os.path.join(here, "data", "spell_resist.tsv"), encoding="utf-8") as f:
                next(f, None)
                for line in f:
                    a, _, b = line.strip().partition("\t")
                    if a.isdigit() and b.lstrip("-").isdigit():
                        out[int(a)] = int(b)
        except OSError:
            pass
        _cache["_resist"] = out
    return _cache["_resist"]
