"""Greater Rifts (quests/thevoida/459000.lua, lua_modules/rift_core.lua).

The party gathers in The Void (thevoida), grouped.  The leader walks to Zebuxoruk and
says "tier N"; the server puts every group member standing in The Void into a new rift
instance and moves them there.  Inside:

  trash              1% progress each (elites 4%); some are champions with affixes
  a pylon            spawns at 25/50/75%: walk into it for a group buff, never attack it
  the Guardian       spawns at 100%: kill it before the 15 minute timer runs out
  Rift_Portal        opens on a clear or a fail: hail it to go back to The Void

Rift NPCs spawn under names themed on the zone (TempName in Rift_Anachronism.lua:
"Gnarled_Treant_Executioner", pylons "Conduit_Pylon", the Guardian "Anachronism_of_..."),
so inside a rift we fight only NPCs whose name ends in an archetype (Vanguard, Evoker,
Dominator, Executioner, Defender: ARCHETYPE_SUFFIX) and the Guardian.  The zone's own
NPCs can still be there (Narratex the Story Teller in Dragonscale) and can't be hurt.

A member who dies (or zones out) gets back in by saying "re-enter" to Zebuxoruk.

The tier is the bot's own choice ("tier": "auto"): start at 1, go one deeper after a
quick clear (under 10 minutes, the speed bonus) or one where nobody in the party fell
under 70% HP (too easy to be worth the time), stay after a slow, hard one, and drop
one after a fail.  A wipe is not a fail: whoever died says "re-enter" and the party finishes;
only the timer running out fails a rift.  A clear with deaths keeps the same tier.
Results go to data/rift_<name>.json.
"""

import asyncio
import json
import logging
import math
import os
import re
import time

log = logging.getLogger("hc.rift")

HUB = "thevoida"
HUB_ZONE_ID = 459         # rift_config.lua hub.zone_id
SOULBINDER = "soulbinder_ilsara"
HUB_WAYPOINT = 80
KEEPER = "zebuxoruk"
TIME_LIMIT = 900          # rift_config.lua time_limit
SPEED_SECONDS = 600       # rift_config.lua reward.speed_seconds
EASY_HP = 70              # nobody under this % HP all rift: go deeper
NOT_MOBS = ["pylon", "rift_portal", "rift_controller"]
RIFT_MOBS = ["_vanguard", "_evoker", "_dominator", "_executioner", "_defender", "anachronism_of_"]
GUARDIAN = "anachronism_of_"


def base_name(s):
    """'#Zebuxoruk000' -> 'zebuxoruk', 'Rift_Portal003' -> 'rift_portal'."""
    return re.sub(r"\d+$", "", s.name.lstrip("#")).lower()


def find(c, base):
    """The nearest live spawn with that base name."""
    best = None
    for s in c.spawns.values():
        if base_name(s) != base or s.spawn_id in c.combat.dead:
            continue
        d = math.dist(c.pos[:2], (s.x, s.y))
        if best is None or d < best[0]:
            best = (d, s)
    return best[1] if best else None


def find_like(c, test):
    """The nearest live spawn whose base name passes test."""
    best = None
    for s in c.spawns.values():
        if s.spawn_id in c.combat.dead or not test(base_name(s)):
            continue
        d = math.dist(c.pos[:2], (s.x, s.y))
        if best is None or d < best[0]:
            best = (d, s)
    return best[1] if best else None


def guardian(c):
    return find_like(c, lambda n: n.startswith(GUARDIAN))


def in_rift(c):
    return any(base_name(s) in ("rift_controller", "rift_portal") for s in c.spawns.values())


class RiftState:
    """What one character's script knows about its rift."""

    def __init__(self):
        self.active = False      # we were put in a rift that hasn't ended yet
        self.tier = 0
        self.entered = 0.0       # when we first zoned in (monotonic)
        self.guardian_seen = False
        self.done = 0            # rifts finished (cleared or failed) by this step
        self.pylons = set()      # pylon spawn ids we walked into
        self.reenter_next = 0.0  # follower: earliest time to say "re-enter" again
        self.min_hp = 100.0      # lowest HP % anyone in the party had this rift
        self.deaths = 0          # party deaths this rift (we went back in each time)
        self.server_deepest = None  # our deepest clear as the server has it (Zebuxoruk tells us)
        self.cleaned = False     # said "close" once at the start of this run
        self.record = None


