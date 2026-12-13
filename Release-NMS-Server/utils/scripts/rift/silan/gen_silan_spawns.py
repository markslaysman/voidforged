"""Silan Breach (rzsilan, 911): real fauna spawns replacing the polar bear placeholders.

Reads the zone kit's spawn points (x,y,z,heading,role), sorts each point into the nearest area of the agreed layout,
keeps the camp clear, and writes one rerunnable SQL file:
  - npc_types 1230000+ (copied from placeholder 709041, then race/name/level/stats set here)
  - spawngroups 'silan_*' + spawn2 rows (version 0; Echo instances use the same rows)
  - (the Echo of the Past is no longer made here: it, the camp cast, the Herald and the breach tear were placed
    by hand on 2026-12-11 as npc ids 1230900-1230999 and groups silan_cast_*, silan_herald_*, silan_breach_tear and
    the old silan_camp_echo_* group. This script never deletes those: it only touches fauna groups named
    silan_<area>_(trash|named|boss)_NNN and fauna npc ids 1230000-1230899.)
Levels 66-67 (named 68, boss 70). Stats are a starting point, balanced later from logs like the rift mobs.
Usage: python gen_silan_spawns.py <points.csv> <out.sql>
"""
import csv, math, random, sys

ZONE = 'rzsilan'
BASE_ID = 1230000
TEMPLATE = 709041          # placeholder polar bear: plain animal row to copy
ECHO_TEMPLATE = 111222     # an existing Echo_of_the_Past row
CAMP = (-1073.3, 95.9, 105.1)
CAMP_CLEAR = 180

# area: centre x, y, creature list [(name, race)], named [(name, race, size or 0)]
AREAS = {
    'scar':     (-650, -150, [('a Yubo', 10097), ('a Capryni', 10076)], []),
    'hunting':  (-300, 1300, [('a Yubo', 10097), ('a Bodoc', 10085), ('a Ragus', 10051), ('a Capryni', 10076), ('a Gubani', 10083)],
                 [('Ragus Pack Leader', 10052, 0)]),
    'lake':     (780, -1350, [('a Cray', 10053), ('a Yelk', 10091), ('a Timari', 10087)], [('Elder Yelk', 10092, 0)]),
    'ruins':    (-1600, 2000, [('a Gingo', 10033), ('a Torbak', 10057), ('a Varinx', 10047)], [('Gingo Alpha', 10222, 0)]),
    'goo':      (-250, 3100, [('a Goo Ragus', 10009), ('a Goo Cray', 10010), ('a Goo Bodoc', 10257)], [('Chlorogoo', 10025, 0)]),
    'blight':   (550, 2300, [('a Goo Ragus', 10009), ('a Goo Bodoc', 10257), ('a Slaveni', 540)], [('Blighted Torbak', 10058, 0)]),
    'kitins':   (300, -2900, [('a Kirosta', 10206), ('a Kinrey', 10002), ('a Kipucka', 10029), ('a Kiban', 10030), ('a Kidinak', 10031)],
                 [('Kipesta', 10207, 4)]),
    'throne':   (1550, -3150, [('a Rendor', 10095), ('an Arma', 10093)], []),
    'open':     (None, None, [('a Javing', 10005), ('a Messab', 10000), ('a Lumper', 10089), ('a Mektoub', 10041)], []),
}
OPEN_MIX = 0.3             # chance a spawn point also holds a roaming open-ground creature
BOSS = ('Kirosta Matriarch', 10207, 0)   # throne room tower boss (look to revisit)

STATS = {   # level: hp, mindmg, maxdmg, AC, ATK, MR
    66: (40000, 160, 650, 300, 200, 40),
    67: (45000, 170, 690, 310, 210, 42),
    68: (150000, 200, 850, 330, 250, 60),
    70: (600000, 260, 1100, 360, 300, 120),
}
MAX_FAUNA = 900            # fauna npc ids 1230000-1230899; 1230900-1230999 are hand-placed (camp cast, Echo, ...)
RESPAWN = {'trash': 480, 'named': 1800, 'boss': 21600}


def esc(s):
    return s.replace("'", "''")


