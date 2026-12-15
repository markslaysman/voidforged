"""Spawn points + Lua scripting for a zone from its server collision map. Writes files only; nothing touches the DB.

    python gen_zone_spawns.py <layout.json> <zone.map> <out dir>

Reads the zone's server .map (EQEmu v1 or v2, maps/base/<zone>.map), finds walkable floor (upward-facing triangles with
headroom above), and places spawns two ways:
  - "points" in the layout: exact spots you choose (x, y, z, heading, role)
  - "auto": random walkable spots spread at least "spacing" apart, "count" of them, kept away from the safe point
Each spawn gets a role (trash / named / boss ...); a role is a list of npc_type ids with weights.

Writes to <out dir>:
  <zone>_v<version>_spawns.sql   spawngroups + spawnentry + spawn2, tagged by name so a rerun replaces them
  quests/<zone>/v<version>/...    Lua: a boss script that announces the kill and signals the controller, and a zone
                                  controller stub (encounter_load hooks) ready to edit
  <zone>_v<version>_points.csv   every placed spawn, for a quick look or a GM walk test
  <zone>_v<version>_floor.png    top-down preview: floor in grey, spawns colored by role (if matplotlib is installed)

Layout file (JSON), every key but zone/roles optional:
{
  "zone": "najena", "version": 0,
  "safe": [x, y, z], "safe_clear": 60,
  "respawn": 600, "variance": 60,
  "roles": {"trash": [[npc_id, weight], ...], "named": [[...]], "boss": [[...]]},
  "auto": {"role": "trash", "count": 40, "spacing": 45, "min_headroom": 12, "seed": 1,
           "indoor": true, "ceiling_within": 120},   # indoor: only spots with a ceiling (skips roofs, outdoors)
  "points": [[x, y, z, heading, "boss"], ...],
  "controller_npc": 1200099
}
"""
import csv
import json
import math
import os
import random
import struct
import sys
import zlib

import numpy as np


# ------------------------------------------------------------------ map file

def load_map(path):
    raw = open(path, 'rb').read()
    version = struct.unpack_from('<I', raw, 0)[0]
    if version == 0x01000000:
        faces, = struct.unpack_from('<I', raw, 4)
        off = 4 + 4 + 2 + 4
        tri = np.frombuffer(raw, dtype='<f4', count=faces * 13, offset=off).reshape(faces, 13)[:, :9]
        return tri.reshape(faces, 3, 3).astype(np.float64)
    if version == 0x02000000:
        data_size, buf_size = struct.unpack_from('<II', raw, 4)
        buf = zlib.decompress(raw[12:12 + data_size])
        vc, ic = struct.unpack_from('<II', buf, 0)
        off = 40
        verts = np.frombuffer(buf, dtype='<f4', count=vc * 3, offset=off).reshape(vc, 3).astype(np.float64)
        off += vc * 12
        idx = np.frombuffer(buf, dtype='<u4', count=ic, offset=off).reshape(-1, 3)
        return verts[idx]
    sys.exit(f'{path}: unknown map version {version:#x}')


# ------------------------------------------------------------------ floor finding

def floor_triangles(tri):
    n = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    area = np.linalg.norm(n, axis=1) / 2
    nz = np.divide(np.abs(n[:, 2]), 2 * area, out=np.zeros_like(area), where=area > 0)
    return nz > 0.8, area      # walkable: within ~37 degrees of flat (either winding)


def headroom(tri, pts, need):
    """True where no collision triangle crosses the column from 1 to `need` units above the point."""
    ok = np.ones(len(pts), dtype=bool)
    lo = tri.min(axis=1)
    hi = tri.max(axis=1)
    for i, (x, y, z) in enumerate(pts):
        cand = (lo[:, 0] <= x) & (hi[:, 0] >= x) & (lo[:, 1] <= y) & (hi[:, 1] >= y) & \
               (hi[:, 2] > z + 1) & (lo[:, 2] < z + need)
        for t in tri[cand]:
            zt = z_at(t, x, y)
            if zt is not None and z + 1 < zt < z + need:
                ok[i] = False
                break
    return ok


def has_ceiling(tri, pts, within):
    """True where some collision triangle sits above the point within `within` units (indoors, not on a roof)."""
    ok = np.zeros(len(pts), dtype=bool)
    lo = tri.min(axis=1)
    hi = tri.max(axis=1)
    for i, (x, y, z) in enumerate(pts):
        cand = (lo[:, 0] <= x) & (hi[:, 0] >= x) & (lo[:, 1] <= y) & (hi[:, 1] >= y) &                (hi[:, 2] > z + 1) & (lo[:, 2] < z + within)
        for t in tri[cand]:
            zt = z_at(t, x, y)
            if zt is not None and z + 1 < zt < z + within:
                ok[i] = True
                break
    return ok


