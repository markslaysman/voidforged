"""Void and Back client files: spell 44892 "Void Portal" (a copy of Bazaar Portal 5824's line) and the dbstr lines.

    python3 build_client.py <dbstr lines file> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Writes <out>/spells_us.txt, <out>/dbstr_us.txt and <out>/Resources/dbstr_us.txt, each keeping its own line endings.
A rerun replaces its own lines instead of adding them twice.
"""
import os
import sys

lines_path, spells_in, dbstr_in, dbstr_res_in, out = sys.argv[1:6]
NEW_ID, SRC_ID, NAME, ZONE_FIELD, DESCNUM_FIELD, DESCNUM = 44892, 5824, b'Void Portal', 3, 155, 1144892


def split(path):
    raw = open(path, 'rb').read()
    nl = b'\r\n' if b'\r\n' in raw[:100000] else b'\n'
    return raw.split(nl), nl


def write(rel, lines, nl):
    path = os.path.join(out, rel)
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'wb').write(nl.join(lines))


def strip_tail(lines):
    tail = []
    while lines and lines[-1] == b'':
        tail.append(lines.pop())
    return tail


new = [l.encode('latin-1') for l in open(lines_path, encoding='latin-1').read().splitlines() if l]
keys = [b'^'.join(l.split(b'^')[:2]) + b'^' for l in new]
for src, rel in ((dbstr_in, 'dbstr_us.txt'), (dbstr_res_in, os.path.join('Resources', 'dbstr_us.txt'))):
    lines, nl = split(src)
    kept = [l for l in lines if not any(l.startswith(k) for k in keys)]
    tail = strip_tail(kept)
    write(rel, kept + new + tail, nl)

lines, nl = split(spells_in)
src = [l for l in lines if l.split(b'^')[0] == str(SRC_ID).encode()]
if len(src) != 1:
    sys.exit(f'spell {SRC_ID} not found once in spells_us.txt')
f = src[0].split(b'^')
if f[1] != b'Bazaar Portal' or f[ZONE_FIELD] != b'bazaar':
    sys.exit(f'client line {SRC_ID} is not the expected Bazaar Portal template')
lines = [l for l in lines if l.split(b'^')[0] != str(NEW_ID).encode()]
tail = strip_tail(lines)
f[0], f[1], f[ZONE_FIELD], f[DESCNUM_FIELD] = str(NEW_ID).encode(), NAME, b'thevoida', str(DESCNUM).encode()
lines.append(b'^'.join(f))
write('spells_us.txt', lines + tail, nl)
print(out, len(new), 'strings, spell', NEW_ID, 'added')
