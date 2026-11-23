"""Selling what we looted, through the Nautilus Vault merchant (#vault_merchant, a player
command: it opens a merchant anywhere, zone/nms_vault.cpp NmsVaultHandleMerchant).

Only items in our loot ledger are ever sold: things this bot kept from loot offers.
Whatever the character had before, or got some other way, is never touched.  A ledger
item is sold only when the loot rules would sell it now (no upgrade, not NO DROP, has a
price; quest items too unless keep_quest_items is set).

  open:   say "#vault_merchant"; the server answers OP_ShopRequest (MerchantClick_Struct
          npc_id, player_id, command 1 = open, ...)
  sell:   OP_ShopPlayerSell {u32 npc id, TypelessInventorySlot (i16 slot, i16 sub,
          i16 aug -1, i16 0), u32 quantity, u32 price}; the server echoes it on success
  close:  OP_ShopEnd

Buying from an NPC merchant we stand next to:
  open:   OP_ShopRequest {u32 npc id, u32 our id, u32 1, float 1.0, i32 0, i32 -1}; the server
          answers the same struct, then sends its wares as OP_ItemPacket type 0x64, each
          item's slot being its merchant slot
  buy:    OP_ShopPlayerBuy {u32 npc, u32 us, u32 merchant slot, u32 0, u32 quantity, u32 0,
          u32 price (the server works it out), u32 0}; echoed on success, and the item
          arrives as a normal inventory item packet
"""

import asyncio
import json
import logging
import os
import struct

from .inventory import NO_SUB

log = logging.getLogger("hc.merchant")

SELL = 2  # loot.SELL


class Ledger:
    """Names of the items this character kept from loot, with how many."""

    def __init__(self, client):
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        name = client.cfg["character"]
        self.path = client.cfg.get("ledger_file") or os.path.join(here, "data", f"loot_ledger_{name}.json")
        try:
            with open(self.path, encoding="utf-8") as f:
                self.names = json.load(f)
        except (OSError, ValueError):
            self.names = {}

    def add(self, name, n=1):
        self.names[name] = self.names.get(name, 0) + n
        self._save()

    def take(self, name, n=1):
        left = self.names.get(name, 0) - n
        if left > 0:
            self.names[name] = left
        else:
            self.names.pop(name, None)
        self._save()

    def __contains__(self, name):
        return self.names.get(name, 0) > 0

    def _save(self):
        try:
            with open(self.path, "w", encoding="utf-8") as f:
                json.dump(self.names, f, indent=1, sort_keys=True)
        except OSError as e:
            log.warning("merchant: could not save %s: %s", self.path, e)