def z_at(t, x, y):
    (x1, y1, z1), (x2, y2, z2), (x3, y3, z3) = t
    d = (y2 - y3) * (x1 - x3) + (x3 - x2) * (y1 - y3)
    if abs(d) < 1e-9:
        return None
    a = ((y2 - y3) * (x - x3) + (x3 - x2) * (y - y3)) / d
    b = ((y3 - y1) * (x - x3) + (x1 - x3) * (y - y3)) / d
    c = 1 - a - b
    if min(a, b, c) < -1e-6:
        return None
    return a * z1 + b * z2 + c * z3


def sample_floor(tri, walk, area, count, rng):
    idx = np.flatnonzero(walk)
    w = area[idx] / area[idx].sum()
    pick = rng.choice(idx, size=count, p=w)
    r1 = np.sqrt(rng.random(count))[:, None]
    r2 = rng.random(count)[:, None]
    t = tri[pick]
    return (1 - r1) * t[:, 0] + r1 * (1 - r2) * t[:, 1] + r1 * r2 * t[:, 2]


def auto_points(tri, cfg, safe, safe_clear):
    rng = np.random.default_rng(cfg.get('seed', 1))
    walk, area = floor_triangles(tri)
    if not walk.any():
        sys.exit('no walkable floor found in the map')
    spacing, want = cfg.get('spacing', 45), cfg['count']
    cand = sample_floor(tri, walk, area, max(want * 60, 2000), rng)
    cand = cand[headroom(tri, cand, cfg.get('min_headroom', 12))]
    if cfg.get('indoor'):
        cand = cand[has_ceiling(tri, cand, cfg.get('ceiling_within', 120))]
    chosen = []
    for p in cand:
        if safe is not None and np.linalg.norm(p[:2] - safe[:2]) < safe_clear and abs(p[2] - safe[2]) < 30:
            continue
        if all(np.linalg.norm(p - q) >= spacing for q in chosen):
            chosen.append(p)
            if len(chosen) == want:
                break
    if len(chosen) < want:
        print(f'note: only {len(chosen)} of {want} auto spawns fit at spacing {spacing}')
    return [(float(x), float(y), float(z) + 2, float(rng.integers(0, 512)), cfg.get('role', 'trash'))
            for x, y, z in chosen]


# ------------------------------------------------------------------ outputs

def sql_out(layout, spawns, path):
    zone, ver = layout['zone'], layout.get('version', 0)
    tag = f'gzs_{zone}_v{ver}_'
    resp, var = layout.get('respawn', 600), layout.get('variance', 60)
    out = [f'-- Spawns for {zone} version {ver} (gen_zone_spawns.py). Rerunnable: removes its own rows first.',
           'START TRANSACTION;',
           f"DELETE s2 FROM spawn2 s2 JOIN spawngroup g ON g.id = s2.spawngroupID WHERE g.name LIKE '{tag}%';",
           f"DELETE se FROM spawnentry se JOIN spawngroup g ON g.id = se.spawngroupID WHERE g.name LIKE '{tag}%';",
           f"DELETE FROM spawngroup WHERE name LIKE '{tag}%';"]
    for i, sp in enumerate(spawns, 1):
        x, y, z, h, role = sp[:5]
        fixed = int(sp[5]) if len(sp) > 5 and sp[5] else 0     # one npc for this spot (from the WoW DB)
        npcs = [[fixed, 100]] if fixed else layout['roles'].get(role)
        if not npcs:
            sys.exit(f'role "{role}" has no npc ids in the layout')
        out.append(f"INSERT INTO spawngroup (name, spawn_limit) VALUES ('{tag}{role}_{i:03d}', 0);")
        out.append('SET @g = LAST_INSERT_ID();')
        out.append('INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES '
                   + ', '.join(f'(@g, {int(n)}, {int(c)})' for n, c in npcs) + ';')
        out.append('INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, '
                   f"pathgrid) VALUES (@g, '{zone}', {ver}, {x:.2f}, {y:.2f}, {z:.2f}, {h:.1f}, "
                   f'{resp if role != "boss" else resp * 6}, {var}, 0);')
    out += ['COMMIT;', '']
    open(path, 'w', newline='\n').write('\n'.join(out))


