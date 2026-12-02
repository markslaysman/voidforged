"""Phase 3: targeting, melee, casting, chat and the state the bot fights with.

Packets (RoF2 opcodes, structs from common/patches/rof2_structs.h unless noted):
  OP_TargetMouse     u32 spawn id (ClientTarget_Struct)
  OP_AutoAttack      4 bytes, [0] = 1 on / 0 off (Handle_OP_AutoAttack)
  OP_MemorizeSpell   slot, spell_id, scribing (1 = memorise), reduction
  OP_CastSpell       44 bytes: slot, spell_id, InventorySlot_Struct (12, all -1
                     for a gem), target_id, 2 x u32, y, x, z
  OP_SpawnAppearance spawn_id u16, type u16, parameter u32: type 14 (animation)
                     110 = sit, 100 = stand
  OP_ChannelMessage  RoF2 stream: sender\\0 target\\0 u32 0, language, channel,
                     u32 0, u8 0, skill, message\\0 (+ 15 bytes from the server)
                     channels: 0 guild, 2 group, 3 shout, 4 auction, 5 ooc,
                     7 tell, 8 say
Server -> client:
  OP_HPUpdate        spawn_id i16, cur_hp u32, max_hp i32 (our own HP)
  OP_MobHealth       spawn_id i16, hp % u8 (SpawnHPUpdate_Struct2)
  OP_ManaUpdate      cur u32, max u32, spawn_id u16; OP_ManaChange new_mana u32
  OP_Death           spawn_id, killer_id, corpse_id, ... (Death_Struct)
  OP_ExpUpdate       exp (0..330 of the level), aaxp
  OP_Damage          target u16, source u16, type u8, spell u32, damage i32
  OP_BeginCast       spell u32, caster u16, cast_time u32 (ms)
  OP_InterruptCast   spawn id, message id
"""

import asyncio
import csv
import logging
import math
import os
import struct

MISSING_SPELL_COMP_ITEM = 433  # zone/string_ids.h: "You are missing %1."
import time

log = logging.getLogger("hc.fight")

CHANNELS = {"guild": 0, "group": 2, "shout": 3, "auction": 4, "ooc": 5, "tell": 7, "say": 8}
CHANNEL_NAMES = {v: k for k, v in CHANNELS.items()}

TT_SELF, TT_SINGLE = 6, 5  # spell target types (spdat.h): self, single target


class Spells:
    """id -> row from data/spells.tsv (an export of the server's spells_new)."""

    _cache = {}

    def __init__(self, path):
        self.rows = {}
        if not os.path.exists(path):
            log.warning("no spell table at %s: spell names, ranges and costs unknown", path)
            return
        with open(path, encoding="utf-8", errors="replace", newline="") as f:
            r = csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)
            for row in r:
                try:
                    self.rows[int(row["id"])] = row
                except (KeyError, ValueError):
                    pass

    @classmethod
    def load(cls, path):
        if path not in cls._cache:
            cls._cache[path] = cls(path)
        return cls._cache[path]

    def get(self, spell_id):
        return self.rows.get(spell_id)

    def name(self, spell_id):
        r = self.get(spell_id)
        return r["name"] if r else f"spell {spell_id}"

    def num(self, spell_id, col, default=0.0):
        r = self.get(spell_id)
        try:
            return float(r[col]) if r else default
        except (KeyError, ValueError):
            return default


DISC_SLOT = 13  # RoF2 casting slots: disciplines, item clicks
ITEM_SLOT = 12


