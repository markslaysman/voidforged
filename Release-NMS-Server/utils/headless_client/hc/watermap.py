"""Read the server's water maps (maps/water/<zone>.wtr): water, lava, zone lines.

zone/water_map.cpp: "EQEMUWATER", uint32 version, then
  V1 (water_map_v1.cpp): uint32 node count, ZBSP_Node[count] (36 bytes:
      int32 node_number, float normal[3], float splitdistance, int32 region,
      int32 special, int32 left, int32 right).  Leaves carry the region type
      in `special`.
  V2 (water_map_v2.cpp): uint32 region count, then per region uint32 type and
      12 floats (position, rotation in degrees, scale, extents): an oriented box.
Both look points up as (eq.y, eq.x, eq.z).

The server's navmeshes here carry no liquid flags (every polygon is "normal"),
so the pathfinder tags polygons from this map instead.
"""

import math
import struct

NORMAL, WATER, LAVA, ZONELINE, PVP, SLIME, ICE, VWATER = 0, 1, 2, 3, 4, 5, 6, 7
NAMES = {0: "normal", 1: "water", 2: "lava", 3: "zoneline", 4: "pvp", 5: "slime", 6: "ice", 7: "vwater"}


def _rot_matrix(rx, ry, rz):
    """glm-style column-major rot_z * rot_y * rot_x, returned as row-major 3x3."""
    cx, sx, cy, sy, cz, sz = math.cos(rx), math.sin(rx), math.cos(ry), math.sin(ry), math.cos(rz), math.sin(rz)
    # glm stores m[col][row]; the C++ sets rot_x[2][1] = -sin -> row 1, col 2
    rxm = [[1, 0, 0], [0, cx, -sx], [0, sx, cx]]
    rym = [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]
    rzm = [[cz, -sz, 0], [sz, cz, 0], [0, 0, 1]]

    def mul(a, b):
        return [[sum(a[i][k] * b[k][j] for k in range(3)) for j in range(3)] for i in range(3)]

    return mul(mul(rzm, rym), rxm)


class _Box:
    def __init__(self, rtype, pos, rot, scale, ext):
        self.rtype = rtype
        self.pos = pos
        r = _rot_matrix(*(a * 3.14159 / 180.0 for a in rot))
        # transform = T * S * R; inverse = R^T * S^-1 * T^-1
        self.rt = [[r[j][i] for j in range(3)] for i in range(3)]
        self.inv_scale = [1.0 / s if s else 0.0 for s in scale]
        self.ext = [abs(e) for e in ext]
        # loose bounding sphere for a quick reject
        self.radius = max(abs(s) for s in scale) * math.sqrt(sum(e * e for e in self.ext))

    def contains(self, p):
        d = [p[i] - self.pos[i] for i in range(3)]
        if d[0] * d[0] + d[1] * d[1] + d[2] * d[2] > self.radius * self.radius:
            return False
        q = [d[i] * self.inv_scale[i] for i in range(3)]
        b = [sum(self.rt[i][k] * q[k] for k in range(3)) for i in range(3)]
        return all(-self.ext[i] <= b[i] <= self.ext[i] for i in range(3))


class WaterMap:
    def __init__(self, path):
        data = open(path, "rb").read()
        if data[:10] != b"EQEMUWATER":
            raise ValueError(f"{path}: not a water map")
        self.version = struct.unpack_from("<I", data, 10)[0]
        if self.version == 1:
            n = struct.unpack_from("<I", data, 14)[0]
            self.nodes = [struct.unpack_from("<i4fiiii", data, 18 + 36 * i) for i in range(n)]
        elif self.version == 2:
            n = struct.unpack_from("<I", data, 14)[0]
            self.boxes = []
            off = 18
            for _ in range(n):
                v = struct.unpack_from("<I12f", data, off)
                off += 52
                self.boxes.append(_Box(v[0], v[1:4], v[4:7], v[7:10], v[10:13]))
        else:
            raise ValueError(f"{path}: water map version {self.version}")

    def region(self, x, y, z):
        """Region type at EQ (x, y, z)."""
        p = (y, x, z)
        if self.version == 2:
            for b in self.boxes:
                if b.contains(p):
                    return b.rtype
            return NORMAL
        node_number = 1
        nodes = self.nodes
        for _ in range(len(nodes) + 1):
            if node_number <= 0 or node_number > len(nodes):
                return NORMAL
            _, nx, ny, nz, split, _, special, left, right = nodes[node_number - 1]
            if left == 0 and right == 0:
                return special if special in NAMES else NORMAL
            dist = p[0] * nx + p[1] * ny + p[2] * nz + split
            if dist == 0.0:
                return NORMAL
            if dist > 0.0:
                if left == 0:
                    return NORMAL
                node_number = left
            else:
                if right == 0:
                    return NORMAL
                node_number = right
        return NORMAL
