"""Login -> world -> zone flow for one headless character (phase 1).

Packet order is taken from the server:
  loginserver/client.cpp            SessionReady, Login, ServerListRequest, Play
  world/client.cpp                  SendLoginInfo ... SendCharInfo, EnterWorld
  zone/client_packet.cpp            ZoneEntry, ReqNewZone, ReqClientSpawn,
                                    WorldObjectsSent, ClientReady
"""

import asyncio
import logging
import os
import random
import struct
import time

from .daybreak import DaybreakSession
from .des import eq_decrypt, eq_encrypt
from .opcodes import DEFAULT_LOGIN_CONF, DEFAULT_ZONE_CONF, OpcodeTable
from .movement import Walker, find_navmesh, eq12, parse_server_position
from .script import Script, Zoned
from .profile import Profile
from .combat import Combat, Spells
from .brain import Brain, load_loadout
from .gear import ArmorSets, GearScorer
from .loot import Loot
from .group import Group
from .merchant import Merchant
from .aa import AAs
from .pets import Pets
from .inventory import (Inventory, parse as parse_inventory, parse_item_packet, parse_slot,
                        OWN_PACKETS, OWN_SLOT_TYPES)
from .spawn import parse_spawn

log = logging.getLogger("hc")
pktlog = logging.getLogger("hc.packets")

# Opcodes whose payload is mostly text; the packet log shows their strings.
_TEXT_OPS = {"OP_ChannelMessage", "OP_SpecialMesg", "OP_FormattedMessage", "OP_SimpleMessage",
             "OP_MOTD", "OP_Emote", "OP_GuildMOTD", "OP_EnterWorld", "OP_ZoneServerInfo"}


STOP = asyncio.Event()  # set by run.py's stop-file watcher: every client camps out cleanly


def _strings(payload: bytes, min_len=3):
    out, cur = [], bytearray()
    for b in payload:
        if 32 <= b < 127:
            cur.append(b)
        else:
            if len(cur) >= min_len:
                out.append(cur.decode())
            cur = bytearray()
    if len(cur) >= min_len:
        out.append(cur.decode())
    return out


def _cstr(buf, i):
    end = buf.index(b"\x00", i)
    return buf[i:end].decode("latin-1"), end + 1


def _base_header(sequence, encrypt_type=0):
    # LoginBaseMessage: int32 sequence, bool compressed, int8 encrypt_type, int32 unk3
    return struct.pack("<iBbi", sequence, 0, encrypt_type, 0)


class LoginError(Exception):
    pass


class Channel:
    """A Daybreak session plus opcode naming, logging and an inbox queue."""

    def __init__(self, name, table: OpcodeTable, hex_bytes: int):
        self.name = name
        self.table = table
        self.hex_bytes = hex_bytes
        self.inbox = asyncio.Queue()
        self.session = None
        self.counts = {}
        self.handlers = {}
        self.text_hooks = []  # callables given the readable text of every chat/message packet

    async def open(self, host, port):
        log.info("%s: connecting to %s:%d", self.name, host, port)
        self.session = await DaybreakSession.open(self.name, host, port, self._on_packet)
        return self

    def _on_packet(self, data: bytes):
        if len(data) < 2:
            return
        op = struct.unpack_from("<H", data)[0]
        payload = data[2:]
        name = self.table.name(op)
        self.counts[name] = self.counts.get(name, 0) + 1
        self._log("<-", name, op, payload)
        if self.text_hooks and name in _TEXT_OPS:
            text = " ".join(_strings(payload))
            for hook in list(self.text_hooks):
                hook(text)
        handler = self.handlers.get(name)
        if handler:
            handler(payload)
        else:
            self.inbox.put_nowait((name, payload))

    def _log(self, direction, name, op, payload):
        if name in ("OP_Login", "OP_CAuth"):  # credentials / client auth answer: never log them
            pktlog.info("%s %s %-28s 0x%04x len=%-5d <credentials not logged>",
                        self.name, direction, name, op, len(payload))
            return
        extra = ""
        if name in _TEXT_OPS:
            extra = " " + repr(_strings(payload))
        shown = payload if self.hex_bytes < 0 else payload[: self.hex_bytes]
        more = "" if len(shown) == len(payload) else "..."
        pktlog.info("%s %s %-28s 0x%04x len=%-5d %s%s%s", self.name, direction, name, op,
                    len(payload), shown.hex(), more, extra)

    def send(self, name, payload=b""):
        op = self.table[name]
        self._log("->", name, op, payload)
        self.session.send_app(struct.pack("<H", op) + payload)

    async def expect(self, *names, timeout=15.0):
        """Wait for one of `names`; other packets are logged and dropped."""
        deadline = time.monotonic() + timeout
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                raise TimeoutError(f"{self.name}: timed out waiting for {names}")
            closed = self.session.closed
            get = asyncio.ensure_future(self.inbox.get())
            done, _ = await asyncio.wait({get, closed}, timeout=left,
                                         return_when=asyncio.FIRST_COMPLETED)
            if get not in done:
                get.cancel()
                if closed in done:
                    raise ConnectionError(f"{self.name}: session ended ({closed.result()}) "
                                          f"while waiting for {names}")
                continue
            name, payload = get.result()
            if name in names:
                return name, payload

    def close(self):
        if self.session:
            self.session.close()


