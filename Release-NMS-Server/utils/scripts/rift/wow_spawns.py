"""Fill a Zone Kit recipe with real spawn points from the AzerothCore world DB.

    set MYSQL_PWD=<password>
    python wow_spawns.py <recipe.json> --map 571 [--center X,Y] [--radius 900] [--limit 300]

What it does:
  1. reads out/<zone>/<zone>.map (make `map` or `build` first): the server collision mesh.
  2. reads the WoW creature spawns for that map (creature + creature_template).
  3. finds the 2D placement that puts the most creatures on walkable floor: 8 flips/swaps of the
     axes, translation by FFT correlation. Scale is always 4 (1 WoW metre = 4 EQ units).
  4. writes the survivors into the recipe as spawns.points, one point per creature:
        [x, y, z, heading, role, npc_id]
     npc_id comes from spawns.npc_map ({"<wow entry>": <eq npc id>}). Unmapped creatures use the
     role lists in spawns.roles, so the zone still populates before the converter numbers exist.
  5. writes out/<zone>/<zone>_wow_spawns.csv for review.

It never touches the database and never builds or deploys a zone.
"""
import argparse
import csv
import importlib.util
import json
import math
import os
import shutil
import subprocess
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ZONEKIT = 'C:/NMS/riftzones/zonekit'
GZS = os.path.join(HERE, 'gen_zone_spawns.py')

MYSQL_CANDIDATES = [
    'C:/Program Files/MySQL/MySQL Server 8.4/bin/mysql.exe',
    'C:/Program Files/MariaDB 12.3/bin/mysql.exe',
    'mysql',
]


def gzs():
    spec = importlib.util.spec_from_file_location('gen_zone_spawns', GZS)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def find_mysql(explicit=None):
    for p in ([explicit] if explicit else []) + MYSQL_CANDIDATES:
        if os.path.isabs(p):
            if os.path.exists(p):
                return p
        elif shutil.which(p):
            return p
    sys.exit('no mysql client found; pass --mysql <path to mysql.exe>')


def query(sql, mysql, database='acore_world', user='root', host='127.0.0.1', port=3306):
    cmd = [mysql] + (['-p'] if os.environ.get('WOW_DB_ASK') else []) + ['-u', user, '-h', host, '-P', str(port), '-N', '-B', '--default-character-set=utf8mb4', database, '-e', sql]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=None if os.environ.get('WOW_DB_ASK') else subprocess.PIPE, text=True)
    if r.returncode:
        sys.exit(f'mysql failed: {(r.stderr or '').strip()[:500]}')
    return [line.split('\t') for line in r.stdout.splitlines() if line]


def load_creatures(a):
    """Creature spawns for one map, with the template fields we need."""
    where = [f'c.map = {int(a.map)}']
    if a.center:
        cx, cy = a.center
        r = a.radius
        where.append(f'c.position_x between {cx - r} and {cx + r}')
        where.append(f'c.position_y between {cy - r} and {cy + r}')
    if a.min_level:
        where.append(f't.maxlevel >= {int(a.min_level)}')
    sql = ('select c.guid, c.id, t.name, t.rank, t.minlevel, t.maxlevel, t.family, t.type, '
           'c.position_x, c.position_y, c.position_z, c.orientation '
           'from creature c join creature_template t on t.entry = c.id where '
           + ' and '.join(where))
    rows = query(sql, a.mysql, a.database, a.user, a.host, a.port)
    out = []
    for r in rows:
        try:
            out.append({'guid': int(r[0]), 'entry': int(r[1]), 'name': r[2], 'rank': int(r[3] or 0),
                        'minlevel': int(r[4] or 0), 'maxlevel': int(r[5] or 0), 'family': int(r[6] or 0),
                        'type': int(r[7] or 0), 'x': float(r[8]), 'y': float(r[9]), 'z': float(r[10]),
                        'o': float(r[11])})
        except (ValueError, IndexError):
            continue
    return out


def floor_samples(g, tri, cell):
    walk, area = g.floor_triangles(tri)
    if not walk.any():
        sys.exit('no walkable floor in the map')
    n = int(min(max(area[walk].sum() / (cell * cell), 20000), 400000))
    rng = np.random.default_rng(1)
    pts = g.sample_floor(tri, walk, area, n, rng)
    return pts.astype(np.float64)


def raster(points_xy, lo, cell, shape):
    """Count points per grid cell."""
    ix = np.floor((points_xy[:, 0] - lo[0]) / cell).astype(np.int64)
    iy = np.floor((points_xy[:, 1] - lo[1]) / cell).astype(np.int64)
    ok = (ix >= 0) & (iy >= 0) & (ix < shape[1]) & (iy < shape[0])
    flat = np.zeros(shape[0] * shape[1], np.float32)
    np.add.at(flat, iy[ok] * shape[1] + ix[ok], 1.0)
    return flat.reshape(shape)


