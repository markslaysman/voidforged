"""Spending AA points: the best AA first, saving up for it when it costs more than we have.

The server tells us what we can buy (zone/aa.cpp SendAlternateAdvancementTable, asked
for with OP_SendAATable while connecting): one OP_SendAATable per ability, for the rank
we own and the next one (or rank 1 of an ability we don't have).  RoF2 layout
(common/patches/rof2.cpp ENCODE(OP_SendAATable)):

  id u32, u8, upper/lower hotkey, title, desc sids, level_req, cost, seq (ability id),
  current_level (this rank's level), prereq count + ability ids, count + levels,
  type, spell, 1, spell_type, refresh, classes, max_level, prev_id, next_id,
  total_cost, u8, grant_only u8, u8, charges u32, expansion, category, 4 bytes,
  effect count, effects (effect id, base, limit, slot; u32 each)

What we own comes in OP_RespondAA (asked for with OP_UpdateAA; again after each buy):
aa_spent and four counters, then (rank id, total cost, charges) per owned ability.
Unspent points come in OP_AAExpUpdate: experience u32, unspent u16.
We buy with OP_AAAction action 3 (aaActionBuy) and the rank id.

"Best" is a score from the rank's effects: each effect id has a weight by what it
does for a melee fighter, a caster, a healer, a pet owner or anyone (see WEIGHTS);
the bot's roles say which weights count.  A rank's effects are running totals (Planar
Power 13 is +50 to each stat cap, not +5), so a rank scores only what it adds over the
rank before it.  AAs we would have
to click (a spell) score nothing unless the Triune loadout uses them: the bot only
fires the AAs its loadout names.  Expendable AAs (charges) and grant-only AAs are
never bought.  The best one wins even when it costs more than we have: we save.
"""

import logging
import struct
import time

log = logging.getLogger("hc.aa")

BUY = 3

