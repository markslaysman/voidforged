"""Walking: navmesh paths turned into a stream of OP_ClientUpdate packets.

Speed and heading follow the server:
  * zone/mob.cpp: base_runspeed = runspeed * 40 (the spawn's float runspeed).
  * zone/mob_movement_manager.cpp: NPCs move frame_time * speed * 0.4 * 1.45
    units per second, so a runspeed of 0.7 is about 16 units/s.  A player's
    client moves about 1 unit/s per point of the server's run speed (measured
    2026-12-03: a bard with songs at run speed ~67 moved 61-75 units/s), so we
    use that ("speed_factor" in the config, default 1.0; 0.58 was the NPC rate).
    The warp check (cheat_manager.cpp) allows about 10x that.
  * zone/position.cpp: heading 0 = +y (north), 90 deg = +x; EQ float heading
    is degrees * 511.5 / 360, and the packet carries it * 4 (FloatToEQ12).
"""

import asyncio
import logging
import math
import os
import struct

from .navmesh import NavMesh
from .watermap import WaterMap

log = logging.getLogger("hc.move")

TICK_S = 0.25


def heading_to(x1, y1, x2, y2):
    """EQ float heading (0..512) from (x1, y1) facing (x2, y2)."""
    deg = math.degrees(math.atan2(x2 - x1, y2 - y1)) % 360.0
    return deg * 511.5 / 360.0


def eq12(heading):
    return int((heading + 2048.0) * 4.0) % 2048


def find_navmesh(maps_dir, zone, pos):
    """The zone's nav file that actually covers pos.

    A zone can have several geometry versions (zone.nav, zone_v0.nav, ...);
    pick the first whose navmesh has ground right under us.
    """
    nav_dir = os.path.join(maps_dir, "nav")
    names = [f"{zone}.nav"] + [f"{zone}_v{i}.nav" for i in range(10)]
    nm = _find_navmesh(maps_dir, nav_dir, names, pos, strict=True)
    if nm is None:
        # off the mesh (a ledge, a roof, deep water): take the main mesh and walk back onto it
        nm = _find_navmesh(maps_dir, nav_dir, names, pos, strict=False)
    return nm


_MESHES = {}      # path -> NavMesh, shared by the clients in one process (read-only once built)
MESHES_KEPT = 4  # the hub and a few rift zones; a big zone's mesh is tens of MB in memory


def _load_mesh(path):
    nm = _MESHES.pop(path, None)
    if nm is None:
        nm = NavMesh(path)
        nm._water_tagged = False
    _MESHES[path] = nm  # most recently used last
    while len(_MESHES) > MESHES_KEPT:
        _MESHES.pop(next(iter(_MESHES)))
    return nm


def _find_navmesh(maps_dir, nav_dir, names, pos, strict):
    for name in names:
        path = os.path.join(nav_dir, name)
        if not os.path.exists(path):
            continue
        try:
            nm = _load_mesh(path)
        except Exception as e:
            log.warning("could not read %s: %s", path, e)
            continue
        gz = nm.ground_z(pos[0], pos[1], pos[2])
        if not strict or (gz is not None and abs(gz - pos[2]) < 15):
            log.info("navmesh %s (%d polygons) %s", name, len(nm.polys),
                     "covers our position" if strict else "does not cover us; using it anyway")
            wtr = os.path.join(maps_dir, "water", name[:-4] + ".wtr")
            if nm._water_tagged:
                pass  # another client already tagged this shared mesh
            elif os.path.exists(wtr):
                nm._water_tagged = True
                try:
                    counts = nm.tag_regions(WaterMap(wtr))
                    log.info("water map %s: polygons tagged %s", os.path.basename(wtr), counts or "none")
                except Exception as e:
                    log.warning("could not read %s: %s", wtr, e)
            else:
                log.info("no water map %s; liquids and zone lines unknown", wtr)
            return nm
        if strict:
            log.info("navmesh %s does not cover (%.1f, %.1f, %.1f)", name, *pos)
    return None


SE_MOVEMENT_SPEED = 3
SE_INCREASE_RUN_SPEED_CAP = 290


