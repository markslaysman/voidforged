# Adds the custom spells the client has to know (set bonus procs it sees cast, e.g. Hail of Arrows I-V) to a
# player's EverQuest spells_us.txt.
#   python add_spells.py <EverQuest folder>/spells_us.txt [tier_gear.json]
# Each spell is a copy of its "copy" spell's line with the new id and name (damage is server-side only); raid_*
# spells (raid augment focus ranks) also carry their effect values, so the item window shows them.
# Lines with the same id are replaced; the original is kept as spells_us.txt.bak.
import json, os, shutil, sys

if len(sys.argv) < 2:
    sys.exit('usage: add_spells.py <spells_us.txt> [tier_gear.json]')

target = sys.argv[1]
config = sys.argv[2] if len(sys.argv) > 2 else os.path.join(
    os.path.dirname(os.path.abspath(__file__)), '..', '..', 'dynamic_items', 'tier_gear.json')

spells = [s for s in json.load(open(config, encoding='utf-8'))['custom_spells'] if 'id' in s]
ids = {s['key']: s['id'] for s in spells}

# spells_us.txt fields for effect slot n (1-12): base 19+n, limit 31+n, max 43+n, formula 73+n, effect id 85+n
def set_effects(parts, effects):
    """Write effect overrides into the client line, so the item window shows the new values."""
    for slot, (eid, base, limit, *rest) in effects.items():
        n = int(slot)
        parts[85 + n] = str(eid)
        parts[19 + n] = str(base)
        parts[31 + n] = str(ids[limit] if isinstance(limit, str) else limit)
        parts[43 + n] = str(rest[0]) if rest else '0'
        if len(rest) > 1:
            parts[73 + n] = str(rest[1])


# spells_us.txt fields for plain columns a custom spell may set ("set" in tier_gear.json)
CLIENT_FIELDS = {'buffdurationformula': 16, 'buffduration': 17}
raw = open(target, 'rb').read()
newline = '\r\n' if b'\r\n' in raw else '\n'
lines = [l for l in raw.decode('latin-1').splitlines() if l]
by_id = {int(l.split('^', 1)[0]): l for l in lines}

added = replaced = 0
for s in spells:
    parts = by_id[s['copy']].split('^')
    parts[0], parts[1] = str(s['id']), s['name']
    if s['key'].startswith(('raid_', 'vault_', 'wfocus_')):  # raid augment ranks and vault spells show their own values; older entries keep the copied line
        set_effects(parts, s['effects'])
        for col, v in s.get('set', {}).items():  # plain columns the client shows (buff duration)
            parts[CLIENT_FIELDS[col]] = str(v)
    if s['id'] in by_id:
        replaced += 1
    else:
        added += 1
    by_id[s['id']] = '^'.join(parts)

if not os.path.exists(target + '.bak'):
    shutil.copy2(target, target + '.bak')

ending = newline if raw.endswith(newline.encode()) else ''  # stock file has no final newline; keep it that way
open(target, 'w', encoding='latin-1', newline='').write(newline.join(by_id[i] for i in sorted(by_id)) + ending)
print(f'{target}: {replaced} replaced, {added} added')
