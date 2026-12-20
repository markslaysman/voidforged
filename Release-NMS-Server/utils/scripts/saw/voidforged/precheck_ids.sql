-- Stay a While and Misinterpret: READ-ONLY id collision check for the live content DB (run before install.sql).
-- Every count must be 0 (saw_package_receipt: table must not exist yet, or be empty).
SELECT 'npc_types'  AS tbl, COUNT(*) AS rows_in_range FROM npc_types  WHERE id BETWEEN 1900100001 AND 1900100999
UNION ALL SELECT 'spawn2',     COUNT(*) FROM spawn2     WHERE id BETWEEN 1900100001 AND 1900100999
UNION ALL SELECT 'spawngroup', COUNT(*) FROM spawngroup WHERE id BETWEEN 1900100001 AND 1900100999
UNION ALL SELECT 'spawnentry', COUNT(*) FROM spawnentry WHERE spawngroupID BETWEEN 1900100001 AND 1900100999 OR npcID BETWEEN 1900100001 AND 1900100999
UNION ALL SELECT 'titles',     COUNT(*) FROM titles     WHERE id BETWEEN 1900100001 AND 1900100999 OR title_set BETWEEN 1900100001 AND 1900100999
UNION ALL SELECT 'player_titlesets', COUNT(*) FROM player_titlesets WHERE title_set BETWEEN 1900100001 AND 1900100999
UNION ALL SELECT 'data_buckets saw:*', COUNT(*) FROM data_buckets WHERE `key` LIKE 'saw:%'
UNION ALL SELECT 'saw_package_receipt table', COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name = 'saw_package_receipt';
-- Highest ids in use today (should all be well below 1900100001):
SELECT (SELECT MAX(id) FROM npc_types) AS max_npc, (SELECT MAX(id) FROM spawn2) AS max_spawn2,
       (SELECT MAX(id) FROM spawngroup) AS max_spawngroup, (SELECT MAX(id) FROM titles) AS max_title;
-- The five zones (expect version 0 rows; note nro shard_at_player_count):
SELECT short_name, version, zoneidnumber, min_status, expansion, shard_at_player_count FROM zone
 WHERE short_name IN ('freportw','ecommons','commons','nektulos','nro') ORDER BY short_name, version;
