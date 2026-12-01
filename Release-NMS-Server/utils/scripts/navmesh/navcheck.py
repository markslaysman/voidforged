"""Connectivity check for an EQEmu .nav file (EQNAVMESH v2: zlib'd Detour tiles).

Usage: python navcheck.py <zone.nav> <points.tsv> [entry_x entry_y entry_z]
points.tsv: x<TAB>y<TAB>z per line (EQ coordinates). Detour is y-up: EQ (x, y, z) = Detour (x, z, y).

Builds a polygon graph (inside each tile from the neighbour indices, across tiles by matching portal edges),
finds connected regions, and reports which region each point lands on (closest polygon under/near it).
"""
import struct
import sys
import zlib
from collections import defaultdict

DT_VERTS_PER_POLYGON = 6
DT_EXT_LINK = 0x8000


def load(path):
    raw = open(path, 'rb').read()
    assert raw[:9] == b'EQNAVMESH', 'not a nav file'
    version, data_size, buffer_size = struct.unpack_from('<III', raw, 9)
    assert version == 2
    buf = zlib.decompress(raw[21:21 + data_size])
    assert len(buf) == buffer_size, (len(buf), buffer_size)
    off = 0
    (ntiles,) = struct.unpack_from('<I', buf, off); off += 4
    # dtNavMeshParams: orig[3], tileWidth, tileHeight, maxTiles, maxPolys
    params = struct.unpack_from('<5f2i', buf, off); off += 28
    tiles = []
    for _ in range(ntiles):
        tile_ref, size = struct.unpack_from('<Ii', buf, off); off += 8
        tiles.append(buf[off:off + size]); off += size
    return params, tiles


def parse_tile(data):
    # dtMeshHeader
    h = struct.unpack_from('<4i i i 10i 3f 6f f', data, 0)
    (magic, version, tx, ty, layer, user_id, poly_count, vert_count, max_link, dm_count, dv_count, dt_count,
     bv_count, offmesh_count, offmesh_base) = h[:15]
    header_size = 100
    off = (header_size + 3) & ~3
    verts = [struct.unpack_from('<3f', data, off + i * 12) for i in range(vert_count)]
    off += vert_count * 12
    polys = []
    for i in range(poly_count):
        first_link, = struct.unpack_from('<I', data, off)
        pv = struct.unpack_from('<6H', data, off + 4)
        neis = struct.unpack_from('<6H', data, off + 16)
        flags, nv, area_type = struct.unpack_from('<HBB', data, off + 28)
        polys.append((pv[:nv], neis[:nv], area_type >> 6))
        off += 32
    return (tx, ty, layer), verts, polys


