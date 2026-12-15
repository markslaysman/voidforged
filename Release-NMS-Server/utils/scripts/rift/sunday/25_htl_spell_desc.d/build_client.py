"""Hold the Line spell descriptions: dbstr lines, and spells_us.txt field 156 (descnum) of 44850-44863 pointing at them.

    python3 build_client.py <dbstr lines file> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Writes <out>/spells_us.txt, <out>/dbstr_us.txt and <out>/Resources/dbstr_us.txt, each keeping its own line endings.
"""
import os
import sys

lines_path, spells_in, dbstr_in, dbstr_res_in, out = sys.argv[1:6]
SPELLS, DESCNUM_FIELD = range(44850, 44864), 155  # 0-based field 155 = spells_us.txt field 156


def split(path):
    raw = open(path, 'rb').read()
    nl = b'\r\n' if b'\r\n' in raw[:100000] else b'\n'
    return raw.split(nl), nl


def write(rel, lines, nl):
    path = os.path.join(out, rel)
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'wb').write(nl.join(lines))


new = [l.encode('latin-1') for l in open(lines_path, encoding='latin-1').read().splitlines() if l]
keys = [b'^'.join(l.split(b'^')[:2]) + b'^' for l in new]
for src, rel in ((dbstr_in, 'dbstr_us.txt'), (dbstr_res_in, os.path.join('Resources', 'dbstr_us.txt'))):
    lines, nl = split(src)
    kept = [l for l in lines if not any(l.startswith(k) for k in keys)]
    tail = []
    while kept and kept[-1] == b'':
        tail.append(kept.pop())
    write(rel, kept + new + tail, nl)

lines, nl = split(spells_in)
hits = 0
for i, l in enumerate(lines):
    f = l.split(b'^')
    if f and f[0].isdigit() and int(f[0]) in SPELLS:
        f[DESCNUM_FIELD] = str(1100000 + int(f[0]) % 100000).encode()
        lines[i] = b'^'.join(f)
        hits += 1
if hits != len(SPELLS):
    sys.exit(f'found {hits} of {len(SPELLS)} spells in spells_us.txt')
# 44885-44891: copies of Costume Change (11657) for the scripted items, appended (replaced if a rerun finds them)
COPIES = {44885: 'Chronal Ascension', 44886: 'Call of Heroes', 44887: 'Avengers, Assemble', 44888: 'Potion of Chronal Fortune',
          44889: 'Potion of Chronal Momentum', 44890: 'Tribute Token', 44891: 'Rift Skip Ticket'}
src = [l for l in lines if l.split(b'^')[0] == b'11657']
if len(src) != 1:
    sys.exit('spell 11657 not found once in spells_us.txt')
lines = [l for l in lines if not (l.split(b'^')[0].isdigit() and int(l.split(b'^')[0]) in COPIES)]
tail = []
while lines and lines[-1] == b'':
    tail.append(lines.pop())
for sid, name in COPIES.items():
    f = src[0].split(b'^')
    f[0], f[1], f[DESCNUM_FIELD] = str(sid).encode(), name.encode('latin-1'), str(1100000 + sid % 100000).encode()
    lines.append(b'^'.join(f))
lines += tail
write('spells_us.txt', lines, nl)
print(out, len(new), 'strings,', hits, 'spells descnum set,', len(COPIES), 'spells added')
