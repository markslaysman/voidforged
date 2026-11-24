"""Adds the 24 raid augment proc ranks to the live client files (Sunday step 60_raid_aug_procs).

    python3 build_client.py <spells.json> <spells_us.txt> <dbstr_us.txt> <Resources/dbstr_us.txt> <out dir>

Writes <out dir>/spells_us.txt, dbstr_us.txt and Resources/dbstr_us.txt. Each spell line is a copy of its "copy" spell's
live line with the new id, name, effect values, buff duration and description number; only these 24 ids change.
"""
import json
import os
import sys

cfg_path, spells_in, dbstr_in, dbstr_res_in, out = sys.argv[1:6]
cfg = json.load(open(cfg_path, encoding='utf-8'))
DESCNUM_FIELD = 155
CLIENT_FIELDS = {'buffdurationformula': 16, 'buffduration': 17}


def read_lines(path):
    raw = open(path, 'rb').read()
    nl = '\r\n' if b'\r\n' in raw else '\n'
    return [l for l in raw.decode('latin-1').splitlines() if l], nl, raw.endswith(nl.encode())


def write_lines(path, lines, nl, final):
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    open(path, 'w', encoding='latin-1', newline='').write(nl.join(lines) + (nl if final else ''))


# spells_us.txt: fields for effect slot n (1-12): base 19+n, limit 31+n, max 43+n, formula 73+n, effect id 85+n
lines, nl, final = read_lines(spells_in)
by_id = {int(l.split('^', 1)[0]): l for l in lines}
for s in cfg['spells']:
    parts = by_id[s['copy']].split('^')
    parts[0], parts[1] = str(s['id']), s['name']
    for slot, (eid, base, limit, *rest) in s['effects'].items():
        n = int(slot)
        parts[85 + n], parts[19 + n], parts[31 + n] = str(eid), str(base), str(limit)
        parts[43 + n] = str(rest[0]) if rest else '0'
        if len(rest) > 1:
            parts[73 + n] = str(rest[1])
    for col, v in s.get('set', {}).items():
        parts[CLIENT_FIELDS[col]] = str(v)
    parts[DESCNUM_FIELD] = str(cfg['desc_base'] + s['id'] % 100000)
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