def main():
    nav, pts_path = sys.argv[1], sys.argv[2]
    entry = tuple(map(float, sys.argv[3:6])) if len(sys.argv) >= 6 else None
    params, tiles = load(nav)
    print(f'tiles {len(tiles)}  params {params}')

    nodes = []            # (tile index, poly index)
    node_verts = []       # list of 3D vertex positions per node
    adj = defaultdict(set)
    edge_index = defaultdict(list)   # rounded portal edge -> nodes
    ground_polys = 0
    for ti, data in enumerate(tiles):
        _, verts, polys = parse_tile(data)
        base = len(nodes)
        for pi, (pv, neis, ptype) in enumerate(polys):
            nodes.append((ti, pi))
            node_verts.append([verts[v] for v in pv])
            if ptype == 0:
                ground_polys += 1
        for pi, (pv, neis, ptype) in enumerate(polys):
            n = base + pi
            for e, nei in enumerate(neis):
                if nei == 0:
                    continue
                if nei & DT_EXT_LINK:
                    a = verts[pv[e]]; b = verts[pv[(e + 1) % len(pv)]]
                    # portal edges lie on a tile boundary: constant x or constant z
                    if abs(a[0] - b[0]) < 0.05:
                        key = ('x', round(a[0], 1)); lo, hi = sorted((a[2], b[2]))
                    else:
                        key = ('z', round(a[2], 1)); lo, hi = sorted((a[0], b[0]))
                    edge_index[key].append((lo, hi, min(a[1], b[1]), max(a[1], b[1]), n))
                else:
                    adj[n].add(base + nei - 1)
    # join portal edges on the same boundary line that overlap along it and are within climb height
    for key, es in edge_index.items():
        es.sort()
        for i, (lo1, hi1, ymin1, ymax1, n1) in enumerate(es):
            for lo2, hi2, ymin2, ymax2, n2 in es[i + 1:]:
                if lo2 >= hi1 - 0.01:
                    break
                if n1 != n2 and min(hi1, hi2) - max(lo1, lo2) > 0.01 and ymin2 <= ymax1 + 8 and ymin1 <= ymax2 + 8:
                    adj[n1].add(n2); adj[n2].add(n1)

    # connected regions
    region = [-1] * len(nodes)
    sizes = []
    for start in range(len(nodes)):
        if region[start] != -1:
            continue
        rid = len(sizes); stack = [start]; region[start] = rid; count = 0
        while stack:
            n = stack.pop(); count += 1
            for m in adj[n]:
                if region[m] == -1:
                    region[m] = rid; stack.append(m)
        sizes.append(count)
    order = sorted(range(len(sizes)), key=lambda r: -sizes[r])
    print(f'polys {len(nodes)}  regions {len(sizes)}  biggest: {[sizes[r] for r in order[:8]]}')

    # point -> nearest polygon (2D inside test on Detour x/z, then closest height)
    def inside(px, pz, poly):
        c = False
        n = len(poly)
        for i in range(n):
            x1, _, z1 = poly[i]; x2, _, z2 = poly[(i + 1) % n]
            if (z1 > pz) != (z2 > pz) and px < (x2 - x1) * (pz - z1) / (z2 - z1) + x1:
                c = not c
        return c

    # bucket polys by coarse xz grid for speed
    grid = defaultdict(list)
    for n, pv in enumerate(node_verts):
        xs = [v[0] for v in pv]; zs = [v[2] for v in pv]
        for gx in range(int(min(xs) // 50), int(max(xs) // 50) + 1):
            for gz in range(int(min(zs) // 50), int(max(zs) // 50) + 1):
                grid[(gx, gz)].append(n)

    def locate(x, y, z):
        # EQ (x, y, z) -> Detour (x, z, y)
        px, py, pz = x, z, y
        best = None
        for n in grid.get((int(px // 50), int(pz // 50)), []):
            pv = node_verts[n]
            if inside(px, pz, pv):
                # a big polygon can span a slope (0 to 80 high): compare against its height range, not its average
                lo = min(v[1] for v in pv); hi = max(v[1] for v in pv)
                d = 0.0 if lo - 1 <= py <= hi + 1 else min(abs(lo - py), abs(hi - py))
                if best is None or d < best[0]:
                    best = (d, n)
        return best

    pts = [tuple(map(float, l.split()[:3])) for l in open(pts_path) if l.strip()]
    by_region = defaultdict(int)
    off_mesh = []
    for p in pts:
        b = locate(*p)
        if b is None or b[0] > 15:
            off_mesh.append(p)
        else:
            by_region[region[b[1]]] += 1
    rank = {r: i for i, r in enumerate(order)}
    print(f'points {len(pts)}  off mesh (no polygon within 15 height) {len(off_mesh)}')
    for r, c in sorted(by_region.items(), key=lambda kv: -kv[1]):
        print(f'  region #{rank[r]} (size {sizes[r]} polys): {c} points')
    if entry:
        b = locate(*entry)
        print('entry', entry, '->', 'off mesh' if not b or b[0] > 15 else f'region #{rank[region[b[1]]]} (height diff {b[0]:.1f})')
    if off_mesh:
        print('first off-mesh points:', off_mesh[:8])


if __name__ == '__main__':
    main()
