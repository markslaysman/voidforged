# Builds the SQL that sets a zone up for Greater Rifts (instance version 1), plus rift_zones.lua.
# Per zone:
#   - a rift archetype spawn (spawngroup rift_archetypes) at EVERY normal spawn location, 180s +-30s
#     respawn, keeping each location's heading and path grid
#   - the rift controller at the entry point
#   - doors (unlocked), zone points and ground spawns copied from version 0
#   - a version-1 zone row: no flag / level / status requirement, entry point as the safe spot
#
#   python gen_rift_zones.py <eqemu_config.json> <out.sql> <out rift_zones.lua>
#          [--zones a,b,c] [--entry zone:x,y,z ...] [--mysql <path to mysql.exe>]
# Without --zones the default list below is used. --entry overrides an entry point where the zone's
# safe point is unusable (0,0,0); repeat it per zone.
#
# Instance version: each zone uses the first version (from ZONE_VERSION, else 1) that holds no other content
# (no zone row or spawns that aren't the rift's own), so a rift never mixes into an existing version of a zone.
import argparse, json, os, subprocess, sys

ARCHETYPE_GROUP = 5003834      # spawngroup "rift_archetypes" (the four archetype NPC types)
CONTROLLER_GROUP = 5003835     # spawngroup holding the rift controller NPC
VERSION = 1                    # instance version the rift copies live in (rift_config.lua instance_version)
# Zones whose version 1 is already other content (Dreadspire: Demi-Plane of Blood; Nagafen's Lair: The Fabled
# Lord Nagafen) use another version; rift_zones.lua carries it and the Rift Keeper creates the instance at it
ZONE_VERSION = {'dreadspire': 2, 'soldungb': 2}
ENTRY_CLEAR = 40               # no archetype spawns within this many units of the entry point (same floor) ...
ENTRY_CLEAR_Z = 30             # ... where same floor = within this much height
# zones whose entry room is bigger than ENTRY_CLEAR: clear out to the gap before the next spawns
ENTRY_CLEAR_BY_ZONE = {'sleeper': 150, 'dreadspire': 100, 'soldunga': 80, 'soldungb': 90, 'convorteum': 60,
                       'somnium': 140, 'riftseekers': 120, 'chapterhouse': 100}

DEFAULT_ZONES = ['codecay', 'sebilis', 'chardok',
                 'befallen', 'karnor', 'mistmoore', 'fearplane', 'cazicthule', 'charasis', 'permafrost',
                 'sleeper', 'hateplaneb', 'akheva', 'griegsend',
                 'dreadspire', 'soldungb', 'oldkaesoraa', 'anguish', 'frostcrypt',
                 'convorteum', 'somnium', 'riftseekers', 'chapterhouse', 'ashengate',
                 # test zones added 2026-11-18
                 'stillmoona', 'stillmoonb', 'corathus', 'westkorlach', 'drachnidhive', 'eastkorlach',
                 'elddar', 'theater', 'bloodmoon', 'dragonscale', 'mechanotus', 'hillsofshade',
                 'bertoxtemple', 'fungalforest', 'shiningcity', 'lichencreep', 'underquarry', 'morellcastle', 'beastdomain', 'sarithcity',
                 'resplendent', 'cityofbronze', 'xorbb', 'crystalshard', 'kaelshard', 'grelleth', 'breedinggrounds',
                 # back 2026-11-23 with a rebuilt navmesh (navwork variant E)
                 'eviltree',
                 # Hailstone-only custom zones (Zone Kit), 2026-12-01
                 'vfyule']
# Left out of the pool: soldunga (Solusek's Eye has too many doors between its rooms for a timed run),
# kaesora (dropped 2026-11-18: not fun), thalassius (dropped 2026-11-18),
# rivervale and lopingplains (dropped 2026-11-19)
# kael (dropped 2026-11-23: Kael Drakkel: The King's Madness, kaelshard, stays)
# Chapterhouse's safe point is a cramped corner; the arrival point from Shard's Landing opens into the zone
# Spawn locations (rounded x, y of the version-0 spot) left out of a zone's rift copy
SKIP_SPAWNS = {
    'chardok': [(859, 195)],  # path grid 3 starts past the entrance zone line and walks across it
}
DEFAULT_ENTRY = {'sleeper': (1, -40, 3), 'chapterhouse': (13, -13, 0),
                 # safe point 0,0: the arrival point from a neighbouring zone instead
                 'drachnidhive': (0, -5, -12), 'breedinggrounds': (69, 188, -23)}
