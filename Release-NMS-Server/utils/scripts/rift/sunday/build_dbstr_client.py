"""Replaces or appends dbstr lines in the live client string files (Sunday steps that only add strings).

    python3 build_client.py <dbstr lines file> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Each line in the lines file is "<id>^<type>^<text>^0"; a live line with the same id and type is replaced.
Writes <out dir>/dbstr_us.txt and <out dir>/Resources/dbstr_us.txt.
"""
import os
import sys

lines_path, dbstr_in, dbstr_res_in, out = sys.argv[1:5]


def read_lines(path):
    raw = open(path, 'rb').read()
    nl = '\r\n' if b'\r\n' in raw else '\n'
    return [l for l in raw.decode('latin-1').splitlines() if l], nl, raw.endswith(nl.encode())


new = [l for l in open(lines_path, encoding='latin-1').read().splitlines() if l]
keys = ['^'.join(l.split('^')[:2]) + '^' for l in new]
for src, dst in ((dbstr_in, 'dbstr_us.txt'), (dbstr_res_in, os.path.join('Resources', 'dbstr_us.txt'))):
    lines, nl, final = read_lines(src)
    kept = [l for l in lines if not any(l.startswith(k) for k in keys)]
    path = os.path.join(out, dst)
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'w', encoding='latin-1', newline='').write(nl.join(kept + new) + (nl if final else ''))
print(out, len(new), 'strings')
