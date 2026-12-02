"""Pets: one per class on this server; summon the best for each, buff them, let them assist.

The server allows one pet per class (zone/pets.cpp IsPetAllowed): a pet spell is
refused when any class that can cast it already has a pet out.  So a Nec/Mag/Enc
keeps three pets.  Which pet belongs to which class comes in OP_PetList (u32 count,
then spawn id u32 and origin class u32 per pet).

Which pet is best (data/pets.tsv, an export of the pet spells with the npc each one
makes, see docs/headless_client/PLAN.md): for each of our classes with no pet, the pet
spells in our book that this class casts at our level and that no pet we have out
blocks; the highest spell level first, then the pet's damage per second (the average
hit over the attack delay), then HP.  When several pets tie (a magician's four
elementals) and we are in a party without a tank, HP comes before damage.

Assist: pets join the owner's melee and harmful spells when their class's "assist"
setting is on (CUSTOM_PET_ASSIST_ON, saved per class by the server).  We target each
new pet (that makes it the one our pet commands go to) and turn assist on.

Pet buffs: beneficial buffs in our book that target a pet (target type 14) with a
useful effect, checked against that pet's buffs (OP_PetBuffWindow: pet id u32, u32,
u8 all, count u16, then per buff slot u32, spell u32, tics u32, hits u32, caster\\0;
then u8) with the same buff planner as our own, highest level first; cast on the pet.

Out of combat only; a pet spell or pet buff that isn't on the bar is memorised into a
spare gem first (the spell bar may take that gem back later).  Missing reagents: we
say so once and stop trying that spell.
"""

import json
import logging
import os
import struct
import time

from .buffplan import SE_BLANK, keep_strongest
from .spellbar import BAD, USEFUL

log = logging.getLogger("hc.pet")

ST_PET = 14
CUSTOM_PET_ASSIST_ON = 36
PET_GETLOST = 29         # zone/common.h  # zone/common.h: PET_MAXCOMMANDS (34) + 2
SUMMON_EFFECTS = {33, 71, 106}
TANKS = {1, 3, 5}           # warrior, paladin, shadow knight
BAD = BAD | {73, 75}        # BindSight, VoiceGraft: utility, not buffs
PET_USEFUL = {55, 210, 323}  # rune, pet shield, defensive proc
CLASS_NAMES = {1: "warrior", 2: "cleric", 3: "paladin", 4: "ranger", 5: "shadow knight", 6: "druid",
               7: "monk", 8: "bard", 9: "rogue", 10: "shaman", 11: "necromancer", 12: "wizard",
               13: "magician", 14: "enchanter", 15: "beastlord", 16: "berserker"}


def load_pets(path):
    out = {}
    if not os.path.exists(path):
        return out
    with open(path, encoding="utf-8", errors="replace") as f:
        head = f.readline().rstrip("\n").split("\t")
        for line in f:
            v = dict(zip(head, line.rstrip("\n").split("\t")))
            try:
                out[int(v["spell"])] = {
                    "level": int(v["level"]), "hp": int(v["hp"]), "dps": (int(v["mindmg"]) + int(v["maxdmg"])) / 2.0
                    / max(int(v["attack_delay"]) or 30, 1), "reagent": int(v["reagent"]),
                    "reagent_count": int(v["reagent_count"]), "kept": int(v["reagent_kept"]), "npc": v["npc"]}
            except (KeyError, ValueError):
                pass
    return out