# Heading on arrival (0 north, 128 east, 256 south, 384 west), facing into the zone and away from the zone
# out. Picked from map walk tests out of the entry point, the zone lines nearby and the game's own arrival
# headings from neighboring zones.
# Extra start points (x, y, z, heading): each rift picks the entry point or one of these at random when it opens,
# and the group keeps it for that rift (re-enter included). From xereau's #ideas list 2026-11-23, keeping only
# points with no rift spawn within 60 units on the same floor (rift aggro radius 45). Not GM-tested yet.
# Custom zones only Hailstone can load: the Rift Keeper never picks them for a group with a RoF2 player
HAILSTONE_ONLY = {'vfyule'}

ENTRY_POINTS = {
    'vfyule': [(-1211, -309, 1, 0), (338, 1203, 2, 0)],
    'beastdomain': [(2816, -3065, 10, 429), (870, -5131, -4, 461), (-1365, -6145, -10, 152), (-453, 152, 3, 234), (2431, 274, 32, 188)],
    'kaelshard': [(1116, 345, -130, 195), (1696, -1567, -115, 9), (1382, 2312, 54, 258)],
    'riftseekers': [(-906, 210, -13, 213), (-1312, 406, 44, 135), (-309, 1579, 124, 193), (-350, 808, -233, 313), (765, -19, -236, 431), (751, 173, -425, 160), (1391, 1472, -549, 379), (122, 1289, -613, 88)],
    'corathus': [(448, 245, -44, 291), (622, 446, -28, 248), (1192, 121, -45, 495), (1144, -214, -37, 268), (139, -611, -45, 17), (919, -795, -56, 507)],
    'cazicthule': [(2, 75, 5, 511), (-330, -12, 4, 365), (614, 1348, 4, 268), (610, 761, -65, 380)],
    'codecay': [(-203, -8, -86, 228)],
    'fearplane': [(1118, -418, 1, 508), (-930, 451, 100, 67), (260, 902, 110, 336)],
    'cityofbronze': [(649, 1, 40, 255), (-1054, -1040, 4, 325), (-1249, 137, 7, 194), (-616, 1066, 6, 165), (297, 9, 4, 377)],
    'griegsend': [(2287, -198, -55, 125), (2044, 194, -55, 280), (916, -73, -81, 126)],
    'crystalshard': [(335, 350, 126, 135)],
    'frostcrypt': [(105, 29, -1, 510), (68, 215, -66, 32), (-349, 1457, -127, 254), (-738, 959, -84, 29), (0, 181, -61, 510)],  # 2026-12-01 (xereau)
    'sarithcity': [(-699, 543, 26, 151), (-613, -471, 0, 197), (946, -829, -12, 435), (-991, 139, 11, 134), (240, -1214, -3, 193), (605, -45, 1, 1)],  # 2026-12-01 (xereau)
    'resplendent': [(-31, 1026, -21, 0), (-414, 2179, -326, 228), (134, 2631, 51, 381), (-28, 2818, 439, 2)],
    'stillmoona': [(195, 859, 43, 473), (921, 653, 19, 219), (-620, 1262, 7, 130)],
    'mistmoore': [(238, -304, -200, 137), (378, -18, -210, 8), (-59, -80, -160, 125), (-70, -93, -156, 252)],  # 2026-12-01 (xereau)
    'hateplaneb': [(-284, -45, 23, 2)],
    'drachnidhive': [(44, -258, -117, 225), (550, 17, 295, 133), (1042, 553, 317, 253)],
    'somnium': [(0, 114, -1, 257), (-211, 142, 38, 390)],
    'underquarry': [(-1126, 666, -294, 363), (-1028, -92, -466, 281), (56, -697, -286, 497), (55, -150, -191, 21), (-612, -738, -572, 251)],  # 2026-12-01 (xereau)
    'karnor': [(153, -197, 5, 474), (-344, 116, 45, 3)],
    'elddar': [(-871, 1797, -61, 364), (-897, 249, -32, 411), (-1423, -827, -90, 56), (-247, -955, -23, 141), (-159, -114, 222, 255), (-203, 338, 139, 91)],
    'fungalforest': [(1464, -76, 359, 493), (1610, 1054, 423, 278), (-184, 1282, 137, 84), (-1369, 143, 379, 88), (-1882, -395, 364, 259)],
    'charasis': [(-2, -123, 22, 2), (135, 277, -157, 385)],
    'chapterhouse': [(57, -84, 2, 509), (258, 442, -211, 267)],
    'akheva': [(-15, -586, 29, 400), (582, 129, 13, 310), (-537, 1079, 20, 125), (-558, -1404, 17, 383), (-674, 370, -23, 89), (-1439, 1256, 15, 255)],  # 2026-12-01 (xereau)
    'sleeper': [(19, -1452, 104, 490), (1218, -1196, 104, 252), (1176, -734, -123, 382), (626, -2332, -411, 3)],
    'eastkorlach': [(-924, -773, 168, 71), (288, -1545, 46, 3), (767, 1242, 136, 348), (882, 54, 91, 297), (-459, -1247, 182, 379)],
    'shiningcity': [(51, -93, -42, 51), (783, 677, 475, 392), (974, 1347, 171, 183), (1016, -74, 221, 338), (1436, 882, 227, 233), (1276, 839, 217, 401)],  # 2026-12-01 (xereau)
    'bertoxtemple': [(20, -513, 2, 463), (0, 532, 48, 255), (-178, 320, -4, 290)],  # 2026-12-01 (xereau)
    'dreadspire': [(3, -714, 92, 0), (370, 2488, 75, 383), (362, 2578, 75, 383), (1258, -11, -571, 330), (191, 2792, -161, 503), (46, 3447, 22, 124), (-89, 3331, 98, 128)],  # 2026-12-01 (xereau)
    'soldungb': [(-290, -1173, -50, 128), (-746, -1446, 88, 450), (-21, -796, -104, 14)],  # 2026-12-01 (xereau)
    'oldkaesoraa': [(-19, -26, 4, 259), (-85, -960, -75, 130), (102, -1724, -192, 388), (-1240, -791, -143, 258), (-1243, -1105, -565, 1), (-1722, -1330, -626, 261)],  # 2026-12-01 (xereau)
    'anguish': [(-229, 28, -209, 75), (-256, 2189, -120, 254), (672, 3387, -11, 269), (343, 4673, 214, 257)],  # 2026-12-01 (xereau); 12-17 y 3397 -> 3387 (was inside a wall)
    'convorteum': [(603, -30, 81, 217), (1036, -853, 29, 259), (1868, -1007, -24, 394), (1655, -212, -59, 355), (595, -1961, -69, 4)],  # 2026-12-01 (xereau), 12-10 fix
    'ashengate': [(358, 539, 297, 273), (-692, 1161, -5, 215), (-768, 1925, -183, 281), (63, 1376, 53, 270), (-2, -92, 0, 4)],  # 2026-12-01 (xereau), 12-10 z fix
    'hillsofshade': [(459, -363, -70, 251), (1525, -332, 32, 196), (2500, 485, 14, 401), (2102, 1107, 86, 496), (20, 1468, 36, 337)],  # 2026-12-01 (xereau)
    'lichencreep': [(381, -768, 16, 141), (287, -310, -85, 9), (893, -554, -102, 273), (828, -1776, 24, 38), (371, -234, -81, 453)],  # 2026-12-01 (xereau)
    'morellcastle': [(-30, -202, -35, 0), (-263, 416, 5, 130), (975, 1283, 101, 206), (1000, 2136, 97, 342), (-72, 1608, 296, 125)],  # 2026-12-01 (xereau)
    'xorbb': [(-770, -1457, 109, 16), (1083, -1366, -59, 478), (455, -509, -397, 381), (-626, 171, -424, 273), (-1426, 1067, -360, 258), (-925, 1134, 150, 157)],  # 2026-12-01 (xereau)
    'eviltree': [(77, 166, 273, 346), (-117, -797, 6, 3), (416, -1494, -24, 263), (-412, 111, -3, 322)],  # 2026-12-01 (xereau)
}
ENTRY_HEADING = {'codecay': 128, 'sebilis': 256, 'chardok': 384, 'befallen': 384, 'karnor': 384,
                 'mistmoore': 0, 'fearplane': 0, 'cazicthule': 128, 'charasis': 128, 'permafrost': 256,
                 'sleeper': 128, 'velketor': 384, 'hateplaneb': 448, 'akheva': 0, 'griegsend': 256,
                 'dreadspire': 336, 'soldunga': 384, 'soldungb': 128, 'kael': 240, 'oldkaesoraa': 384,
                 'anguish': 0, 'frostcrypt': 0, 'convorteum': 0, 'kaesora': 256, 'somnium': 256,
                 'riftseekers': 0, 'chapterhouse': 128, 'ashengate': 0}