def main(src, dst):
    pts = [r for r in csv.DictReader(open(src)) if r['role'] in ('trash', 'named', 'boss')]
    rng = random.Random(911)
    npcs, sql = {}, []

    def npc(name, race, level, size=0):
        key = (name, level)
        if key not in npcs:
            npcs[key] = (BASE_ID + len(npcs), name, race, level, size)
        return npcs[key][0]

    def area_of(x, y):
        best, bd = 'open', 1e9
        for a, (cx, cy, _, _) in AREAS.items():
            if cx is None:
                continue
            d = math.hypot(x - cx, y - cy)
            if d < bd:
                best, bd = a, d
        return best

    rows, counts = [], {}
    for p in pts:
        x, y, z, h = float(p['x']), float(p['y']), float(p['z']), float(p['heading'])
        if math.hypot(x - CAMP[0], y - CAMP[1]) < CAMP_CLEAR:
            continue
        a = area_of(x, y)
        _, _, fauna, named = AREAS[a]
        if p['role'] == 'boss':
            a = 'throne'
            x, y = AREAS['throne'][0], AREAS['throne'][1]
            ids = [(npc(BOSS[0], BOSS[1], 70, BOSS[2]), 100)]
        elif p['role'] == 'named' and named:
            n = named[counts.get((a, 'n'), 0) % len(named)]
            counts[(a, 'n')] = counts.get((a, 'n'), 0) + 1
            ids = [(npc(n[0], n[1], 68, n[2]), 100)]
        else:
            # two kinds per spawn point, mixed levels 66/67
            pick = rng.sample(fauna, min(2, len(fauna)))
            if rng.random() < OPEN_MIX:
                pick = [pick[0], rng.choice(AREAS['open'][2])]
            ids = [(npc(nm, rc, rng.choice((66, 67))), 100 // len(pick)) for nm, rc in pick]
        role = p['role'] if not (p['role'] == 'named' and not named) else 'trash'
        rows.append((a, role, x, y, z, h, ids))
        counts[a] = counts.get(a, 0) + 1

    sql.append(f'-- Silan Breach ({ZONE}) fauna spawns, generated by gen_silan_spawns.py. Rerunnable.')
    sql.append('START TRANSACTION;')
    # fauna groups only (never the hand-placed camp cast, Herald, tear or Echo; see the docstring)
    fauna = "g.name REGEXP '^silan_(" + '|'.join(a for a in AREAS) + ")_(trash|named|boss)_[0-9]+$'"
    like = f"(g.name LIKE 'gzs_{ZONE}_v0_%' OR {fauna})"
    sql.append(f'DELETE s2 FROM spawn2 s2 JOIN spawngroup g ON g.id = s2.spawngroupID WHERE {like};')
    sql.append(f'DELETE se FROM spawnentry se JOIN spawngroup g ON g.id = se.spawngroupID WHERE {like};')
    sql.append(f'DELETE g FROM spawngroup g WHERE {like};')
    sql.append(f'DELETE FROM npc_types WHERE id BETWEEN {BASE_ID} AND {BASE_ID + MAX_FAUNA - 1};')
    sql.append(f'DROP TEMPORARY TABLE IF EXISTS silan_t; CREATE TEMPORARY TABLE silan_t AS SELECT * FROM npc_types WHERE id = {TEMPLATE};')
    for nid, name, race, level, size in sorted(npcs.values()):
        hp, mn, mx, ac, atk, mr = STATS[level]
        sql.append(f"UPDATE silan_t SET id={nid}, name='{esc(name.replace(' ', '_'))}', lastname='', race={race}, level={level}, "
                   f"size={size}, hp={hp}, mindmg={mn}, maxdmg={mx}, AC={ac}, ATK={atk}, MR={mr}, CR={mr}, DR={mr}, FR={mr}, PR={mr}, "
                   f"loottable_id=0, rare_spawn={1 if level >= 68 else 0}; INSERT INTO npc_types SELECT * FROM silan_t;")
    sql.append('DROP TEMPORARY TABLE silan_t;')
    assert len(npcs) <= MAX_FAUNA, 'fauna npc ids would run into the hand-placed range 1230900+'
    allrows = rows
    for k, (a, role, x, y, z, h, ids) in enumerate(allrows):
        sql.append(f"INSERT INTO spawngroup (name, spawn_limit) VALUES ('silan_{a}_{role}_{k:03d}', 0); SET @g = LAST_INSERT_ID();")
        for nid, ch in ids:
            sql.append(f'INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES (@g, {nid}, {ch});')
        rt = RESPAWN.get(role, 60)
        sql.append(f"INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, pathgrid) "
                   f"VALUES (@g, '{ZONE}', 0, {x:.2f}, {y:.2f}, {z:.2f}, {h:.1f}, {rt}, {rt // 8}, 0);")
    sql.append('COMMIT;')
    open(dst, 'w', newline='\n').write('\n'.join(sql) + '\n')
    print(f'{len(npcs)} npc types, {len(allrows)} spawn points (Echo and camp cast untouched)')
    for a in AREAS:
        print(f'  {a:8s} {counts.get(a, 0)}')
    for nid, name, race, level, size in sorted(npcs.values()):
        print(f'  {nid} {name} race {race} level {level}')


if __name__ == '__main__':
    main(*sys.argv[1:3])
