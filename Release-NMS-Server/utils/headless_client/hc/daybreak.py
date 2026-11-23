"""Client side of the Daybreak reliable-UDP protocol that EQ uses.

Mirrors common/net/daybreak_connection.cpp (the server side).  One
DaybreakSession is one UDP "session" to the loginserver, world or a zone.

Wire notes (all from the server source):
  * Protocol packets start with 0x00 then a protocol opcode.  A packet whose
    first byte is not zero is a bare application packet.
  * Multi-byte protocol fields (sequence, sizes, connect code, encode key, CRC)
    are big-endian.  Application payloads are little-endian.
  * After the session handshake every packet except SessionRequest/Response
    gets the encode passes the server picked (compression flag byte, XOR) and
    then a CRC (crc_bytes, normally 2) of zlib-crc32(key LE bytes + data).
  * Only stream 0 is used by EQ.  App packets go out as OP_Packet with a
    sequence number, are acked by OP_Ack (cumulative), and big ones are split
    into OP_Fragment packets, the first one carrying the total size.
"""

import asyncio
import logging
import os
import struct
import time
import zlib

log = logging.getLogger("hc.net")

OP_Padding = 0x00
OP_SessionRequest = 0x01
OP_SessionResponse = 0x02
OP_Combined = 0x03
OP_SessionDisconnect = 0x05
OP_KeepAlive = 0x06
OP_SessionStatRequest = 0x07
OP_SessionStatResponse = 0x08
OP_Packet = 0x09
OP_Fragment = 0x0D
OP_OutOfOrderAck = 0x11
OP_Ack = 0x15
OP_AppCombined = 0x19
OP_OutboundPing = 0x1C
OP_OutOfSession = 0x1D

ENCODE_NONE = 0
ENCODE_COMPRESSION = 1
ENCODE_XOR = 4

MAX_PACKET_SIZE = 512
KEEPALIVE_S = 5.0
RESEND_MIN_S = 0.3
RESEND_MAX_S = 5.0
STALE_S = 60.0


def _crc32_key(data: bytes, key: int) -> int:
    return zlib.crc32(data, zlib.crc32(struct.pack("<I", key & 0xFFFFFFFF)))


def _seq_order(expected: int, actual: int) -> int:
    """0 = current, 1 = future, -1 = past (16-bit wraparound)."""
    if expected == actual:
        return 0
    return 1 if ((actual - expected) & 0xFFFF) < 0x8000 else -1


class SessionClosed(Exception):
    pass


class _Sent:
    __slots__ = ("packet", "first_sent", "last_sent", "delay")

    def __init__(self, packet, now):
        self.packet = packet
        self.first_sent = now
        self.last_sent = now
        self.delay = RESEND_MIN_S


