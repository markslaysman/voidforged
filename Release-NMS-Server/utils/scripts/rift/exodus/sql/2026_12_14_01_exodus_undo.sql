-- Exodus undo: deletes exactly what 2026_12_14_01_exodus.sql creates, nothing else (the id ranges are listed in
-- that file's header). After applying: restart the server, world and zones (as for the install).
START TRANSACTION;
-- (saved zone state of Exodus's own spawns only: once the spawn group is gone a saved row could not spawn anything)
DELETE FROM zone_state_spawns
  WHERE spawngroup_id BETWEEN 1210200 AND 1210299 OR npc_id BETWEEN 1210200 AND 1210299;
DELETE FROM spawn2      WHERE spawngroupID BETWEEN 1210200 AND 1210299;
DELETE FROM spawnentry  WHERE spawngroupID BETWEEN 1210200 AND 1210299;
DELETE FROM spawngroup  WHERE id BETWEEN 1210200 AND 1210299;
DELETE FROM npc_types   WHERE id BETWEEN 1210200 AND 1210299;
DELETE FROM zone        WHERE short_name = 'karnor' AND version = 62;
DELETE FROM doors       WHERE zone = 'karnor' AND version = 62;
DELETE FROM zone_points WHERE zone = 'karnor' AND version = 62;
DELETE FROM titles      WHERE title_set BETWEEN 300206 AND 300299;
DELETE FROM npc_faction_entries WHERE npc_faction_id = 12102;
DELETE FROM npc_faction WHERE id = 12102;
COMMIT;

SELECT
  (SELECT COUNT(*) FROM npc_types WHERE id BETWEEN 1210200 AND 1210299) AS npc_types_0,
  (SELECT COUNT(*) FROM zone WHERE short_name = 'karnor' AND version = 62) AS zone_row_0,
  (SELECT COUNT(*) FROM doors WHERE zone = 'karnor' AND version = 62) AS doors_0,
  (SELECT COUNT(*) FROM zone_points WHERE zone = 'karnor' AND version = 62) AS zone_points_0,
  (SELECT COUNT(*) FROM spawn2 WHERE spawngroupID BETWEEN 1210200 AND 1210299) AS spawns_0,
  (SELECT COUNT(*) FROM titles WHERE title_set BETWEEN 300206 AND 300299) AS titles_0;
