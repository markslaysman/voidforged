-- Hold the Line, was Last Stand (2026-12-05): wave survival in an empty copy of Anguish. Safe to rerun: deletes its own rows first.
-- Uses: npc_types 1210000-1210099, spawngroups 1210000-1210001, zone row anguish version 60 (rifts use
--   version 1, the raid portal version 50).
-- Needs (copied from): npc_types 1200000 (rift controller), 1200001 (Rift Guardian), 1200020-1200024 (rift
--   archetypes), 1200050 (Chronal Artificer) and the zone row anguish version 1 (the rift copy). The check
--   at the end shows what was created; every count should be 1 (8 for the npcs).
-- After applying: restart the server (zone rows load at world start). The Void's zone_state_spawns rows are
--   cleared so zone state saving doesn't bring back the old spawn list without the Warden.
-- Undo: run the DELETE block below on its own.
START TRANSACTION;

DELETE FROM spawn2     WHERE spawngroupID IN (1210000, 1210001);
DELETE FROM spawnentry WHERE spawngroupID IN (1210000, 1210001);
DELETE FROM spawngroup WHERE id IN (1210000, 1210001);
DELETE FROM npc_types  WHERE id BETWEEN 1210000 AND 1210099;
DELETE FROM zone       WHERE short_name = 'anguish' AND version = 60;
DELETE FROM alternate_currency WHERE id = 4;
DELETE FROM titles     WHERE title_set BETWEEN 300200 AND 300205;
DELETE FROM items      WHERE id BETWEEN 810000 AND 810099;

-- The Warden: a copy of the Chronal Artificer (an untargetable-by-mobs Void NPC), new name
CREATE TEMPORARY TABLE ls_npc SELECT * FROM npc_types WHERE id = 1200050;
UPDATE ls_npc SET id = 1210000, name = 'Warden_of_the_Line', lastname = 'Hold the Line', size = size * 2;
INSERT INTO npc_types SELECT * FROM ls_npc;
DROP TEMPORARY TABLE ls_npc;

-- The controller: a copy of the rift controller (invisible, untargetable), its own name so its own script runs
CREATE TEMPORARY TABLE ls_npc SELECT * FROM npc_types WHERE id = 1200000;
UPDATE ls_npc SET id = 1210001, name = 'Last_Stand_Controller';
INSERT INTO npc_types SELECT * FROM ls_npc;
DROP TEMPORARY TABLE ls_npc;

-- The boss: a copy of the Rift Guardian, its own name so rift scripts don't run on it
CREATE TEMPORARY TABLE ls_npc SELECT * FROM npc_types WHERE id = 1200001;
UPDATE ls_npc SET id = 1210010, name = 'Last_Stand_Champion';
INSERT INTO npc_types SELECT * FROM ls_npc;
DROP TEMPORARY TABLE ls_npc;

-- Wave archetypes: copies of the rift archetypes 1200020-1200024 (melee, caster, disruptor, elite, defender)
CREATE TEMPORARY TABLE ls_npc SELECT * FROM npc_types WHERE id BETWEEN 1200020 AND 1200024;
UPDATE ls_npc SET id = id + 10000, name = 'Last_Stand_Raider';
UPDATE ls_npc SET npc_spells_id = 700060 WHERE id = 1210021; -- the rift Evoker list: no nukes, the script casts them
INSERT INTO npc_types SELECT * FROM ls_npc;
DROP TEMPORARY TABLE ls_npc;

-- The arena: Anguish at instance version 60, no flag/level/status requirement, no spawns but the controller
CREATE TEMPORARY TABLE ls_zone SELECT * FROM zone WHERE short_name = 'anguish' AND version = 1;
SET @ls_zone_id = (SELECT MAX(id) + 1 FROM zone);
UPDATE ls_zone SET id = @ls_zone_id, version = 60, flag_needed = '', min_status = 0, min_level = 0;
INSERT INTO zone SELECT * FROM ls_zone;
DROP TEMPORARY TABLE ls_zone;