ap = argparse.ArgumentParser()
ap.add_argument('config')
ap.add_argument('sql_out')
ap.add_argument('lua_out')
ap.add_argument('--zones', help='comma separated zone short names (default: this server\'s 15)')
ap.add_argument('--entry', action='append', default=[], help='zone:x,y,z entry point override')
ap.add_argument('--mysql', default=os.environ.get('RIFT_MYSQL', r'C:\Program Files\MariaDB 12.3\bin\mysql.exe'))
args = ap.parse_args()

cfg = json.load(open(args.config))['server']['database']
sql_out, lua_out = args.sql_out, args.lua_out
env = dict(os.environ, MYSQL_PWD=cfg['password'])
mysql = args.mysql

ZONES = [z.strip() for z in args.zones.split(',')] if args.zones else DEFAULT_ZONES
ENTRY_OVERRIDE = dict(DEFAULT_ENTRY)
for e in args.entry:
    zone, xyz = e.split(':')
    ENTRY_OVERRIDE[zone] = tuple(float(v) for v in xyz.split(','))


def query(sql):
    out = subprocess.run([mysql, '-h', cfg['host'], '-P', str(cfg['port']), '-u', cfg['username'], cfg['db'],
                          '-N', '-B', '-e', sql], env=env, capture_output=True, text=True, check=True).stdout
    return [line.split('\t') for line in out.splitlines()]