class DaybreakSession(asyncio.DatagramProtocol):
    def __init__(self, name: str, on_app_packet):
        self.name = name
        self.on_app_packet = on_app_packet  # callable(bytes) with opcode+payload
        self.transport = None
        self.connect_code = int.from_bytes(os.urandom(4), "big")
        self.encode_key = 0
        self.crc_bytes = 0
        self.passes = (ENCODE_NONE, ENCODE_NONE)
        self.max_packet = MAX_PACKET_SIZE
        self.connected = asyncio.get_event_loop().create_future()
        self.closed = asyncio.get_event_loop().create_future()
        self.seq_out = 0
        self.seq_in = 0
        self.sent = {}  # seq -> _Sent
        self.future_packets = {}  # seq -> decoded packet waiting for its turn
        self.frag_buf = None
        self.frag_total = 0
        self.pending_ack = None
        self.last_send = time.monotonic()
        self.last_recv = time.monotonic()
        self._ticker = None
        self.stats = {"sent": 0, "recv": 0, "resent": 0, "crc_fail": 0}

    # ------------------------------------------------------------------ setup
    @classmethod
    async def open(cls, name, host, port, on_app_packet, timeout=10.0):
        loop = asyncio.get_running_loop()
        _, proto = await loop.create_datagram_endpoint(
            lambda: cls(name, on_app_packet), remote_addr=(host, port))
        await proto._handshake(timeout)
        return proto

    def connection_made(self, transport):
        self.transport = transport

    async def _handshake(self, timeout):
        req = struct.pack(">BBIII", 0, OP_SessionRequest, 3, self.connect_code, MAX_PACKET_SIZE)
        deadline = time.monotonic() + timeout
        while not self.connected.done():
            if time.monotonic() > deadline:
                self.transport.close()
                raise TimeoutError(f"{self.name}: no SessionResponse")
            self._raw_send(req)
            try:
                await asyncio.wait_for(asyncio.shield(self.connected), 0.5)
            except asyncio.TimeoutError:
                pass
        self._ticker = asyncio.ensure_future(self._tick())
        log.info("%s: session up (crc=%d passes=%s max=%d)", self.name, self.crc_bytes,
                 self.passes, self.max_packet)

    # ------------------------------------------------------------------ send
    def _raw_send(self, data: bytes):
        if self.transport is None or self.transport.is_closing():
            return
        self.transport.sendto(data)
        self.last_send = time.monotonic()
        self.stats["sent"] += 1

    def _encodable(self, p: bytes) -> bool:
        if len(p) < 2:
            return False
        if p[0] != 0:
            return True
        return p[1] not in (OP_SessionRequest, OP_SessionResponse, OP_OutOfSession)

    def _xor(self, buf: bytearray, offset: int, encode: bool):
        key = self.encode_key & 0xFFFFFFFF
        n = len(buf) - offset
        i = 0
        while i + 4 <= n:
            word = struct.unpack_from("<I", buf, offset + i)[0]
            out = word ^ key
            key = out if encode else word
            struct.pack_into("<I", buf, offset + i, out)
            i += 4
        kc = key & 0xFF
        for j in range(offset + i, len(buf)):
            buf[j] ^= kc

    def _send(self, p: bytes):
        if not self._encodable(p):
            self._raw_send(p)
            return
        out = bytearray(p)
        for mode in self.passes:
            off = 2 if out[0] == 0 else 1
            if mode == ENCODE_COMPRESSION:
                out[off:off] = b"\xa5"  # "not compressed" flag; server accepts it
            elif mode == ENCODE_XOR:
                self._xor(out, off, True)
        if self.crc_bytes == 2:
            out += struct.pack(">H", _crc32_key(bytes(out), self.encode_key) & 0xFFFF)
        elif self.crc_bytes == 4:
            out += struct.pack(">I", _crc32_key(bytes(out), self.encode_key) & 0xFFFFFFFF)
        self._raw_send(bytes(out))

    def _send_reliable(self, p: bytes):
        self.sent[p[2] << 8 | p[3]] = _Sent(p, time.monotonic())
        self._send(p)

    def send_app(self, data: bytes):
        """Queue one application packet (2-byte LE opcode + payload), reliably."""
        if self.closed.done():
            raise SessionClosed(self.name)
        if data[:1] == b"\x00":
            data = b"\x00" + data  # same escape QueuePacket does
        max_raw = self.max_packet - self.crc_bytes - 4 - 1
        if len(data) <= max_raw:
            self._send_reliable(struct.pack(">BBH", 0, OP_Packet, self.seq_out) + data)
            self.seq_out = (self.seq_out + 1) & 0xFFFF
            return
        first_len = self.max_packet - self.crc_bytes - 8 - 1
        self._send_reliable(struct.pack(">BBHI", 0, OP_Fragment, self.seq_out, len(data)) + data[:first_len])
        self.seq_out = (self.seq_out + 1) & 0xFFFF
        used = first_len
        while used < len(data):
            chunk = data[used:used + max_raw]
            self._send_reliable(struct.pack(">BBH", 0, OP_Fragment, self.seq_out) + chunk)
            self.seq_out = (self.seq_out + 1) & 0xFFFF
            used += len(chunk)

    def send_keepalive(self):
        self._send(struct.pack(">BB", 0, OP_KeepAlive))

    def close(self):
        if not self.closed.done():
            if self.transport and not self.transport.is_closing():
                self._flush_ack()
                self._send(struct.pack(">BBI", 0, OP_SessionDisconnect, self.connect_code))
            self._finish("closed by us")

    def _finish(self, why):
        if not self.closed.done():
            log.info("%s: session ended (%s)", self.name, why)
            self.closed.set_result(why)
        if self._ticker:
            self._ticker.cancel()
        if self.transport:
            self.transport.close()

    def _flush_ack(self):
        if self.pending_ack is not None:
            self._send(struct.pack(">BBH", 0, OP_Ack, self.pending_ack))
            self.pending_ack = None

    async def _tick(self):
        try:
            while True:
                await asyncio.sleep(0.02)
                now = time.monotonic()
                self._flush_ack()
                for s in list(self.sent.values()):
                    if now - s.last_sent >= s.delay:
                        self._send(s.packet)
                        s.last_sent = now
                        s.delay = min(s.delay * 2, RESEND_MAX_S)
                        self.stats["resent"] += 1
                if self.sent:
                    oldest = min(s.first_sent for s in self.sent.values())
                    if now - oldest > 30.0:
                        self._finish("resend timeout")
                        return
                if now - self.last_send >= KEEPALIVE_S:
                    self.send_keepalive()
                if now - self.last_recv >= STALE_S:
                    self._finish("server went quiet")
                    return
        except asyncio.CancelledError:
            pass

    # ------------------------------------------------------------------ receive
    def error_received(self, exc):
        log.warning("%s: socket error %s", self.name, exc)

    def connection_lost(self, exc):
        self._finish("socket closed")

    def datagram_received(self, data, addr):
        self.last_recv = time.monotonic()
        self.stats["recv"] += 1
        if len(data) < 2:
            return
        if data[0] == 0 and data[1] in (OP_KeepAlive, OP_OutboundPing):
            return
        if not self._encodable(data):
            self._decoded(data)
            return
        if self.crc_bytes:
            body = data[:-self.crc_bytes]
            want = int.from_bytes(data[-self.crc_bytes:], "big")
            mask = 0xFFFF if self.crc_bytes == 2 else 0xFFFFFFFF
            if _crc32_key(body, self.encode_key) & mask != want:
                self.stats["crc_fail"] += 1
                return
        else:
            body = data
        buf = bytearray(body)
        for mode in reversed(self.passes):
            off = 2 if buf[0] == 0 else 1
            if mode == ENCODE_COMPRESSION and len(buf) - off >= 2:
                flag = buf[off]
                if flag == 0x5A:
                    buf = buf[:off] + bytearray(zlib.decompress(bytes(buf[off + 1:])))
                elif flag == 0xA5:
                    del buf[off]
            elif mode == ENCODE_XOR:
                self._xor(buf, off, False)
        try:
            self._decoded(bytes(buf))
        except Exception:  # never let one bad packet kill the session
            log.exception("%s: error handling packet %s", self.name, bytes(buf[:16]).hex())

    def _decoded(self, p: bytes):
        if p[0] != 0:
            self.on_app_packet(p)
            return
        if len(p) < 2:
            return
        op = p[1]
        if op == OP_Combined:
            i = 2
            while i < len(p):
                n = p[i]
                i += 1
                if i + n > len(p):
                    return
                self._decoded(p[i:i + n])
                i += n
        elif op == OP_AppCombined:
            i = 2
            while i < len(p):
                if p[i] == 0xFF:
                    if p[i + 1] == 0xFF and p[i + 2] == 0xFF:
                        n = int.from_bytes(p[i + 3:i + 7], "big")
                        i += 7
                    else:
                        n = int.from_bytes(p[i + 1:i + 3], "big")
                        i += 3
                else:
                    n = p[i]
                    i += 1
                self._decoded(p[i:i + n])
                i += n
        elif op == OP_SessionResponse:
            if self.connected.done():
                return
            code, key, crc, p1, p2, maxp = struct.unpack_from(">IIBBBI", p, 2)
            if code != self.connect_code:
                return
            self.encode_key, self.crc_bytes, self.passes = key, crc, (p1, p2)
            self.max_packet = min(maxp, MAX_PACKET_SIZE)
            self.connected.set_result(True)
        elif OP_Packet <= op <= OP_Packet + 3 or OP_Fragment <= op <= OP_Fragment + 3:
            self._reliable(p)
        elif OP_Ack <= op <= OP_Ack + 3:
            seq = struct.unpack_from(">H", p, 2)[0]
            for s in list(self.sent):
                if _seq_order(seq, s) != 1:
                    del self.sent[s]
        elif OP_OutOfOrderAck <= op <= OP_OutOfOrderAck + 3:
            self.sent.pop(struct.unpack_from(">H", p, 2)[0], None)
        elif op == OP_SessionDisconnect:
            self._finish("server disconnected")
        elif op == OP_Padding:
            self.on_app_packet(p[1:])
        elif op == OP_SessionStatRequest:
            ts = p[2:4]
            now_ms = int(time.monotonic() * 1000) & 0xFFFFFFFF
            self._send(b"\x00" + bytes([OP_SessionStatResponse]) + ts + struct.pack(">I", now_ms)
                       + p[24:40].ljust(16, b"\x00") + struct.pack(">QQ", self.stats["sent"], self.stats["recv"]))
        elif op == OP_SessionStatResponse:
            pass
        else:
            log.debug("%s: unhandled protocol op 0x%02x", self.name, op)

    def _reliable(self, p: bytes):
        op = p[1]
        seq = struct.unpack_from(">H", p, 2)[0]
        order = _seq_order(self.seq_in, seq)
        if order == 1:
            self.future_packets.setdefault(seq, p)
            self._send(struct.pack(">BBH", 0, OP_OutOfOrderAck, seq))
            return
        if order == -1:
            self.pending_ack = (self.seq_in - 1) & 0xFFFF
            return
        self._accept(p)
        while self.seq_in in self.future_packets:
            self._accept(self.future_packets.pop(self.seq_in))

    def _accept(self, p: bytes):
        op = p[1]
        self.pending_ack = self.seq_in
        self.seq_in = (self.seq_in + 1) & 0xFFFF
        if op < OP_Fragment:
            self._decoded(p[4:])
            return
        if self.frag_buf is None:
            self.frag_total = struct.unpack_from(">I", p, 4)[0]
            self.frag_buf = bytearray(p[8:])
        else:
            self.frag_buf += p[4:]
        if len(self.frag_buf) >= self.frag_total:
            whole = bytes(self.frag_buf)
            self.frag_buf = None
            self.frag_total = 0
            self._decoded(whole)
