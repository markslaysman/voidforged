"""Vault Resonance description: one dbstr line, and spells_us.txt field 156 (descnum) of spell 44690 pointing at it.

    python3 build_client.py <dbstr lines file> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Writes <out>/spells_us.txt, <out>/dbstr_us.txt and <out>/Resources/dbstr_us.txt, each keeping its own line endings.
"""
import os
import sys

lines_path, spells_in, dbstr_in, dbstr_res_in, out = sys.argv[1:6]
SPELL, DESCNUM_FIELD = 44690, 155  # 0-based field 155 = spells_us.txt field 156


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
    if f and f[0] == str(SPELL).encode():
        f[DESCNUM_FIELD] = b'1144690'
        lines[i] = b'^'.join(f)
        hits += 1
if hits != 1:
    sys.exit(f'spell {SPELL} found {hits} times in spells_us.txt')
write('spells_us.txt', lines, nl)
print(out, len(new), 'strings, spell', SPELL, 'descnum set')
