"""Builds the Sunday queue step for the raid augment proc ladders (user 2026-11-23: stage it for Sunday 11-29).

    python make_raid_aug_procs_step.py <out dir>

Writes <out dir>/60_raid_aug_procs.sh and <out dir>/60_raid_aug_procs.d/ (copy both to ~/voidforged/sunday/queue/):
  backup.sql   items_bak_2026_11_29_raidprocs: every raid tier copy (965000-965399) as it is before the change
  change.sql   rift/sql/2026_11_29_01_raid_aug_procs.sql + the 24 proc ranks' descriptions (db_str type 6, descnum)
  revert.sql   puts the raid tier copies back from the backup table, removes the 24 spells and their descriptions
  spells.json  the 24 spells (from tier_gear.json) and their descriptions, for build_client.py
  build_client.py  adds them to the live spells_us.txt and dbstr_us.txt at apply time
Run rift/gen_raid_aug_procs_sql.py first.
"""
import json
import os
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RIFT = os.path.dirname(HERE)
tg = json.load(open(os.path.join(RIFT, '..', 'dynamic_items', 'tier_gear.json'), encoding='utf-8'))
DESC_BASE = 1100000
spells = [s for s in tg['custom_spells'] if 44761 <= s.get('id', 0) <= 44784]
assert len(spells) == 24
by_key = {s['key']: s for s in spells}


def base(key, spa):
    for eid, b, *_ in by_key[key]['effects'].values():
        if eid == spa:
            return abs(b)
    raise KeyError(key)


desc = {}
for rt in range(1, 5):
    blade = by_key[f'raid_blade_{rt}']
    desc[by_key[f'raid_hstrike_{rt}']['id']] = f"Each strike has a chance to heal you for {base(f'raid_hstrike_{rt}', 0):,} hit points."
    desc[by_key[f'raid_gelid_{rt}']['id']] = f"Each strike has a chance to blast your target with frost for {base(f'raid_gelid_{rt}', 0):,} damage."
    desc[by_key[f'raid_replen_{rt}']['id']] = (f"Each strike has a chance to restore {base(f'raid_replen_{rt}', 15):,} mana and "
                                               f"{base(f'raid_replen_{rt}', 189):,} endurance to you.")
    desc[blade['id']] = (f"Each strike has a chance to give you {base(f'raid_blade_{rt}', 119) - 100}% overhaste for "
                         f"{blade['set']['buffduration'] * 6} seconds.")
    desc[by_key[f'raid_runic_{rt}']['id']] = (f"Each strike has a chance to cover you in a rune that absorbs "
                                              f"{base(f'raid_runic_{rt}', 55):,} damage for 72 minutes.")
    desc[by_key[f'raid_siphon_{rt}']['id']] = (f"Each strike has a chance to drain {base(f'raid_siphon_{rt}', 0):,} hit points "
                                               f"from your target and heal you for the same.")
assert len(desc) == 24
for t in desc.values():
    assert '^' not in t and "'" not in t


def sq(s):
    return "'" + s.replace("'", "''") + "'"


out = sys.argv[1]
d = os.path.join(out, '60_raid_aug_procs.d')
os.makedirs(d, exist_ok=True)
ids = ', '.join(str(s['id']) for s in spells)
descnums = ', '.join(str(DESC_BASE + s['id'] % 100000) for s in spells)
lo, hi = tg['raid_augments']['item_base'] + 100, tg['raid_augments']['item_base'] + 100 * tg['raid_augments']['raid_tiers'] + 99

open(os.path.join(d, 'backup.sql'), 'w', newline='\n').write(
    '-- Raid tier copies before the proc ladders (Sunday 2026-11-29 step 60_raid_aug_procs)\n'
    f'CREATE TABLE IF NOT EXISTS items_bak_2026_11_29_raidprocs AS SELECT * FROM items WHERE id BETWEEN {lo} AND {hi};\n')

change = open(os.path.join(RIFT, 'sql', '2026_11_29_01_raid_aug_procs.sql'), encoding='utf-8').read()
assert change.rstrip().endswith('COMMIT;')
desc_sql = ['-- Descriptions of the 24 proc ranks (client dbstr_us.txt gets the same lines)',
            f'DELETE FROM db_str WHERE type = 6 AND id IN ({descnums});',
            'INSERT INTO db_str (id, type, value) VALUES']
desc_sql.append(',\n'.join(f'({DESC_BASE + i % 100000}, 6, {sq(t)})' for i, t in sorted(desc.items())) + ';')
desc_sql += [f'UPDATE spells_new SET descnum = {DESC_BASE + i % 100000} WHERE id = {i};' for i in sorted(desc)]
change = change.rstrip()[:-len('COMMIT;')] + '\n'.join(desc_sql) + '\n\nCOMMIT;\n'
open(os.path.join(d, 'change.sql'), 'w', newline='\n').write(change)

open(os.path.join(d, 'revert.sql'), 'w', newline='\n').write('\n'.join([
    '-- Undo of 60_raid_aug_procs: raid tier copies back from the backup table, new spells and descriptions out',
    'START TRANSACTION;',
    f'DELETE FROM items WHERE id BETWEEN {lo} AND {hi};',
    'INSERT INTO items SELECT * FROM items_bak_2026_11_29_raidprocs;',
    f'DELETE FROM spells_new WHERE id IN ({ids});',
    f'DELETE FROM db_str WHERE type = 6 AND id IN ({descnums});',
    'COMMIT;', '']))

json.dump({'desc_base': DESC_BASE, 'spells': spells, 'desc': {str(k): v for k, v in desc.items()}},
          open(os.path.join(d, 'spells.json'), 'w', encoding='utf-8'), indent=1)
shutil.copy(os.path.join(HERE, 'build_raid_aug_procs_client.py'), os.path.join(d, 'build_client.py'))
shutil.copy(os.path.join(HERE, '60_raid_aug_procs.sh'), os.path.join(out, '60_raid_aug_procs.sh'))
print(out, '24 spells,', len(desc), 'descriptions')
