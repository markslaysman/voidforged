"""A list of steps for the character to run, kept across zone changes.

Config "steps" is a list; each item is one key -> arguments:

    {"stand": 30}                                   seconds
    {"wander": {"seconds": 120, "radius": 150, "pause": 3}}
    {"goto": [x, y, z]}
    {"zone_line": {}}                               nearest zone line
    {"zone_line": {"at": [x, y, z], "zone_id": 150}}
    {"click_door": {"name": "IT78"}}                or {"id": 147}
    {"memorize": {"1": "Burst of Flame", "2": 288}} gem -> spell name or id
    {"cast": {"spell": "Minor Shielding"}}          from its gem; "target": "self"
    {"say": {"text": "hello", "channel": "say"}}    or "channel": "tell", "to": "Name"
    {"move_item": {"from": [33, -1], "to": [26, -1]}} (slot, bag sub slot or -1); 33 = cursor
    {"click_slot": {"slot": 26, "sub": -1, "spell": 36874}}  click whatever is there
    {"use": {"disc": "Trueshot Discipline"}}        or {"aa": ...} or {"item": "Item Name"}; on us
    {"hunt": {"seconds": 300, "radius": 250, "max_level": 2,
              "names": ["rat", "snake"], "nuke": "Burst of Flame",
              "rest_below": 60}}
    {"assist": {"hub": "thevoida", "waypoint": 80}} follow the party leader, also into rifts
    {"rift": {"count": 1, "tier": "auto"}}          the leader: open rifts with Zebuxoruk and clear them
    {"unequip": {"slot": 13}}                       worn item -> a free bag spot
    {"pet_dismiss": {"class": "magician"}}          send that class's pet away
    {"restock": {}}                                 short on pet reagents: buy them in the Bazaar
                                                    ("stock": {"13073": 25} keeps 25 of an item too)

"assist" and "rift" are kept across zone changes: when the server moves us (into a
rift, out through its portal, to our bind after a death) the same step carries on.

Any step with a "zone" key only runs in that zone, e.g.
    {"click_door": {"name": "IT78", "zone": "bazaar"}}

Steps that change zone (zone_line, click_door on a teleport door) end the
current zone session; the client re-enters world, zones in and carries on
with the next step.  Phase 3 adds combat steps in the same way.
"""

import asyncio
import logging
import math
import random
import struct
import time

from .combat import current_attacker, face, pick_mob
from .gear import slot_name
from . import rift as riftlib
from . import pets as pets_mod

log = logging.getLogger("hc.script")


class Zoned(Exception):
    """Raised when the character left the zone; the runner re-zones and continues."""


STICKY = {"assist", "rift", "restock"}

# Pet reagents (Bone Chips, Malachite, Tiny Dagger): a Bazaar merchant sells them all.
# The Bazaar waypoint is often locked, so we go by the Plane of Knowledge (waypoint 71) and its
# Bazaar door (FACADE, the one near 1445, 340).
REAGENT_SHOP = {"zone": "bazaar", "npc": "Katha_Firespinner",
                "via": "poknowledge", "waypoint": 71, "door": "FACADE", "door_at": [1445, 340]}


