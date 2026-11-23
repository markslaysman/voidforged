"""Personal loot offers (OP_NmsLootOffer, zone/nms_loot_offers.cpp): every kill rolls
loot for each of us, and an offer we never answer expires (Custom:NmsLootOfferExpireSeconds).

For each offer we inspect the item (OP_ItemLinkClick, answered by an OP_ItemPacket
"view link"), score it with hc/gear.py and answer with OP_NmsLootDecision:

  keep   an upgrade, a weapon we might use, an augment, or anything NO DROP (and,
         with keep_quest_items in the config, items a quest script mentions,
         data/quest_items.txt; off by default, so quest items get sold)
  sell   gear that is no upgrade, and other tradeable items that have a price
  (none) when it can't be sold and we have no room: the offer is left to expire

We never destroy or pass loot (passing waits for group play).
"""

import asyncio
import logging
import os
import struct

from .inventory import GENERAL

log = logging.getLogger("hc.loot")

HEADER = 86
ENTRY = 150
KEEP, SELL = 1, 2
AUGMENT = 54
VIEW_SECONDS = 3


def parse_offers(p):
    """(corpse id, [offer dict]) from an OP_NmsLootOffer."""
    if len(p) < HEADER:
        return 0, []
    corpse_id, expire, _, _, count = struct.unpack_from("<IIIII", p, 66)
    offers = []
    for i in range(min(count, (len(p) - HEADER) // ENTRY)):
        o = HEADER + i * ENTRY
        item_id, icon, charges, offer_id, bonus = struct.unpack_from("<IIiIB", p, o)
        name = p[o + 22:o + 86].split(b"\x00")[0].decode("latin-1")
        offers.append({"item_id": item_id, "icon": icon, "charges": charges, "offer_id": offer_id,
                       "bonus": bonus, "name": name, "corpse_id": corpse_id, "expire": expire})
    return corpse_id, offers


class Loot:
    def __init__(self, client):
        self.c = client
        self.pending = {}     # offer id -> offer
        self.done = set()     # offer ids we answered (or chose to leave)
        self.views = {}       # item id -> Item, from view-link packets
        self.waiting = {}     # item id -> future
        self.kept = self.sold = self.left = 0
        self._quest_items = None
        self._ledger = None

    # ------------------------------------------------------------ packets
    def on_offer(self, p):
        _, offers = parse_offers(p)
        new = 0
        for o in offers:
            if o["offer_id"] not in self.done and o["offer_id"] not in self.pending:
                self.pending[o["offer_id"]] = o
                new += 1
        if new:
            log.debug("loot: %d new offer(s): %s", new, ", ".join(o["name"] for o in offers[-new:]))

    def on_view(self, it):
        self.views[it.id] = it
        fut = self.waiting.pop(it.id, None)
        if fut and not fut.done():
            fut.set_result(it)

    async def inspect(self, item_id):
        if item_id in self.views:
            return self.views[item_id]
        fut = asyncio.get_running_loop().create_future()
        self.waiting[item_id] = fut
        pkt = struct.pack("<I", item_id) + b"\x00" * 24 + struct.pack("<II", 0, 4) + b"\x00" * 12 + b"\x00" * 4
        self.c.zone.send("OP_ItemLinkClick", pkt)
        try:
            return await asyncio.wait_for(fut, VIEW_SECONDS)
        except asyncio.TimeoutError:
            self.waiting.pop(item_id, None)
            return None

    def answer(self, offer, action):
        pkt = (struct.pack("<HIIB", 0, offer["offer_id"], offer["item_id"], action) + b"\x00" * 64)
        self.c.zone.send("OP_NmsLootDecision", pkt)

    @property
    def ledger(self):
        """What this bot kept from loot: the only items it will ever sell (hc/merchant.py)."""
        if self._ledger is None:
            from .merchant import Ledger
            self._ledger = Ledger(self.c)
        return self._ledger

    def quest_items(self):
        """Item ids the server's quest scripts mention (data/quest_items.txt, a read-only
        export: ids found in quests/plugins/lua_modules that are items)."""
        if self._quest_items is None:
            here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
            path = self.c.cfg.get("quest_items_file") or os.path.join(here, "data", "quest_items.txt")
            try:
                with open(path, encoding="utf-8") as f:
                    self._quest_items = {int(x) for x in f.read().split() if x.isdigit()}
            except OSError:
                self._quest_items = set()
                log.warning("loot: no %s; quest items may get sold", path)
        return self._quest_items

    # ------------------------------------------------------------ choices
    def free_space(self):
        inv = self.c.inventory
        free = 0
        for slot in GENERAL:
            it = inv.get(0, slot)
            if it is None:
                free += 1
            elif it.bag_slots:
                free += it.bag_slots - len(it.subs)
        return free

    def free_spot(self):
        """(slot, sub) of a free general slot or bag slot (sub -1 for the slot itself), or None."""
        inv = self.c.inventory
        for slot in GENERAL:
            it = inv.get(0, slot)
            if it is None:
                return (slot, -1)
            if it.bag_slots:
                for sub in range(it.bag_slots):
                    if sub not in it.subs:
                        return (slot, sub)
        return None

    def _keep_quest(self, offer):
        """Quest items are sold like anything else unless the config sets keep_quest_items."""
        return bool(self.c.cfg.get("keep_quest_items")) and offer["item_id"] in self.quest_items()

    def _sellable(self, it):
        return it.stats.get("price", 0) > 0 and it.stats.get("nodrop", 0) != 0 and not it.subs

    def judge(self, it, offer, selling=False):
        """(action or None, why)."""
        room = selling or self.free_space() > 1  # keep one slot spare for the cursor
        name = offer["name"]
        keep_names = {n.lower() for n in self.c.cfg.get("loot_keep", [])}
        if name.lower() in keep_names:
            return (KEEP if room else None), "on the keep list"
        if it is None:  # no stats: keep it if there's room, it may matter
            return (KEEP if room else None), "could not inspect it"
        st = it.stats
        gear = self.c.gear()
        if st.get("item_type") == AUGMENT:
            return (KEEP if room else (SELL if self._sellable(it) else None)), "augment"
        if st.get("slots", 0) and gear:
            worn = self.c.inventory.worn()
            better = gear.better_weapon(worn, it)
            if better:
                return (KEEP if room else None), f"a better weapon for {better} (weapon swaps are for later)"
            slot, g = gear.best_slot(worn, it)
            if slot is not None and g > 0:
                cur = worn.get(slot)
                need = 10 + (0.03 * gear.score(cur) if cur else 0)
                if g >= need:
                    if gear.binds(it):
                        return (KEEP if room else None), f"upgrade +{g:.0f} but it attunes; kept, not worn"
                    return (KEEP if room else None), f"upgrade for {slot_label(slot)} (+{g:.0f})"
            why = "no upgrade" if slot is not None else (g or "not for us")
            if self._keep_quest(offer):
                return (KEEP if room else None), f"{why}, but a quest uses it"
            if self._sellable(it):
                return SELL, why
            if st.get("nodrop", 1) == 0:
                return (KEEP if room else None), f"{why}, but NO DROP"
            return None, f"{why}, nothing to sell"
        if st.get("nodrop", 1) == 0:
            return (KEEP if room else None), "NO DROP"
        if self._keep_quest(offer):
            return (KEEP if room else None), "a quest uses it"
        if self._sellable(it):
            return SELL, "vendor item"
        return (KEEP if room else None), "no sell value"

    async def decide_pending(self):
        """Answer every offer waiting for us.  Returns how many we answered."""
        n = 0
        for oid, offer in list(self.pending.items()):
            it = await self.inspect(offer["item_id"])
            action, why = self.judge(it, offer)
            self.pending.pop(oid, None)
            self.done.add(oid)
            if action is None:
                self.left += 1
                log.info("loot: leaving %s (%s)", offer["name"], why)
                continue
            self.answer(offer, action)
            n += 1
            if action == KEEP:
                self.kept += 1
                self.ledger.add(offer["name"], max(offer.get("charges") or 1, 1))
            else:
                self.sold += 1
            log.info("loot: %s %s (%s)", "keep" if action == KEEP else "sell", offer["name"], why)
            await asyncio.sleep(0.3)
        return n


def slot_label(slot):
    from .inventory import SLOT_NAMES
    return SLOT_NAMES[slot]