class Merchant:
    def __init__(self, client):
        self.c = client
        self.npc_id = 0
        self.opened = None   # future: merchant npc id
        self.sold = None     # future: echo of the last sale
        self.sales = 0
        self.copper = 0
        self.wares = {}      # item id -> Item (its slot is the merchant slot), of the open merchant
        self.bought = None   # future: echo of the last purchase

    def register(self, ch):
        ch.handlers["OP_ShopRequest"] = self._on_open
        ch.handlers["OP_ShopPlayerSell"] = self._on_sold
        ch.handlers["OP_ShopPlayerBuy"] = self._on_bought

    def on_ware(self, it):
        self.wares[it.id] = it

    def _on_bought(self, p):
        if len(p) >= 32 and self.bought is not None and not self.bought.done():
            _, _, slot, _, qty, _, price, _ = struct.unpack_from("<8I", p, 0)
            self.bought.set_result((slot, qty, price))

    def _on_open(self, p):
        if len(p) >= 12:
            npc_id, _, command = struct.unpack_from("<III", p, 0)
            if command == 1 and self.opened is not None and not self.opened.done():
                self.opened.set_result(npc_id)

    def _on_sold(self, p):
        if len(p) >= 20 and self.sold is not None and not self.sold.done():
            npc, slot, sub, _, _, qty, price = struct.unpack_from("<IhhhhII", p, 0)
            self.sold.set_result((slot, NO_SUB if sub < 0 else sub, qty, price))

    def candidates(self):
        """Bag items we may sell now: in the ledger, and the loot rules would sell them."""
        out = []
        loot = self.c.loot
        for it in self.c.inventory.all_items():
            if it.slot_type != 0 or it.slot < 23 or it.slot > 32 or it.bag_slots:
                continue  # general slots and bags only; never worn gear, never a bag itself
            if it.name not in loot.ledger:
                continue
            action, why = loot.judge(it, {"name": it.name, "item_id": it.id}, selling=True)
            if action == SELL:
                out.append((it, why))
        return out

    async def sell_junk(self, min_items=1):
        """Sell every candidate through the vault merchant.  Returns how many we sold."""
        cands = self.candidates()
        if len(cands) < min_items:
            return 0
        loop = asyncio.get_running_loop()
        self.opened = loop.create_future()
        self.c.combat.say("#vault_merchant")
        try:
            npc_id = await asyncio.wait_for(self.opened, 5)
        except asyncio.TimeoutError:
            log.warning("merchant: the vault merchant did not open")
            return 0
        await asyncio.sleep(1.0)  # let its wares arrive
        sold = 0
        for it, why in cands:
            # never more than we looted: the rest of a stack may be the character's own
            qty = max(1, min(it.stack if it.stack > 1 else 1, self.c.loot.ledger.names.get(it.name, 0)))
            sub = -1 if it.sub == NO_SUB else it.sub
            self.sold = loop.create_future()
            self.c.zone.send("OP_ShopPlayerSell",
                             struct.pack("<IhhhhII", npc_id, it.slot, sub, -1, 0, qty, 0))
            try:
                slot, s_sub, n, price = await asyncio.wait_for(self.sold, 3)
            except asyncio.TimeoutError:
                log.info("merchant: %s did not sell", it.name)
                continue
            if qty >= max(it.stack, 1):
                self.c.inventory.delete((0, it.slot, it.sub), one=False)
            else:
                it.stack -= qty
            self.c.loot.ledger.take(it.name, qty)
            sold += 1
            self.copper += price
            log.info("merchant: sold %s x%d for %s (%s)", it.name, qty, _money(price), why)
            await asyncio.sleep(0.4)
        self.c.zone.send("OP_ShopEnd", struct.pack("<II", npc_id, self.c.me.spawn_id if self.c.me else 0))
        self.sales += sold
        return sold


    async def buy(self, npc_id, want):
        """Buy {item id: count} from the merchant npc we stand by.  Returns {item id: bought}."""
        loop = asyncio.get_running_loop()
        me = self.c.me.spawn_id if self.c.me else 0
        self.wares = {}
        self.opened = loop.create_future()
        self.c.zone.send("OP_ShopRequest", struct.pack("<IIIfii", npc_id, me, 1, 1.0, 0, -1))
        try:
            await asyncio.wait_for(self.opened, 5)
        except asyncio.TimeoutError:
            log.warning("merchant: npc %d did not open its shop", npc_id)
            return {}
        await asyncio.sleep(1.5)  # let its wares arrive
        got = {}
        for item, count in want.items():
            ware = self.wares.get(item)
            if ware is None:
                log.info("merchant: npc %d does not sell item %d", npc_id, item)
                continue
            left = count
            while left > 0:
                # the server cuts a stackable buy to the stack size and echoes what we got;
                # we only buy stackable things here (reagents)
                n = min(left, 20)
                self.bought = loop.create_future()
                self.c.zone.send("OP_ShopPlayerBuy", struct.pack("<8I", npc_id, me, ware.slot, 0, n, 0, 0, 0))
                try:
                    _, qty, price = await asyncio.wait_for(self.bought, 3)
                except asyncio.TimeoutError:
                    log.info("merchant: could not buy %s (no money or no room?)", ware.name)
                    break
                qty = qty or n
                got[item] = got.get(item, 0) + qty
                left -= qty
                log.info("merchant: bought %s x%d for %s", ware.name, qty, _money(price))
                await asyncio.sleep(0.4)
        self.c.zone.send("OP_ShopEnd", struct.pack("<II", npc_id, me))
        return got


def _money(copper):
    p, rest = divmod(copper, 1000)
    return f"{p}p {rest // 100}g {rest // 10 % 10}s {rest % 10}c"