def _buff_effects(c):
    data = getattr(getattr(c, "brain", None), "stacking", None)
    data = getattr(data, "d", None)
    if data is None:
        return []
    out = []
    for sid in set(c.combat.buffs.values()):
        out.extend(data.effects(sid))
    return out


LEVEL_FORMULAS = {101: 0.5, 102: 1, 103: 2, 104: 3, 105: 4, 109: 0.25}  # spell_effects.cpp CalcSpellEffectValue_formula


def effect_value(base, max_, formula, level):
    """The common level formulas (base + level * k), capped at max; others: base."""
    k = LEVEL_FORMULAS.get(formula)
    if k is None:
        return base
    sign = -1 if base < 0 else 1
    v = sign * (abs(base) + int(level * k))
    if max_:
        v = min(v, max_) if v > 0 else max(v, -abs(max_))
    return v


def run_speed_bonus(c):
    """The best run speed % among our buffs (the server takes the best, not a sum);
    a snare (negative) wins over everything."""
    level = c.profile.level if getattr(c, "profile", None) else 65  # caster level unknown: ours
    vals = [effect_value(base, max_, formula, level)
            for spa, base, _, max_, formula in _buff_effects(c) if spa == SE_MOVEMENT_SPEED]
    neg = [v for v in vals if v < 0]
    if neg:
        return max(sum(neg), -85)
    return max(vals, default=0)


def run_cap_raise(c):
    return sum(base for spa, base, *_ in _buff_effects(c) if spa == SE_INCREASE_RUN_SPEED_CAP and base > 0)


