"""Read the server's Detour navmesh (maps/nav/<zone>.nav) and find paths.

File format (zone/pathfinder_nav_mesh.cpp, PathfinderNavmesh::Load):
    "EQNAVMESH", uint32 version (2), uint32 compressed size, uint32 raw size,
    zlib data -> uint32 tile count, dtNavMeshParams,
    then per tile: uint32 tile ref, uint32 size, Detour tile data.

Tile data is Detour's own layout (submodules/recastnavigation, DetourNavMesh.h):
header, verts, polys, links, detail meshes, detail verts, detail tris,
BV tree, off-mesh connections; each block 4-byte aligned.  The links block was
saved live, so it already holds every neighbour (also across tiles).

Coordinates: Detour is (x, up, z) and EQ is (x, y, z-up), so
detour = (eq.x, eq.z, eq.y), the same swap the server does.

The search mirrors the server's FindPath: nearest polygon at both ends
(extent 5 x 100 x 5), A* over polygons with the same area costs, then
string-pulling (the funnel algorithm) into a straight path.
"""

import heapq
import math
import struct
import zlib

DT_NULL_LINK = 0xFFFFFFFF
DT_EXT_LINK = 0x8000
POLYTYPE_OFFMESH = 1

# area costs from PathfinderNavmesh::FindPath
AREA_COST = {0: 1.0, 1: 3.0, 2: 5.0, 4: 1.0, 5: 2.0, 6: 2.0, 7: 4.0, 8: 1.0, 9: 0.1, 10: 0.1}
# PathingPolyFlags (zone/pathfinder_interface.h)
FLAG_NORMAL, FLAG_WATER, FLAG_LAVA, FLAG_ZONELINE = 1, 2, 4, 8
FLAG_VWATER, FLAG_PORTAL, FLAG_DISABLED = 128, 512, 2048
DEFAULT_INCLUDE = 0xFFFF
# never walk through lava or disabled polygons; water is allowed at the
# server's area cost (3x) unless the caller also excludes FLAG_WATER|FLAG_VWATER
DEFAULT_EXCLUDE = FLAG_LAVA | FLAG_DISABLED


def passable(poly, include=DEFAULT_INCLUDE, exclude=DEFAULT_EXCLUDE):
    return bool(poly.flags & include) and not (poly.flags & exclude)


def _align4(n):
    return (n + 3) & ~3


def _ilog2(v):
    return max(v - 1, 0).bit_length()


class Poly:
    __slots__ = ("tile", "index", "verts", "flags", "area", "ptype", "links", "center",
                 "bmin", "bmax", "detail")

    def __init__(self):
        self.links = []  # (neighbour Poly, edge, side, bmin, bmax)