-- Spawns: the Warden in The Void, the controller at the players' start
INSERT INTO spawngroup (id, name) VALUES (1210000, 'last_stand_warden'), (1210001, 'last_stand_controller');
INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES (1210000, 1210000, 100), (1210001, 1210001, 100);
INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime) VALUES
  (1210000, 'thevoida', 0, 257.51, -195.95, -62.03, 457.75, 30),
  (1210001, 'anguish', 60, -26.71, -2262.29, -83.60, 130.5, 86400);

-- Hold the Line currency: Chronal Marks (alternate currency 4), a copy of the Chronal Shard item
CREATE TEMPORARY TABLE ls_item SELECT * FROM items WHERE id = 800002;
UPDATE ls_item SET id = 810000, Name = 'Chronal Mark', lore = 'Chronal Mark';
INSERT INTO items SELECT * FROM ls_item;
DROP TEMPORARY TABLE ls_item;
INSERT INTO alternate_currency (id, item_id) VALUES (4, 810000);

-- Best Line of the Week chest items: copies of Potion of Adventure (40605), all No Trade, stack 20.
-- Clicks: 810010 casts Heightened Learning (+100% XP, 30 min); 810011/13/14/15 run quests/global/items/<id>.lua
-- (11657 Costume Change is only the click's carrier); 810016 is handed to the Warden; 810017 is spent with
-- #reroll at the Warden (zone/gm_commands/reroll.cpp); 810012 (food) still needs its spell.
CREATE TEMPORARY TABLE ls_item SELECT * FROM items WHERE id = 40605;
UPDATE ls_item SET id = 810010, Name = 'Potion of Chronal Insight', lore = 'Potion of Chronal Insight', clickeffect = 6800, clicktype = 3, nodrop = 0, stacksize = 20, maxcharges = 1;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810011, Name = 'Potion of Chronal Fortune', lore = 'Potion of Chronal Fortune', clickeffect = 11657, clicktype = 3 WHERE id = 810010;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810012, Name = 'Feast of the Line', lore = 'Feast of the Line', clickeffect = 44860, clicktype = 3 WHERE id = 810011;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810013, Name = 'Potion of Chronal Momentum', lore = 'Potion of Chronal Momentum', clickeffect = 11657, clicktype = 3 WHERE id = 810012;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810014, Name = 'Tribute Token', lore = 'Tribute Token', clickeffect = 11657, clicktype = 3 WHERE id = 810013;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810015, Name = 'Rift Skip Ticket', lore = 'Rift Skip Ticket', clickeffect = 11657, clicktype = 3 WHERE id = 810014;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810016, Name = 'Lockout Reset Token', lore = 'Lockout Reset Token', clickeffect = -1, clicktype = 0 WHERE id = 810015;
INSERT INTO items SELECT * FROM ls_item;
UPDATE ls_item SET id = 810017, Name = 'Rift Reroll Token', lore = 'Rift Reroll Token', clickeffect = -1, clicktype = 0 WHERE id = 810016;
INSERT INTO items SELECT * FROM ls_item;
DROP TEMPORARY TABLE ls_item;

-- Titles (solo runs only; laststand_config.lua titles)
INSERT INTO titles (suffix, title_set) VALUES
  ('the Holdout', 300200), ('the Bulwark', 300201), ('the Unbroken', 300202), ('the Immovable', 300203),
  ('the Unyielding', 300204), ('Champion of the Stand', 300205);

DELETE FROM zone_state_spawns WHERE zone_id = 459;
COMMIT;

SELECT
  (SELECT COUNT(*) FROM npc_types WHERE id BETWEEN 1210000 AND 1210099) AS npc_types_8,
  (SELECT COUNT(*) FROM zone WHERE short_name = 'anguish' AND version = 60) AS zone_row_1,
  (SELECT COUNT(*) FROM spawn2 WHERE spawngroupID = 1210000) AS warden_spawn_1,
  (SELECT COUNT(*) FROM spawn2 WHERE spawngroupID = 1210001) AS controller_spawn_1,
  (SELECT COUNT(*) FROM alternate_currency WHERE id = 4 AND item_id = 810000) AS currency_1,
  (SELECT COUNT(*) FROM titles WHERE title_set BETWEEN 300200 AND 300205) AS titles_6,
  (SELECT COUNT(*) FROM items WHERE id BETWEEN 810010 AND 810017) AS chest_items_8;