class Record:
    def __init__(self, c):
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        self.path = os.path.join(here, "data", f"rift_{c.cfg['character']}.json")
        try:
            with open(self.path, encoding="utf-8") as f:
                self.data = json.load(f)
        except (OSError, ValueError):
            self.data = {"deepest": 0, "runs": []}

    def add(self, tier, cleared, seconds, min_hp=None, deaths=0):
        if tier <= 0:
            return  # a rift we never opened (logged in inside an old one): nothing to learn
        run = {"tier": tier, "cleared": cleared, "seconds": round(seconds),
               "at": time.strftime("%Y-%m-%d %H:%M"), "deaths": deaths}
        if min_hp is not None:
            run["min_hp"] = round(min_hp)
        self.data["runs"].append(run)
        self.data["runs"] = self.data["runs"][-50:]
        if cleared:
            self.data["deepest"] = max(self.data.get("deepest", 0), tier)
        try:
            with open(self.path, "w", encoding="utf-8") as f:
                json.dump(self.data, f, indent=1)
        except OSError as e:
            log.warning("rift: could not save %s: %s", self.path, e)

    def next_tier(self):
        runs = self.data.get("runs", [])
        if not runs:
            return 1
        last = runs[-1]
        if not last["cleared"]:
            return max(1, last["tier"] - 1)
        if last.get("deaths"):
            return last["tier"]  # we finished it, but it cost us
        if last["seconds"] < SPEED_SECONDS or last.get("min_hp", 0) >= EASY_HP:
            return min(last["tier"] + 1, self.data.get("deepest", 0) + 1)
        return last["tier"]


async def walk_near(c, w, sp, within=12):
    if math.dist(c.pos[:2], (sp.x, sp.y)) > within:
        await w.walk_to((sp.x, sp.y, sp.z), stop_within=within - 2, max_s=30)


async def speak(c, w, base, text):
    """Walk up to an NPC, target it and say something to it.  False if it isn't here."""
    sp = find(c, base)
    if sp is None:
        return False
    await walk_near(c, w, sp)
    c.combat.target(sp.spawn_id)
    await asyncio.sleep(0.5)
    c.combat.say(text)
    log.info("rift: said %r to %s", text, sp.name)
    return True


async def wait_moved(seconds):
    """Sleep while the server moves us; a zone change cancels the step (and this)."""
    await asyncio.sleep(seconds)


DEEPEST_RE = re.compile(r"Your deepest Fracture: Tier (\d+)")


async def server_deepest(c, w):
    """Ask Zebuxoruk about rifts and read our deepest clear from his answer
    ("Your deepest Fracture: Tier N"; no line at all means none yet)."""
    found = []
    said_none = []

    def hook(text):
        m = DEEPEST_RE.search(text)
        if m:
            found.append(int(m.group(1)))
        elif "Choose how deep you would tear the Fabric" in text:
            said_none.append(True)  # the tier menu came, but no deepest line: no clears yet
    c.zone.text_hooks.append(hook)
    try:
        if not await speak(c, w, KEEPER, "rifts"):
            return None
        for _ in range(10):
            if found or (said_none and _ >= 2):  # the deepest line follows the menu
                break
            await asyncio.sleep(0.5)
    finally:
        c.zone.text_hooks.remove(hook)
    if found:
        return found[0]
    if said_none:
        return 0
    return None  # no answer we could read: unknown, not "none"


def _tier(st, args):
    """"max": the deepest tier we may open; "auto": the bot's pick; or a number."""
    t = args.get("tier", "auto")
    if str(t).isdigit():
        return int(t)
    top = (st.server_deepest or 0) + 1
    if t == "max":
        return top
    if not st.record.data.get("runs"):
        return max(1, st.server_deepest or 0)  # start at our deepest clear, not tier 1
    return min(st.record.next_tier(), max(top, 1))


async def bind_at_hub(c, w):
    """Bind at the Soulbinder in The Void, so a death in a rift brings us back to the hub
    (the Soulbinder casts Bind Affinity on whoever says "bind my soul")."""
    prof = c.profile
    if prof is None or getattr(prof, "bind_zone_id", HUB_ZONE_ID) == HUB_ZONE_ID:
        return
    if await speak(c, w, SOULBINDER, "bind my soul"):
        await asyncio.sleep(8)  # the bind spell's cast
        prof.bind_zone_id = HUB_ZONE_ID
        log.info("rift: bound at the Soulbinder in %s", HUB)


