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

import copy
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
    ("nodrop", 9, "<B"), ("attune", 10, "<B"), ("price", 16, "<I"),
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
        self.attuned = False  # header inst_nodrop: an attuneable item already bound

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
    it.attuned = bool(struct.unpack_from("<I", h, 60)[0])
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


# OP_ItemPacket types that can put an item in our slots (eq_packet_structs.h ItemPacketType).
# The server's PutItemInInventory sends "trade" (0x67) too, so the slot type decides:
# possessions, bank or shared bank are ours; trade window, merchant and corpse are not.
OWN_PACKETS = {0x67: "update", 0x69: "inventory", 0x6A: "cursor queue", 0x71: "recovery"}
OWN_SLOT_TYPES = (0, 1, 2)
INVALID_SLOT = -1


def parse_item_packet(payload):
    """(packet type, Item) from an OP_ItemPacket: u32 type, then one serialized item."""
    ptype, = struct.unpack_from("<I", payload, 0)
    r = _Reader(payload)
    r.i = 4
    return ptype, _item(r)


def parse_slot(b, off=0):
    """RoF2 InventorySlot_Struct -> (type, slot, sub): six int16, sub -1 -> NO_SUB."""
    typ, _, slot, sub, _, _ = struct.unpack_from("<6h", b, off)
    return typ, slot, (NO_SUB if sub < 0 else sub)


class Inventory:
    """What we carry.  The server sends the full list at zone-in, then single items
    (OP_ItemPacket), moves and deletes; our own moves are applied as we send them,
    because the server only answers a move it refuses (with a resync)."""

    def __init__(self, items=()):
        self.items = list(items)
        self.cursor_queue = []  # items waiting behind the one on the cursor
        self.version = 0        # bumps on every change, so callers can rescan

    # -------------------------------------------------------------- lookups
    def get(self, slot_type, slot, sub=NO_SUB):
        top = next((it for it in self.items if it.slot_type == slot_type and it.slot == slot), None)
        if top is None or sub == NO_SUB:
            return top
        return top.subs.get(sub)

    # -------------------------------------------------------------- changes
    def _place(self, it, slot_type, slot, sub):
        it.slot_type, it.slot, it.sub = slot_type, slot, sub
        if sub == NO_SUB:
            self.items = [x for x in self.items if not (x.slot_type == slot_type and x.slot == slot)]
            self.items.append(it)
            for idx, s in it.subs.items():  # bag contents travel with the bag
                s.slot_type, s.slot, s.sub = slot_type, slot, idx
            return True
        parent = self.get(slot_type, slot)
        if parent is None:
            return False
        parent.subs[sub] = it
        return True

    def _take(self, slot_type, slot, sub):
        it = self.get(slot_type, slot, sub)
        if it is None:
            return None
        if sub == NO_SUB:
            self.items.remove(it)
        else:
            del self.get(slot_type, slot).subs[sub]
        return it

    def put(self, it, queued=False):
        """An item the server sent.  queued: a cursor-queue item, which waits its
        turn when the cursor is busy."""
        if queued and it.slot_type == 0 and it.slot == CURSOR and it.sub == NO_SUB and self.get(0, CURSOR):
            self.cursor_queue.append(it)
        else:
            self._place(it, it.slot_type, it.slot, it.sub)
        self.version += 1

    def delete(self, where, one=True):
        """OP_DeleteItem: take one off the stack there (or the whole item)."""
        it = self.get(*where)
        if it is not None:
            if one and it.stack > 1:
                it.stack -= 1
            else:
                self._take(*where)
                if where == (0, CURSOR, NO_SUB):
                    self._next_cursor()
        self.version += 1

    def use_charge(self, where):
        """OP_DeleteCharge: one charge used, the item stays."""
        it = self.get(*where)
        if it is not None and it.charges > 0:
            it.charges -= 1
            self.version += 1

    def _next_cursor(self):
        if self.cursor_queue and self.get(0, CURSOR) is None:
            self._place(self.cursor_queue.pop(0), 0, CURSOR, NO_SUB)

    def move(self, frm, to, count=0):
        """A move from frm to to (each (type, slot, sub)): to an empty slot it moves,
        onto the same stackable item it merges, otherwise the two swap.  A move to an
        invalid slot destroys the item."""
        a = self.get(*frm)
        if a is None:
            return
        if to[0] == INVALID_SLOT or to[1] == INVALID_SLOT:
            self._take(*frm)
        else:
            b = self.get(*to)
            stacks = b is not None and b is not a and b.id == a.id and max(a.stack, b.stack) > 1
            if stacks:
                n = min(count or a.stack, a.stack)
                b.stack += n
                a.stack -= n
                if a.stack <= 0:
                    self._take(*frm)
            elif b is None and count and count < a.stack:
                part = copy.copy(a)
                part.subs = {}
                part.stack = count
                a.stack -= count
                self._place(part, *to)
            else:
                self._take(*frm)
                if b is not None:
                    self._take(*to)
                    if not self._place(b, *frm):
                        self.items.append(b)
                if not self._place(a, *to):
                    self._place(a, *frm)  # no bag there: put it back
        if frm == (0, CURSOR, NO_SUB):
            self._next_cursor()
        self.version += 1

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
