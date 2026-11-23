"""The parts of the RoF2 OP_PlayerProfile the bot needs.

common/patches/rof2.cpp ENCODE(OP_PlayerProfile) writes the profile as a
stream, and most arrays carry their own count, so we walk it in the same order
and stop after the memorised spells:

  checksum, checksum size, 2 unknown, gender u8, race u32, class u8, level u8 x2,
  binds (count, 20 bytes each), deity, intoxication, unknown (count, 4 each),
  equipment (count, 20 each), equipment2 (count, 20 each), tint (count, 4 each),
  tint2 (count, 4 each), hair/beard colour, u32, eyes x2, hairstyle, beard, face,
  drakkin x3 u32, 5 bytes, 4 floats, primary, secondary, skill points, mana,
  cur hp, STR STA CHA DEX INT AGI WIS, 7 unknown u32, AAs (count, 12 each),
  skills, innate skills, disciplines, timestamps, recast timers, timestamps2
  (all count + u32 each), spell book (count + ids), memorised gems (count + ids).
"""

import struct

NO_SPELL = 0xFFFFFFFF


class Profile:
    def __init__(self, payload: bytes):
        self.p = payload
        self.i = 0
        self._parse()

    def _u8(self):
        v = self.p[self.i]
        self.i += 1
        return v

    def _u32(self):
        v = struct.unpack_from("<I", self.p, self.i)[0]
        self.i += 4
        return v

    def _f(self):
        v = struct.unpack_from("<f", self.p, self.i)[0]
        self.i += 4
        return v

    def _skip_counted(self, each):
        n = self._u32()
        if n > 100000:
            raise ValueError(f"profile: bad count {n} at {self.i - 4}")
        self.i += n * each
        return n

    def _u32_list(self):
        n = self._u32()
        if n > 100000:
            raise ValueError(f"profile: bad count {n} at {self.i - 4}")
        v = list(struct.unpack_from(f"<{n}I", self.p, self.i))
        self.i += 4 * n
        return v

    def _u32_list_n(self, per):
        """A counted array of `per` u32s each, flattened."""
        n = self._u32()
        if n > 100000:
            raise ValueError(f"profile: bad count {n} at {self.i - 4}")
        v = list(struct.unpack_from(f"<{n * per}I", self.p, self.i))
        self.i += 4 * n * per
        return v

    def _parse(self):
        self.i = 16
        self.gender = self._u8()
        self.race = self._u32()
        self.class_ = self._u8()
        self.level = self._u8()
        self._u8()
        n = self._u32()          # binds: zone id, x, y, z, heading; the first is where we respawn
        self.bind_zone_id = struct.unpack_from("<I", self.p, self.i)[0] if n else 0
        self.i += 20 * n
        self.deity = self._u32()
        self._u32()              # intoxication
        self._skip_counted(4)
        self._skip_counted(20)   # equipment
        self._skip_counted(20)   # equipment2
        self._skip_counted(4)    # tint
        self._skip_counted(4)    # tint2
        self.i += 2 + 4 + 5      # hair/beard colour, unknown, eyes, hairstyle, beard, face
        self.i += 12 + 5         # drakkin, unknown bytes
        self.i += 16             # height + 3 floats
        self.i += 8              # primary, secondary
        self.skill_points = self._u32()
        self.mana = self._u32()
        self.cur_hp = self._u32()
        self.stats = dict(zip(("STR", "STA", "CHA", "DEX", "INT", "AGI", "WIS"),
                              struct.unpack_from("<7I", self.p, self.i)))
        self.i += 28 + 28
        flat = self._u32_list_n(3)   # AAs: (rank id, total cost, charges)
        self.aa_ranks = {flat[k]: (flat[k + 1], flat[k + 2]) for k in range(0, len(flat), 3) if flat[k]}
        self.skills = self._u32_list()
        self._skip_counted(4)    # innate skills
        self._skip_counted(4)    # disciplines (empty here; they come in OP_DisciplineUpdate)
        self._skip_counted(4)    # timestamps
        self._skip_counted(4)    # recast timers
        self._skip_counted(4)    # timestamps2
        self.spell_book = [s for s in self._u32_list() if s != NO_SPELL]
        self.mem_spells = self._u32_list()   # gem index -> spell id (NO_SPELL = empty)

    def gems(self):
        """{gem number from 1: spell id} for the memorised spells."""
        return {g + 1: s for g, s in enumerate(self.mem_spells) if s != NO_SPELL and s != 0}
