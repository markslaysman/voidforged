-- Seb: reverse camp-hold in a private, fully populated copy of Sebilis (instance version 61). Concept: TaurusEQ.
-- Safe to rerun: deletes its own rows first.
-- Uses: npc_types 1210100-1210199, spawngroups 1210100-1210101, zone row sebilis version 61,
--   spawn2/doors rows for sebilis version 61 (copies of version 0).
-- Needs: npc_types 1200000 (rift controller), 1200005 (rift pylon), Sebilis frogloks 89007/89009/89027/89042/89113,
--   1200050 (Chronal Artificer), 89154 (Trakanon); zone row sebilis version 1.
-- After applying: restart the server (zone rows load at world start).
START TRANSACTION;

DELETE FROM spawn2     WHERE spawngroupID IN (1210100, 1210101);
DELETE FROM spawnentry WHERE spawngroupID IN (1210100, 1210101);
DELETE FROM spawngroup WHERE id IN (1210100, 1210101);
DELETE FROM spawn2     WHERE zone = 'sebilis' AND version = 61;
DELETE FROM doors      WHERE zone = 'sebilis' AND version = 61;
DELETE FROM npc_types  WHERE id BETWEEN 1210100 AND 1210199;
DELETE FROM zone       WHERE short_name = 'sebilis' AND version = 61;

-- The Herald (The Void): a copy of the Chronal Artificer
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 1200050;
UPDATE sb_npc SET id = 1210100, name = 'Herald_of_Events', lastname = 'Void Events', race = 10412, gender = 1, texture = 0, helmtexture = 0, size = 6;
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;

-- The controller: a copy of the rift controller (invisible, untargetable)
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 1200000;
UPDATE sb_npc SET id = 1210101, name = 'Seb_Controller';
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;

-- The Battlefield flag: a copy of the rift pylon; never fights, can't be hurt
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 1200005;
UPDATE sb_npc SET id = 1210102, name = 'Battlefield_Flag', lastname = 'Hold this camp',
    special_abilities = '19,1^20,1^24,1^25,1^35,1', loottable_id = 0, npc_aggro = 0, runspeed = 0, walkspeed = 0;
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;

-- The way home: a copy of the rift exit portal, appears when the run ends (hail -> [return] to the Herald)
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 1200009;
UPDATE sb_npc SET id = 1210103, name = 'Way_Home', lastname = 'Back to The Void', loottable_id = 0;
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;

-- Raiders: copies of Sebilis's own frogloks (the script rescales them to level 75), no loot
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id IN (89009, 89007, 89027, 89113, 89042);
UPDATE sb_npc SET loottable_id = 0, id = CASE id
    WHEN 89009 THEN 1210110   -- froglok_krup_knight
    WHEN 89007 THEN 1210111   -- froglok_krup_shaman
    WHEN 89027 THEN 1210112   -- froglok_ilis_knight
    WHEN 89113 THEN 1210113   -- froglok_bok_shaman
    WHEN 89042 THEN 1210114   -- froglok_dar_knight
END;
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;

-- Trakanon: a copy of 89154 without loot (no loot in Seb); his script gives him raid-boss scaling at level 75 and his raid portal mechanics
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 89154;
UPDATE sb_npc SET id = 1210120, loottable_id = 0, raid_target = 1;   -- raid-boss scaling row at level 75
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;

-- The zone: Sebilis at instance version 61, no flag/level/status requirement
CREATE TEMPORARY TABLE sb_zone SELECT * FROM zone WHERE short_name = 'sebilis' AND version = 1;
SET @sb_zone_id = (SELECT MAX(id) + 1 FROM zone);
UPDATE sb_zone SET id = @sb_zone_id, version = 61, flag_needed = '', min_status = 0, min_level = 0;
INSERT INTO zone SELECT * FROM sb_zone;
DROP TEMPORARY TABLE sb_zone;

-- The zone's own population and doors, copied to version 61 (same spawngroups and respawn times)
CREATE TEMPORARY TABLE sb_sp SELECT * FROM spawn2 WHERE zone = 'sebilis' AND version = 0;
ALTER TABLE sb_sp MODIFY id INT NULL;
UPDATE sb_sp SET id = NULL, version = 61;
INSERT INTO spawn2 SELECT * FROM sb_sp;
DROP TEMPORARY TABLE sb_sp;

CREATE TEMPORARY TABLE sb_dr SELECT * FROM doors WHERE zone = 'sebilis' AND version = 0;
ALTER TABLE sb_dr MODIFY id INT NULL;
UPDATE sb_dr SET id = NULL, version = 61;
INSERT INTO doors SELECT * FROM sb_dr;
DROP TEMPORARY TABLE sb_dr;

-- Spawns: the Herald of Events (event hub) in The Void beside Hold the Line's Warden, the controller at the zone-in
INSERT INTO spawngroup (id, name) VALUES (1210100, 'seb_herald'), (1210101, 'seb_controller');
INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES (1210100, 1210100, 100), (1210101, 1210101, 100);
INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime) VALUES
  (1210100, 'thevoida', 0, 214.28, -72.35, -59.19, 240.75, 30),
  (1210101, 'sebilis', 61, 0, 250, 44, 256, 86400);

-- The Void's saved zone state would otherwise bring back the old spawn list without the Herald
DELETE FROM zone_state_spawns WHERE zone_id = 459 AND instance_id = 0;

COMMIT;

-- Check: expect 8, 1, (spawn count for sebilis v0), 1
SELECT (SELECT COUNT(*) FROM npc_types WHERE id BETWEEN 1210100 AND 1210199) AS npcs,
       (SELECT COUNT(*) FROM zone WHERE short_name = 'sebilis' AND version = 61) AS zone_row,
       (SELECT COUNT(*) FROM spawn2 WHERE zone = 'sebilis' AND version = 61) AS spawns_v61,
       (SELECT COUNT(*) FROM spawn2 WHERE spawngroupID = 1210100) AS herald;
