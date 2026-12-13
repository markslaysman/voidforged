"""Adds the 15 Void Rage spells to the live client files (Sunday step 10_void_rage).

    python3 build_client.py <spells.json> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Writes <out dir>/spells_us.txt, dbstr_us.txt and Resources/dbstr_us.txt. Each spell line is a copy of its "copy" spell's
live line (Battle Cry 44751) with the new id, name, all 12 effect slots, the plain fields in "fields" (field index ->
value: duration, target type, ...) and its tier's description number; nothing else changes.
"""
import json
import os
import sys

cfg_path, spells_in, dbstr_in, dbstr_res_in, out = sys.argv[1:6]
cfg = json.load(open(cfg_path, encoding='utf-8'))
DESCNUM_FIELD = 155


def read_lines(path):
    raw = open(path, 'rb').read()
    nl = '\r\n' if b'\r\n' in raw else '\n'
    return [l for l in raw.decode('latin-1').splitlines() if l], nl, raw.endswith(nl.encode())


def write_lines(path, lines, nl, final):
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'w', encoding='latin-1', newline='').write(nl.join(lines) + (nl if final else ''))


# spells_us.txt: fields for effect slot n (1-12): base 19+n, limit 31+n, max 43+n, effect id 85+n
lines, nl, final = read_lines(spells_in)
by_id = {int(l.split('^', 1)[0]): l for l in lines}
for s in cfg['spells']:
    if s['id'] in by_id:
        sys.exit(f"{s['id']} is already in the client file")
    parts = by_id[s['copy']].split('^')
    # the template must still look like the song-window Battle Cry this step was written against
    if (parts[1], parts[16], parts[17], parts[98], parts[154]) != ('Battle Cry', '3', '10', '3', '1'):
        sys.exit(f"client line {s['copy']} is not the expected Battle Cry template")
    parts[0], parts[1] = str(s['id']), s['name']
    for n in range(1, 13):
        eid, base, limit, *rest = s['effects'][str(n)]
        parts[85 + n], parts[19 + n], parts[31 + n] = str(eid), str(base), str(limit)
        parts[43 + n] = str(rest[0]) if rest else '0'
    for idx, v in s['fields'].items():
        if int(idx) == 1:
            continue
        parts[int(idx)] = str(v)
    parts[DESCNUM_FIELD] = str(cfg['desc_base'] + s['desc_id'] % 100000)
    by_id[s['id']] = '^'.join(parts)
write_lines(os.path.join(out, 'spells_us.txt'), [by_id[i] for i in sorted(by_id)], nl, final)

# dbstr_us.txt: "<id>^6^<text>^0" lines, replaced or appended
for src, dst in ((dbstr_in, 'dbstr_us.txt'), (dbstr_res_in, os.path.join('Resources', 'dbstr_us.txt'))):
    lines, nl, final = read_lines(src)
    new = {f"{cfg['desc_base'] + int(i) % 100000}^6^": f"{cfg['desc_base'] + int(i) % 100000}^6^{t}^0"
           for i, t in cfg['desc'].items()}
    kept = [l for l in lines if not any(l.startswith(k) for k in new)]
    write_lines(os.path.join(out, dst), kept + list(new.values()), nl, final)
print(out, len(cfg['spells']), 'spells,', len(cfg['desc']), 'descriptions')