async def _gather(script, c, until, wait_s=180):
    """In the hub: invite the party and wait until everyone is here and grouped."""
    if c.party is None:
        return
    if c.party.guests:
        wait_s = max(wait_s, 1200)  # a real player may need a while to get to The Void
    t0 = time.monotonic()
    said = None
    while time.monotonic() - t0 < wait_s and time.monotonic() < until:
        missing = []
        now = time.monotonic()
        c.party.drop_stale(c)
        by_name = {o.cfg["character"].lower(): o for o in c.party.clients}
        names = (c.party.expected - c.party.skipped) or {o.cfg["character"] for o in c.party.clients}
        for name in sorted(names):
            o = by_name.get(name.lower())
            if o is c:
                continue
            if o is None:
                missing.append(f"{name} (not logged in yet)")
            elif o.me is None or not o.zone_ready or o.zone_name != c.zone_name:
                missing.append(f"{name} (not here)")
            elif not c.group.has(name):
                missing.append(f"{name} (not grouped)")
                if now > script.invited.get(name, 0):
                    script.invited[name] = now + 20
                    c.group.invite(name)
        for name in sorted(c.party.guests):
            if c.spawn_by_name(name) is None:
                missing.append(f"{name} (not in {c.zone_name})")
            elif not c.group.has(name):
                missing.append(f"{name} (not grouped)")
                if now > script.invited.get(name, 0):
                    script.invited[name] = now + 30
                    c.group.invite(name)
        if not missing and not c.party.forming:
            return
        if not missing:
            missing = ["the party to finish logging in"]
        if said != missing:
            said = missing
            log.info("rift: waiting for %s", ", ".join(missing))
        await asyncio.sleep(2)
    log.info("rift: going without %s", ", ".join(said or []))


async def run(script, c, w, args, until):
    """The leader's rift loop.  Returns once `count` rifts are done and we're in the hub."""
    st = script.rift
    if st.record is None:
        st.record = Record(c)
    count = int(args.get("count", 1))
    hub = args.get("hub", HUB)
    await asyncio.sleep(2.5)  # let the zone's spawns arrive
    tries = 0
    while time.monotonic() < until and not c.combat.me_dead:
        if in_rift(c):
            await clear(script, c, w, args, until)
            continue
        if c.zone_name.lower() != hub:
            if st.done >= count and not st.active:
                return
            log.info("rift: going to %s", hub)
            await script._waypoint(c, w, {"id": args.get("waypoint", HUB_WAYPOINT), "to": hub}, until)
            return  # the waypoint zones us (and this step runs again there) or it failed
        if st.done >= count and not st.active:
            log.info("rift: %d rift(s) done", st.done)
            return
        await bind_at_hub(c, w)
        await _gather(script, c, until)
        if st.active:
            await speak(c, w, KEEPER, "re-enter")
            await wait_moved(12)
            log.info("rift: re-enter did nothing; the rift must be over (time ran out)")
            if c.party is None or c.party.leader is c:
                st.record.add(st.tier, False, time.monotonic() - st.entered, st.min_hp, st.deaths)
            st.active = False
            st.done += 1
            continue
        if not st.cleaned:
            # a rift left over from an earlier run (stopped, or everyone died) would block a new one
            st.cleaned = True
            await speak(c, w, KEEPER, "close")
            await asyncio.sleep(3)
        if st.server_deepest is None and not str(args.get("tier", "auto")).isdigit():
            st.server_deepest = await server_deepest(c, w)
            log.info("rift: Zebuxoruk says our deepest clear is tier %s", st.server_deepest)
            if st.server_deepest is None:
                tries += 1
                log.warning("rift: could not read our deepest tier from Zebuxoruk (try %d)", tries)
                if tries >= 3:
                    return
                await asyncio.sleep(5)
                continue
        tier = _tier(st, args)
        st.tier = tier
        await speak(c, w, KEEPER, f"tier {tier}")
        await wait_moved(12)
        tries += 1
        log.info("rift: tier %d did not open (try %d)", tier, tries)
        if tries == 1:
            # most likely an old rift still holds us (a run that was stopped): let it go
            await speak(c, w, KEEPER, "close")
            await asyncio.sleep(3)
        if tries >= 3:
            log.warning("rift: giving up")
            return