class Walker:
    def __init__(self, client, navmesh: NavMesh):
        self.c = client
        self.nav = navmesh
        me = client.me
        factor = float(client.cfg.get("speed_factor", 1.0))         # units/s per server run speed point
        self.base_speed = max(me.runspeed, 0.3) * 40 * factor        # units per second, unbuffed
        self.base_mod = max(me.runspeed, 0.3) * 40                  # the server's base_runspeed
        self.anim = int(self.base_mod)
        ground = navmesh.ground_z(*client.pos)
        # keep the player's own offset above the navmesh surface
        # The server lifts us a little on every zone-in, so the measured offset creeps up
        # session after session if we keep it; anything over max_z_offset is that drift.
        cap = float(client.cfg.get("max_z_offset", 5.0))
        measured = client.pos[2] - ground if ground is not None else None
        self.z_offset = measured if measured is not None and 0.0 <= measured <= cap else min(4.0, cap)
        log.info("walker: %.1f units/s (%.1f unbuffed), z offset %.2f", self.speed, self.base_speed, self.z_offset)

    @property
    def speed(self):
        """Our run speed with movement buffs, the way the server works it out
        (Mob::_GetRunSpeed): base * (1 + the best SPA 3 bonus %), capped at
        Character:BaseRunSpeedCap (158) plus any SPA 290 cap raise.  The warp check
        (CheatManager::MovementCheck) allows far more, but we move no faster than the
        server thinks we can."""
        mod = self.c.cfg.get("run_speed_mod")
        if mod is None:
            mod = self.base_mod * (1 + run_speed_bonus(self.c) / 100)
            cap = float(self.c.cfg.get("run_speed_cap", 158)) + run_cap_raise(self.c)
            mod = min(mod, max(cap, self.base_mod))
        return self.base_speed * float(mod) / self.base_mod

    def path_to(self, goal):
        return self.nav.find_path(tuple(self.c.pos), goal)

    async def walk_to(self, goal, stop_within=1.0, max_s=None, interrupt=None):
        """Follow a navmesh path to goal.  Returns True if we got there.
        max_s stops early (for chasing something that moves); so does interrupt() turning true
        (checked every step: a follower stops the moment there is a fight)."""
        import time
        t_end = time.monotonic() + max_s if max_s else None
        path, complete = self.path_to(goal)
        if len(path or ()) < 2 and math.dist(self.c.pos[:2], goal[:2]) > max(stop_within, 2.0):
            path = None  # a one-point path goes nowhere: same as none
        if not path:
            now = time.monotonic()
            if now >= getattr(self, "_nopath_said", 0):
                self._nopath_said = now + 10  # (a follow loop retries this: one line per 10 s)
                log.warning("walker: no path from (%.1f, %.1f) to (%.1f, %.1f)",
                            self.c.pos[0], self.c.pos[1], goal[0], goal[1])
            if math.dist(self.c.pos[:2], goal[:2]) <= 60 and abs(self.c.pos[2] - goal[2]) <= 20:
                # close by but off the navmesh (a gap in it): walk straight there
                await self._leg(tuple(goal), now + (max_s or 5.0), interrupt)
                self.c.send_position(moving=False)
                return math.dist(self.c.pos[:2], goal[:2]) <= max(stop_within, 2.0)
            # never return without waiting: a caller retrying at once would starve the
            # connection (Merric 2026-12-04: 10,000 retries in 85 s, then dropped)
            await asyncio.sleep(1.0)
            return False
        length = sum(math.dist(a[:2], b[:2]) for a, b in zip(path, path[1:]))
        (log.debug if max_s else log.info)("walker: to (%.1f, %.1f, %.1f), %d waypoints, %.0f units, %s",
                 goal[0], goal[1], goal[2], len(path), length,
                 "complete" if complete else "partial (goal not reachable)")
        for wp in path[1:]:
            await self._leg(wp, t_end, interrupt)
            if self.c.zone.session.closed.done():
                return False
            if (t_end and time.monotonic() >= t_end) or (interrupt and interrupt()):
                self.c.send_position(moving=False)
                return False
            if math.dist(self.c.pos[:2], goal[:2]) <= stop_within:
                break
        self.c.send_position(moving=False)
        return complete and math.dist(self.c.pos[:2], goal[:2]) <= max(stop_within, 2.0)

    async def _leg(self, wp, t_end=None, interrupt=None):
        import time
        c = self.c
        while True:
            if t_end and time.monotonic() >= t_end:
                return
            if interrupt and interrupt():
                return
            x, y, z = c.pos
            dx, dy = wp[0] - x, wp[1] - y
            d = math.hypot(dx, dy)
            if d < 0.05:
                return
            step = self.speed * TICK_S
            c.heading = heading_to(x, y, wp[0], wp[1])
            if step >= d:
                nx, ny = wp[0], wp[1]
            else:
                nx, ny = x + dx / d * step, y + dy / d * step
            cur = z - self.z_offset
            gz = self.nav.ground_z(nx, ny, cur)
            if gz is not None and gz > cur + 3 and gz > wp[2] + 3:
                # higher than both where we stand and where we're going: the top of a wall
                # beside a gap in the navmesh, not ground (Sylvie 2026-12-05 climbed 120 units
                # up griegsend's walls this way and could reach nothing): stay level
                nz = z
            else:
                nz = (gz + self.z_offset) if gz is not None else wp[2] + self.z_offset
            vel = (dx / d * self.speed, dy / d * self.speed, 0.0)
            c.pos = [nx, ny, nz]
            c.send_position(moving=True, velocity=vel, animation=self.anim)
            if step >= d:
                return
            await asyncio.sleep(TICK_S)

    async def wander(self, center, radius, pause_s, rng, until):
        """Walk to random reachable points near center until `until` (monotonic)."""
        import time
        reachable = self.nav.reachable_from(self.c.pos)
        log.info("walker: %d polygons reachable from here", len(reachable))
        while time.monotonic() < until and not self.c.zone.session.closed.done():
            goal = self.nav.random_point(rng, near=center, radius=radius, polys=reachable)
            ok = await self.walk_to(goal)
            log.info("walker: arrived=%s at (%.1f, %.1f, %.1f)", ok, *self.c.pos)
            await asyncio.sleep(pause_s)


def parse_server_position(payload):
    """OP_ClientUpdate from the server: (spawn_id, x, y, z, heading12)."""
    if len(payload) < 24:
        return None
    spawn_id = struct.unpack_from("<H", payload)[0]
    w = struct.unpack_from("<5I", payload, 4)

    def s19(v):
        return v - (1 << 19) if v & (1 << 18) else v

    y = s19((w[0] >> 12) & 0x7FFFF) / 8.0
    x = s19(w[2] & 0x7FFFF) / 8.0
    heading = (w[2] >> 19) & 0xFFF
    z = s19((w[3] >> 10) & 0x7FFFF) / 8.0
    return spawn_id, x, y, z, heading
