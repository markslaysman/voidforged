"""Adds the heal trickles to the live client files (Sunday step 70_heal_trickles).

    python3 build_client.py <spells.json> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Writes <out dir>/spells_us.txt, dbstr_us.txt and Resources/dbstr_us.txt. Each new spell line is a copy of its "copy"
spell's live line with the new id, name and heal; the proc spells get their recourse link; the proc descriptions
are replaced. Nothing else changes.
"""
import json
import os
import sys

cfg_path, spells_in, dbstr_in, dbstr_res_in, out = sys.argv[1:6]
cfg = json.load(open(cfg_path, encoding='utf-8'))
BASE1, MAX1, RECOURSE = 20, 44, 150  # spells_us.txt fields (0-based): effect 1 base, effect 1 max, RecourseLink


def read_lines(path):
    raw = open(path, 'rb').read()
    nl = '\r\n' if b'\r\n' in raw else '\n'
    return [l for l in raw.decode('latin-1').splitlines() if l], nl, raw.endswith(nl.encode())


def write_lines(path, lines, nl, final):
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'w', encoding='latin-1', newline='').write(nl.join(lines) + (nl if final else ''))


lines, nl, final = read_lines(spells_in)
by_id = {int(l.split('^', 1)[0]): l for l in lines}
for s in cfg['new']:
    if s['id'] in by_id:
        sys.exit(f"{s['id']} is already in the client file")
    parts = by_id[s['copy']].split('^')
    parts[0], parts[1] = str(s['id']), s['name']
    parts[BASE1], parts[MAX1] = str(s['heal']), str(s['heal'])
    parts[RECOURSE] = '0'
    by_id[s['id']] = '^'.join(parts)
for proc, link in cfg['recourse'].items():
    parts = by_id[int(proc)].split('^')
    parts[RECOURSE] = str(link)
    by_id[int(proc)] = '^'.join(parts)
write_lines(os.path.join(out, 'spells_us.txt'), [by_id[i] for i in sorted(by_id)], nl, final)

# dbstr_us.txt: "<id>^6^<text>^0" lines, replaced or appended
for src, dst in ((dbstr_in, 'dbstr_us.txt'), (dbstr_res_in, os.path.join('Resources', 'dbstr_us.txt'))):
    lines, nl, final = read_lines(src)
    new = {f"{cfg['desc_base'] + int(i) % 100000}^6^": f"{cfg['desc_base'] + int(i) % 100000}^6^{t}^0"
           for i, t in cfg['desc'].items()}
    kept = [l for l in lines if not any(l.startswith(k) for k in new)]
    write_lines(os.path.join(out, dst), kept + list(new.values()), nl, final)
print(out, len(cfg['new']), 'new spells,', len(cfg['recourse']), 'recourse links,', len(cfg['desc']), 'descriptions')