def _over(c):
    return find(c, "rift_portal") is not None


async def clear(script, c, w, args, until):
    """Inside a rift: kill everything, take pylons, kill the Guardian, leave by the portal."""
    st = script.rift
    if st.record is None:
        st.record = Record(c)
    if not st.active and st.tier == 0 and str(args.get("tier", "auto")).isdigit() and (c.party is None or c.party.leader is c):
        # we logged in inside a rift this run never opened (an earlier run was stopped in it);
        # a set tier was asked for, so leave through the waypoint and let that rift go
        log.info("rift: logged in inside an old rift; leaving it for tier %s", args["tier"])
        st.tier = -1
        await script._waypoint(c, w, {"id": args.get("waypoint", HUB_WAYPOINT)}, until)
        return
    if not st.active:
        st.active, st.entered, st.guardian_seen, st.min_hp = True, time.monotonic(), False, 100.0
        st.deaths = 0
        log.info("rift: in %s, tier %d", c.zone_name, st.tier)

    st_dead = set()

    async def watch_hp():
        while True:
            party = [c] + (c.party.others(c) if c.party else [])
            st.min_hp = min([st.min_hp] + [o.combat.hp_pct() for o in party if not o.combat.me_dead])
            dead = {id(o) for o in party if o.combat.me_dead}
            st.deaths += len(dead - st_dead)
            st_dead.clear()
            st_dead.update(dead)
            await asyncio.sleep(0.5)
    watcher = asyncio.ensure_future(watch_hp())

    async def between():
        if guardian(c) is not None:
            st.guardian_seen = True
        if _over(c):
            await leave(script, c, w)
            return True
        p = find_like(c, lambda n: n.endswith("pylon"))
        if p is not None and p.spawn_id not in st.pylons and math.dist(c.pos[:2], (p.x, p.y)) < 400:
            st.pylons.add(p.spawn_id)
            log.info("rift: taking %s", p.name)
            await w.walk_to((p.x, p.y, p.z), stop_within=1.5, max_s=30)
            await asyncio.sleep(2)
            return True
        return False

    hunt = {"seconds": TIME_LIMIT + 300, "radius": 100000, "names": RIFT_MOBS, "exclude": NOT_MOBS,
            "guards_ok": True,
            "rest_below": float(args.get("rest_below", 40)), "_between": between, "_stop": lambda: False,
            "_idle": 3}
    try:
        await script._hunt(c, w, hunt, until)
    finally:
        watcher.cancel()


async def leave(script, c, w):
    st = script.rift
    if st.active:
        secs = time.monotonic() - st.entered
        cleared = st.guardian_seen and guardian(c) is None
        log.info("rift: tier %d %s after %.0f s, lowest party HP %.0f%%, %d death(s)", st.tier,
                 "CLEARED" if cleared else "failed (time ran out)", secs, st.min_hp, st.deaths)
        if c.party is None or c.party.leader is c:
            st.record.add(st.tier, cleared, secs, st.min_hp, st.deaths)
            if cleared and st.server_deepest is not None:
                st.server_deepest = max(st.server_deepest, st.tier)
        st.active = False
        st.done += 1
    await speak(c, w, "rift_portal", "hail")
    await wait_moved(15)


async def regroup(script, c, w, lead, args, until):
    """A follower in another zone than the leader: catch up through the hub."""
    hub = args.get("hub", HUB)
    here = c.zone_name.lower()
    if in_rift(c):
        if _over(c):
            await leave(script, c, w)
        else:
            await asyncio.sleep(3)  # the leader died or zoned out; it comes back with "re-enter"
        return
    if here != hub:
        await script._waypoint(c, w, {"id": args.get("waypoint", HUB_WAYPOINT), "to": hub}, until)
        await asyncio.sleep(5)
        return
    await bind_at_hub(c, w)
    if in_rift(lead):
        st = script.rift
        if time.monotonic() < st.reenter_next:
            await asyncio.sleep(2)
            return
        await speak(c, w, KEEPER, "re-enter")
        await wait_moved(12)
        # still here: this rift was opened without us; ask again now and then in case we died out of it
        st.reenter_next = time.monotonic() + 60
        log.info("rift: not part of %s's rift; waiting in %s", lead.cfg["character"], hub)
        return
    await asyncio.sleep(2)  # the leader is on its way here