def best_fit(floor_xy, creatures, cell, margin=600.0):
    """Return (name, offset, hits, score, transformed_xy). Tries 8 axis flips/swaps and every shift."""
    if not creatures:
        sys.exit('no creatures found for that map/filter')
    p = np.array([[c['x'], c['y']] for c in creatures], np.float64) * 4.0     # WoW metres -> EQ units

    # scene frame padded by the creature cloud so nothing falls off the grid
    flo, fhi = floor_xy.min(0), floor_xy.max(0)
    plo, phi = p.min(0), p.max(0)
    lo = np.minimum(flo, plo) - margin
    hi = np.maximum(fhi, phi) + margin
    shape = (int((hi[1] - lo[1]) / cell) + 3, int((hi[0] - lo[0]) / cell) + 3)
    if shape[0] * shape[1] > 4_000_000:
        cell *= 2
        shape = (int((hi[1] - lo[1]) / cell) + 3, int((hi[0] - lo[0]) / cell) + 3)
    F = raster(floor_xy, lo, cell, shape) > 0

    variants = {
        'xy': lambda v: np.stack([v[:, 0], v[:, 1]], 1),
        'x-y': lambda v: np.stack([v[:, 0], -v[:, 1]], 1),
        '-xy': lambda v: np.stack([-v[:, 0], v[:, 1]], 1),
        '-x-y': lambda v: np.stack([-v[:, 0], -v[:, 1]], 1),
        'yx': lambda v: np.stack([v[:, 1], v[:, 0]], 1),
        'y-x': lambda v: np.stack([v[:, 1], -v[:, 0]], 1),
        '-yx': lambda v: np.stack([-v[:, 1], v[:, 0]], 1),
        '-y-x': lambda v: np.stack([-v[:, 1], -v[:, 0]], 1),
    }
    H, W = shape
    Fh = np.fft.rfft2(F.astype(np.float32), s=(H * 2, W * 2))
    best = None
    for name, fn in variants.items():
        q = fn(p)
        K = raster(q, lo, cell, shape)
        if not K.any():
            continue
        # K placed at its own coordinates; the shift that best overlaps F decides the translation
        Kh = np.fft.rfft2(K.astype(np.float32), s=(H * 2, W * 2))
        corr = np.fft.irfft2(Fh * np.conj(Kh), s=(H * 2, W * 2))
        idx = int(np.argmax(corr))
        dy, dx = np.unravel_index(idx, corr.shape)
        score = float(corr[dy, dx])
        # wrap the shift to the nearest whole number of cells
        if dx > W:
            dx -= 2 * W
        if dy > H:
            dy -= 2 * H
        if best is None or score > best[1]:
            best = ((dx, dy), score, name, q)
    shift, score, name, q = best
    moved = q + np.array([shift[0] * cell, shift[1] * cell])
    print(f'  fit: {score:.0f} of {len(q)} creatures share a floor cell, shift {shift[0] * cell:.0f}, {shift[1] * cell:.0f} units')
    return name, moved, cell, lo


def z_index(pts, cell):
    """cell -> list of floor sample indices, for a fast height lookup."""
    ix = np.floor(pts[:, 0] / cell).astype(np.int64)
    iy = np.floor(pts[:, 1] / cell).astype(np.int64)
    d = {}
    for i, key in enumerate(zip(ix, iy)):
        d.setdefault(key, []).append(i)
    return d


def height_at(index, pts, x, y, cell):
    key = (int(np.floor(x / cell)), int(np.floor(y / cell)))
    best = None
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for i in index.get((key[0] + dx, key[1] + dy), ()):
                p = pts[i]
                d = (p[0] - x) ** 2 + (p[1] - y) ** 2
                if best is None or d < best[0]:
                    best = (d, p[2])
    if best is None or best[0] > (cell * 2) ** 2:
        return None
    return best[1]


_FU = {}


def floor_under(tri, x, y, z, reach=15.0):
    """Height of the first surface at or just below (x, y, z), None if the drop is more than reach."""
    if 'v0' not in _FU:
        T = np.asarray(tri, np.float64)
        _FU['v0'] = T[:, 0]; _FU['e1'] = T[:, 1] - T[:, 0]; _FU['e2'] = T[:, 2] - T[:, 0]
    v0, e1, e2 = _FU['v0'], _FU['e1'], _FU['e2']
    d = np.array([0, 0, -1.0]); o = np.array([x, y, z + 4.0])
    p = np.cross(d, e2); det = (e1 * p).sum(1); ok = np.abs(det) > 1e-9; inv = np.where(ok, 1 / np.where(ok, det, 1), 0)
    t = o - v0; u = (t * p).sum(1) * inv; q = np.cross(t, e1); v = (q * d).sum(1) * inv; tt = (e2 * q).sum(1) * inv
    m = ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (tt > 0)
    if not m.any():
        return None
    h = tt[m].min() - 4.0
    return None if h > reach else z - h + 1.0