class Script:
    def __init__(self, steps):
        self.steps = list(steps)
        self.index = 0
        self.gear_checked = None  # inventory version we last looked for upgrades in
        self.gear_warned = set()
        self.gear_tried = set()   # (item id, slot): try each swap once, in case the server refuses it
        self.invited = {}         # name -> time we may invite them again
        self.sell_next = 0.0      # earliest time we try the vault merchant again
        self.waiting_for = {}     # name -> what we last said we wait for
        self.rift = riftlib.RiftState()

    @property
    def done(self):
        return self.index >= len(self.steps)

    async def run(self, client, walker, until):
        while not self.done and time.monotonic() < until:
            step = self.steps[self.index]
            (kind, args), = step.items()
            log.info("step %d/%d: %s %s", self.index + 1, len(self.steps), kind, args)
            handler = getattr(self, "_" + kind, None)
            if handler is None:
                raise ValueError(f"unknown step {kind!r}")
            sticky = kind in STICKY
            if not sticky:
                self.index += 1  # a step that zones us out still counts as done
            if isinstance(args, dict) and args.get("zone") and args["zone"].lower() != client.zone_name.lower():
                log.info("step skipped: only runs in %s (we are in %s)", args["zone"], client.zone_name)
                if sticky:
                    self.index += 1
                continue
            await handler(client, walker, args, until)
            if sticky and client.combat.me_dead:
                return  # died: the step runs again after we respawn at our bind
            if sticky:
                self.index += 1  # only once it returns: cut short by a zone change, it runs again

    # ------------------------------------------------------------ steps
    async def _stand(self, c, w, seconds, until):
        await asyncio.sleep(max(0.0, min(float(seconds), until - time.monotonic())))

    async def _wander(self, c, w, args, until):
        args = args or {}
        end = min(until, time.monotonic() + float(args.get("seconds", 60)))
        rng = random.Random(args.get("seed"))
        await w.wander((c.pos[0], c.pos[1]), float(args.get("radius", 150)),
                       float(args.get("pause", 3)), rng, end)

    async def _goto(self, c, w, xyz, until):
        ok = await w.walk_to(tuple(xyz))
        log.info("goto %s: %s", xyz, "arrived" if ok else "did not arrive")

    async def _zone_line(self, c, w, args, until):
        args = args or {}
        if "at" in args:
            target = tuple(args["at"])
        else:
            lines = w.nav.zone_lines(c.pos)
            if not lines:
                raise RuntimeError("no zone lines known in this zone (no water map?)")
            target = lines[0]
        log.info("zone line at (%.1f, %.1f, %.1f)", *target)
        await w.walk_to(target)
        # step a little further into the region, as a player running through would
        await c.request_zone_change(int(args.get("zone_id", 0)))
        raise Zoned()

    async def _click_door(self, c, w, args, until):
        door = c.find_door(args.get("name"), args.get("id"))
        if door is None:
            raise RuntimeError(f"door {args} not in this zone")
        log.info("door %d %s at (%.1f, %.1f, %.1f) opentype %d", door["id"], door["name"],
                 door["x"], door["y"], door["z"], door["opentype"])
        if math.dist(c.pos[:2], (door["x"], door["y"])) > 12:
            await w.walk_to((door["x"], door["y"], door["z"]), stop_within=8)
        zoned = await c.click_door(door["id"])
        if zoned:
            raise Zoned()

    # ------------------------------------------------------------ phase 3
    async def _memorize(self, c, w, args, until):
        for gem, spell in args.items():
            if gem.startswith("_"):
                continue
            sid = c.spell_id(spell)
            if sid is None:
                log.warning("memorize: %r is not in the spell book", spell)
                continue
            c.combat.memorize(int(gem), sid)
            log.info("memorize: gem %s = %s (%d)", gem, c.spells.name(sid), sid)
            c.gems[int(gem)] = sid
            await asyncio.sleep(1.0)
        # memorising takes a few seconds per spell on the client; the server
        # refuses casts from a gem that is still refreshing
        await asyncio.sleep(float(args.get("_wait", 6)) if isinstance(args, dict) else 6)

    async def _cast(self, c, w, args, until):
        sid = c.spell_id(args["spell"])
        gem = c.gem_of(sid)
        if gem is None:
            log.warning("cast: %s is not memorised", args["spell"])
            return
        tid = c.me.spawn_id if args.get("target") == "self" else c.combat.target_id
        res = await c.combat.cast(gem, sid, tid)
        log.info("cast: %s -> %s", c.spells.name(sid), res)

    async def _use(self, c, w, args, until):
        """Fire one discipline or AA on ourselves (for testing)."""
        kind = "disc" if "disc" in args else "item" if "item" in args else "aa"
        rule = {"spell": args[kind], "kind": kind, "target": "F: Myself", "when": "always"}
        if c.brain is None:
            log.warning("use: no brain (no Triune loadout)")
            return
        await asyncio.sleep(2)  # the disc list arrives just after zoning in
        key, sid = c.brain._resolve(rule)
        if key is None:
            log.warning("use: %s %s is not one we have", kind, args[kind])
            return
        await self._brain_cast(c, None, (key, sid, c.me.spawn_id, rule))
        buffs = c.combat.current_buffs()
        await asyncio.sleep(3)
        log.info("use: %s is %s on us", c.spells.name(sid),
                 "now" if c.combat.has_buff_from(sid) else "not")

    async def _move_item(self, c, w, args, until):
        frm, to = tuple(args["from"]), tuple(args["to"])
        c.combat.move_item(frm, to, int(args.get("count", 0)))
        log.info("move_item: %s -> %s", frm, to)
        await asyncio.sleep(float(args.get("_wait", 1.5)))

    async def _click_slot(self, c, w, args, until):
        res = await c.combat.click(int(args["slot"]), int(args.get("sub", -1)), int(args["spell"]), c.me.spawn_id)
        log.info("click_slot: %s/%s %s -> %s", args["slot"], args.get("sub", -1), c.spells.name(int(args["spell"])), res)
        await asyncio.sleep(float(args.get("_wait", 7)))

    async def _waypoint(self, c, w, args, until):
        """Teleport through the NMS waypoint map (OP_WaypointRequest, 7 bytes packed: int32 id, then the
        expedition / group / auto-confirm flags).  Only waypoints the account has unlocked
        work; the server moves us like a portal, which ends this step."""
        wid = int(args["id"])
        if args.get("to") and args["to"].lower() == c.zone_name.lower():
            log.info("waypoint: already in %s", c.zone_name)
            return
        # a request sent before the zone counts us as connected is dropped, so settle first
        for _ in range(40):
            if c.zone_ready:
                break
            await asyncio.sleep(0.25)
        await asyncio.sleep(3)
        for attempt in (1, 2):
            c.zone.send("OP_WaypointRequest", struct.pack("<iBBB", wid, 0, 0, 1))
            log.info("waypoint: asked for waypoint %d (try %d)", wid, attempt)
            await asyncio.sleep(float(args.get("_wait", 10)))
        log.info("waypoint: still in %s; the waypoint may be locked", c.zone_name)

    async def _restock(self, c, w, args, until):
        """Buy the pet reagents we are short of.  Nothing short: the step just ends.  Else we
        take the waypoint to the shop's zone (the step runs again there), walk to the
        merchant and buy; the next step takes us on."""
        args = args or {}
        shop = {**REAGENT_SHOP, **{k: v for k, v in args.items() if k in REAGENT_SHOP}}
        for _ in range(60):  # the shopping list needs our profile and bags
            if c.profile is not None and c.inventory.items and c.zone_ready:
                break
            await asyncio.sleep(0.25)
        want = c.pets.reagents_wanted()
        have = c.pets._have() or {}
        for item, total in (args.get("stock") or {}).items():  # {"13073": 25}: keep 25 of these
            short = int(total) - have.get(int(item), 0)
            if short > 0:
                want[int(item)] = max(want.get(int(item), 0), short)
        if not want:
            log.info("restock: nothing short")
            return
        if c.zone_name.lower() == shop["via"]:
            ax, ay = shop["door_at"]
            doors = [d for d in c.doors.values() if d["name"].lower() == shop["door"].lower()]
            door = min(doors, key=lambda d: (d["x"] - ax) ** 2 + (d["y"] - ay) ** 2, default=None)
            if door is None:
                log.info("restock: no %s door in %s", shop["door"], c.zone_name)
                return
            log.info("restock: through the %s door to %s", shop["door"], shop["zone"])
            await self._click_door(c, w, {"id": door["id"]}, until)  # zones us: the step runs again
            return
        if c.zone_name.lower() != shop["zone"]:
            log.info("restock: short of %s; off to %s by %s", want, shop["zone"], shop["via"])
            await self._waypoint(c, w, {"id": shop["waypoint"], "to": shop["via"]}, until)
            return
        npc = next((s for s in c.spawns.values() if s.npc and s.name.startswith(shop["npc"])), None)
        if npc is None:
            log.info("restock: %s is not here", shop["npc"])
            return
        await w.walk_to((npc.x, npc.y, npc.z), stop_within=8)
        got = await c.merchant.buy(npc.spawn_id, want)
        log.info("restock: bought %s", got or "nothing")
        if got:
            c.pets.restocked()

    async def _unequip(self, c, w, args, until):
        """Take a worn item off into a free bag spot: {"slot": 13}."""
        slot = int(args["slot"])
        it = c.inventory.worn().get(slot)
        spot = c.loot.free_spot()
        if it is None or spot is None:
            log.info("unequip: nothing in slot %d or no room", slot)
            return
        c.combat.move_item((slot, -1), spot)
        log.info("unequip: %s from slot %d to %s", it.name, slot, spot)
        await asyncio.sleep(1.0)

    async def _pet_dismiss(self, c, w, args, until):
        """Send away our pet of one class: {"class": "magician"}."""
        want = str(args.get("class", "")).lower()
        for _ in range(40):  # pets show up a little after zone-in
            pets = [p for p in c.pets.pets()
                    if pets_mod.CLASS_NAMES.get(c.pets.origin.get(p.spawn_id), "").lower() == want]
            if pets:
                c.pets.dismiss(pets[0])
                await asyncio.sleep(2.0)
                return
            await asyncio.sleep(0.5)
        log.info("pet_dismiss: no %s pet out", want)

    async def _sell(self, c, w, args, until):
        """Sell looted junk through the vault merchant now."""
        n = await c.merchant.sell_junk()
        log.info("sell: sold %d item(s)", n)

    async def _say(self, c, w, args, until):
        c.combat.say(args["text"], args.get("channel", "say"), args.get("to", ""))

    async def _hunt(self, c, w, args, until):
        """Find, pull and kill mobs near here until time runs out."""
        cb = c.combat
        end = min(until, time.monotonic() + float(args.get("seconds", 300)))
        # let the zone-in settle: the server's position fix, our buffs, the disc list
        await asyncio.sleep(2.5)
        center = tuple(c.pos)
        radius = float(args.get("radius", 250))
        max_level = int(args.get("max_level", (c.profile.level if c.profile else 1) + 1))
        names = args.get("names")
        nuke = c.spell_id(args["nuke"]) if args.get("nuke") else None
        rest_below = float(args.get("rest_below", 60))
        give_up = set()
        pets = [s.name for s in c.spawns.values() if s.npc and (s.pet_owner or s.temp_pet)]
        log.info("hunt: %d pets in zone left alone%s", len(pets), f" ({', '.join(pets[:5])})" if pets else "")
        stop = args.get("_stop")        # rift: a callable, True when the hunt is over
        between = args.get("_between")  # rift: a coroutine for between pulls, True if it did something
        while time.monotonic() < end and not cb.me_dead:
            if stop and stop():
                break
            if between and not current_attacker(c) and await between():
                continue
            if (cb.hp_pct() < rest_below or (nuke and cb.mana_pct() < 30)) and not current_attacker(c):
                await self._rest(c, end)
                continue
            if not current_attacker(c) and await self._downtime(c):
                continue
            if c.party and not current_attacker(c) and await self._party_wait(c, rest_below):
                continue
            mob = current_attacker(c) or pick_mob(c, center, radius, max_level, names, give_up,
                                                  args.get("exclude", ()), bool(args.get("guards_ok")))
            if mob is None:
                log.info("hunt: nothing to fight within %.0f; waiting", radius)
                await asyncio.sleep(float(args.get("_idle", 10)))
                continue
            log.info("hunt: %s (lvl %d) at %.0f units", mob.name, mob.level, math.dist(c.pos[:2], (mob.x, mob.y)))
            if c.party:
                c.party.target = mob
            try:
                won = await self._fight(c, w, mob, nuke, until)  # finish a fight past the hunt's end
            finally:
                if c.party:
                    c.party.target = None
            if not won:
                give_up.add(mob.spawn_id)
        await self._loot_and_gear(c)
        lt = c.loot
        log.info("hunt: done, %d kills, %d damage dealt, hp %.0f%%; loot kept %d, sold %d, left %d",
                 cb.kills, cb.damage_done, cb.hp_pct(), lt.kept, lt.sold, lt.left)

    async def _rift(self, c, w, args, until):
        """Party leader: open rifts with Zebuxoruk and clear them (hc/rift.py)."""
        await riftlib.run(self, c, w, args or {}, until)

    async def _downtime(self, c):
        """Out-of-combat chores: loot, gear, the spell bar, buffs and heals.  True if
        we did something (so the caller looks around again before moving on)."""
        if await self._loot_and_gear(c):
            return True
        if not c.brain:
            return False
        # pet work first, all of it: it borrows a gem, and putting the bar back between
        # each pet cast would mean a 7 second memorise every time
        chore = c.pets.chore()
        if chore and chore[0] == "assist":
            c.pets.assist_on(chore[1])
            await asyncio.sleep(1.0)
            return True
        if chore and chore[0] == "dismiss":
            c.pets.dismiss(chore[1])
            await asyncio.sleep(2.0)
            return True
        if chore:
            await self._pet_cast(c, *chore[1:])
            return True
        change = None if c.pets.busy() else c.brain.bar.next_change()
        if change:
            gem, sid, why = change
            c.combat.memorize(gem, sid)
            c.brain.bar.applied(gem, sid, why)
            await asyncio.sleep(0.5 if c.brain.sets else 1.0)
            if c.brain.sets:
                c.brain.bar.next_check = 0.0  # loading a set: the next gem right away
            return True
        # set buffs from the borrowed gem, once the damage bar is in
        buff = c.brain.next_borrowed_buff()
        if buff:
            sid, tid, _ = buff
            await self._pet_cast(c, sid, tid, "set buff")
            return True
        pick = c.brain.next_cast(None, in_combat=False)
        if pick:
            await self._brain_cast(c, None, pick)
            return True
        rank = None if c.cfg.get("companion") else c.aas.next_buy()  # the owner picks AAs
        if rank is not None:
            c.aas.buy(rank)
            await asyncio.sleep(1.0)
            return True
        return False

    async def _pet_cast(self, c, sid, tid, why):
        """Summon or buff the pet, memorising the spell into a spare gem if needed."""
        gem = c.gem_of(sid)
        if gem is None:
            gem = c.brain.bar.spare_gem()
            log.info("pet: memorising %s into gem %d (%s)", c.spells.name(sid), gem, why)
            c.combat.memorize(gem, sid)
            c.gems[gem] = sid
            c.brain.warned.discard(c.spells.name(sid).lower())
            await asyncio.sleep(0.6)  # the server lets us cast right away (spellbar.MEM_SECONDS)
        # a pet power focus only counts while the pet is made: wear it for the summon only
        swap = c.pets.focus_for_summon(c.gear()) if sid in c.pets.table else None
        if swap:
            it, slot = swap
            back = (it.slot, -1 if it.sub == 0xFFFF else it.sub)
            cur = c.inventory.worn().get(slot)
            log.info("pet: wearing %s in slot %d for the summon (%s goes to the bag)",
                     it.name, slot, cur.name if cur else "nothing")
            c.combat.move_item(back, (slot, -1))
            await asyncio.sleep(1.0)
        try:
            res = await c.combat.cast(gem, sid, tid)
        finally:
            if swap:
                c.combat.move_item((slot, -1), back)  # the swap puts the combat item back
                log.info("pet: %s back in the bag", it.name)
        c.brain.cast_done(gem, sid, res, tid if why == "set buff" else None)
        if why != "set buff":
            c.pets.cast_done(sid, res, tid)
        log.info("pet: %s (%s) -> %s", c.spells.name(sid), why, res)

    async def _party_wait(self, c, rest_below):
        """The leader, between pulls: invite missing members, and wait for anyone far
        behind or low on HP or mana.  True while we are waiting."""
        now = time.monotonic()
        c.party.drop_stale(c)
        for o in c.party.others(c):
            name = o.cfg["character"]
            if not c.group.has(name) and now > self.invited.get(name, 0):
                self.invited[name] = now + 30
                c.group.invite(name)
        for name in c.party.guests:  # real players along with us (run.py --invite), wherever we are
            if not c.group.has(name) and c.spawn_by_name(name) is not None and now > self.invited.get(name, 0):
                self.invited[name] = now + 30
                c.group.invite(name)
        for o in c.party.others(c):
            name = o.cfg["character"]
            d = math.dist(c.pos[:2], o.pos[:2])
            why = None
            if d > 60:
                why = f"{d:.0f} units behind"
            elif o.combat.hp_pct() < rest_below:
                why = f"at {o.combat.hp_pct():.0f}% HP"
            elif o.combat.max_mana and o.combat.mana_pct() < 30:
                why = f"at {o.combat.mana_pct():.0f}% mana"
            if why:
                if self.waiting_for.get(name) != why.split()[-1]:
                    self.waiting_for[name] = why.split()[-1]
                    log.info("hunt: waiting for %s (%s)", name, why)
                await asyncio.sleep(1.5)
                return True
            self.waiting_for.pop(name, None)
        return False

    async def _assist(self, c, w, args, until):
        """Follow the party leader, fight what it fights, heal and buff the party."""
        args = args or {}
        cb = c.combat
        end = min(until, time.monotonic() + float(args.get("seconds", 10 ** 9)))
        rest_below = float(args.get("rest_below", 50))
        engage = float(args.get("engage_within", 40))  # how near the leader the mob must be
        await asyncio.sleep(2.5)
        if c.party is None:
            log.warning("assist: not in a party")
            return
        alone_since = None
        gone_since = None  # (a companion) when the owner was last seen leaving this zone

        def fight_here(lead):
            """Something we would assist on right now (the same test as below)."""
            if current_attacker(c) is not None:
                return True
            t = c.party.target
            if t is None or t.spawn_id not in c.spawns or t.spawn_id in cb.dead:
                return False
            m = c.spawns[t.spawn_id]
            return math.dist(lead.pos[:2], (m.x, m.y)) < engage
        while time.monotonic() < end and not cb.me_dead:
            lead = c.party.leader
            if c.cfg.get("companion"):
                # the owner gone (logged out, or ungrouped us) for a while: camp out
                with_us = lead.me is not None or c.group.has(lead.cfg["character"])
                alone_since = None if with_us else (alone_since or time.monotonic())
                if alone_since and time.monotonic() - alone_since > float(args.get("alone_s", 300)):
                    log.info("assist: %s is gone; camping out", lead.cfg["character"])
                    c.cfg["owner_gone"] = True  # run.py exits 3: the launcher sends us home
                    from .client import STOP
                    STOP.set()
                    return
            if lead is not None and lead.me is not None and lead.zone_name != c.zone_name and args.get("hub"):
                await riftlib.regroup(self, c, w, lead, args, until)
                continue
            if lead is None or lead.me is None or lead.zone_name != c.zone_name:
                if c.cfg.get("companion") and riftlib.find(c, "rift_portal") is not None:
                    # the owner left the rift (won or lost: the portal is up): follow them out the
                    # way a player does, by hailing the portal (the server plugin's move is the backup)
                    gone_since = gone_since or time.monotonic()
                    if time.monotonic() - gone_since >= 3:
                        log.info("assist: %s left the rift; hailing the portal", lead.cfg["character"])
                        if await riftlib.speak(c, w, "rift_portal", "hail"):
                            await riftlib.wait_moved(15)
                        gone_since = None
                await asyncio.sleep(2)
                continue
            gone_since = None
            mob = current_attacker(c)
            t = c.party.target
            if mob is None and t is not None and t.spawn_id in c.spawns and t.spawn_id not in cb.dead:
                m = c.spawns[t.spawn_id]
                if math.dist(lead.pos[:2], (m.x, m.y)) < engage:
                    mob = m
            if mob is not None:
                log.info("assist: %s on %s", lead.cfg["character"], mob.name)
                sid = mob.spawn_id

                def wanted():
                    # stop once the leader has moved on to another mob, unless this one is on us
                    t = c.party.target
                    return (t is None or t.spawn_id == sid
                            or time.monotonic() - cb.attackers.get(sid, 0) < 12)
                await self._fight(c, w, mob, None, end, wanted)
                continue
            if not c.cfg.get("companion") and (cb.hp_pct() < rest_below or (cb.max_mana and cb.mana_pct() < 30)):
                # (a companion never sits: it stays on its owner and heals itself while standing)
                await self._rest(c, end)
                continue
            if await self._downtime(c):
                continue
            d = math.dist(c.pos[:2], lead.pos[:2])
            if d > float(args.get("follow", 20)):
                # far off, keep to one route for a while: replanning every few seconds
                # can flip between two routes of about the same length and get nowhere
                # (stop the moment a fight starts: the owner hit something, or something hit us)
                here = tuple(c.pos)
                await w.walk_to(tuple(lead.pos), stop_within=10, max_s=3.0 if d < 150 else 20.0,
                                interrupt=lambda: fight_here(lead))
                if math.dist(here[:2], c.pos[:2]) < 1:
                    await asyncio.sleep(0.5)  # got nowhere: never retry at once (it starves the connection)
                continue
            await asyncio.sleep(0.5)

    async def _loot_and_gear(self, c):
        """Answer loot offers, then wear one upgrade from the bags.  True if we did something."""
        if c.cfg.get("companion"):
            return False  # a companion's owner makes every loot and gear call
        did = await c.loot.decide_pending() > 0
        # bags getting full: sell what we looted that the rules call junk
        low_on_room = c.loot.free_space() <= int(c.cfg.get("sell_when_free", 6))
        if low_on_room and not c.combat.casting and time.monotonic() > self.sell_next:
            self.sell_next = time.monotonic() + 120
            if await c.merchant.sell_junk() > 0:
                return True
        gear = c.gear()
        if gear is None or c.combat.casting or c.inventory.get(0, 33) is not None:
            return did
        if c.inventory.version == self.gear_checked:
            return did
        for g, it, slot in gear.upgrades(c.inventory):
            if (it.id, slot) in self.gear_tried:
                continue
            if gear.binds(it):
                if it.id not in self.gear_warned:
                    self.gear_warned.add(it.id)
                    log.info("gear: %s would be +%.0f in %s but wearing it attunes it; left in the bag",
                             it.name, g, slot_name(slot))
                continue
            cur = c.inventory.worn().get(slot)
            log.info("gear: wearing %s in %s (+%.0f over %s)", it.name, slot_name(slot), g,
                     cur.name if cur else "nothing")
            self.gear_tried.add((it.id, slot))
            c.combat.move_item((it.slot, -1 if it.sub == 0xFFFF else it.sub), (slot, -1))
            await asyncio.sleep(1.0)
            return True
        self.gear_checked = c.inventory.version
        return did

    async def _fight(self, c, w, mob, nuke, end, wanted=None):
        cb = c.combat
        sid = mob.spawn_id
        cb.target(sid)
        if c.brain:
            c.brain.new_fight(mob)
        started = time.monotonic()
        last_nuke = 0.0
        attacking = False
        stuck = 0
        close_tries = 0
        chase_until = time.monotonic() + math.dist(c.pos[:2], (mob.x, mob.y)) / max(w.speed, 1) * 1.5 + 20
        while time.monotonic() < end and not cb.me_dead:
            if sid in cb.dead or sid not in c.spawns:
                if attacking:
                    cb.attack(False)
                log.info("fight: %s is dead after %.0f s", mob.name, time.monotonic() - started)
                return True
            if time.monotonic() - started > 120:
                log.info("fight: giving up on %s", mob.name)
                break
            if wanted is not None and not wanted():
                log.info("fight: leaving %s, the leader moved on", mob.name)
                break
            if attacking and time.monotonic() - started > 15 and cb.mob_hp.get(sid, 100) >= 100 and (
                    time.monotonic() - cb.hurt.get(sid, 0) > 15):
                # 15 s in melee and no hit from anyone has landed: it can't be hurt (a quest NPC).
                # (HP alone is not enough: a deep-tier mob can stay at 100% for a long time)
                log.info("fight: %s takes no damage; leaving it", mob.name)
                break
            d = math.dist(c.pos[:2], (mob.x, mob.y))
            if c.brain:
                pick = c.brain.next_cast(mob, chasing=d > 15)
                if pick:
                    await self._brain_cast(c, mob, pick)
                    continue
            if nuke and c.gem_of(nuke) and d < c.spells.num(nuke, "range", 200) * 0.9 \
                    and time.monotonic() - last_nuke > c.spells.num(nuke, "recast_time", 1500) / 1000 + 0.5 \
                    and cb.mana >= c.spells.num(nuke, "mana", 0):
                face(c, mob)
                res = await cb.cast(c.gem_of(nuke), nuke, sid)
                last_nuke = time.monotonic()
                log.info("fight: %s -> %s (mob %.0f%%)", c.spells.name(nuke), res, cb.mob_hp.get(sid, 100))
                continue
            if d > 6 and not (d < 15 and close_tries >= 2):
                if time.monotonic() > chase_until:
                    log.info("fight: %s keeps moving away; leaving it", mob.name)
                    break
                # close in; walk_to follows the whole path, then we look again
                before = d
                # head for where it will be, and look again every 2 s
                lead = min(d / max(w.speed, 1), 4.0)
                goal = mob.predict(lead)
                if math.dist(c.pos[:2], goal[:2]) < 4:
                    # we're where we thought it would be: its last update is old,
                    # so go for where it was last seen instead
                    goal = (mob.x, mob.y, mob.z)
                    close_tries += 1
                here = tuple(c.pos)
                await w.walk_to(goal, stop_within=4, max_s=2.0)
                await asyncio.sleep(0.05)
                if math.dist(here[:2], c.pos[:2]) < 1:
                    # nothing to walk: wait for a fresh position (or melee from here)
                    await asyncio.sleep(0.5)
                    continue
                if before > 12 and math.dist(c.pos[:2], (mob.x, mob.y)) > before - 2:
                    stuck += 1
                    if stuck >= 6:
                        log.info("fight: cannot reach %s", mob.name)
                        break
                else:
                    stuck = 0
                started = time.monotonic()  # the give-up clock runs once we are there
                continue
            chase_until = time.monotonic() + 30
            face(c, mob)
            if not attacking:
                cb.attack(True)
                attacking = True
            await asyncio.sleep(0.5)
        if attacking:
            cb.attack(False)
        return False

    async def _brain_cast(self, c, mob, pick):
        gem, sid, tid, rule = pick
        cb = c.combat
        if mob is not None and tid == mob.spawn_id:
            face(c, mob)
        if isinstance(gem, int):
            res = await cb.cast(gem, sid, tid)
            how = f"gem {gem}"
        elif gem[0] == "item":
            res = await cb.click(gem[1], gem[2], sid, tid)
            how = "item"
        elif gem[0] == "disc":
            res = await cb.disc(sid, tid)
            how = "disc"
        else:
            res = await cb.use_aa(gem[1], sid, tid)
            how = "AA"
        c.brain.cast_done(gem, sid, res, tid)
        on = ""
        if tid not in (c.me.spawn_id, getattr(mob, "spawn_id", None)):
            on = f" on {getattr(c.spawns.get(tid), 'name', tid)}"
        log.info("brain: %s%s (%s, %s, %s %s) -> %s%s", c.spells.name(sid), on, how, rule.get("target"),
                 rule.get("when"), rule.get("pct"), res,
                 f" (mob {cb.mob_hp.get(mob.spawn_id, 100):.0f}%)" if mob is not None else "")

    async def _rest(self, c, end):
        cb = c.combat
        log.info("rest: hp %.0f%%, mana %.0f%%; sitting", cb.hp_pct(), cb.mana_pct())
        cb.sit(True)
        t0 = time.monotonic()
        while time.monotonic() < end and time.monotonic() - t0 < 180:
            if cb.hp_pct() >= 95 and cb.mana_pct() >= 95:
                break
            if cb.last_hit > t0:
                log.info("rest: something is hitting us")
                break
            if c.cfg.get("companion") and cb.hp_pct() >= 30 and c.party is not None:
                t = c.party.target  # the owner is fighting: a companion joins in, not sits it out
                if t is not None and t.spawn_id not in cb.dead:
                    log.info("rest: %s is fighting %s; getting up", c.party.leader.cfg["character"], t.name)
                    break
            await asyncio.sleep(0.5)
        cb.sit(False)
        log.info("rest: up after %.0f s, hp %.0f%%, mana %.0f%%", time.monotonic() - t0, cb.hp_pct(), cb.mana_pct())
