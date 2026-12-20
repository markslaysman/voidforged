#!/usr/bin/env python3
"""The Shifting Canopy (Silan Breach, zone 911): writes silan_quest.sql and quests/rzsilan/1230907.lua.

Rerunnable SQL. It only touches:
  items 980200-980209, npc_types 1230900-1230911, loottable/lootdrop 1230900-1230999,
  spawn groups named silan_quest_*, the loottable_id of the Silan part-dropping fauna,
  the throne-room boss group (Kirosta Matriarch -> Echo of the High Syndic; the Matriarch moves to Kitins Jungle),
  and Faecan Delared's spawn point (camp -> edge of Kitins Jungle, user 2026-12-19).
Spawn points are picked from the live Silan fauna points (2026-12-19), so they sit on walkable ground.
Note: rerunning gen_silan_spawns.py resets the throne-room boss group; run this afterwards.
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
ZONE = 'rzsilan'

# id: name, (nodrop: 0 = NO TRADE), stack, icon
ITEMS = {
    980200: ('Triune Writ', 0, 1, 504),
    980201: ('Rendor Hide', 1, 20, 846),
    980202: ('Ragus Fang', 1, 20, 804),
    980203: ('Cray Shell', 1, 20, 952),
    980204: ('Javing Talon', 1, 20, 754),
    980205: ('Rogue Drone Core', 1, 20, 1003),
    980206: ("Echo-Stone of the High Syndic", 0, 1, 507),
    980207: ("Surveyor's Lens", 0, 1, 645),
    980208: ('Kipee Pheromone Gland', 1, 20, 1029),
    980209: ('Seam Key', 0, 1, 734),
}

# level: hp, mindmg, maxdmg, AC, ATK, MR  (same table as gen_silan_spawns.py)
STATS = {
    66: (40000, 160, 650, 300, 200, 40),
    67: (45000, 170, 690, 310, 210, 42),
    68: (150000, 200, 850, 330, 250, 60),
}
COMBAT_TEMPLATE = 1230052   # a_Ragus (67)
TALK_TEMPLATE = 1230998     # Herald of the Triune (non-combat)

# id: name, race, level, hp override, size, loottable, template, lastname
NPCS = {
    1230900: ('Echo_of_the_High_Syndic', 10401, 68, None, 9, 0, COMBAT_TEMPLATE, ''),
    1230901: ('a_Slaveni_tower_guard', 540, 67, None, 0, 0, COMBAT_TEMPLATE, ''),
    1230902: ('Arken', 10400, 68, None, 0, 0, COMBAT_TEMPLATE, 'Chief of the Goo Heads'),
    1230903: ('a_Goo_Head_looter', 10400, 67, None, 0, 0, COMBAT_TEMPLATE, ''),
    1230904: ('a_Goo_Head_blightcaller', 10402, 67, None, 0, 0, COMBAT_TEMPLATE, ''),
    1230905: ('a_rogue_Karavan_scout_drone', 88, 66, None, 0, 1230905, COMBAT_TEMPLATE, ''),
    1230906: ('a_Goo-touched_Slaveni', 540, 67, None, 0, 0, COMBAT_TEMPLATE, ''),
    1230907: ('a_Goo_seep', 127, 66, None, 0, 0, TALK_TEMPLATE, ''),
    1230908: ('a_Kipee', 10246, 66, None, 0, 1230908, COMBAT_TEMPLATE, ''),
    1230909: ('Kirosta_Brood-Scout', 10207, 68, 260000, 5, 0, COMBAT_TEMPLATE, ''),
    1230910: ('Breach_Warden', 10230, 68, 900000, 0, 0, COMBAT_TEMPLATE, ''),   # vampignon boss model (user 2026-12-19)
    1230911: ('a_Fabric_Shard', 10250, 66, 20000, 4, 0, COMBAT_TEMPLATE, ''),
}
WARDEN_DMG = (260, 1100)  # boss hits like the level 70 Matriarch

# Part drops on existing Silan fauna: loottable id -> (item, chance %, fauna npc ids)
PART_LOOT = {
    1230901: (980201, 50, [1230004, 1230011]),                    # rendor hide
    1230902: (980202, 50, [1230018, 1230052, 1230013, 1230053]),  # ragus fang (incl. Goo ragus)
    1230903: (980203, 50, [1230026, 1230035, 1230040]),           # cray shell (incl. Goo cray)
    1230904: (980204, 50, [1230032, 1230046]),                    # javing talon
    1230905: (980205, 100, []),                                   # drone core (drone npc above)
    1230908: (980208, 60, []),                                    # kipee gland (kipee npc above)
}

ECHO_AT = (1550.0, -3150.0, 164.2)
ARKEN_AT = (378.5, 3496.9, 114.3)
SPAWNS = [  # group, npc, [(x, y, z, heading)], respawn, variance
    ('tower_guard', 1230901, [(ECHO_AT[0] + dx, ECHO_AT[1] + dy, ECHO_AT[2], 0) for dx, dy in ((20, 0), (-20, 0), (0, 20), (0, -20))], 480, 60),
    ('arken', 1230902, [ARKEN_AT + (256,)], 1800, 600),
    ('goo_head', 1230903, [(ARKEN_AT[0] + 30, ARKEN_AT[1], ARKEN_AT[2], 0), (ARKEN_AT[0] - 30, ARKEN_AT[1] - 20, ARKEN_AT[2], 0)], 480, 60),
    ('goo_caller', 1230904, [(ARKEN_AT[0], ARKEN_AT[1] - 35, ARKEN_AT[2], 0), (ARKEN_AT[0] - 25, ARKEN_AT[1] + 25, ARKEN_AT[2], 0)], 480, 60),
    ('drone', 1230905, [(-2092.1, 1705.0, 169.3, 0), (-1051.9, 2674.1, 108.7, 0), (-1426.0, 866.6, 109.7, 0),
                        (-1056.8, 1755.4, 107.2, 0), (-1702.7, 2374.6, 107.6, 0), (-1724.2, 1321.3, 118.9, 0)], 480, 60),
    ('seep', 1230907, [(467.6, 2185.8, 109.6, 0), (900.2, 1224.0, 107.5, 0), (494.5, 3005.3, 111.9, 0), (364.1, 1651.3, 110.7, 0)], 300, 0),
    ('kipee', 1230908, [(x + 12, y, z, 0) for x, y, z in [
        (783.0, -3518.6, 121.8), (-377.4, -2119.3, 119.1), (964.1, -2503.8, 120.5), (220.0, -2761.9, 145.7),
        (206.2, -3595.0, 178.0), (169.9, -2082.4, 122.3), (767.4, -3016.0, 127.8), (224.2, -3134.1, 172.7),
        (-8.1, -2394.8, 164.1), (480.6, -2602.3, 139.9), (-529.1, -2359.2, 172.4), (780.9, -2717.8, 107.2)]], 480, 60),
    ('brood_scout', 1230909, [(480.6, -2582.3, 139.9, 0)], 7200, 7200),
    ('matriarch', 1230057, [(220.0, -2741.9, 145.7, 0)], 21600, 0),
]
FAECAN_AT = (-377.4, -2139.3, 119.1)


def q(s):
    return "'" + s.replace("'", "''") + "'"


def main():
    out = ['-- The Shifting Canopy (Silan Breach 911). Generated by gen_silan_quest.py. Rerunnable.', 'START TRANSACTION;']
    # items
    out.append('DELETE FROM items WHERE id BETWEEN 980200 AND 980209;')
    for iid, (name, nodrop, stack, icon) in ITEMS.items():
        out.append('CREATE TEMPORARY TABLE it AS SELECT * FROM items WHERE id = 13073;')
        out.append(f"UPDATE it SET id={iid}, name={q(name)}, lore={q(name)}, idfile='IT63', nodrop={nodrop}, norent=1, "
                   f"icon={icon}, stacksize={stack}, stackable={1 if stack > 1 else 0}, price=0, questitemflag=1, "
                   f"weight=1, magic=1;")
        out.append('INSERT INTO items SELECT * FROM it; DROP TEMPORARY TABLE it;')
    # npc types
    out.append('DELETE FROM npc_types WHERE id BETWEEN 1230900 AND 1230911;')
    for nid, (name, race, lvl, hp, size, lt, tpl, last) in NPCS.items():
        h, mn, mx, ac, atk, mr = STATS[lvl]
        if hp:
            h = hp
        if nid == 1230910:
            mn, mx = WARDEN_DMG
        out.append(f'CREATE TEMPORARY TABLE nt AS SELECT * FROM npc_types WHERE id = {tpl};')
        sets = f"id={nid}, name={q(name)}, lastname={q(last)}, race={race}, level={lvl}, gender=2, texture=0, helmtexture=0, " \
               f"size={size}, loottable_id={lt}"
        if tpl == COMBAT_TEMPLATE:
            sets += f", hp={h}, mindmg={mn}, maxdmg={mx}, AC={ac}, ATK={atk}, MR={mr}"
        out.append(f'UPDATE nt SET {sets};')
        out.append('INSERT INTO npc_types SELECT * FROM nt; DROP TEMPORARY TABLE nt;')
    # loot
    out.append('DELETE FROM loottable_entries WHERE loottable_id BETWEEN 1230900 AND 1230999;')
    out.append('DELETE FROM lootdrop_entries WHERE lootdrop_id BETWEEN 1230900 AND 1230999;')
    out.append('DELETE FROM loottable WHERE id BETWEEN 1230900 AND 1230999;')
    out.append('DELETE FROM lootdrop WHERE id BETWEEN 1230900 AND 1230999;')
    for lid, (item, chance, fauna) in PART_LOOT.items():
        out.append(f"INSERT INTO loottable (id, name) VALUES ({lid}, 'silan_quest_{item}');")
        out.append(f"INSERT INTO lootdrop (id, name) VALUES ({lid}, 'silan_quest_{item}');")
        out.append(f'INSERT INTO lootdrop_entries (lootdrop_id, item_id, item_charges, chance) VALUES ({lid}, {item}, 1, {chance});')
        out.append(f'INSERT INTO loottable_entries (loottable_id, lootdrop_id, multiplier, droplimit, mindrop, probability) '
                   f'VALUES ({lid}, {lid}, 1, 0, 0, 100);')
        if fauna:
            out.append(f'UPDATE npc_types SET loottable_id={lid} WHERE id IN ({", ".join(map(str, fauna))});')
    # spawns
    out.append("DELETE s2 FROM spawn2 s2 JOIN spawngroup g ON g.id = s2.spawngroupID WHERE g.name LIKE 'silan\\_quest\\_%';")
    out.append("DELETE se FROM spawnentry se JOIN spawngroup g ON g.id = se.spawngroupID WHERE g.name LIKE 'silan\\_quest\\_%';")
    out.append("DELETE FROM spawngroup WHERE name LIKE 'silan\\_quest\\_%';")
    for grp, npc, pts, respawn, var in SPAWNS:
        for i, (x, y, z, hd) in enumerate(pts, 1):
            out.append(f"INSERT INTO spawngroup (name, spawn_limit) VALUES ('silan_quest_{grp}_{i}', 0); SET @g = LAST_INSERT_ID();")
            out.append(f'INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES (@g, {npc}, 100);')
            out.append(f"INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, pathgrid) "
                       f"VALUES (@g, '{ZONE}', 0, {x:.1f}, {y:.1f}, {z:.1f}, {hd}, {respawn}, {var}, 0);")
    # throne room tower: Echo replaces the Matriarch (Matriarch now spawns in Kitins Jungle, above)
    out.append("UPDATE spawnentry se JOIN spawngroup g ON g.id = se.spawngroupID SET se.npcID = 1230900 "
               "WHERE g.name LIKE 'silan\\_throne\\_boss\\_%' AND se.npcID = 1230057;")
    out.append("UPDATE spawn2 s JOIN spawngroup g ON g.id = s.spawngroupID SET s.respawntime = 1800, s.variance = 600 "
               "WHERE g.name LIKE 'silan\\_throne\\_boss\\_%';")
    # Faecan to the edge of Kitins Jungle
    out.append(f"UPDATE spawn2 s JOIN spawnentry se ON se.spawngroupID = s.spawngroupID SET s.x = {FAECAN_AT[0]}, "
               f"s.y = {FAECAN_AT[1]}, s.z = {FAECAN_AT[2]} WHERE s.zone = '{ZONE}' AND se.npcID = 1230993;")
    out.append('COMMIT;')
    open(os.path.join(HERE, 'silan_quest.sql'), 'w', newline='\n').write('\n'.join(out) + '\n')

    seeps = next(p for g, _, p, _, _ in SPAWNS if g == 'seep')
    tpl = open(os.path.join(HERE, 'seep_template.lua'), encoding='utf-8').read()
    sites = '{ ' + ', '.join(f'{{ {x}, {y} }}' for x, y, _, _ in seeps) + ' }'
    open(os.path.join(HERE, 'quests', ZONE, '1230907.lua'), 'w', encoding='utf-8', newline='\n').write(tpl.replace('{SITES}', sites))
    print('wrote silan_quest.sql and quests/rzsilan/1230907.lua')


if __name__ == '__main__':
    main()
