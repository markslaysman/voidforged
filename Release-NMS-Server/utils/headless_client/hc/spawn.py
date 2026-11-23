"""Parse the RoF2 spawn packet (OP_ZoneEntry / OP_NewSpawn from the server).

Layout follows ENCODE(OP_ZoneSpawns) in common/patches/rof2.cpp.  We read the
fields phase 1 needs (name, id, level, NPC flag, race, class, position) and
skip the rest.
"""

import struct
from dataclasses import dataclass

# Races drawn with the full player texture block (216 bytes) rather than the
# short NPC one (60 bytes); see the race check in ENCODE(OP_ZoneSpawns).
_FULL_TEXTURE_RACES = set(range(0, 13)) | {128, 130, 330, 522}


@dataclass
class Spawn:
    name: str
    spawn_id: int
    level: int
    npc: int
    race: int = 0
    class_: int = 0
    last_name: str = ""
    x: float = 0.0
    y: float = 0.0
    z: float = 0.0
    heading: int = 0  # 12-bit EQ heading, as sent
    runspeed: float = 0.7
    pet_owner: int = 0
    temp_pet: int = 0
    vx: float = 0.0       # estimated from position updates, units/s
    vy: float = 0.0
    seen: float = 0.0     # monotonic time of the last position update

    def predict(self, ahead_s):
        """Where it will be in ahead_s seconds, going by its recent speed."""
        import time
        age = max(0.0, time.monotonic() - self.seen) if self.seen else 99.0
        if age > 3.0:
            # the server only sends updates while a mob moves: no news means it stopped
            return (self.x, self.y, self.z)
        dt = min(age + ahead_s, 6.0)
        return (self.x + self.vx * dt, self.y + self.vy * dt, self.z)


def _cstr(buf, i):
    end = buf.index(b"\x00", i)
    return buf[i:end].decode("latin-1"), end + 1


def _signed(v, bits):
    return v - (1 << bits) if v & (1 << (bits - 1)) else v


def parse_spawn(buf: bytes) -> Spawn:
    name, i = _cstr(buf, 0)
    spawn_id, level = struct.unpack_from("<IB", buf, i)
    i += 5
    i += 4  # eye height / melee range float
    npc = buf[i]
    i += 1
    i += 4  # Spawn_Struct_Bitfields
    other = buf[i]
    i += 1
    i += 8  # two floats
    if other & 0x04 or other == 0xE1:  # LDoN chest / destructible object
        for _ in range(3):
            _, i = _cstr(buf, i)
        i += 4 * 12 + 1 + 4
    props = buf[i]
    i += 1
    i += 4 * props  # bodytype
    i += 1 + 6 + 12  # curHp, colours/styles, drakkin fields
    i += 4  # illusion, material, variation, headtype
    runspeed = struct.unpack_from("<f", buf, i + 9)[0]
    i += 4 + 1 + 4 + 4  # size, face, walk, run
    race = struct.unpack_from("<I", buf, i)[0]
    i += 4
    i += 1 + 4  # holding, deity
    i += 8  # guild id/rank (or 0xffffffff, 0 for NPCs)
    class_ = buf[i]
    i += 1
    i += 4  # pvp, standstate, light, flymode
    last_name, i = _cstr(buf, i)
    i += 4 + 1  # aatitle, guild_show
    temp_pet = buf[i]
    pet_owner = struct.unpack_from("<I", buf, i + 1)[0]
    i += 1 + 4
    i += 1 + 4 * 6  # findbits, playerstate, tints, weapon ids
    if npc == 0 or race in _FULL_TEXTURE_RACES:
        i += 216
    else:
        i += 60
    w = struct.unpack_from("<5I", buf, i)
    y = _signed((w[0] >> 12) & 0x7FFFF, 19) / 8.0
    x = _signed(w[2] & 0x7FFFF, 19) / 8.0
    heading = (w[2] >> 19) & 0xFFF
    z = _signed((w[3] >> 10) & 0x7FFFF, 19) / 8.0
    return Spawn(name, spawn_id, level, npc, race, class_, last_name, x, y, z, heading, runspeed,
                 pet_owner, temp_pet)