def role_of(c, boss_entry):
    # AC rank: 0 normal, 1 elite, 2 rare elite, 3 boss, 4 rare
    if c['entry'] == boss_entry:
        return 'boss'
    if c['rank'] in (2, 4, 5):
        return 'named'
    return 'trash'


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('recipe')
    ap.add_argument('--map', type=int, required=True, help='WoW MapID (571 = Northrend)')
    ap.add_argument('--center', help='X,Y in WoW metres to limit the query, e.g. 950,-4950')
    ap.add_argument('--radius', type=float, default=800.0)
    ap.add_argument('--min-level', type=int, default=0)
    ap.add_argument('--limit', type=int, default=0, help='keep at most this many (0 = all)')
    ap.add_argument('--cell', type=float, default=4.0, help='fit grid size in EQ units (4 = 1 metre)')
    ap.add_argument('--scale', type=float, default=4.0, help='WoW metre -> EQ units (yours is always 4)')
    ap.add_argument('--yaw', type=float, help='degrees to turn the WoW map into the zone (from the vmap placement)')
    ap.add_argument('--modf', help='exact: the WMO placement from the map ADT/WDT MODF chunk, raw "posx,posy,posz,roty" '
                    '(find_modf.py prints it). Mobs keep their real WoW height.')
    ap.add_argument('--anchor', help='one spot known in both games: wowx,wowy,zonex,zoney. Solves the offset exactly, no fit.')
    ap.add_argument('--mysql')
    ap.add_argument('--user', default='root')
    ap.add_argument('--database', default='acore_world')
    ap.add_argument('--host', default='127.0.0.1')
    ap.add_argument('--port', type=int, default=3306)
    ap.add_argument('--keep-all', action='store_true', help='keep spawns that miss the walkable floor, at their true height (ramps, stairs)')
    ap.add_argument('--dry-run', action='store_true', help='report only; do not write the recipe')
    a = ap.parse_args()
    if a.center:
        a.center = [float(v) for v in a.center.split(',')]
    a.mysql = find_mysql(a.mysql)

    cfg = json.load(open(a.recipe, encoding='utf-8'))
    zone = cfg['zone']
    mapfile = os.path.join(ZONEKIT, 'out', zone, f'{zone}.map')
    if not os.path.exists(mapfile):
        sys.exit(f'{mapfile} not found: run "python make_zone.py map <recipe>" first')

    g = gzs()
    tri = g.load_map(mapfile)
    cell = a.cell
    floor = floor_samples(g, tri, cell)
    print(f'{zone}: map {len(tri)} triangles, {len(floor)} floor samples')

    creatures = load_creatures(a)
    print(f'  {len(creatures)} creature spawns on map {a.map}' + (f' within {a.radius:.0f} m of {a.center}' if a.center else ''))

    zs = None
    if a.modf:
        # WMO local = turn(world - placement); zone = (-4*local_y, -4*local_x, 4*local_z) (Zone Kit axis rule);
        # checked on Razorfen Kraul 2026-12-15: 24 of 24 sample mobs on a floor, 142 of 143 on the navmesh
        px, py, pz, ry = [float(v) for v in a.modf.split(',')]
        ox, oy, oz = 17066.6667 - pz, 17066.6667 - px, py
        if px == 0 and pz == 0:               # one-building map (WDT holds the WMO at 0,0,0): world = WMO coordinates
            ox, oy, oz = 0.0, 0.0, 0.0
        t = math.radians(-ry)
        w = np.array([[c['x'] - ox, c['y'] - oy, c['z'] - oz] for c in creatures], np.float64)
        lx = w[:, 0] * math.cos(t) - w[:, 1] * math.sin(t)
        ly = w[:, 0] * math.sin(t) + w[:, 1] * math.cos(t)
        moved = np.stack([-a.scale * ly, -a.scale * lx], 1)
        zs = a.scale * w[:, 2]
        print(f'  exact WMO placement: world {ox:.1f}, {oy:.1f}, {oz:.1f}, turn {ry:.1f}')
    elif a.yaw is not None or a.anchor:
        # exact placement: turn by the vmap yaw, swap x/y (the Zone Kit's axis rule), scale, then the anchor offset
        yaw = math.radians(-(a.yaw or 0.0))
        p = np.array([[c['x'], c['y']] for c in creatures], np.float64)
        lx = p[:, 0] * math.cos(yaw) - p[:, 1] * math.sin(yaw)
        ly = p[:, 0] * math.sin(yaw) + p[:, 1] * math.cos(yaw)
        moved = a.scale * np.stack([ly, lx], 1)
        if a.anchor:
            wx, wy, zx, zy = [float(v) for v in a.anchor.split(',')]
            ayaw = math.radians(-(a.yaw or 0.0))
            alx = wx * math.cos(ayaw) - wy * math.sin(ayaw)
            aly = wx * math.sin(ayaw) + wy * math.cos(ayaw)
            moved += np.array([zx, zy]) - a.scale * np.array([aly, alx])
        print(f'  exact placement: yaw {a.yaw or 0:.1f} deg, scale {a.scale}, ' + ('anchor ' + a.anchor if a.anchor else 'no anchor'))
    else:
        name, moved, cell, lo = best_fit(floor[:, :2], creatures, cell)
        print(f'  best axis map: {name}')

    index = z_index(floor, cell)
    pts, kept = [], []
    for k, (c, xy) in enumerate(zip(creatures, moved)):
        if zs is not None:                    # real height: the floor just under the mob, never the top surface
            z = floor_under(tri, xy[0], xy[1], zs[k])
            if z is None and a.keep_all:
                z = zs[k]
            if z is None:
                continue
            kept.append((c, xy, z))
            continue
        z = height_at(index, floor, xy[0], xy[1], cell)
        if z is None:
            if not a.keep_all:
                continue
            z = a.scale * c['z']
        kept.append((c, xy, z))
    print(f'  {len(kept)} of {len(creatures)} land on walkable floor')

    if not kept:
        sys.exit('nothing landed on the floor: wrong map, or the scene was not exported at 1:1 scale')

    kept.sort(key=lambda t: (-t[0]['maxlevel'], t[0]['rank']))
    boss_c = kept[0][0]
    npc_map = {str(k): int(v) for k, v in (cfg.get('spawns', {}).get('npc_map') or {}).items()}
    fallback = cfg.get('spawns', {}).get('roles', {})
    if a.limit and len(kept) > a.limit:
        # keep the strongest and a spread of the rest
        head = kept[:max(1, a.limit // 4)]
        rest = kept[max(1, a.limit // 4):]
        step = max(1, len(rest) // (a.limit - len(head)))
        kept = head + rest[::step][:a.limit - len(head)]

    unmapped = {}
    for c, xy, z in kept:
        role = role_of(c, boss_c['entry'])
        npc = npc_map.get(str(c['entry']))
        if npc is None:
            unmapped[c['name']] = unmapped.get(c['name'], 0) + 1
            role_list = fallback.get(role) or fallback.get('trash') or []
            npc = role_list[0][0] if role_list else 0
        heading = int((c['o'] % (2 * np.pi)) / (2 * np.pi) * 512) % 512
        pts.append([round(float(xy[0]), 1), round(float(xy[1]), 1), round(float(z) + 2, 1), heading, role, int(npc)])

    roles = {r: sum(1 for p in pts if p[4] == r) for r in ('boss', 'named', 'trash')}
    print(f'  points: {len(pts)} {roles}')
    if unmapped:
        print(f'  {sum(unmapped.values())} spawns have no npc_map entry yet: {len(unmapped)} different creatures')
        for n, k in sorted(unmapped.items(), key=lambda x: -x[1])[:12]:
            print(f'    {k:4d}  {n}')

    out = os.path.join(ZONEKIT, 'out', zone)
    os.makedirs(out, exist_ok=True)
    with open(os.path.join(out, f'{zone}_wow_spawns.csv'), 'w', newline='') as f:
        w = csv.writer(f)
        w.writerow(['wow_guid', 'wow_entry', 'name', 'rank', 'level', 'role', 'npc_id', 'x', 'y', 'z'])
        for (c, xy, z), p in zip(kept, pts):
            w.writerow([c['guid'], c['entry'], c['name'], c['rank'], c['maxlevel'], p[4], p[5], p[0], p[1], p[2]])
    print(f'  csv: {os.path.join(out, zone + "_wow_spawns.csv")}')

    if a.dry_run:
        print('  dry run: recipe not changed')
        return
    cfg.setdefault('spawns', {})['points'] = pts
    cfg['spawns']['npc_map'] = npc_map
    json.dump(cfg, open(a.recipe, 'w', encoding='utf-8'), indent=2)
    open(a.recipe, 'a', encoding='utf-8').write('\n')
    print(f'  recipe updated: {a.recipe}')


if __name__ == '__main__':
    main()