class Pets:
    def __init__(self, client):
        self.c = client
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.table = load_pets(client.cfg.get("pets_file") or os.path.join(here, "data", "pets.tsv"))
        self.buffs = {}          # pet spawn id -> {slot: (spell id, tics, monotonic time seen)}
        self.origin = {}         # pet spawn id -> class id (OP_PetList)
        self.spell_of = {}       # pet spawn id -> the spell that made it (ours, this session)
        # pet name -> spell id, kept across sessions (a pet comes back with us at login)
        self.saved_path = os.path.join(here, "data", f"pets_{client.cfg['character']}.json")
        try:
            with open(self.saved_path, encoding="utf-8") as f:
                self.saved = {k: int(v) for k, v in json.load(f).items()}
        except (OSError, ValueError):
            self.saved = {}
        self.assisted = set()    # pet spawn ids we turned assist on for
        self.summoning = None    # (spell id, time) of a summon we just cast
        self.wait = {}           # spell id -> monotonic time we may try it again
        self.no_reagent = set()
        self.dismissed = {}      # class id -> time we may send its pet away again
        self.last_work = 0.0     # monotonic time of our last pet cast, assist or dismiss
        self.blocked = {}        # (pet id, buff spell id) -> time: landed but never showed
        self.pending = {}        # (pet id, buff spell id) -> time it should be on the pet by

    def register(self, ch):
        ch.handlers["OP_PetBuffWindow"] = self._on_buffs
        ch.handlers["OP_PetList"] = self._on_list

    # ------------------------------------------------------------ packets
    def _on_list(self, p):
        if len(p) < 4:
            return
        n = struct.unpack_from("<I", p, 0)[0]
        got = {}
        for k in range(n):
            if 4 + 8 * k + 8 > len(p):
                break
            sid, cls = struct.unpack_from("<II", p, 4 + 8 * k)
            got[sid] = cls
        self.origin = got

    def _on_buffs(self, p):
        if len(p) < 11:
            return
        pet_id = struct.unpack_from("<I", p, 0)[0]
        full = p[8]
        n = struct.unpack_from("<H", p, 9)[0]
        i = 11
        got = {}
        now = time.monotonic()
        for _ in range(n):
            if i + 16 > len(p):
                break
            slot, sid, tics, _hits = struct.unpack_from("<IIII", p, i)
            i += 16
            end = p.find(b"\x00", i)
            i = (end if end >= 0 else len(p)) + 1
            got[slot] = (sid, tics, now)
        if full or pet_id not in self.buffs:
            self.buffs[pet_id] = got
        else:
            self.buffs[pet_id].update(got)

    # ------------------------------------------------------------ state
    def pets(self):
        me = self.c.me
        if me is None:
            return []
        return [s for s in self.c.spawns.values() if s.npc and s.pet_owner == me.spawn_id and not s.temp_pet]

    def pet(self):
        ps = self.pets()
        return ps[0] if ps else None

    def pet_buffs(self, pet_id):
        """{slot: (spell id, "self", tics left now)} for the buff planner."""
        now = time.monotonic()
        return {slot: (sid, "self", max(0, tics - int((now - seen) / 6)))
                for slot, (sid, tics, seen) in self.buffs.get(pet_id, {}).items()}

    def _data(self):
        b = self.c.brain
        return b.stacking.d if b and b.stacking else None

    def _classes(self):
        g = self.c.gear()
        return [cl for cl in (getattr(g, "classes", None) or []) if cl not in self._skipped()]

    def _skipped(self):
        """Classes whose pets the build says not to use (data/build_<name>.json no_pets)."""
        from . import build
        names = build.for_client(self.c).no_pets
        return {cl for cl, n in CLASS_NAMES.items() if n in names}

    def _unwanted(self):
        """A pet out from a class we skip (summoned before the build said so): send it away."""
        skip = self._skipped()
        if not skip:
            return None
        for pet in self.pets():
            cls = self.origin.get(pet.spawn_id)
            sid = self.spell_of.get(pet.spawn_id)
            if (cls in skip) or (sid and self._casters(sid) and self._casters(sid) <= skip):
                if pet.spawn_id not in self.sent_away:
                    self.sent_away.add(pet.spawn_id)
                    return pet
        return None

    def _casters(self, sid):
        """Every class that can cast the spell at any level (the server's pet check)."""
        d = self._data()
        r = d.get(sid) if d else None
        if not r:
            return set()
        return {cl for cl in range(1, 17) if d.i(r, f"classes{cl}", 255) < 255}

    def _class_level(self, sid, cl):
        d = self._data()
        r = d.get(sid) if d else None
        return d.i(r, f"classes{cl}", 255) if r else 255

    def _castable(self, sid, classes=None):
        """In our book and one of these classes (ours by default) casts it at our level."""
        p = self.c.profile
        if p is None or sid not in self._book():
            return False
        return any(self._class_level(sid, cl) <= p.level for cl in (classes or self._classes()))

    def _book(self):
        p = self.c.profile
        key = id(p)
        if getattr(self, "_book_key", None) != key:
            self._book_key, self._book_set = key, set(p.spell_book) if p else set()
        return self._book_set

    def pet_spells(self):
        return [sid for sid in self.table if self._castable(sid)]

    def _has_tank(self):
        party = self.c.party
        if party is None:
            return True  # solo: we take the hits anyway; the pet should hit hard
        for o in party.clients:
            g = o.gear() if o.profile else None
            if g and set(getattr(g, "classes", [])) & TANKS:
                return True
        return False

    def _covered(self):
        """Classes that already have a pet out (the server refuses another for them)."""
        out = set()
        for pet in self.pets():
            sid = self.spell_of.get(pet.spawn_id)
            if sid:
                out |= self._casters(sid)
            cls = self.origin.get(pet.spawn_id)
            if cls:
                out.add(cls)
        return out

    def _key(self, sid, cl, tank):
        t = self.table[sid]
        lvl = self._class_level(sid, cl)
        # the spell's level first: a pet npc's own level says little (a level 61 animation
        # is far weaker than a level 60 earth elemental from a level 65 spell)
        return (lvl, t["dps"], t["hp"]) if tank else (lvl, t["hp"], t["dps"])

    def best_pet(self):
        """(spell id, class id) of the best pet to summon now, for a class with none."""
        p = self.c.profile
        covered = self._covered()
        tank = self._has_tank()
        pick = None
        for cl in self._classes():
            if cl in covered:
                continue
            for sid in self.table:
                if sid in self.no_reagent or not self._castable(sid, [cl]):
                    continue
                if self._casters(sid) & covered:
                    continue  # another class that casts it has a pet out
                key = self._key(sid, cl, tank)
                if pick is None or key > pick[0]:
                    pick = (key, sid, cl)
        return (pick[1], pick[2]) if pick else None

    def _have(self):
        """item id -> how many we carry, or None before the inventory arrives."""
        inv = self.c.inventory
        if not inv.items:
            return None
        have = {}
        for it in inv.all_items():
            have[it.id] = have.get(it.id, 0) + max(it.stack, 1)
        return have

    def reagents_wanted(self, stock=20, low=3):
        """{item id: how many to buy} so each of our classes can cast its best pet spell
        (the spell's level decides, as in best_pet, ignoring what we carry)."""
        have = self._have()
        if have is None or self.c.profile is None:
            return {}
        tank = self._has_tank()
        want = {}
        for cl in self._classes():
            spells = [sid for sid in self.table if self._castable(sid, [cl])]
            if not spells:
                continue
            t = self.table[max(spells, key=lambda sid: self._key(sid, cl, tank))]
            item, n = t["reagent"], max(t["reagent_count"], 1)
            if item > 0 and have.get(item, 0) < max(low, n):
                want[item] = max(want.get(item, 0), stock - have.get(item, 0))
        return want

    def restocked(self):
        """New reagents in the bags: every pet spell may be tried again."""
        self.no_reagent.clear()

    def _reagents_ok(self, sid):
        t = self.table[sid]
        have = self._have()
        if have is None:
            return False  # inventory not here yet
        # The server only checks the components; a "no expend" reagent just
        # marks a component that is kept rather than used up (spells.cpp).
        for item, count in ((t["reagent"], t["reagent_count"]),):
            if item > 0 and have.get(item, 0) < max(count, 1):
                if sid not in self.no_reagent:
                    self.no_reagent.add(sid)
                    log.info("pet: no reagent (item %d) for %s; not casting it", item, self.c.spells.name(sid))
                return False
        return True

    # ------------------------------------------------------------ choosing
    def chore(self):
        """The pet chore to do now (out of combat), or None:
        ("assist", pet) or ("cast", spell id, target id, why)."""
        c = self.c
        if c.brain is None or c.profile is None or not c.combat.buffs_seen:
            return None
        now = time.monotonic()
        self._note_summoned(now)
        if not hasattr(self, "sent_away"):
            self.sent_away = set()
        gone = self._unwanted()
        if gone is not None:
            return ("dismiss", gone)
        for pet in self.pets():
            if pet.spawn_id not in self.assisted:
                return ("assist", pet)
        if self.summoning is None:
            got = self.best_pet()
            if got is not None:
                sid, cl = got
                if now >= self.wait.get(sid, 0) and self._reagents_ok(sid) and \
                        c.combat.mana >= c.spells.num(sid, "mana", 0):
                    t = self.table[sid]
                    return ("cast", sid, c.me.spawn_id,
                            f"{CLASS_NAMES.get(cl, cl)} pet {t['npc']}")
            # only with no pet missing: replace one weak pet at a time
            up = self._upgrade(now) if got is None else None
            if up is not None:
                return ("dismiss", up)
        for pet in self.pets():
            sid = self._next_buff(pet, now)
            if sid is not None:
                return ("cast", sid, pet.spawn_id, f"buff on {pet.name}")
        return None

    def _note_summoned(self, now):
        """Tie a pet that just appeared to the spell we summoned it with."""
        if self.summoning is None:
            return
        sid, t0 = self.summoning
        known = set(self.spell_of)
        for pet in self.pets():
            if pet.spawn_id not in known and pet.spawn_id not in self.assisted:
                self.spell_of[pet.spawn_id] = sid
                self._save(pet.name, sid)
                self.summoning = None
                return
        if now - t0 > 10:
            # nothing that stays came: a temporary pet (Unswerving Hammer of Faith), or the
            # server refused it.  Not a pet to keep up: leave the spell alone for 30 minutes.
            self.summoning = None
            self.wait[sid] = now + 1800
            log.info("pet: %s gave no lasting pet; not summoning it for 30 minutes",
                     self.c.spells.name(sid))

    def _upgrade(self, now):
        """A pet of ours that a better spell of its class could replace now (we have the
        reagents and the mana), or None.  Once per class every 10 minutes at most."""
        c = self.c
        tank = self._has_tank()
        for pet in self.pets():
            cl = self.origin.get(pet.spawn_id)
            if not cl or now < self.dismissed.get(cl, 0):
                continue
            others = set()
            for o in self.pets():
                if o.spawn_id != pet.spawn_id:
                    sid_o = self.spell_of.get(o.spawn_id)
                    others |= self._casters(sid_o) if sid_o else {self.origin.get(o.spawn_id)}
            best = None
            for sid in self.table:
                if sid in self.no_reagent or not self._castable(sid, [cl]) or self._casters(sid) & others:
                    continue
                if best is None or self._key(sid, cl, tank) > self._key(best, cl, tank):
                    best = sid
            if best is None or not self._reagents_ok(best) or c.combat.mana < c.spells.num(best, "mana", 0):
                continue
            cur = self.spell_of.get(pet.spawn_id) or self.saved.get(pet.name)
            # a pet whose spell we never knew is replaced once; after that we know it
            better = cur is None or self._class_level(best, cl) > self._class_level(cur, cl)
            if better:
                self.dismissed[cl] = now + 600
                return pet
        return None

    def dismiss(self, pet):
        """Target the pet and tell it to get lost (to make room for a better one)."""
        self.last_work = time.monotonic()
        self.c.combat.target(pet.spawn_id)
        self.c.zone.send("OP_PetCommands", struct.pack("<III", PET_GETLOST, 0, 0))
        self.assisted.discard(pet.spawn_id)
        self.spell_of.pop(pet.spawn_id, None)
        self._save(pet.name, None)
        log.info("pet: sending %s (%s) away for a better one", pet.name,
                 CLASS_NAMES.get(self.origin.get(pet.spawn_id), "pet"))

    def pet_power(self, focus_sid):
        """The pet power a focus spell gives (SE_PetPowerIncrease 167), 0 for none."""
        sp = self.c.spells
        for k in range(1, 13):
            if sp.num(focus_sid, f"effectid{k}", 0) == 167:
                return sp.num(focus_sid, f"effect_base_value{k}", 0) or 1
        return 0

    def focus_for_summon(self, gear):
        """(item, worn slot) of our best pet power focus when it sits in a bag, else None
        (none, or the best one is worn already)."""
        if gear is None:
            return None
        best = None
        for it in self.c.inventory.all_items():
            if it.slot_type != 0 or not it.focus:
                continue
            v = self.pet_power(it.focus)
            if v > 0 and (best is None or v > best[0]):
                best = (v, it)
        if best is None:
            return None
        it = best[1]
        if it.slot <= 22 and it.sub == 0xFFFF:
            return None  # worn already
        if gear.binds(it):
            return None  # never attune an item just for a summon
        for slot in (13, 14, 11, *range(0, 23)):
            if gear.can_wear(it, slot)[0]:
                return (it, slot)
        return None

    def _save(self, name, sid):
        if sid is None:
            self.saved.pop(name, None)
        else:
            self.saved[name] = sid
        try:
            with open(self.saved_path, "w", encoding="utf-8") as f:
                json.dump(self.saved, f, indent=1, sort_keys=True)
        except OSError as e:
            log.warning("pet: could not save %s: %s", self.saved_path, e)

    def busy(self, quiet=15.0):
        """Pet work happened lately (a new pet still to tie up, its buffs to come)."""
        return self.summoning is not None or time.monotonic() - self.last_work < quiet

    def assist_on(self, pet):
        """Target the pet (our pet commands go to the targeted pet) and turn assist on."""
        self.last_work = time.monotonic()
        self.c.combat.target(pet.spawn_id)
        self.c.zone.send("OP_PetCommands", struct.pack("<III", CUSTOM_PET_ASSIST_ON, 0, 0))
        self.assisted.add(pet.spawn_id)
        log.info("pet: %s (%s) will assist us", pet.name,
                 CLASS_NAMES.get(self.origin.get(pet.spawn_id), "pet"))

    def _buff_candidates(self):
        d = self._data()
        if d is None:
            return []
        key = (id(self.c.profile), self.c.combat.max_mana)
        if getattr(self, "_cand_key", None) == key:
            return self._cand
        out = []
        max_mana = max(self.c.combat.max_mana, 1)
        for sid in self._book():
            r = d.get(sid)
            if not r or d.i(r, "targettype") != ST_PET or d.i(r, "goodEffect") != 1 or d.i(r, "buffduration") <= 0:
                continue
            effs = {e[0] for e in d.effects(sid) if e[0] != SE_BLANK}
            # a real buff (stats, haste, damage shield, procs...), not a utility spell
            # (Voice Graft, Sight Graft) or anything with a bad side
            if effs & SUMMON_EFFECTS or effs & BAD or not effs & (USEFUL | PET_USEFUL):
                continue
            if d.i(r, "mana") > max_mana * 0.4 or not self._castable(sid):
                continue
            out.append(sid)
        level = lambda s: min((self._class_level(s, cl) for cl in self._classes()), default=255)
        out = keep_strongest(sorted(out, key=lambda s: -level(s)), self.c.brain.stacking,
                             self.c.profile.level if self.c.profile else 65)
        self._cand_key, self._cand = key, out
        return self._cand

    def _next_buff(self, pet, now):
        b = self.c.brain
        if b.stacking is None or pet.spawn_id not in self.buffs:
            return None  # this pet's buff list hasn't come yet
        self._check_pending(now)
        current = self.pet_buffs(pet.spawn_id)
        level = self.c.profile.level
        for sid in self._buff_candidates():
            k = (pet.spawn_id, sid)
            if now < self.wait.get(k, 0) or now < self.blocked.get(k, 0) or k in self.pending:
                continue
            if self.c.combat.mana < self.c.spells.num(sid, "mana", 0):
                continue
            verdict, other = b.stacking.plan(sid, current, level)
            if verdict == "refresh":
                if current[other][2] > b.refresh_tics:
                    continue
            elif verdict not in ("stacks", "overwrite"):
                continue
            return sid
        return None

    def cast_done(self, sid, landed, target_id):
        now = self.last_work = time.monotonic()
        if sid in self.table:
            self.wait[sid] = now + (20 if landed is True else 60)
            if landed is True:
                self.summoning = (sid, now)
            return
        k = (target_id, sid)
        if landed is True:
            self.wait[k] = now + 8
            self.pending[k] = now + 8
        else:
            self.wait[k] = now + 30

    def _check_pending(self, now):
        """A pet buff that landed but never showed on that pet: leave it alone for a while."""
        for (pet_id, sid), due in list(self.pending.items()):
            on_pet = {s for s, _, _ in self.buffs.get(pet_id, {}).values()}
            if sid in on_pet:
                del self.pending[(pet_id, sid)]
            elif now > due:
                del self.pending[(pet_id, sid)]
                self.blocked[(pet_id, sid)] = now + 600
                log.info("pet: %s landed but is not on the pet (does not stack?); not casting it for 10 minutes",
                         self.c.spells.name(sid))