class Combat:
    def __init__(self, client):
        self.c = client
        self.hp = self.max_hp = 0
        self.real_hp = False  # we get our real HP from OP_ServerAuthStats
        self.mana = self.max_mana = 0
        self.endurance = 0
        self.disciplines = []     # disc spell ids we know (OP_DisciplineUpdate)
        self.buffs_seen = False   # the full buff list has arrived since zoning in
        self.target_id = 0
        self.mob_hp = {}          # spawn id -> hp %
        self.dead = set()         # spawn ids we saw die
        self.me_dead = False
        self.exp = None
        self.casting = None       # (spell id, until monotonic)
        self.cast_result = None   # future: True when the cast lands, else a reason
        self.chat = []            # recent (time, channel, sender, text)
        self.chat_listeners = []
        self.kills = 0
        self.damage_done = 0
        self.hurt = {}            # spawn id -> last time anyone's hit landed on it (any OP_Damage we see)
        self.hits_by = {}         # source spawn id -> (target spawn id, time) of its last hit
        self.last_hit = 0.0
        self.attackers = {}       # spawn id -> last time it hit us
        self.buffs = {}           # buff slot -> spell id (ours)
        self.buff_info = {}       # buff slot -> (caster name, tics left, monotonic time seen)

    # ------------------------------------------------------------ wiring
    def register(self, ch):
        ch.handlers["OP_HPUpdate"] = self._on_hp
        ch.handlers["OP_MobHealth"] = self._on_mob_health
        ch.handlers["OP_ManaUpdate"] = self._on_mana_update
        ch.handlers["OP_ManaChange"] = self._on_mana_change
        ch.handlers["OP_Death"] = self._on_death
        ch.handlers["OP_ExpUpdate"] = self._on_exp
        ch.handlers["OP_Damage"] = self._on_damage
        ch.handlers["OP_BeginCast"] = self._on_begin_cast
        ch.handlers["OP_InterruptCast"] = self._on_interrupt
        ch.handlers["OP_FormattedMessage"] = self._on_formatted
        ch.handlers["OP_ChannelMessage"] = self._on_chat
        ch.handlers["OP_BuffCreate"] = self._on_buffs
        ch.handlers["OP_Buff"] = self._on_buff
        ch.handlers["OP_DisciplineUpdate"] = self._on_discs
        ch.handlers["OP_Action"] = self._on_action

    @property
    def me_id(self):
        return self.c.me.spawn_id if self.c.me else 0

    def hp_pct(self):
        return 100.0 * self.hp / self.max_hp if self.max_hp else 100.0

    def mana_pct(self):
        return 100.0 * self.mana / self.max_mana if self.max_mana else 100.0

    # ------------------------------------------------------------ server -> us
    def set_real_hp(self, cur, mx):
        """Our HP with item HP in (OP_ServerAuthStats keys 2 and 5)."""
        self.real_hp = True
        if cur is not None:
            self.hp = int(cur)
        if mx is not None and mx > 0:
            self.max_hp = int(mx)

    def _on_hp(self, p):
        if len(p) < 10:
            return
        sid, cur, mx = struct.unpack_from("<hIi", p)
        if sid == self.me_id or sid == 0:
            if self.real_hp:
                return  # OP_ServerAuthStats has our real HP; this one leaves item HP out
            self.hp, self.max_hp = cur, mx
        elif mx > 0:
            self.mob_hp[sid] = 100.0 * cur / mx

    def _on_mob_health(self, p):
        if len(p) >= 3:
            sid, pct = struct.unpack_from("<hB", p)
            self.mob_hp[sid] = float(pct)

    def _on_mana_update(self, p):
        if len(p) >= 10:
            cur, mx, sid = struct.unpack_from("<IIH", p)
            if sid == self.me_id:
                self.mana, self.max_mana = cur, mx

    def _on_mana_change(self, p):
        if len(p) >= 8:
            self.mana, self.endurance = struct.unpack_from("<II", p)
        if len(p) >= 13 and p[12] == 1:
            return  # a plain mana/endurance update, not the end of a cast
        if self.casting and self.cast_result and not self.cast_result.done():
            # the server charges mana when the spell goes off
            self.cast_result.set_result(True)
        self.casting = None

    def _on_death(self, p):
        if len(p) < 12:
            return
        sid, killer, corpse = struct.unpack_from("<III", p)
        self.dead.add(sid)
        self.attackers.pop(sid, None)
        self.c.spawns.pop(sid, None)
        if sid == self.me_id:
            self.me_dead = True
            log.warning("fight: we died (killer %d)", killer)
        else:
            if killer == self.me_id:
                self.kills += 1
            log.info("fight: spawn %d died (killer %d)", sid, killer)

    def _on_exp(self, p):
        if len(p) >= 8:
            exp, aaxp = struct.unpack_from("<II", p)
            if self.exp is not None and exp != self.exp:
                log.info("fight: experience %d -> %d of 330", self.exp, exp)
            self.exp = exp

    def _on_damage(self, p):
        if len(p) < 13:
            return
        target, source, dtype, spell, dmg = struct.unpack_from("<HHBIi", p)
        if source == self.me_id and dmg > 0:
            self.damage_done += dmg
        if dmg > 0:
            self.hurt[target] = time.monotonic()
            self.hits_by[source] = (target, time.monotonic())  # who hit whom (companion assist)
        if target == self.me_id and dmg > 0:
            self.last_hit = time.monotonic()
            self.attackers[source] = self.last_hit
            log.debug("fight: took %d from %d", dmg, source)

    def _on_begin_cast(self, p):
        if len(p) >= 10:
            spell, caster, ms = struct.unpack_from("<IHI", p)
            if caster == self.me_id:
                self.casting = (spell, time.monotonic() + ms / 1000.0)

    def _on_formatted(self, p):
        """OP_FormattedMessage: u32, string id u32, type u32, then the %1.. strings.
        Only "You are missing %1." (MISSING_SPELL_COMP_ITEM 433) matters: a spell
        component we don't carry (Protection of Calrena needs a Peridot)."""
        if len(p) >= 12 and struct.unpack_from("<I", p, 4)[0] == MISSING_SPELL_COMP_ITEM:
            item = p[12:].split(b"\x00")[0].decode("latin-1", "replace")
            self.missing_component = (item, time.monotonic())

    def _on_interrupt(self, p):
        if len(p) >= 4 and struct.unpack_from("<I", p)[0] == self.me_id:
            if self.cast_result and not self.cast_result.done():
                self.cast_result.set_result("interrupted")
            self.casting = None

    def _on_action(self, p):
        """OP_Action: our spell went off (AAs and discs often send no mana change)."""
        if len(p) < 37 or not self.casting:
            return
        tgt, src = struct.unpack_from("<HH", p)
        spell = struct.unpack_from("<I", p, 33)[0]
        if src == self.me_id and spell == self.casting[0] and self.cast_result and not self.cast_result.done():
            self.cast_result.set_result(True)
            self.casting = None

    def _on_discs(self, p):
        n = len(p) // 4
        self.disciplines = [d for d in struct.unpack_from(f"<{n}I", p) if d and d != 0xFFFFFFFF]

    def _on_buffs(self, p):
        """OP_BuffCreate: entity u32, tic timer u32, all u8, count u16, then per buff
        slot u32, spell u32, tics u32, hits u32, caster\0; then type u8."""
        if len(p) < 11:
            return
        ent, _, all_buffs, count = struct.unpack_from("<IIBH", p)
        if ent != self.me_id or p[-1] != 0:
            return  # someone else's, or the target/pet window
        if all_buffs:
            self.buffs.clear()
            self.buffs_seen = True
        i = 11
        for _ in range(count):
            if i + 16 > len(p):
                break
            slot, spell, tics, hits = struct.unpack_from("<IIII", p, i)
            i += 16
            end = p.index(b"\x00", i)
            caster = p[i:end].decode("latin-1")
            i = end + 1
            if spell in (0xFFFFFFFF, 0):
                self.buffs.pop(slot, None)
                self.buff_info.pop(slot, None)
            else:
                self.buffs[slot] = spell
                self.buff_info[slot] = (caster, tics, time.monotonic())
        if all_buffs:
            log.info("fight: %d buffs on us: %s", len(self.buffs),
                     ", ".join(self.c.spells.name(s) for s in self.buffs.values()))

    def _on_buff(self, p):
        """OP_Buff (SpellBuffPacket_Struct, 100 bytes): entity, buff (spell at +12),
        slot at 92, bufffade at 96 (1 = fades).  A refresh comes only as this."""
        if len(p) < 100:
            return
        ent = struct.unpack_from("<I", p)[0]
        if ent != self.me_id:
            return
        spell, duration = struct.unpack_from("<II", p, 12)
        slot, fade = struct.unpack_from("<II", p, 92)
        if fade == 1 or spell in (0, 0xFFFFFFFF):
            self.buffs.pop(slot, None)
            self.buff_info.pop(slot, None)
        else:
            self.buffs[slot] = spell
            caster = self.buff_info.get(slot, ("", 0, 0))[0]
            if duration == 0:
                # a refresh comes with duration 0 and the real one follows within a tic:
                # it is full again, not about to fade
                duration = 10 ** 4
            self.buff_info[slot] = (caster, duration, time.monotonic())

    def current_buffs(self):
        """{slot: (spell id, caster, tics left now)} for the buff planner."""
        now = time.monotonic()
        out = {}
        me = self.c.cfg["character"]
        for slot, sid in self.buffs.items():
            caster, tics, seen = self.buff_info.get(slot, ("", 0, now))
            left = tics - int((now - seen) / 6) if tics < 0xFFFF0000 else 10 ** 6  # 6 s per tic
            out[slot] = (sid, "self" if caster in ("", me) else caster, left)
        return out

    def has_buff_from(self, spell_id):
        return spell_id is not None and spell_id in self.buffs.values()

    def _on_chat(self, p):
        try:
            i = p.index(b"\x00")
            sender = p[:i].decode("latin-1")
            j = p.index(b"\x00", i + 1)
            target = p[i + 1:j].decode("latin-1")
            k = j + 1
            _, lang, chan = struct.unpack_from("<III", p, k)
            k += 12 + 5 + 4
            text = p[k:p.index(b"\x00", k)].decode("latin-1")
        except (ValueError, struct.error):
            return
        cname = CHANNEL_NAMES.get(chan, str(chan))
        self.chat.append((time.time(), cname, sender, text))
        del self.chat[:-200]
        log.info("chat: [%s] %s%s: %s", cname, sender, f" -> {target}" if target else "", text)
        for fn in list(self.chat_listeners):
            try:
                fn(cname, sender, target, text)
            except Exception as e:
                log.warning("chat listener failed: %s", e)

    # ------------------------------------------------------------ us -> server
    def target(self, spawn_id):
        self.c.zone.send("OP_TargetMouse", struct.pack("<I", spawn_id))
        self.target_id = spawn_id

    def attack(self, on=True):
        self.c.zone.send("OP_AutoAttack", struct.pack("<I", 1 if on else 0))

    def sit(self, sitting=True):
        self.c.zone.send("OP_SpawnAppearance", struct.pack("<HHI", self.me_id, 14, 110 if sitting else 100))

    def say(self, text, channel="say", to=""):
        chan = CHANNELS[channel]
        me = self.c.cfg["character"]
        pkt = (me.encode() + b"\x00" + to.encode() + b"\x00"
               + struct.pack("<IIIIB", 0, 0, chan, 0, 0) + struct.pack("<I", 100)
               + text.encode("latin-1", "replace") + b"\x00")
        self.c.zone.send("OP_ChannelMessage", pkt)

    def memorize(self, gem, spell_id):
        """gem counts from 1, like the spell bar."""
        self.c.zone.send("OP_MemorizeSpell", struct.pack("<IIII", gem - 1, spell_id, 1, 0))

    async def cast(self, gem, spell_id, target_id=0, timeout=None, slot=None, inv=None):
        """Cast from a gem (or a raw casting slot: 13 = discipline).
        Returns True when it goes off, else a reason."""
        x, y, z = self.c.pos
        tid = target_id or self.target_id
        # inventory slot (type, unknown, slot, sub, aug, unknown): only for item clicks
        where = struct.pack("<6h", 0, 0, inv[0], inv[1], -1, 0) if inv else struct.pack("<6h", -1, -1, -1, -1, -1, -1)
        pkt = (struct.pack("<II", gem - 1 if slot is None else slot, spell_id) + where
               + struct.pack("<III", tid, 0, 0) + struct.pack("<fff", y, x, z))
        return await self._await_cast(spell_id, "OP_CastSpell", pkt, timeout)

    async def click(self, slot, sub, spell_id, target_id=0):
        """Click an item: RoF2 casting slot 12, with where the item is."""
        sub = -1 if sub == 0xFFFF else sub
        return await self.cast(0, spell_id, target_id, slot=ITEM_SLOT, inv=(slot, sub))

    def move_item(self, frm, to, count=0):
        """OP_MoveItem between possessions slots: frm/to are (slot, sub) with sub -1
        for a slot itself (33 = cursor, 23-32 general, 0-22 worn)."""
        def slot(s):
            return struct.pack("<6h", 0, 0, s[0], s[1], -1, 0)
        self.c.zone.send("OP_MoveItem", slot(frm) + slot(to) + struct.pack("<I", count))
        # the server stays quiet when the move works, so keep our copy in step
        sub = lambda s: 0xFFFF if s[1] < 0 else s[1]
        self.c.inventory.move((0, frm[0], sub(frm)), (0, to[0], sub(to)), count)

    async def disc(self, spell_id, target_id=0):
        return await self.cast(0, spell_id, target_id, slot=DISC_SLOT)

    async def use_aa(self, rank_id, spell_id, target_id=0):
        """Activate an AA (OP_AAAction, action 0) by the rank id we own."""
        tid = target_id or self.target_id
        pkt = struct.pack("<IIII", 0, rank_id, tid, 0)
        return await self._await_cast(spell_id, "OP_AAAction", pkt, None)

    async def _await_cast(self, spell_id, op, pkt, timeout):
        self.cast_result = asyncio.get_running_loop().create_future()
        self.casting = (spell_id, time.monotonic() + 30)
        self.c.zone.send(op, pkt)
        spells = self.c.spells
        wait = timeout or spells.num(spell_id, "cast_time", 3000) / 1000.0 + 3.0
        try:
            return await asyncio.wait_for(asyncio.shield(self.cast_result), wait)
        except asyncio.TimeoutError:
            self.casting = None
            return "no result"


