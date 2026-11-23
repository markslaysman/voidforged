"""Our items, from OP_CharInventory (RoF2 item serialization, common/patches/rof2.cpp
SerializeItem).  Sizes come from rof2_structs.h (#pragma pack(1)):

  header 77 [evolving 25] ornament\0 ornament\0 finish 26 name\0 lore\0 idfile\0 \0
  body 255 charmfile\0 secondary 74 filename\0 tertiary 76
  click 30 clickname\0 i32   proc 30 procname\0 i32   worn 30 wornname\0 i32
  focus 30 focusname\0 i32   scroll 30 scrollname\0 i32   bard 30 \0 i32
  quaternary 171   u32 sub item count, then (u32 index, item) per sub item

Sub items are bag contents, or the augments in an item's sockets.
Dynamic items arrive with their rolled stats, so these numbers are the real ones.
"""

import struct

# RoF2 possessions slots (invslot)
SLOT_NAMES = ["charm", "ear1", "head", "face", "ear2", "neck", "shoulders", "arms", "back", "wrist1",
              "wrist2", "range", "hands", "primary", "secondary", "finger1", "finger2", "chest", "legs",
              "feet", "waist", "powersource", "ammo"]
WORN_END = 22
GENERAL = range(23, 33)
CURSOR = 33
NO_SUB = 0xFFFF

STATS = [  # (name, offset in body, format)
    ("slots", 12, "<I"), ("CR", 31, "<b"), ("DR", 32, "<b"), ("PR", 33, "<b"), ("MR", 34, "<b"),
    ("FR", 35, "<b"), ("SVCorruption", 36, "<b"), ("STR", 37, "<b"), ("STA", 38, "<b"),
    ("AGI", 39, "<b"), ("DEX", 40, "<b"), ("CHA", 41, "<b"), ("INT", 42, "<b"), ("WIS", 43, "<b"),
    ("HP", 44, "<i"), ("Mana", 48, "<i"), ("Endur", 52, "<I"), ("AC", 56, "<i"), ("regen", 60, "<i"),
    ("mana_regen", 64, "<i"), ("end_regen", 68, "<i"), ("classes", 72, "<I"), ("races", 76, "<I"),
    ("magic", 116, "<B"), ("req_level", 121, "<I"), ("rec_level", 125, "<I"), ("delay", 142, "<B"),
    ("damage", 146, "<I"), ("item_type", 158, "<B"), ("CombatEffects", 183, "<i"),
    ("Shielding", 187, "<i"), ("StunResist", 191, "<i"), ("StrikeThrough", 195, "<i"),
    ("SpellShield", 207, "<i"), ("Avoidance", 211, "<i"), ("Accuracy", 215, "<i"),
    ("nodrop", 9, "<B"),
]
TERTIARY = [("dotshield", 11, "<i"), ("atk", 15, "<i"), ("haste", 19, "<i"), ("damage_shield", 23, "<i")]
QUATERNARY = [("backstab", 14, "<I"), ("hSTR", 22, "<i"), ("hINT", 26, "<i"), ("hWIS", 30, "<i"),
              ("hAGI", 34, "<i"), ("hDEX", 38, "<i"), ("hSTA", 42, "<i"), ("hCHA", 46, "<i"),
              ("heal_amt", 74, "<i"), ("spell_dmg", 78, "<i")]


class Item:
    def __init__(self):
        self.name = ""
        self.slot_type = 0
        self.slot = 0
        self.sub = NO_SUB
        self.stats = {}
        self.charges = 0
        self.stack = 1
        self.last_cast = 0
        self.click = None     # dict: spell, type, level, max_charges, cast_time, recast, recast_type
        self.proc = self.worn = self.focus = None   # spell ids (0 = none)
        self.aug_slots = []   # socket types (0 = no socket)
        self.bag_slots = 0
        self.subs = {}        # index -> Item (bag contents or augments)
        self.id = 0

    def __repr__(self):
        return f"<Item {self.name} {self.slot_type}:{self.slot}/{self.sub}>"

    @property
    def where(self):
        if self.slot_type == 0 and self.slot <= WORN_END:
            return SLOT_NAMES[self.slot]
        return f"{self.slot_type}:{self.slot}" + ("" if self.sub == NO_SUB else f"/{self.sub}")