def columns(table, skip):
    rows = query(f"SELECT column_name FROM information_schema.columns WHERE table_schema = DATABASE() "
                 f"AND table_name = '{table}' ORDER BY ordinal_position")
    return [r[0] for r in rows if r[0] not in skip]


def copy_version(table, zone_col, zone_val, cols, version, overrides=None):
    overrides = dict(overrides or {}, version=str(version))
    names = ', '.join(f'`{c}`' for c in cols)
    values = ', '.join(overrides.get(c, f'`{c}`') for c in cols)
    return (f"DELETE FROM `{table}` WHERE `{zone_col}` = {zone_val} AND `version` = {version};\n"
            f"INSERT INTO `{table}` ({names}) SELECT {values} FROM `{table}` "
            f"WHERE `{zone_col}` = {zone_val} AND `version` = 0;\n")


door_cols = columns('doors', {'id'})
zp_cols = columns('zone_points', {'id'})
gs_cols = columns('ground_spawns', {'id'})
zone_cols = columns('zone', {'id'})

info = {}
for zid, sn, ln, sx, sy, sz, sh in query(
        "SELECT zoneidnumber, short_name, long_name, safe_x, safe_y, safe_z, safe_heading FROM zone "
        f"WHERE version = 0 AND short_name IN ({', '.join(repr(z) for z in ZONES)})"):
    x, y, z = ENTRY_OVERRIDE.get(sn, (round(float(sx)), round(float(sy)), round(float(sz))))
    info[sn] = dict(id=int(zid), long=ln, x=x, y=y, z=z, h=ENTRY_HEADING.get(sn, 0), v=ZONE_VERSION.get(sn, VERSION))

missing = [z for z in ZONES if z not in info]
if missing:
    sys.exit(f'zones not found: {missing}')

# Versions already holding other content: a zone row without the rift controller, or spawns that aren't the rift's
zone_list = ', '.join(repr(z) for z in ZONES)
ours, theirs, rows_at = {}, {}, set()
for zone, ver, is_rift, cnt in query(
        f"SELECT zone, version, spawngroupID IN ({ARCHETYPE_GROUP}, {CONTROLLER_GROUP}) AS is_rift, COUNT(*) "
        f"FROM spawn2 WHERE version > 0 AND zone IN ({zone_list}) GROUP BY zone, version, is_rift"):
    (ours if int(is_rift) else theirs)[(zone.lower(), int(ver))] = int(cnt)
for zone, ver in query(f"SELECT short_name, version FROM zone WHERE version > 0 AND short_name IN ({zone_list})"):
    rows_at.add((zone.lower(), int(ver)))
for sn, z in info.items():
    v = z['v']
    while (sn, v) in theirs or ((sn, v) in rows_at and (sn, v) not in ours):
        v += 1
    if v != z['v']:
        print(f'{sn}: version {z["v"]} already holds other content, using version {v}')
        z['v'] = v


sql = [f'-- Greater Rift zone setup (instance version {VERSION}, or its ZONE_VERSION). GENERATED by gen_rift_zones.py',
       'START TRANSACTION;', '']