class NavMesh:
    def __init__(self, path):
        raw = open(path, "rb").read()
        if raw[:9] != b"EQNAVMESH":
            raise ValueError(f"{path}: not an EQ navmesh")
        version, zsize, size = struct.unpack_from("<III", raw, 9)
        if version != 2:
            raise ValueError(f"{path}: navmesh version {version}, expected 2")
        data = zlib.decompress(raw[21:21 + zsize])
        ntiles = struct.unpack_from("<I", data, 0)[0]
        params = struct.unpack_from("<3f2f2i", data, 4)
        self.max_tiles, self.max_polys = params[5], params[6]
        self.poly_bits = _ilog2(self.max_polys)
        self.tile_bits = _ilog2(self.max_tiles)
        self.polys_by_ref = {}
        self.polys = []
        off = 4 + 28
        pending = []
        for _ in range(ntiles):
            tile_ref, tsize = struct.unpack_from("<II", data, off)
            off += 8
            pending.append(self._read_tile(tile_ref, data, off))
            off += tsize
        # resolve links now that every tile is known
        for tile_index, polys, links in pending:
            for p, first in polys:
                li = first
                guard = 0
                while li != DT_NULL_LINK and li < len(links) and guard < 64:
                    ref, nxt, edge, side, bmin, bmax = links[li]
                    n = self.polys_by_ref.get(self._strip_salt(ref))
                    if n is not None:
                        p.links.append((n, edge, side, bmin, bmax))
                    li = nxt
                    guard += 1
        # The server's Detour rebuilds the links between tiles both ways when it loads a
        # tile (connectExtLinks); the saved lists can hold one side only (a rebuilt mesh
        # had 28% one-way, Evantil variant E).  Add the missing way back.
        for p in self.polys:
            for n, edge, side, bmin, bmax in list(p.links):
                if n.ptype == POLYTYPE_OFFMESH or p.ptype == POLYTYPE_OFFMESH:
                    continue  # off-mesh connections are one-way on purpose
                if not any(b is p for b, *_ in n.links):
                    left, right = self._portal(p, edge, side, bmin, bmax)
                    mid = tuple((left[k] + right[k]) / 2 for k in range(3))
                    n.links.append((p, self._edge_toward(n, mid), 0xFF, 0, 255))
        self._build_grid()

    @staticmethod
    def _edge_toward(n, pt):
        """The edge of polygon n whose middle is nearest pt (the opening of the forward link)."""
        k = len(n.verts)

        def d(e):
            a, b = n.verts[e], n.verts[(e + 1) % k]
            return sum(((a[i] + b[i]) / 2 - pt[i]) ** 2 for i in range(3))
        return min(range(k), key=d)

    def tag_regions(self, watermap):
        """Mark polygons that lie in water, lava or zone lines (server water map).

        Sets the same flag bits and area ids the server's pathing uses, so the
        filter and AREA_COST treat them like a navmesh built with liquids.
        Returns {region name: polygon count}.
        """
        from .watermap import LAVA, NAMES, SLIME, VWATER, WATER, ZONELINE, ICE
        flag_area = {WATER: (FLAG_WATER, 1), LAVA: (FLAG_LAVA, 2), VWATER: (FLAG_VWATER, 7),
                     SLIME: (32, 5), ICE: (64, 6)}
        counts = {}
        self.zone_line_polys = []
        for p in self.polys:
            if p.ptype == POLYTYPE_OFFMESH:
                continue
            r = watermap.region(p.center[0], p.center[2], p.center[1] + 1.0)
            if r == 0:
                continue
            counts[NAMES.get(r, str(r))] = counts.get(NAMES.get(r, str(r)), 0) + 1
            if r == ZONELINE:
                p.flags |= FLAG_ZONELINE
                self.zone_line_polys.append(p)
            elif r in flag_area:
                p.flags, p.area = flag_area[r]
        return counts

    def zone_lines(self, eq_pos, max_dist=None):
        """Zone-line polygon centres (EQ coords), nearest first."""
        out = []
        for p in getattr(self, "zone_line_polys", []):
            c = (p.center[0], p.center[2], p.center[1])
            d = math.dist(c[:2], eq_pos[:2])
            if max_dist is None or d <= max_dist:
                out.append((d, c))
        return [c for _, c in sorted(out)]

    def _strip_salt(self, ref):
        return ref & ((1 << (self.tile_bits + self.poly_bits)) - 1)

    def _read_tile(self, tile_ref, data, off):
        h = struct.unpack_from("<15i3f3f3ff", data, off)
        (magic, ver, tx, ty, layer, user, poly_count, vert_count, max_links, dm_count,
         dv_count, dt_count, bv_count, om_count, om_base) = h[:15]
        if ver != 7:
            raise ValueError(f"Detour tile version {ver}, expected 7")
        tile_index = (tile_ref >> self.poly_bits) & ((1 << self.tile_bits) - 1)
        p = off + _align4(100)
        verts = struct.unpack_from(f"<{vert_count * 3}f", data, p)
        p += _align4(12 * vert_count)
        poly_raw = []
        for i in range(poly_count):
            poly_raw.append(struct.unpack_from("<I6H6HHBB", data, p + 32 * i))
        p += _align4(32 * poly_count)
        links = [struct.unpack_from("<IIBBBB", data, p + 12 * i) for i in range(max_links)]
        p += _align4(12 * max_links)
        dmeshes = [struct.unpack_from("<IIBB", data, p + 12 * i) for i in range(dm_count)]
        p += _align4(12 * dm_count)
        dverts = struct.unpack_from(f"<{dv_count * 3}f", data, p)
        p += _align4(12 * dv_count)
        dtris = data[p:p + 4 * dt_count]

        out = []
        for i, pr in enumerate(poly_raw):
            first, vidx, flags, vcount, area_type = pr[0], pr[1:7], pr[13], pr[14], pr[15]
            poly = Poly()
            poly.tile, poly.index = tile_index, i
            poly.flags, poly.area, poly.ptype = flags, area_type & 0x3F, area_type >> 6
            poly.verts = [(verts[3 * v], verts[3 * v + 1], verts[3 * v + 2]) for v in vidx[:vcount]]
            xs = [v[0] for v in poly.verts]
            ys = [v[1] for v in poly.verts]
            zs = [v[2] for v in poly.verts]
            poly.center = (sum(xs) / vcount, sum(ys) / vcount, sum(zs) / vcount)
            poly.bmin, poly.bmax = (min(xs), min(ys), min(zs)), (max(xs), max(ys), max(zs))
            poly.detail = None
            if poly.ptype != POLYTYPE_OFFMESH and i < len(dmeshes):
                vbase, tbase, dvc, dtc = dmeshes[i]
                tris = []
                for t in range(dtc):
                    a, b, c, _ = dtris[4 * (tbase + t):4 * (tbase + t) + 4]
                    tri = []
                    for k in (a, b, c):
                        if k < vcount:
                            tri.append(poly.verts[k])
                        else:
                            j = 3 * (vbase + k - vcount)
                            tri.append((dverts[j], dverts[j + 1], dverts[j + 2]))
                    tris.append(tri)
                poly.detail = tris
            ref = (tile_index << self.poly_bits) | i
            self.polys_by_ref[ref] = poly
            self.polys.append(poly)
            out.append((poly, first))
        return tile_index, out, links

    # ---------------------------------------------------------- spatial lookup
    CELL = 32.0

    def _build_grid(self):
        self.grid = {}
        c = self.CELL
        for poly in self.polys:
            if poly.ptype == POLYTYPE_OFFMESH:
                continue
            for gx in range(int(math.floor(poly.bmin[0] / c)), int(math.floor(poly.bmax[0] / c)) + 1):
                for gz in range(int(math.floor(poly.bmin[2] / c)), int(math.floor(poly.bmax[2] / c)) + 1):
                    self.grid.setdefault((gx, gz), []).append(poly)

    @staticmethod
    def _in_poly_2d(pt, verts):
        x, z = pt[0], pt[2]
        inside = False
        n = len(verts)
        j = n - 1
        for i in range(n):
            xi, zi = verts[i][0], verts[i][2]
            xj, zj = verts[j][0], verts[j][2]
            if ((zi > z) != (zj > z)) and (x < (xj - xi) * (z - zi) / (zj - zi) + xi):
                inside = not inside
            j = i
        return inside

    @staticmethod
    def _closest_on_seg_2d(pt, a, b):
        ax, az, bx, bz = a[0], a[2], b[0], b[2]
        dx, dz = bx - ax, bz - az
        d = dx * dx + dz * dz
        t = 0.0 if d == 0 else max(0.0, min(1.0, ((pt[0] - ax) * dx + (pt[2] - az) * dz) / d))
        return ax + t * dx, az + t * dz

    def poly_height(self, poly, pt):
        """Height of the detail mesh under pt (Detour coords), or None."""
        for a, b, c in poly.detail or ():
            v0x, v0z = c[0] - a[0], c[2] - a[2]
            v1x, v1z = b[0] - a[0], b[2] - a[2]
            v2x, v2z = pt[0] - a[0], pt[2] - a[2]
            denom = v0x * v1z - v0z * v1x
            if abs(denom) < 1e-9:
                continue
            u = (v1z * v2x - v1x * v2z) / denom
            v = (v0x * v2z - v0z * v2x) / denom
            if u >= -1e-4 and v >= -1e-4 and u + v <= 1 + 1e-4:
                return a[1] + (c[1] - a[1]) * u + (b[1] - a[1]) * v
        return None

    def nearest_poly(self, pt, ext=(5.0, 100.0, 5.0), exclude=0):
        """(poly, point on poly) nearest to pt within ext, like findNearestPoly."""
        c = self.CELL
        best, best_pt, best_d = None, None, float("inf")
        seen = set()
        for gx in range(int(math.floor((pt[0] - ext[0]) / c)), int(math.floor((pt[0] + ext[0]) / c)) + 1):
            for gz in range(int(math.floor((pt[2] - ext[2]) / c)), int(math.floor((pt[2] + ext[2]) / c)) + 1):
                for poly in self.grid.get((gx, gz), ()):
                    if id(poly) in seen:
                        continue
                    seen.add(id(poly))
                    if poly.flags & exclude:
                        continue
                    if (poly.bmax[0] < pt[0] - ext[0] or poly.bmin[0] > pt[0] + ext[0] or
                            poly.bmax[2] < pt[2] - ext[2] or poly.bmin[2] > pt[2] + ext[2] or
                            poly.bmax[1] < pt[1] - ext[1] or poly.bmin[1] > pt[1] + ext[1]):
                        continue
                    if self._in_poly_2d(pt, poly.verts):
                        cx, cz = pt[0], pt[2]
                    else:
                        cand = [self._closest_on_seg_2d(pt, poly.verts[i], poly.verts[(i + 1) % len(poly.verts)])
                                for i in range(len(poly.verts))]
                        cx, cz = min(cand, key=lambda q: (q[0] - pt[0]) ** 2 + (q[1] - pt[2]) ** 2)
                    h = self.poly_height(poly, (cx, 0.0, cz))
                    if h is None:
                        h = poly.center[1]
                    d = (cx - pt[0]) ** 2 + (h - pt[1]) ** 2 + (cz - pt[2]) ** 2
                    if d < best_d:
                        best, best_pt, best_d = poly, (cx, h, cz), d
        return best, best_pt

    # ---------------------------------------------------------- path search
    @staticmethod
    def _portal(poly, edge, side, bmin, bmax):
        n = len(poly.verts)
        left, right = poly.verts[edge], poly.verts[(edge + 1) % n]
        if side != 0xFF and (bmin != 0 or bmax != 255):
            t0, t1 = bmin / 255.0, bmax / 255.0
            lerp = lambda a, b, t: tuple(a[k] + (b[k] - a[k]) * t for k in range(3))
            left, right = lerp(poly.verts[edge], poly.verts[(edge + 1) % n], t0), \
                lerp(poly.verts[edge], poly.verts[(edge + 1) % n], t1)
        return left, right

    def _link_portal(self, a, b):
        for n, edge, side, bmin, bmax in a.links:
            if n is b:
                if a.ptype == POLYTYPE_OFFMESH or b.ptype == POLYTYPE_OFFMESH:
                    p = b.verts[0] if b.ptype == POLYTYPE_OFFMESH else a.verts[-1]
                    return p, p
                return self._portal(a, edge, side, bmin, bmax)
        return None

    def find_poly_path(self, start_poly, start_pt, end_poly, end_pt, include=DEFAULT_INCLUDE,
                       exclude=DEFAULT_EXCLUDE, max_nodes=20000):
        def dist(p, q):
            return math.sqrt((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2)

        if start_poly is end_poly:
            return [start_poly], True
        open_heap = [(dist(start_pt, end_pt), 0, id(start_poly), start_poly, start_pt)]
        came = {id(start_poly): None}
        cost = {id(start_poly): 0.0}
        best_poly, best_h = start_poly, dist(start_pt, end_pt)
        counter = 0
        while open_heap and counter < max_nodes:
            _, _, _, poly, pos = heapq.heappop(open_heap)
            counter += 1
            if poly is end_poly:
                best_poly = poly
                break
            for n, edge, side, bmin, bmax in poly.links:
                if not passable(n, include, exclude):
                    continue
                if poly.ptype == POLYTYPE_OFFMESH or n.ptype == POLYTYPE_OFFMESH:
                    npos = n.center
                else:
                    l, r = self._portal(poly, edge, side, bmin, bmax)
                    npos = ((l[0] + r[0]) / 2, (l[1] + r[1]) / 2, (l[2] + r[2]) / 2)
                if n is end_poly:
                    step = dist(pos, npos) + dist(npos, end_pt)
                else:
                    step = dist(pos, npos)
                c = cost[id(poly)] + step * AREA_COST.get(poly.area, 1.0)
                if c < cost.get(id(n), float("inf")):
                    cost[id(n)] = c
                    came[id(n)] = poly
                    h = dist(npos, end_pt)
                    if h < best_h:
                        best_poly, best_h = n, h
                    heapq.heappush(open_heap, (c + h, counter, id(n), n, npos))
        path, p = [], best_poly
        while p is not None:
            path.append(p)
            p = came[id(p)]
        path.reverse()
        return path, best_poly is end_poly

    @staticmethod
    def _tri_area2(a, b, c):
        return (c[0] - a[0]) * (b[2] - a[2]) - (b[0] - a[0]) * (c[2] - a[2])

    def straight_path(self, start_pt, end_pt, polys):
        """Funnel algorithm over the portals between consecutive polygons."""
        portals = [(start_pt, start_pt)]
        for a, b in zip(polys, polys[1:]):
            lr = self._link_portal(a, b)
            if lr is None:
                break
            portals.append(lr)
        portals.append((end_pt, end_pt))
        # Detour's portal order is (left, right) as seen walking through it.
        pts = [start_pt]
        apex, left, right = start_pt, portals[0][0], portals[0][1]
        ai = li = ri = 0
        i = 1
        while i < len(portals):
            pl, pr = portals[i]
            if self._tri_area2(apex, right, pr) <= 0.0:
                if apex == right or self._tri_area2(apex, left, pr) > 0.0:
                    right, ri = pr, i
                else:
                    pts.append(left)
                    apex, ai = left, li
                    left = right = apex
                    li = ri = ai
                    i = ai + 1
                    continue
            if self._tri_area2(apex, left, pl) >= 0.0:
                if apex == left or self._tri_area2(apex, right, pl) < 0.0:
                    left, li = pl, i
                else:
                    pts.append(right)
                    apex, ai = right, ri
                    left = right = apex
                    li = ri = ai
                    i = ai + 1
                    continue
            i += 1
        if pts[-1] != end_pt:
            pts.append(end_pt)
        return pts

    def find_path(self, start_eq, end_eq, exclude=DEFAULT_EXCLUDE):
        """EQ (x, y, z) to EQ (x, y, z): list of EQ waypoints, plus a 'complete' flag.

        An incomplete path ends at the reachable point nearest the goal, as on
        the server (partial = true).
        """
        s = (start_eq[0], start_eq[2], start_eq[1])
        e = (end_eq[0], end_eq[2], end_eq[1])
        sp, spt = self.nearest_poly(s)  # where we stand, whatever it is
        for wide in (15.0, 30.0):
            if sp is not None:
                break
            # standing just off the mesh (a rift start point beside it): step onto the nearest edge
            sp, spt = self.nearest_poly(s, ext=(wide, 100.0, wide))
        ep, ept = self.nearest_poly(e, exclude=exclude)
        if sp is None or ep is None:
            return [], False
        polys, complete = self.find_poly_path(sp, spt, ep, ept, exclude=exclude)
        if not complete:
            last = polys[-1]
            _, ept = last, self.nearest_point_on(last, e)
        pts = self.straight_path(spt, ept, polys)
        return [(p[0], p[2], p[1]) for p in pts], complete

    def nearest_point_on(self, poly, pt):
        if self._in_poly_2d(pt, poly.verts):
            cx, cz = pt[0], pt[2]
        else:
            cand = [self._closest_on_seg_2d(pt, poly.verts[i], poly.verts[(i + 1) % len(poly.verts)])
                    for i in range(len(poly.verts))]
            cx, cz = min(cand, key=lambda q: (q[0] - pt[0]) ** 2 + (q[1] - pt[2]) ** 2)
        h = self.poly_height(poly, (cx, 0.0, cz))
        return cx, (poly.center[1] if h is None else h), cz

    def ground_z(self, x, y, z_hint):
        """Navmesh ground height (EQ z) at EQ (x, y), nearest to z_hint."""
        poly, pt = self.nearest_poly((x, z_hint, y), ext=(2.0, 50.0, 2.0))
        return None if poly is None else pt[1]

    def reachable_from(self, eq_pos, exclude=DEFAULT_EXCLUDE):
        """Every polygon connected to the one under eq_pos (through passable ones)."""
        start, _ = self.nearest_poly((eq_pos[0], eq_pos[2], eq_pos[1]))
        if start is None:
            return []
        seen, stack = {id(start): start}, [start]
        while stack:
            p = stack.pop()
            for n, *_ in p.links:
                if id(n) not in seen and not (n.flags & exclude):
                    seen[id(n)] = n
                    stack.append(n)
        return list(seen.values())

    def random_point(self, rng, near=None, radius=None, polys=None):
        """A random walkable point (EQ coords), optionally within radius of near.

        Pass `polys` (e.g. reachable_from(...)) to stay on connected ground.
        """
        cands = [p for p in (polys if polys is not None else self.polys)
                 if p.ptype != POLYTYPE_OFFMESH and p.links]
        if near is not None and radius:
            cands = [p for p in cands if (p.center[0] - near[0]) ** 2 + (p.center[2] - near[1]) ** 2
                     <= radius * radius] or cands
        p = rng.choice(cands)
        return p.center[0], p.center[2], p.center[1]
