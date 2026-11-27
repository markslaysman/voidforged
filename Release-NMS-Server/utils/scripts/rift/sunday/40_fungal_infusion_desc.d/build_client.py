"""Replace dbstr lines in both client dbstr_us.txt files (each keeps its own line endings).

    python3 build_client.py <dbstr lines file> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>
"""
import os
import sys

lines_path, dbstr_in, dbstr_res_in, out = sys.argv[1:5]
new = [l.encode('latin-1') for l in open(lines_path, encoding='latin-1').read().splitlines() if l]
keys = [b'^'.join(l.split(b'^')[:2]) + b'^' for l in new]
for src, rel in ((dbstr_in, 'dbstr_us.txt'), (dbstr_res_in, os.path.join('Resources', 'dbstr_us.txt'))):
    raw = open(src, 'rb').read()
    nl = b'\r\n' if b'\r\n' in raw[:100000] else b'\n'
    lines = raw.split(nl)
    hits = 0
    for i, l in enumerate(lines):
        for k, n in zip(keys, new):
            if l.startswith(k):
                lines[i] = n
                hits += 1
    if hits != len(new):
        sys.exit(f'{rel}: replaced {hits} of {len(new)} lines')
    path = os.path.join(out, rel)
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'wb').write(nl.join(lines))
print(out, len(new), 'strings replaced')