class NoWalker:
    """Stands in for the Walker in a zone with no navmesh: any move fails loudly."""

    def __init__(self, zone_name):
        self.zone_name = zone_name
        self.speed = 0.0

    def __getattr__(self, name):
        raise RuntimeError(f"steps that move need a navmesh for {self.zone_name}")


class HeadlessClient:
    def __init__(self, cfg: dict):
        self.cfg = cfg
        self.login_ops = OpcodeTable(cfg.get("login_opcodes") or DEFAULT_LOGIN_CONF)
        self.game_ops = OpcodeTable(cfg.get("game_opcodes") or DEFAULT_ZONE_CONF)
        self.hex_bytes = int(cfg.get("log_hex_bytes", 64))
        self.lsid = 0
        self.key = ""
        self.world_host = None
        self.me = None
        self.spawns = {}
        self.zone_name = "?"
        self.pos = [0.0, 0.0, 0.0]
        self.heading = 0.0  # EQ float heading, 0..512
        self._pos_seq = 0
        self._last_pos_sent = 0.0
        self._last_history = 0.0
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.spells = Spells.load(cfg.get("spells_file") or os.path.join(here, "data", "spells.tsv"))
        self.combat = Combat(self)
        self.profile = None
        self.inventory = Inventory()
        self.loot = Loot(self)
        self.group = Group(self)
        self.merchant = Merchant(self)
        self.aas = AAs(self)
        self.pets = Pets(self)
        self.party = None
        if cfg.get("companion"):
            from .group import CompanionParty
            CompanionParty(self, cfg["companion"])  # follow a real player (#companion)
        self.zone_ready = False
        self._gear = None
        self.gems = {}  # gem number -> spell id
        self.brain = None
        tdir = cfg.get("triune_dir")
        if tdir:
            path = os.path.join(tdir, f"triune_loadout__{cfg['character']}.lua")
            try:
                lo = load_loadout(path, cfg["character"])
            except Exception as e:
                lo = None
                log.warning("could not read %s: %s", path, e)
            if lo:
                self.brain = Brain(self, lo)
                log.info("brain: Triune loadout for %s: %d gem rules, classes %s, style %s",
                         cfg["character"], len(self.brain.rules), lo.get("classes"),
                         lo.get("control", {}).get("combat_style"))
        if self.brain is None and cfg.get("spell_sets", True):
            # no loadout: the bot builds its own bar from its book (hc/spellsets.py)
            self.brain = Brain(self, {})
            log.info("brain: no Triune loadout for %s; spell sets only", cfg["character"])

    def gear(self):
        """Our GearScorer, once we know our classes (the server's class bits) and level."""
        if not self.profile:
            return None
        bits = self.cauth_bits or (1 << (self.profile.class_ - 1))
        key = (bits, self.profile.level)
        if self._gear is None or self._gear[0] != key:
            here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
            sets = ArmorSets(self.cfg.get("armor_sets_file") or os.path.join(here, "data", "armor_sets.tsv"))
            style = ""
            if self.brain:
                style = self.brain.control.get("combat_style", "")
            sp = self.spells
            pet_focus = lambda sid: any(sp.num(sid, f"effectid{k}", 0) == 167 for k in range(1, 13))  # SE_PetPowerIncrease
            self._gear = (key, GearScorer(bits, self.profile.race, self.profile.level, style, sets, pet_focus))
        return self._gear[1]

    def spell_id(self, spell):
        """A spell id from an id or a name in our book."""
        if isinstance(spell, int) or str(spell).isdigit():
            return int(spell)
        want = str(spell).lower()
        for sid in (self.profile.spell_book if self.profile else []):
            if self.spells.name(sid).lower() == want:
                return sid
        return None

    def spawn_by_name(self, name):
        want = name.lower()
        for s in self.spawns.values():
            if s.name.lower() == want:
                return s
        return None

    def gem_of(self, spell_id):
        for g, s in self.gems.items():
            if s == spell_id:
                return g
        return None

    # ------------------------------------------------------------- login
    async def login(self):
        cfg = self.cfg
        ch = await Channel("login", self.login_ops, self.hex_bytes).open(
            cfg["login_host"], int(cfg.get("login_port", 5999)))
        try:
            ch.send("OP_SessionReady", _base_header(2))
            await ch.expect("OP_ChatMessage")

            creds = cfg["username"].encode() + b"\x00" + cfg["password"].encode() + b"\x00"
            # payload: base header then the DES block (HandleLogin's size
            # includes the 2-byte opcode, hence its "sizeof(uint16) + header").
            ch.send("OP_Login", _base_header(3, 2) + eq_encrypt(creds))
            _, payload = await ch.expect("OP_LoginAccepted")
            reply = eq_decrypt(payload[10:])
            success, error_id = reply[0], struct.unpack_from("<i", reply, 1)[0]
            if not success:
                raise LoginError(f"login refused (eqlsstr {error_id})")
            self.lsid = struct.unpack_from("<i", reply, 8)[0]
            self.key, _ = _cstr(reply, 12)
            log.info("login: accepted, ls account id %d", self.lsid)

            ch.send("OP_ServerListRequest", _base_header(4))
            _, payload = await ch.expect("OP_ServerListResponse")
            servers = self._parse_server_list(payload)
            for s in servers:
                log.info("login: server %-3d %-40s %s players=%d status=%d",
                         s["id"], s["name"], s["ip"], s["players"], s["status"])
            want = (cfg.get("server") or "").lower()
            pick = next((s for s in servers if want and want in s["name"].lower()), None)
            if pick is None:
                if want or not servers:
                    raise LoginError(f"server {cfg.get('server')!r} not in list")
                pick = servers[0]
            self.world_host = cfg.get("world_host_override") or pick["ip"]

            ch.send("OP_PlayEverquestRequest", _base_header(5) + struct.pack("<I", pick["id"]))
            _, payload = await ch.expect("OP_PlayEverquestResponse", timeout=30)
            ok, err = payload[10], struct.unpack_from("<i", payload, 11)[0]
            if not ok:
                raise LoginError(f"world refused play request (eqlsstr {err})")
            log.info("login: play approved for %s", pick["name"])
        finally:
            ch.close()

    @staticmethod
    def _parse_server_list(p):
        count = struct.unpack_from("<I", p, 16)[0]
        i, out = 20, []
        for _ in range(count):
            ip, i = _cstr(p, i)
            stype, sid = struct.unpack_from("<iI", p, i)
            i += 8
            name, i = _cstr(p, i)
            _, i = _cstr(p, i)
            _, i = _cstr(p, i)
            status, players = struct.unpack_from("<iI", p, i)
            i += 8
            out.append({"ip": ip, "type": stype, "id": sid, "name": name,
                        "status": status, "players": players})
        return out

    # ------------------------------------------------------------- world
    async def enter_world(self, zoning=False):
        """World: from character select, or (zoning=True) between two zones.

        When zoning, SendLoginInfo carries zoning=1 and world skips character
        select (HandleSendLoginInfoPacket); we go straight to EnterWorld.
        """
        cfg = self.cfg
        ch = await Channel("world", self.game_ops, self.hex_bytes).open(
            self.world_host, int(cfg.get("world_port", 9000)))
        want = cfg["character"]
        try:
            info = f"{self.lsid}\x00{self.key}\x00".encode().ljust(64, b"\x00")
            ch.send("OP_SendLoginInfo", info + bytes(124) + (b"\x01" if zoning else b"\x00")
                    + bytes(275))  # 488 bytes
            if zoning:
                await ch.expect("OP_PostEnterWorld")
            else:
                _, payload = await ch.expect("OP_SendCharInfo")
                chars = self._parse_char_info(payload)
                for c in chars:
                    log.info("world: character %-20s level %-3d class %-2d zone %d",
                             c["name"], c["level"], c["class"], c["zone"])
                if not any(c["name"].lower() == want.lower() for c in chars):
                    raise LoginError(f"character {want!r} not on this account")
            ch.send("OP_EnterWorld", want.encode().ljust(64, b"\x00") + struct.pack("<II", 0, 0))
            name, payload = await ch.expect("OP_ZoneServerInfo", "OP_ZoneUnavail", timeout=60)
            if name == "OP_ZoneUnavail":
                raise LoginError("world says the zone is unavailable")
            host = payload[:128].split(b"\x00")[0].decode()
            port = struct.unpack_from("<H", payload, 128)[0]
            log.info("world: zone server is %s:%d", host, port)
            return (cfg.get("zone_host_override") or host), port
        finally:
            # the real client drops world once it has the zone address
            await asyncio.sleep(0.2)
            ch.close()

    @staticmethod
    def _parse_char_info(p):
        count = struct.unpack_from("<I", p, 0)[0]
        i, out = 4, []
        for _ in range(count):
            name, i = _cstr(p, i)
            cls, race, level = struct.unpack_from("<BIB", p, i)
            zone = struct.unpack_from("<H", p, i + 1 + 4 + 1 + 1 + 4)[0]
            i += 274
            out.append({"name": name, "class": cls, "race": race, "level": level, "zone": zone})
        return out

    # ------------------------------------------------------------- zone
    async def zone_in(self, host, port):
        cfg = self.cfg
        ch = await Channel("zone", self.game_ops, self.hex_bytes).open(host, port)
        self.zone = ch
        self.me = None
        self.spawns = {}
        self.doors = {}
        self.zone_change = asyncio.get_running_loop().create_future()
        self.zone_requested = False  # the server asked us to move (door, portal, summon)
        ch.handlers["OP_SpawnDoor"] = self._on_doors
        ch.handlers["OP_ZoneChange"] = self._on_zone_change
        ch.handlers["OP_RequestClientZoneChange"] = self._on_request_zone_change
        ch.handlers["OP_ZonePlayerToBind"] = self._on_zone_to_bind
        ch.handlers["OP_ZoneEntry"] = self._on_spawn
        ch.handlers["OP_NewSpawn"] = self._on_spawn
        ch.handlers["OP_DeleteSpawn"] = self._on_delete_spawn
        ch.handlers["OP_ClientUpdate"] = self._on_position
        ch.handlers["OP_ServerAuthStats"] = self._on_auth_stats
        ch.handlers["OP_CharInventory"] = self._on_inventory
        ch.handlers["OP_ItemPacket"] = self._on_item_packet
        ch.handlers["OP_MoveItem"] = self._on_move_item
        ch.handlers["OP_DeleteItem"] = self._on_delete_item
        ch.handlers["OP_DeleteCharge"] = self._on_delete_charge
        ch.handlers["OP_NmsLootOffer"] = self.loot.on_offer
        ch.handlers["OP_ItemLinkResponse"] = self._on_item_view
        self.combat.register(ch)
        self.group.register(ch)
        self.merchant.register(ch)
        self.aas.register(ch)
        self.pets.register(ch)
        self.combat.dead.clear()
        self.combat.me_dead = False
        self.combat.buffs_seen = False
        self.combat.attackers.clear()
        self.combat.mob_hp.clear()
        self.cauth_bits = 0
        self.cauth_sent = False
        self.zone_ready = False
        name = cfg["character"]

        ch.send("OP_ZoneEntry", struct.pack("<I", 0) + name.encode().ljust(64, b"\x00") + bytes(8))
        _, pp = await ch.expect("OP_PlayerProfile", timeout=30)
        self.profile = None
        try:
            self.profile = Profile(pp)
            log.info("zone: profile level %d class %d, %d hp, %d mana, %d spells in book, gems %s",
                     self.profile.level, self.profile.class_, self.profile.cur_hp, self.profile.mana,
                     len(self.profile.spell_book), self.profile.gems())
        except Exception as e:
            log.warning("zone: could not read the player profile: %s", e)
        if self.profile:
            self.gems = self.profile.gems()
            log.info("zone: %d AAs owned", len(self.profile.aa_ranks))
            log.info("zone: gems %s", ", ".join(f"{g}={self.spells.name(s)}" for g, s in sorted(self.gems.items())))
            self.combat.hp = self.profile.cur_hp
            self.combat.mana = self.profile.mana
        if self.cfg.get("dump_profile"):
            with open(os.path.join(self.cfg.get("log_dir", "logs"), "profile.bin"), "wb") as f:
                f.write(pp)
        for _ in range(100):  # wait for our own spawn to arrive
            if self.me:
                break
            await asyncio.sleep(0.1)
        if not self.me:
            raise LoginError("zone never sent our spawn")
        self.pos = [self.me.x, self.me.y, self.me.z]
        self.heading = self.me.heading / 4.0
        log.info("zone: we are spawn id %d at (%.1f, %.1f, %.1f)",
                 self.me.spawn_id, self.me.x, self.me.y, self.me.z)

        ch.send("OP_ReqNewZone")
        _, payload = await ch.expect("OP_NewZone", timeout=30)
        self.zone_name = payload[64:192].split(b"\x00")[0].decode("latin-1")
        log.info("zone: new zone %s (%s)", self.zone_name,
                 payload[192:320].split(b"\x00")[0].decode("latin-1"))

        self.aas.ask(ch)  # connecting-only requests: the AA table and what we own
        ch.send("OP_ReqClientSpawn")
        await ch.expect("OP_WorldObjectsSent", timeout=30)
        ch.send("OP_WorldObjectsSent")
        await asyncio.sleep(0.5)
        ch.send("OP_ClientReady")
        log.info("zone: ClientReady sent - %s should be in game in %s", name, self.zone_name)
        self.zone_ready = True  # OP_CAuth is a connected-only opcode on the server
        self._send_cauth()

    def _on_spawn(self, payload):
        try:
            s = parse_spawn(payload)
        except Exception as e:
            log.debug("spawn parse failed: %s", e)
            return
        self.spawns[s.spawn_id] = s
        if self.me is None and s.name.lower() == self.cfg["character"].lower():
            self.me = s
            self._send_cauth()  # if the class bits came before our spawn
        log.debug("spawn %d %s lvl %d npc=%d (%.1f, %.1f, %.1f)",
                  s.spawn_id, s.name, s.level, s.npc, s.x, s.y, s.z)

    # ------------------------------------------------------------- client check
    def _on_inventory(self, p):
        if self.cfg.get("dump_profile"):
            with open(os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                                   "logs", "inventory.bin"), "wb") as f:
                f.write(p)
        try:
            self.inventory = Inventory(parse_inventory(p))
        except Exception as e:
            log.warning("zone: could not read the inventory: %s", e)
            return
        inv = self.inventory
        log.info("zone: inventory %d items (%d worn), clickies: %s", len(inv.all_items()), len(inv.worn()),
                 ", ".join(f"{it.name} ({self.spells.name(it.click['spell'])})" for it in inv.clickies()) or "none")

    def _on_item_packet(self, p):
        try:
            ptype, it = parse_item_packet(p)
        except Exception as e:
            log.warning("zone: could not read an item packet: %s", e)
            return
        if ptype == 0:  # view link: an item we asked to inspect
            self.loot.on_view(it)
            return
        if ptype == 0x64:  # a merchant's wares
            self.merchant.on_ware(it)
            return
        if ptype not in OWN_PACKETS or it.slot_type not in OWN_SLOT_TYPES:
            log.debug("zone: item packet type 0x%x (%s, %s) is not ours", ptype, it.name, it.where)
            return
        self.inventory.put(it, queued=(ptype == 0x6A))
        log.info("zone: got %s (%s, %s)", it.name, it.where, OWN_PACKETS[ptype])

    def _on_item_view(self, p):
        """OP_ItemLinkResponse: the item we asked to inspect (same layout as OP_ItemPacket)."""
        try:
            _, it = parse_item_packet(p)
        except Exception as e:
            log.warning("zone: could not read an item view: %s", e)
            return
        self.loot.on_view(it)

    def _on_move_item(self, p):
        if len(p) < 28:
            return
        frm, to = parse_slot(p, 0), parse_slot(p, 12)
        it = self.inventory.get(*frm)
        count, = struct.unpack_from("<I", p, 24)
        self.inventory.move(frm, to, 0 if count == 0xFFFFFFFF else count)
        log.info("zone: server moved %s %s -> %s", it.name if it else "nothing", frm, to)

    def _on_delete_item(self, p):
        if len(p) < 28:
            return
        where = parse_slot(p, 0)
        it = self.inventory.get(*where)
        self.inventory.delete(where)
        log.info("zone: %s at %s deleted%s", it.name if it else "nothing", where,
                 f" ({it.stack} left)" if it and it.stack > 1 else "")

    def _on_delete_charge(self, p):
        if len(p) >= 28:
            self.inventory.use_charge(parse_slot(p, 0))

    def _on_auth_stats(self, payload):
        """OP_ServerAuthStats: uint32 count, then {uint32 key, uint64 value}.  Key 1 is the
        class bitmask; the patched client answers it with OP_CAuth (Handle_OP_CAuth).
        Keys 2/5 are our real current/max HP (OP_HPUpdate leaves item HP out of both)."""
        if len(payload) < 4:
            return
        count = struct.unpack_from("<I", payload)[0]
        if count >= 1000 or len(payload) < 4 + count * 12:
            return
        stats = dict(struct.unpack_from("<Iq", payload, 4 + i * 12) for i in range(count))
        if 2 in stats or 5 in stats:
            self.combat.set_real_hp(stats.get(2), stats.get(5))
        if self.cauth_sent:
            return
        for i in range(count):
            key, val = struct.unpack_from("<IQ", payload, 4 + i * 12)
            if key == 1:
                self.cauth_bits = val & 0xFFFFFFFF
                break
        self._send_cauth()

    def _send_cauth(self):
        """The same answer eqgame_dll sends (FireCAuthHandshake): class bits * spawn id,
        XOR'd with the server's auth key (config "cauth_key", kept in config.local.json)."""
        key = self.cfg.get("cauth_key")
        if self.cauth_sent or not self.zone_ready or not self.cauth_bits or not self.me or not key:
            if key is None and self.cauth_bits and not self.cauth_sent:
                log.warning("zone: no cauth_key in config; the server will move us to the Bazaar")
                self.cauth_sent = True
            return
        h = bytearray(struct.pack("<Q", (self.cauth_bits * self.me.spawn_id) & 0xFFFFFFFFFFFFFFFF))
        kb = struct.pack("<I", int(key))
        for i in range(8):
            h[i] ^= kb[i % 4]
        self.zone.send("OP_CAuth", bytes(h).ljust(256, b"\x00") + struct.pack("<i", 0))
        self.cauth_sent = True
        log.info("zone: client check answered")

    # ------------------------------------------------------------- doors, zoning
    def _on_doors(self, payload):
        """OP_SpawnDoor: RoF2 Door_Struct[] (100 bytes each, rof2_structs.h)."""
        for i in range(0, len(payload) - 99, 100):
            d = payload[i:i + 100]
            name = d[:32].split(b"\x00")[0].decode("latin-1")
            y, x, z, heading = struct.unpack_from("<4f", d, 32)
            door_id, opentype = d[60], d[61]
            self.doors[door_id] = {"id": door_id, "name": name, "x": x, "y": y, "z": z,
                                   "heading": heading, "opentype": opentype}
        log.info("zone: %d doors", len(self.doors))

    def find_door(self, name=None, door_id=None):
        if door_id is not None:
            return self.doors.get(int(door_id))
        cands = [d for d in self.doors.values() if name and d["name"].lower() == name.lower()]
        cands.sort(key=lambda d: (d["x"] - self.pos[0]) ** 2 + (d["y"] - self.pos[1]) ** 2)
        return cands[0] if cands else None

    async def click_door(self, door_id, wait_s=10.0):
        """OP_ClickDoor (ClickDoor_Struct, 16 bytes, no RoF2 decode).

        Teleport doors make the server MovePC us, which comes back as
        OP_RequestClientZoneChange; returns True if that zoned us out.
        """
        pkt = struct.pack("<BBBBB3sIH2s", door_id, 0, 0, 0, 0, bytes(3), 0, self.me.spawn_id, bytes(2))
        self.zone.send("OP_ClickDoor", pkt)
        try:
            await asyncio.wait_for(asyncio.shield(self.zone_change), wait_s)
        except asyncio.TimeoutError:
            log.info("zone: door %d clicked, no zone change", door_id)
            return False
        return self.zone_change.result() is True

    def _zone_change_packet(self, zone_id, instance_id=0, x=None, y=None, z=None, reason=0):
        # RoF2 ZoneChange_Struct, 100 bytes (DECODE(OP_ZoneChange))
        x = self.pos[0] if x is None else x
        y = self.pos[1] if y is None else y
        z = self.pos[2] if z is None else z
        return (self.cfg["character"].encode().ljust(64, b"\x00")
                + struct.pack("<HHIIfffIiI", zone_id, instance_id, 0, 0, y, x, z, reason, 0, 0))

    async def request_zone_change(self, zone_id=0, wait_s=20.0):
        """Ask to zone from where we stand (a zone line); zone_id 0 lets the server pick
        the nearest zone point (ZoneUnsolicited in Handle_OP_ZoneChange)."""
        self.zone.send("OP_ZoneChange", self._zone_change_packet(zone_id))
        ok = await asyncio.wait_for(asyncio.shield(self.zone_change), wait_s)
        if ok is not True:
            raise RuntimeError(f"zone change refused ({ok})")

    def _on_request_zone_change(self, payload):
        """The server wants us elsewhere (door, summon, gate): answer like the client."""
        zone_id, instance_id = struct.unpack_from("<HH", payload, 0)
        y, x, z, heading = struct.unpack_from("<4f", payload, 8)
        rtype = struct.unpack_from("<I", payload, 24)[0]
        log.info("zone: server asks us to zone to %d:%d (%.1f, %.1f, %.1f)", zone_id, instance_id, x, y, z)
        self.zone_requested = True
        self.zone.send("OP_ZoneChange", self._zone_change_packet(zone_id, instance_id, x, y, z, rtype))

    def _on_zone_to_bind(self, payload):
        """After a death the server sends us to our bind point.  The real client answers with
        OP_ZoneChange; that marks us as zoning (bZoning), so the hang-up that follows keeps our
        group.  Without it the server takes the hang-up for a lost link and drops us from it."""
        if len(payload) < 24:
            return
        zone_id, instance_id = struct.unpack_from("<HH", payload, 0)
        x, y, z, heading = struct.unpack_from("<4f", payload, 4)
        if zone_id == 0 and self.profile is not None:
            zone_id = getattr(self.profile, "bind_zone_id", 0) or 0
        log.info("zone: sent to our bind point (zone %d); asking to zone like the client", zone_id)
        self.zone_requested = True
        self.zone.send("OP_ZoneChange", self._zone_change_packet(zone_id, instance_id, x, y, z))

    def _on_zone_change(self, payload):
        if len(payload) < 96:
            return
        zone_id, instance_id = struct.unpack_from("<HH", payload, 64)
        success = struct.unpack_from("<i", payload, 92)[0]
        log.info("zone: zone change reply: zone %d:%d success %d", zone_id, instance_id, success)
        if self.zone_change.done():
            if self.zone_change.result() is True:
                return
            # an earlier move was refused (that answer was read): this reply is a new move
            self.zone_change = asyncio.get_running_loop().create_future()
        self.zone_change.set_result(True if success == 1 else success)

    def _on_delete_spawn(self, payload):
        if len(payload) >= 4:
            self.spawns.pop(struct.unpack_from("<I", payload)[0], None)

    def _on_position(self, payload):
        upd = parse_server_position(payload)
        if upd is None:
            return
        sid, x, y, z, h = upd
        if self.me and sid == self.me.spawn_id:
            # the server moved us (summon, #goto, knockback): take its word
            log.info("zone: server moved us to (%.1f, %.1f, %.1f)", x, y, z)
            self.pos = [x, y, z]
            self.heading = h / 4.0
        s = self.spawns.get(sid)
        if s:
            now = time.monotonic()
            if s.seen:
                dt = now - s.seen
                if 0.5 < dt < 15:
                    s.vx, s.vy = (x - s.x) / dt, (y - s.y) / dt
                elif dt >= 15:
                    s.vx = s.vy = 0.0
            s.x, s.y, s.z, s.heading, s.seen = x, y, z, h, now

    def send_position(self, moving=False, velocity=(0.0, 0.0, 0.0), animation=0):
        """OP_ClientUpdate: PlayerPositionUpdateClient_Struct (46 bytes, packed).

        No decode in rof2.cpp, so this is the emu layout.  Deltas stay 0 and
        `animation` carries the movement speed, the way the server moves NPCs
        (mob_movement_manager.cpp); other clients animate from that.
        """
        x, y, z = self.pos
        pkt = struct.pack("<HHH4sfIffffIfI", self._pos_seq & 0xFFFF, self.me.spawn_id, 0, bytes(4),
                          0.0, eq12(self.heading) & 0xFFF, x, 0.0, z, y,
                          (animation if moving else 0) & 0x3FF, 0.0, 0)
        assert len(pkt) == 46
        self._pos_seq += 1
        self._last_pos_sent = time.monotonic()
        self.zone.send("OP_ClientUpdate", pkt)

    def send_movement_history(self):
        """OP_FloatListThing: the real client's periodic movement history.

        The zone's MQGhost check (zone/cheat_manager.cpp) flags a client that
        goes 70 s without one.  One UpdateMovementEntry (Y, X, Z, type,
        timestamp; 17 bytes) of type 1 (Collision) is a no-op on the server.
        """
        x, y, z = self.pos
        stamp = int(time.monotonic() * 1000) & 0xFFFFFFFF
        self._last_history = time.monotonic()
        self.zone.send("OP_FloatListThing", struct.pack("<fffBI", y, x, z, 1, stamp))

    async def _heartbeat(self):
        """Keep the server happy while standing still (or between legs)."""
        interval = float(self.cfg.get("position_interval_s", 3.0))
        last_report = time.monotonic()
        while True:
            now = time.monotonic()
            if now - self._last_pos_sent >= interval:
                self.send_position()
            if now - self._last_history >= 30:
                self.send_movement_history()
            while not self.zone.inbox.empty():  # everything is logged already
                self.zone.inbox.get_nowait()
            if now - last_report >= 60:
                last_report = now
                st = self.zone.session.stats
                cb = self.combat
                log.info("zone: still connected in %s at (%.1f, %.1f, %.1f), %d spawns, "
                         "hp %d/%d mana %d/%d, udp sent=%d recv=%d resent=%d", self.zone_name, *self.pos,
                         len(self.spawns), cb.hp, cb.max_hp, cb.mana, cb.max_mana,
                         st["sent"], st["recv"], st["resent"])
            await asyncio.sleep(0.5)

    def _steps_from_config(self):
        cfg = self.cfg
        if "steps" in cfg:
            return cfg["steps"]
        mode = cfg.get("behaviour", "stand")  # phase 2 shortcuts
        if mode == "wander":
            return [{"wander": {"seconds": 10 ** 9, "radius": cfg.get("wander_radius", 150),
                                "pause": cfg.get("wander_pause_s", 3), "seed": cfg.get("seed")}}]
        if mode == "goto":
            return [{"goto": p} for p in cfg.get("goto", [])]
        return []

    def _walker(self):
        maps_dir = self.cfg.get("maps_dir") or os.path.join(os.path.dirname(os.path.dirname(
            os.path.abspath(__file__))), "maps")
        nav = find_navmesh(maps_dir, self.zone_name, self.pos)
        if nav is None:
            log.warning("no navmesh for %s under %s", self.zone_name, maps_dir)
            return None
        return Walker(self, nav)

    async def stay(self, script, until):
        """Run the script in this zone.  Returns "zoned" if we left the zone,
        "done" when the time is up; raises if the connection drops."""
        closed = self.zone.session.closed
        hb = asyncio.ensure_future(self._heartbeat())

        async def body():
            walker = self._walker() if not script.done else None
            if not script.done:
                if walker is None:
                    # steps that don't move (a waypoint, a say, a cast) still work here
                    walker = NoWalker(self.zone_name)
                await script.run(self, walker, until)
                log.info("script finished; standing by")
            await asyncio.sleep(max(0.0, until - time.monotonic()))

        task = asyncio.ensure_future(body())
        stopper = asyncio.ensure_future(STOP.wait())
        try:
            while True:
                zoned = asyncio.shield(self.zone_change)
                await asyncio.wait({task, closed, zoned, stopper}, return_when=asyncio.FIRST_COMPLETED)
                if STOP.is_set():
                    log.info("zone: asked to stop; camping")
                    return "done"
                if self.zone_change.done() and self.zone_change.result() is True:
                    # moved by the server mid-step (portal, summon): the step is cut short
                    if not task.done():
                        log.info("zone: moved out of %s by the server", self.zone_name)
                    return "zoned"
                if task.done() or closed.done():
                    break
                # a refused zone change: the step that asked (if one did) sees it and raises; keep
                # watching for the next move (a refused one must not hide a later success)
                await asyncio.sleep(0.2)
                if self.zone_change.done() and self.zone_change.result() is not True:
                    log.info("zone: zone change refused (%s); staying in %s", self.zone_change.result(),
                             self.zone_name)
                    self.zone_change = asyncio.get_running_loop().create_future()
            if task.done():
                exc = task.exception()
                if isinstance(exc, Zoned):
                    return "zoned"
                if exc:
                    raise exc
                return "done"
        finally:
            hb.cancel()
            task.cancel()
            stopper.cancel()
        if self.combat.me_dead:
            # the server sends the dead to their bind point and drops the session
            log.info("zone: died; going back through world to the bind point")
            return "zoned"
        if self.zone_requested:
            # the server can drop the session before its success reply reaches us
            log.info("zone: session closed after a server zone request; carrying on as zoned")
            return "zoned"
        raise ConnectionError(f"zone session ended: {closed.result()}")

    async def camp(self):
        """Leave cleanly, the way the real client does.

        OP_Camp starts the server's camp timer (29 s, 0.1 s in the Bazaar,
        Handle_OP_Camp).  When it fires the server saves the character; the
        client then sends OP_Logout and the server replies and disconnects.
        """
        closed = self.zone.session.closed
        wait = float(self.cfg.get("camp_wait_s", 30))
        try:
            log.info("zone: camping (%.0f s)", wait)
            self.zone.send("OP_Camp", struct.pack("<I", 0))
            try:
                await asyncio.wait_for(asyncio.shield(closed), wait)
            except asyncio.TimeoutError:
                self.zone.send("OP_Logout")
                try:
                    await asyncio.wait_for(asyncio.shield(closed), 5)
                except asyncio.TimeoutError:
                    pass
        finally:
            self.zone.close()

    async def run(self):
        minutes = float(self.cfg.get("stay_minutes", 10))
        until = time.monotonic() + minutes * 60 if minutes > 0 else float("inf")
        script = Script(self._steps_from_config())
        await self.login()
        host, port = await self.enter_world()
        while True:
            await self.zone_in(host, port)
            result = "error"
            try:
                result = await self.stay(script, until)
            finally:
                top = sorted(self.zone.counts.items(), key=lambda kv: -kv[1])[:12]
                log.info("zone: packets received by opcode: %s", ", ".join(f"{k}={v}" for k, v in top))
                if result == "zoned":
                    log.info("zone: leaving %s", self.zone_name)
                    # Keep the old zone connection up (acking, packets ignored) until world
                    # has us.  World drops us from the old zone when we enter it, and the
                    # zone takes that as zoning.  Hanging up first makes the old zone mark
                    # us link-dead, and when that runs out it takes us out of the group
                    # (the whole group if we lead it), real players included.
                    old = self.zone
                    old.handlers = {}
                    old.text_hooks = []
                elif not self.zone.session.closed.done():
                    await self.camp()
            if result != "zoned" or STOP.is_set():
                self.zone.close()
                return
            try:
                host, port = await self.enter_world(zoning=True)
            finally:
                await self._hang_up(old)

    async def _hang_up(self, ch, wait_s=3.0):
        """Give the old zone a moment to drop us itself (world's DropClient), then close."""
        if not ch.session.closed.done():
            try:
                await asyncio.wait_for(asyncio.shield(ch.session.closed), wait_s)
            except asyncio.TimeoutError:
                pass
        ch.close()
