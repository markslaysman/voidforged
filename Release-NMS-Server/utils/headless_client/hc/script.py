"""A list of steps for the character to run, kept across zone changes.

Config "steps" is a list; each item is one key -> arguments:

    {"stand": 30}                                   seconds
    {"wander": {"seconds": 120, "radius": 150, "pause": 3}}
    {"goto": [x, y, z]}
    {"zone_line": {}}                               nearest zone line
    {"zone_line": {"at": [x, y, z], "zone_id": 150}}
    {"click_door": {"name": "IT78"}}                or {"id": 147}

Steps that change zone (zone_line, click_door on a teleport door) end the
current zone session; the client re-enters world, zones in and carries on
with the next step.  Phase 3 adds combat steps in the same way.
"""

import asyncio
import logging
import math
import random
import time

log = logging.getLogger("hc.script")


class Zoned(Exception):
    """Raised when the character left the zone; the runner re-zones and continues."""


class Script:
    def __init__(self, steps):
        self.steps = list(steps)
        self.index = 0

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
            self.index += 1  # a step that zones us out still counts as done
            await handler(client, walker, args, until)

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