class _Reader:
    def __init__(self, p):
        self.p, self.i = p, 0

    def take(self, n):
        b = self.p[self.i:self.i + n]
        if len(b) < n:
            raise ValueError(f"inventory: ran out at {self.i}")
        self.i += n
        return b

    def cstr(self):
        end = self.p.index(b"\x00", self.i)
        s = self.p[self.i:end].decode("latin-1")
        self.i = end + 1
        return s

    def u32(self):
        return struct.unpack("<I", self.take(4))[0]


def _fields(buf, table):
    return {name: struct.unpack_from(fmt, buf, off)[0] for name, off, fmt in table}


def _effect(buf):
    effect, = struct.unpack_from("<i", buf, 0)
    return effect if effect > 0 else 0


def _item(r):
    it = Item()
    h = r.take(77)
    it.stack, = struct.unpack_from("<I", h, 17)
    it.slot_type = h[25]
    it.slot, it.sub = struct.unpack_from("<HH", h, 26)
    it.last_cast, it.charges = struct.unpack_from("<Ii", h, 52)
    if h[76]:
        r.take(25)  # evolving
    r.cstr(), r.cstr()  # ornaments
    r.take(26)
    it.name = r.cstr()
    r.cstr(), r.cstr(), r.cstr()  # lore, idfile, blank
    body = r.take(255)
    it.id, = struct.unpack_from("<I", body, 0)
    it.stats = _fields(body, STATS)
    r.cstr()  # charm file
    sec = r.take(74)
    it.aug_slots = [struct.unpack_from("<I", sec, 12 + 6 * k)[0] for k in range(6)]
    it.bag_slots = sec[69]
    r.cstr()  # filename
    it.stats.update(_fields(r.take(76), TERTIARY))
    click = r.take(30)
    spell, = struct.unpack_from("<i", click, 0)
    if spell > 0:
        ctype, = struct.unpack_from("<I", click, 5)
        level = click[9]
        mx, ct, recast, rtype = struct.unpack_from("<iiIi", click, 10)
        it.click = {"spell": spell, "type": ctype, "level": level, "max_charges": mx,
                    "cast_time": ct, "recast": recast, "recast_type": rtype}
    r.cstr(), r.u32()
    it.proc = _effect(r.take(30))
    r.cstr(), r.u32()
    it.worn = _effect(r.take(30))
    r.cstr(), r.u32()
    it.focus = _effect(r.take(30))
    r.cstr(), r.u32()
    r.take(30)  # scroll
    r.cstr(), r.u32()
    r.take(30)  # bard
    r.cstr(), r.u32()
    it.stats.update(_fields(r.take(171), QUATERNARY))
    for _ in range(r.u32()):
        idx = r.u32()
        sub = _item(r)
        sub.slot_type, sub.slot, sub.sub = it.slot_type, it.slot, idx  # where it sits, from its parent
        it.subs[idx] = sub
    return it


def parse(payload):
    """[Item] for every top-level item in an OP_CharInventory payload."""
    r = _Reader(payload)
    if len(payload) < 4:
        return []
    count = r.u32()
    items = []
    for _ in range(count):
        items.append(_item(r))
    return items


class Inventory:
    def __init__(self, items=()):
        self.items = list(items)

    def worn(self):
        return {it.slot: it for it in self.items if it.slot_type == 0 and it.slot <= WORN_END}

    def all_items(self):
        """Every item we carry, bag contents and augments included."""
        out = []

        def walk(it):
            out.append(it)
            for s in it.subs.values():
                walk(s)
        for it in self.items:
            walk(it)
        return out

    def clickies(self):
        """Items (equipped or carried, not the bank) with a click effect we can use."""
        out = []
        for it in self.items:
            if it.slot_type != 0:
                continue
            if it.click:
                out.append(it)
            for idx, sub in it.subs.items():
                if sub.click and it.slot > WORN_END:  # bag contents (augs in worn gear click from the item)
                    out.append(sub)
        return out