def lua_out(layout, spawns, root):
    zone, ver = layout['zone'], layout.get('version', 0)
    d = os.path.join(root, 'quests', zone, f'v{ver}')
    os.makedirs(d, exist_ok=True)
    boss_ids = sorted({int(n) for n, _ in layout['roles'].get('boss', [])})
    ctrl = layout.get('controller_npc')
    for bid in boss_ids:
        open(os.path.join(d, f'{bid}.lua'), 'w', newline='\n').write(f'''-- Boss {bid} in {zone} v{ver} (gen_zone_spawns.py stub; edit freely)
function event_spawn(e)
\te.self:Emote("stirs as you enter its domain.")
end

function event_combat(e)
\tif e.joined then
\t\te.self:Shout("You do not belong here!")
\tend
end

function event_death_complete(e)
\teq.zone_emote(15, e.self:GetCleanName() .. " has fallen!")
{f"	eq.signal({ctrl}, 1)   -- tell the zone controller the boss is down" if ctrl else "	-- no controller_npc in the layout"}
end
''')
    if ctrl:
        open(os.path.join(d, f'{ctrl}.lua'), 'w', newline='\n').write(f'''-- Zone controller for {zone} v{ver} (gen_zone_spawns.py stub). Spawn it at the safe point; it is invisible
-- and does the zone-wide bookkeeping. Signal 1 = the boss died.
local spawns = {len(spawns)}

function event_spawn(e)
\teq.set_timer("check", 30000)
end

function event_signal(e)
\tif e.signal == 1 then
\t\teq.zone_emote(15, "The way out is open.")
\t\t-- reward, lockout, rift completion etc. go here
\tend
end

function event_timer(e)
\tif e.timer == "check" then
\t\t-- periodic checks (time limit, wave spawns ...) go here
\tend
end
''')


def preview(tri, spawns, safe, path):
    try:
        import matplotlib
        matplotlib.use('Agg')
        import matplotlib.pyplot as plt
    except ImportError:
        return False
    walk, _ = floor_triangles(tri)
    fig, ax = plt.subplots(figsize=(10, 10))
    for t in tri[walk][:: max(1, walk.sum() // 60000)]:
        ax.fill(t[:, 0], t[:, 1], color='0.82', lw=0)
    colors = {'trash': 'tab:blue', 'named': 'tab:orange', 'boss': 'tab:red'}
    for sp in spawns:
        x, y, role = sp[0], sp[1], sp[4]
        ax.plot(x, y, 'o', ms=5, color=colors.get(role, 'tab:green'))
    if safe is not None:
        ax.plot(safe[0], safe[1], '*', ms=14, color='black')
    ax.set_aspect('equal')
    ax.set_title(f'{len(spawns)} spawns (black star = safe point)')
    fig.savefig(path, dpi=110, bbox_inches='tight')
    return True


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    layout = json.load(open(sys.argv[1], encoding='utf-8'))
    tri = load_map(sys.argv[2])
    out = sys.argv[3]
    os.makedirs(out, exist_ok=True)
    zone, ver = layout['zone'], layout.get('version', 0)
    safe = np.array(layout['safe'], dtype=float) if layout.get('safe') else None

    spawns = [tuple([float(p[0]), float(p[1]), float(p[2]), float(p[3]), p[4]]
                    + ([int(p[5])] if len(p) > 5 else [])) for p in layout.get('points', [])]
    if layout.get('auto'):
        spawns += auto_points(tri, layout['auto'], safe, layout.get('safe_clear', 60))

    base = os.path.join(out, f'{zone}_v{ver}')
    sql_out(layout, spawns, base + '_spawns.sql')
    lua_out(layout, spawns, out)
    with open(base + '_points.csv', 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(['x', 'y', 'z', 'heading', 'role', 'npc'])
        w.writerows([[round(sp[0], 1), round(sp[1], 1), round(sp[2], 1), round(sp[3], 1), sp[4]]
                     + ([int(sp[5])] if len(sp) > 5 else []) for sp in spawns])
    png = preview(tri, spawns, safe, base + '_floor.png')
    roles = {}
    for s in spawns:
        roles[s[4]] = roles.get(s[4], 0) + 1
    print(f'{zone} v{ver}: {len(tri)} triangles, {len(spawns)} spawns {roles} -> {out}'
          + (' (+ preview png)' if png else ''))


if __name__ == '__main__':
    main()