# effect id -> {role: weight}; "any" counts for everyone.  The weight is per point of
# the effect's base value, capped (CAP) so one huge number doesn't swamp the rest.
M, C, H, P, A = "melee", "caster", "healer", "pet", "any"
WEIGHTS = {
    # melee damage
    169: {M: 3},   # CriticalHitChance
    330: {M: 3},   # CriticalDamageMob (crit damage)
    496: {M: 2},   # Critical_Melee_Damage_Mod_Max
    177: {M: 3},   # DoubleAttackChance
    364: {M: 3},   # TripleAttackChance
    176: {M: 2},   # DualWieldChance
    266: {M: 2},   # ExtraAttackChance
    279: {M: 2},   # Flurry
    185: {M: 2},   # DamageModifier (skill damage %)
    459: {M: 2},   # DamageModifier2
    186: {M: 2},   # MinDamageModifier
    184: {M: 2},   # HitChance (accuracy %)
    216: {M: 1},   # Accuracy
    196: {M: 1}, 292: {M: 1},  # StrikeThrough
    2: {M: 1},     # ATK
    11: {M: 2}, 98: {M: 2}, 119: {M: 2}, 371: {M: 2},  # attack speed
    171: {M: 1},   # CrippBlowChance
    258: {M: 2}, 473: {M: 2}, 252: {M: 1},  # backstab
    220: {M: 1}, 418: {M: 1},  # SkillDamageAmount
    471: {M: 3},   # Double_Melee_Round
    # spell damage
    294: {C: 3, H: 1},  # CriticalSpellChance
    170: {C: 3},        # SpellCritChance (crit nuke damage)
    273: {C: 3},        # CriticalDoTChance
    375: {C: 3},        # DotCritDmgIncrease
    124: {C: 2}, 461: {C: 2},  # ImprovedDamage
    286: {C: 1}, 302: {C: 2}, 303: {C: 1},  # damage focus
    399: {C: 3},        # FcTwincast
    126: {C: 1},        # SpellResistReduction
    132: {C: 1, H: 1},  # ReduceManaCost
    127: {C: 2, H: 2},  # IncreaseSpellHaste
    128: {C: 1, H: 1},  # IncreaseSpellDuration
    229: {C: 1, H: 1},  # PersistantCasting
    # healing
    274: {H: 3},   # CriticalHealChance
    319: {H: 2},   # CriticalHealOverTime
    125: {H: 3},   # ImprovedHeal
    120: {H: 2},   # HealRate
    392: {H: 1}, 396: {H: 1},  # heal amount
    # pets
    167: {P: 3},   # PetPowerIncrease
    213: {P: 2},   # PetMaxHP
    218: {P: 2},   # PetCriticalHit
    215: {P: 2},   # PetAvoidance
    397: {P: 2},   # PetMeleeMitigation
    280: {P: 2}, 466: {P: 2},  # PetFlurry
    464: {P: 2}, 465: {P: 1},  # pet rampage
    474: {P: 2}, 494: {P: 1},  # pet crit damage, pet attack
    # survival, everyone
    69: {A: 1},    # TotalHP (flat)
    214: {A: 3},   # MaxHPChange (%)
    0: {A: 1},     # CurrentHP (regen)
    97: {C: 1, H: 1, A: 0},  # ManaPool
    15: {C: 2, H: 2},        # CurrentMana (regen)
    417: {C: 2, H: 2},       # ManaRegen_v2
    190: {M: 1}, 189: {M: 1},  # endurance
    1: {A: 1}, 416: {A: 1},  # AC
    168: {A: 3},   # MeleeMitigation
    162: {A: 2},   # MitigateMeleeDamage
    161: {A: 2},   # MitigateSpellDamage
    172: {A: 3},   # AvoidMeleeChance
    173: {M: 1}, 174: {A: 2}, 175: {M: 2},  # riposte, dodge, parry
    259: {A: 2},   # CombatStability
    232: {A: 2},   # DivineSave
    150: {A: 1},   # DeathSave
    180: {A: 2},   # ResistSpellChance
    111: {A: 1},   # ResistAll
    195: {A: 1},   # StunResist
    450: {A: 1},   # MitigateDotDamage
    159: {A: 0.3},  # AllStats
    262: {A: 0.2},  # RaiseStatCap: only helps a stat already at its cap
    271: {A: 1}, 3: {A: 1},  # run speed
    317: {A: 1}, 318: {C: 1, H: 1},  # regen caps
    341: {M: 1},   # attack cap
}
# focus limit effects (spell type, level, skill, class, cast time...): the AA only
# helps some spells, so it scores a quarter
LIMITS = set(range(134, 145)) | {311, 348, 385, 391, 403, 404, 411, 412, 413, 414, 415, 422, 423, 428,
                                 479, 480, 485, 486, 490, 491, 492, 493, 495, 511}
LIMITED = 0.25
CAP = 50  # most useful AA values are percentages; a 500 HP or 2000 mana pool still counts


def _scale(effect, base):
    v = abs(base)
    if effect in (69, 97, 190):  # flat HP / mana / endurance pools
        v = v / 50.0
    return min(v, CAP) if v else 1


class Rank:
    __slots__ = ("id", "level_req", "cost", "aa", "level", "prereqs", "type", "spell", "max_level",
                 "prev", "next", "grant_only", "charges", "effects")


def parse_rank(p):
    r = Rank()
    i = 0

    def u32():
        nonlocal i
        v = struct.unpack_from("<i", p, i)[0]
        i += 4
        return v

    r.id = u32()
    i += 1
    i += 16  # hotkey/title/desc sids
    r.level_req, r.cost, r.aa, r.level = u32(), u32(), u32(), u32()
    n = u32()
    skills = [u32() for _ in range(n)]
    n = u32()
    levels = [u32() for _ in range(n)]
    r.prereqs = [(a, lv) for a, lv in zip(skills, levels) if a]
    r.type, r.spell = u32(), u32()
    u32()
    u32()  # spell_type
    u32()  # refresh
    u32()  # classes
    r.max_level, r.prev, r.next = u32(), u32(), u32()
    u32()  # total cost
    i += 1
    r.grant_only = p[i]
    i += 2
    r.charges = u32()
    u32()  # expansion
    u32()  # category
    i += 4
    n = u32()
    r.effects = []
    for _ in range(n):
        eff, base, limit, slot = struct.unpack_from("<iiii", p, i)
        i += 16
        r.effects.append((eff, base, limit))
    return r


