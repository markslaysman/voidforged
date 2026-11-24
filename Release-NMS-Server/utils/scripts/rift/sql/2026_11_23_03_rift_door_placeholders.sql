-- 2026-11-23: a zone version with no doors at all loads version 0's doors instead (zone.cpp LoadDoors fallback), so
-- after 2026_11_23_01 removed every door from these rift copies they got the normal zone's locked key doors back.
-- One hidden placeholder per zone (sent to no client, far below the map) keeps the rift version's own (empty) set.
START TRANSACTION;
DROP TEMPORARY TABLE IF EXISTS tmp_ph;
CREATE TEMPORARY TABLE tmp_ph AS
SELECT b.* FROM doors_bak_2026_11_23_riftdoors b
JOIN (SELECT zone, version, MIN(id) id FROM doors_bak_2026_11_23_riftdoors GROUP BY zone, version) f ON f.id = b.id
WHERE NOT EXISTS (SELECT 1 FROM doors d WHERE d.zone = b.zone AND d.version = b.version);
UPDATE tmp_ph SET id = id + 1000000, pos_z = -30000, keyitem = 0, lockpick = 0, triggerdoor = 0, opentype = 0,
  client_version_mask = 0, dest_zone = 'NONE';
INSERT INTO doors SELECT * FROM tmp_ph;
DROP TEMPORARY TABLE tmp_ph;
COMMIT;
-- undo: DELETE FROM doors WHERE id > 1000000 AND pos_z = -30000 AND client_version_mask = 0;
