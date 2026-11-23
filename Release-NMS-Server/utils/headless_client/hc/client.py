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
from .spawn import parse_spawn

log = logging.getLogger("hc")
pktlog = logging.getLogger("hc.packets")

# Opcodes whose payload is mostly text; the packet log shows their strings.
_TEXT_OPS = {"OP_ChannelMessage", "OP_SpecialMesg", "OP_FormattedMessage", "OP_SimpleMessage",
             "OP_MOTD", "OP_Emote", "OP_GuildMOTD", "OP_EnterWorld", "OP_ZoneServerInfo"}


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
        handler = self.handlers.get(name)
        if handler:
            handler(payload)
        else:
            self.inbox.put_nowait((name, payload))

    def _log(self, direction, name, op, payload):
        if name == "OP_Login":  # zero-key DES is as good as plain text: never log it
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
    async def enter_world(self):
        cfg = self.cfg
        ch = await Channel("world", self.game_ops, self.hex_bytes).open(
            self.world_host, int(cfg.get("world_port", 9000)))
        try:
            info = f"{self.lsid}\x00{self.key}\x00".encode().ljust(64, b"\x00")
            ch.send("OP_SendLoginInfo", info + bytes(124) + b"\x00" + bytes(275))  # 488 bytes
            _, payload = await ch.expect("OP_SendCharInfo")
            chars = self._parse_char_info(payload)
            for c in chars:
                log.info("world: character %-20s level %-3d class %-2d zone %d",
                         c["name"], c["level"], c["class"], c["zone"])
            want = cfg["character"]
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
        ch.handlers["OP_ZoneEntry"] = self._on_spawn
        ch.handlers["OP_NewSpawn"] = self._on_spawn
        ch.handlers["OP_DeleteSpawn"] = self._on_delete_spawn
        ch.handlers["OP_ClientUpdate"] = self._on_position
        name = cfg["character"]

        ch.send("OP_ZoneEntry", struct.pack("<I", 0) + name.encode().ljust(64, b"\x00") + bytes(8))
        await ch.expect("OP_PlayerProfile", timeout=30)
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

        ch.send("OP_ReqClientSpawn")
        await ch.expect("OP_WorldObjectsSent", timeout=30)
        ch.send("OP_WorldObjectsSent")
        await asyncio.sleep(0.5)
        ch.send("OP_ClientReady")
        log.info("zone: ClientReady sent - %s should be in game in %s", name, self.zone_name)

    def _on_spawn(self, payload):
        try:
            s = parse_spawn(payload)
        except Exception as e:
            log.debug("spawn parse failed: %s", e)
            return
        self.spawns[s.spawn_id] = s
        if self.me is None and s.name.lower() == self.cfg["character"].lower():
            self.me = s
        log.debug("spawn %d %s lvl %d npc=%d (%.1f, %.1f, %.1f)",
                  s.spawn_id, s.name, s.level, s.npc, s.x, s.y, s.z)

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
            s.x, s.y, s.z, s.heading = x, y, z, h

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
                log.info("zone: still connected in %s at (%.1f, %.1f, %.1f), %d spawns, "
                         "udp sent=%d recv=%d resent=%d", self.zone_name, *self.pos,
                         len(self.spawns), st["sent"], st["recv"], st["resent"])
            await asyncio.sleep(0.5)

    async def _behaviour(self, until):
        """Phase 2 behaviours, picked by config: goto, wander, or stand still."""
        cfg = self.cfg
        mode = cfg.get("behaviour", "stand")
        if mode == "stand":
            await asyncio.sleep(max(0.0, until - time.monotonic()))
            return
        maps_dir = cfg.get("maps_dir") or os.path.join(os.path.dirname(os.path.dirname(
            os.path.abspath(__file__))), "maps")
        nav = find_navmesh(maps_dir, self.zone_name, self.pos)
        if nav is None:
            log.warning("no navmesh for %s under %s; standing still", self.zone_name, maps_dir)
            await asyncio.sleep(max(0.0, until - time.monotonic()))
            return
        walker = Walker(self, nav)
        if mode == "goto":
            for goal in cfg.get("goto", []):
                await walker.walk_to(tuple(goal))
                await asyncio.sleep(1.0)
            await asyncio.sleep(max(0.0, until - time.monotonic()))
        elif mode == "wander":
            rng = random.Random(cfg.get("seed"))
            center = (self.pos[0], self.pos[1])
            await walker.wander(center, float(cfg.get("wander_radius", 150)),
                                float(cfg.get("wander_pause_s", 3)), rng, until)
        else:
            raise ValueError(f"unknown behaviour {mode!r}")

    async def stay(self, minutes: float):
        """Stay in zone running the configured behaviour until time is up or we drop."""
        until = time.monotonic() + minutes * 60 if minutes > 0 else float("inf")
        closed = self.zone.session.closed
        hb = asyncio.ensure_future(self._heartbeat())
        beh = asyncio.ensure_future(self._behaviour(until))
        try:
            done, _ = await asyncio.wait({beh, closed}, timeout=None if minutes <= 0 else
                                         max(1.0, until - time.monotonic()) + 5,
                                         return_when=asyncio.FIRST_COMPLETED)
            if beh in done and beh.exception():
                raise beh.exception()
        finally:
            hb.cancel()
            beh.cancel()
        if closed.done():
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
        await self.login()
        host, port = await self.enter_world()
        await self.zone_in(host, port)
        try:
            await self.stay(float(self.cfg.get("stay_minutes", 10)))
        finally:
            top = sorted(self.zone.counts.items(), key=lambda kv: -kv[1])[:15]
            log.info("zone: packets received by opcode: %s", ", ".join(f"{k}={v}" for k, v in top))
            if not self.zone.session.closed.done():
                await self.camp()