class AAs:
    def __init__(self, client):
        self.c = client
        self.ranks = {}       # rank id -> Rank (what the server offers or we own)
        self.owned = {}       # ability id -> rank id we own (the top one)
        self.unspent = None
        self.pending = None   # (rank id, time) of a buy we are waiting on
        self.said = None
        self.next_check = 0.0

    def register(self, ch):
        ch.handlers["OP_SendAATable"] = self._on_rank
        ch.handlers["OP_RespondAA"] = self._on_owned
        ch.handlers["OP_AAExpUpdate"] = self._on_stats

    def ask(self, ch):
        """While connecting: ask for the buyable table and what we own."""
        self.ranks = {}
        self.pending = None
        ch.send("OP_SendAATable")
        ch.send("OP_UpdateAA")

    def _on_rank(self, p):
        try:
            r = parse_rank(p)
        except (struct.error, IndexError) as e:
            log.debug("aa: rank parse failed: %s", e)
            return
        self.ranks[r.id] = r

    def _on_owned(self, p):
        owned = {}
        for k in range(24, len(p) - 11, 12):
            rid, _, _ = struct.unpack_from("<III", p, k)
            if rid:
                owned[rid] = True
        by_aa = {}
        for rid in owned:
            r = self.ranks.get(rid)
            by_aa[r.aa if r else -rid] = rid
        self.owned = by_aa
        if self.pending and self.pending[0] in owned:
            r = self.ranks.get(self.pending[0])
            log.info("aa: bought %s (%d points)", self._name(r), r.cost if r else 0)
            self.pending = None

    def _on_stats(self, p):
        if len(p) >= 6:
            self.unspent = struct.unpack_from("<H", p, 4)[0]

    # ------------------------------------------------------------ choosing
    def _name(self, r):
        if r is None:
            return "?"
        row = self.c.brain.aa_table.get(r.id) if self.c.brain else None
        name = row["name"] if row else f"AA {r.aa}"
        return f"{name} {r.level}"

    def _roles(self):
        """Which weights count for us: from our classes and whether we have a pet spell."""
        from .gear import ROLE
        roles = {A}
        gear = self.c.gear()
        for cls in getattr(gear, "classes", ()) or ():
            role = ROLE.get(cls)
            roles.add({"tank": M, "melee": M, "hybrid": M, "priest": H, "caster": C}.get(role, A))
            if role == "hybrid":
                roles.add(C)
        if not roles - {A}:
            roles |= {M, C, H}
        if self.c.pets is not None and self.c.pets.pet_spells():
            roles.add(P)
        return roles

    def _loadout_aas(self):
        b = self.c.brain
        if b is None:
            return set()
        return {r["spell"].lower() for r in b.ability_rules if r.get("kind") == "aa"}

    def score(self, r, roles=None, named=None):
        roles = roles or self._roles()
        if r.spell and r.spell > 0:
            row = self.c.brain.aa_table.get(r.id) if self.c.brain else None
            if not row or row["name"].lower() not in (named if named is not None else self._loadout_aas()):
                return 0.0
            return 50.0  # an AA our loadout fires: worth having
        s = self._effects_score(r, roles, self._build())
        if r.level > 1:
            prev = self.ranks.get(r.prev)
            if prev is not None:
                s -= self._effects_score(prev, roles, self._build())
            else:
                s /= r.level  # the rank before isn't known: assume each rank adds the same
        return max(s, 0.0)

    def _build(self):
        from . import build
        return build.for_client(self.c)

    @staticmethod
    def _effects_score(r, roles, build=None):
        """What the rank's effects (running totals) are worth to us; a build
        (data/build_<name>.json) weights its focus effects up."""
        s = 0.0
        for eff, base, _ in r.effects:
            w = WEIGHTS.get(eff)
            if not w:
                continue
            wt = max(w.get(role, 0) for role in roles)
            if build and build.weight(eff) > 1:
                wt = max(wt, max(w.values())) * build.weight(eff)  # the build wants it, whatever our roles
            s += wt * _scale(eff, base)
        if any(e[0] in LIMITS for e in r.effects):
            if not (build and build.limit_ok(r.effects)):
                s *= LIMITED  # a focus limited to some spells (summoning, one school...): worth less
        return s

    def _buyable(self, r, level):
        if r.grant_only or r.charges or r.cost <= 0 or r.level_req > level:
            return False
        own = self.owned.get(r.aa)
        if own == r.id:
            return False
        if own is not None:
            mine = self.ranks.get(own)
            if mine is None or r.level != mine.level + 1:
                return False
        elif r.level != 1:
            return False
        for aa, lv in r.prereqs:
            have = self.ranks.get(self.owned.get(aa, -1))
            if have is None or have.level < lv:
                return False
        return True

    def best(self):
        """(rank, score) of the best AA we could buy now or by saving, or None."""
        p = self.c.profile
        if p is None or not self.ranks:
            return None
        roles, named = self._roles(), self._loadout_aas()
        pick = None
        for r in self.ranks.values():
            if not self._buyable(r, p.level):
                continue
            s = self.score(r, roles, named)
            if s <= 0:
                continue
            key = (s, -r.cost, -r.aa)  # best first; cheaper only breaks ties
            if pick is None or key > pick[0]:
                pick = (key, r, s)
        return (pick[1], pick[2]) if pick else None

    def next_buy(self):
        """A rank to buy now (out of combat), or None (nothing worth it, or saving up)."""
        now = time.monotonic()
        if now < self.next_check or self.unspent is None:
            return None
        self.next_check = now + 10.0
        if self.pending:
            if now - self.pending[1] < 15:
                return None
            log.info("aa: %s was not bought; skipping it", self._name(self.ranks.get(self.pending[0])))
            self.ranks.pop(self.pending[0], None)
            self.pending = None
        if not getattr(self, "reported", False):
            self.reported = True
            self.report()
        if not self._build().spend_aa:
            return None  # the build file says hold the points (data/build_<name>.json)
        got = self.best()
        if got is None:
            return None
        r, s = got
        if r.cost > self.unspent:
            said = ("save", r.id, self.unspent)
            if self.said != said:
                self.said = said
                log.info("aa: saving for %s (%d points, have %d; score %.0f)", self._name(r), r.cost,
                         self.unspent, s)
            return None
        return r

    def report(self, n=10):
        """Log the best buyable ranks and what we already own of the build's effects."""
        p = self.c.profile
        if p is None or not self.ranks:
            return
        roles, named = self._roles(), self._loadout_aas()
        top = sorted(((self.score(r, roles, named), r) for r in self.ranks.values()
                      if self._buyable(r, p.level)), key=lambda x: -x[0])[:n]
        log.info("aa: best buys now: %s", ", ".join(f"{self._name(r)} ({r.cost} pts, {s:.0f})"
                                                     for s, r in top if s > 0) or "none")
        b = self._build()
        if b.boosted:
            own = [self._name(self.ranks.get(rid)) for aa, rid in self.owned.items()
                   if self.ranks.get(rid) and any(e[0] in b.boosted for e in self.ranks[rid].effects)]
            log.info("aa: build AAs we own: %s", ", ".join(own) or "none")

    def buy(self, r):
        self.pending = (r.id, time.monotonic())
        log.info("aa: buying %s for %d of %d points", self._name(r), r.cost, self.unspent)
        self.c.zone.send("OP_AAAction", struct.pack("<IIII", BUY, r.id, 0, 0))