def face(c, spawn):
    from .movement import heading_to
    c.heading = heading_to(c.pos[0], c.pos[1], spawn.x, spawn.y)
    c.send_position(moving=False)


def pick_mob(c, center, radius, max_level, names=None, avoid=(), exclude=(), guards_ok=False):
    """The nearest live NPC in range we're allowed to fight."""
    best, best_d = None, None
    for s in c.spawns.values():
        if not s.npc or s.spawn_id in avoid or s.spawn_id in c.combat.dead:
            continue
        if s.name.startswith("#") or "corpse" in s.name.lower():
            continue
        if s.pet_owner or s.temp_pet:  # someone's pet (or swarm pet): not ours to kill
            continue
        low = s.name.lower()
        if any(x in low for x in exclude):
            continue
        if names:
            if not any(n.lower() in low for n in names):
                continue
        elif s.level > max_level or ("guard" in low and not guards_ok):
            continue
        if math.dist(center[:2], (s.x, s.y)) > radius:
            continue
        d = math.dist(c.pos[:2], (s.x, s.y))
        # a wandering mob is harder to catch: count it as further away
        d += 15 * math.hypot(s.vx, s.vy)
        if best_d is None or d < best_d:
            best, best_d = s, d
    return best


def current_attacker(c, within_s=12.0):
    """A live mob that hit us recently, if any (adds come first)."""
    now = time.monotonic()
    best = None
    for sid, t in list(c.combat.attackers.items()):
        s = c.spawns.get(sid)
        if s is None or sid in c.combat.dead or now - t > within_s:
            continue
        if not s.npc or s.pet_owner or s.temp_pet:
            # a player (ourselves on a reflected hit, a party member's splash) or a pet
            continue
        if best is None or t > c.combat.attackers[best.spawn_id]:
            best = s
    return best