for sn in ZONES:
    z = info[sn]
    q = f"'{sn}'"
    sql.append(f'-- {z["long"]} ({sn}, zone {z["id"]})')
    # Spawns: one rift archetype per distinct normal spawn location (expansion variants share spots)
    v = z['v']
    sql.append(f"DELETE FROM spawn2 WHERE zone = {q} AND version = {v} "
               f"AND spawngroupID IN ({ARCHETYPE_GROUP}, {CONTROLLER_GROUP});")
    sql.append(f"INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, pathgrid, "
               f"path_when_zone_idle, _condition, cond_value, animation, min_expansion, max_expansion) "
               f"SELECT {ARCHETYPE_GROUP}, {q}, {v}, MIN(x), MIN(y), MIN(z), MIN(heading), 180, 30, MAX(pathgrid), "
               f"0, 0, 1, 0, -1, -1 FROM spawn2 WHERE zone = {q} AND version = 0 "
               f"GROUP BY ROUND(x), ROUND(y), ROUND(z) "
               # players zone in on the entry point: keep it clear of spawns on the same floor
               f"HAVING (POW(MIN(x) - ({z['x']}), 2) + POW(MIN(y) - ({z['y']}), 2) > {ENTRY_CLEAR_BY_ZONE.get(sn, ENTRY_CLEAR) ** 2} "
               f"OR ABS(MIN(z) - ({z['z']})) > {ENTRY_CLEAR_Z})"
               + ''.join(f" AND NOT (ROUND(MIN(x)) = {sx} AND ROUND(MIN(y)) = {sy})" for sx, sy in SKIP_SPAWNS.get(sn, []))
               + ";")
    sql.append(f"INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, pathgrid, "
               f"path_when_zone_idle, _condition, cond_value, animation, min_expansion, max_expansion) "
               f"VALUES ({CONTROLLER_GROUP}, {q}, {v}, {z['x']}, {z['y']}, {z['z']}, {z['h']}, 30, 0, 0, 0, 0, 1, 0, -1, -1);")
    # Rifts can't expect players to carry zone keys: copied doors are unlocked
    sql.append(copy_version('doors', 'zone', q, door_cols, v, {'keyitem': '0', 'lockpick': '0'}).rstrip())
    sql.append(copy_version('zone_points', 'zone', q, zp_cols, v).rstrip())
    sql.append(copy_version('ground_spawns', 'zoneid', z['id'], gs_cols, v).rstrip())
    # Zone row for the rift version: no entry requirements, rift entry point as the safe spot
    overrides = {'version': str(v), 'flag_needed': "''", 'min_level': '0', 'min_status': '0',
                 'safe_x': str(z['x']), 'safe_y': str(z['y']), 'safe_z': str(z['z']), 'safe_heading': str(z['h'])}
    names = ', '.join(f'`{c}`' for c in zone_cols)
    values = ', '.join(overrides.get(c, f'`{c}`') for c in zone_cols)
    sql.append(f"DELETE FROM zone WHERE short_name = {q} AND version = {v};")
    sql.append(f"INSERT INTO zone ({names}) SELECT {values} FROM zone WHERE short_name = {q} AND version = 0;")
    sql.append('')
sql.append('COMMIT;')
open(sql_out, 'w', newline='\n').write('\n'.join(sql) + '\n')

lua = ['-- ============================================================================',
       '-- MASTER RIFT ZONE POOL - GENERATED by gen_rift_zones.py (regenerate rather than hand edit)',
       '-- Deploy to: lua_modules/rift_zones.lua',
       '-- Usage:     local RIFT_ZONE_POOL = require("rift_zones")',
       '--',
       '-- x/y/z/h are the instance entry point and facing (also the zone safe point of the rift version). Every',
       '-- zone here has a rift spawn set at instance version 1 (or `version` where given): one archetype at',
       '-- each normal spawn location, the controller, and copies of the doors, zone points and ground spawns.',
       '-- entries = extra start points { x, y, z, h }; a new rift picks the entry point or one of them at random.',
       '-- ============================================================================',
       '',
       'return {']
for sn in ZONES:
    z = info[sn]
    lua.append(f'    {{ zone_id = {z["id"]:<3}, short_name = {json.dumps(sn) + ",":<14} name = {json.dumps(z["long"]) + ",":<38} '
               f'x = {z["x"]}, y = {z["y"]}, z = {z["z"]}, h = {z["h"]}' + (f', version = {z["v"]}' if z['v'] != VERSION else '')
               + (', entries = { ' + ', '.join('{ %s }' % ', '.join(str(v) for v in pt) for pt in ENTRY_POINTS[sn]) + ' }'
                  if sn in ENTRY_POINTS else '') + (', hailstone_only = true' if sn in HAILSTONE_ONLY else '') + ' },')
lua.append('}')
open(lua_out, 'w', newline='\n').write('\n'.join(lua) + '\n')

print(len(ZONES), 'zones')
