"""Which creature models the RoF2 client loads in a zone (used by gen_rift_appearances.py, 2026-11-30).

A zone draws a model only if its code is in one of:
  - a file Resources/GlobalLoad.txt loads (every zone)
  - the zone's own <zone>_chr.s3d / <zone>_chr2.s3d
  - a file named in <zone>_chr.txt (code,file lines)
Anything else is drawn as the default placeholder model (a "Doug").
Model codes come from .wld actor definitions in .s3d files and .mod/.mds names in .eqg files.
Race -> code comes from the RoF2 client's model table (hailstone src/game/race_models.inc).
"""
import functools
import os
import re
import struct
import zlib

_KEY = bytes([0x95, 0x3A, 0xC5, 0x2A, 0x95, 0x7A, 0x95, 0x6A])


def _pfs(path):
    data = open(path, "rb").read()
    d, = struct.unpack_from("<I", data, 0)
    n, = struct.unpack_from("<I", data, d)
    ents = sorted([struct.unpack_from("<III", data, d + 4 + i * 12) for i in range(n)], key=lambda e: e[1])

    def read(off, size):
        out = b""
        while len(out) < size:
            dl, _ = struct.unpack_from("<II", data, off)
            off += 8
            out += zlib.decompress(data[off:off + dl])
            off += dl
        return out

    blobs = [read(o, s) for _, o, s in ents]
    nb = blobs[-1]
    count, = struct.unpack_from("<I", nb, 0)
    p, names = 4, []
    for _ in range(count):
        ln, = struct.unpack_from("<I", nb, p)
        p += 4
        names.append(nb[p:p + ln - 1].decode("latin1").lower())
        p += ln
    return dict(zip(names, blobs[:-1]))


class ClientModels:
    def __init__(self, client_dir, race_models_inc, extra_global=()):
        self.dir = client_dir
        self.race_code = {}
        for m in re.finditer(r'NMSC_RACE_MODEL\((\d+), (\d+), "(\w+)"', open(race_models_inc).read()):
            self.race_code[(int(m[1]), int(m[2]))] = m[3].lower()
        self.global_codes = set()
        for line in open(os.path.join(client_dir, "Resources", "GlobalLoad.txt"), errors="replace"):
            f = line.strip().split(",")
            if len(f) >= 4:
                self.global_codes |= self.codes_in(f[3].strip())
        for name in extra_global:
            self.global_codes |= self.codes_in(name)

    @functools.lru_cache(None)
    def codes_in(self, name):
        base = name.lower()
        for ext in (".s3d", ".eqg"):
            if base.endswith(ext):
                base = base[:-4]
        out = set()
        for ext in (".s3d", ".eqg"):
            path = os.path.join(self.dir, base + ext)
            if not os.path.exists(path):
                continue
            try:
                files = _pfs(path)
            except Exception:
                continue
            for fname, blob in files.items():
                if fname.endswith(".wld"):
                    hs, = struct.unpack_from("<I", blob, 20)
                    h = bytes(b ^ _KEY[i % 8] for i, b in enumerate(blob[28:28 + hs]))
                    out |= {m.decode().lower() for m in re.findall(rb"([A-Z0-9]{3})_ACTORDEF", h)}
                elif fname.endswith((".mod", ".mds")):
                    out.add(fname.rsplit(".", 1)[0][:3])
        return frozenset(out)

    @functools.lru_cache(None)
    def zone_codes(self, zone):
        s = set(self.global_codes) | self.codes_in(zone + "_chr") | self.codes_in(zone + "_chr2")
        p = os.path.join(self.dir, zone + "_chr.txt")
        if os.path.exists(p):
            for line in list(open(p, errors="replace"))[1:]:
                parts = line.strip().split(",")
                if len(parts) == 2:
                    s.add(parts[0].strip().lower())
                    s |= self.codes_in(parts[1].strip())
        return frozenset(s)

    def code(self, race, gender):
        return (self.race_code.get((race, gender)) or self.race_code.get((race, 2))
                or self.race_code.get((race, 0)) or self.race_code.get((race, 1)))

    def drawn_in(self, zone, race, gender):
        c = self.code(race, gender)
        return c is not None and c in self.zone_codes(zone)

    def drawn_everywhere(self, race, gender):
        c = self.code(race, gender)
        return c is not None and c in self.global_codes
