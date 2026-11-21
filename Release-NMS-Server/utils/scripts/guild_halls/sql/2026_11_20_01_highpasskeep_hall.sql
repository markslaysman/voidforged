-- The T1 guild hall in its own zone: highpasskeep (412), a copy of High Keep with its placeables, signs, shields
-- and wall art removed in the client files (built outside the repo, shipped in a client patch). Version 60, like the High Keep
-- hall it replaces: zone row, unlocked doors and the five hall NPCs are copied from highkeep version 60.
-- The server maps are copies of High Keep's (maps/base, nav, water). The Porter sends GMs here until the client
-- files ship; then $GH_HALL_412_LIVE in plugins/guild_halls.pl sends everyone.
-- Safe to apply while running: highpasskeep has never had spawns or a running zone.

START TRANSACTION;

CREATE TEMPORARY TABLE gh_zone SELECT * FROM zone WHERE short_name = 'highkeep' AND version = 60;
UPDATE gh_zone SET id = 0, zoneidnumber = 412, short_name = 'highpasskeep', long_name = 'HighKeep';
INSERT INTO zone SELECT * FROM gh_zone;
DROP TEMPORARY TABLE gh_zone;

CREATE TEMPORARY TABLE gh_doors SELECT * FROM doors WHERE zone = 'highkeep' AND version = 60;
UPDATE gh_doors SET id = 0, zone = 'highpasskeep';
INSERT INTO doors SELECT * FROM gh_doors;
DROP TEMPORARY TABLE gh_doors;

INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, pathgrid, path_when_zone_idle, _condition, cond_value, animation, min_expansion, max_expansion)
SELECT spawngroupID, 'highpasskeep', 60, x, y, z, heading, respawntime, variance, pathgrid, path_when_zone_idle, _condition, cond_value, animation, min_expansion, max_expansion
FROM spawn2 WHERE zone = 'highkeep' AND version = 60 AND spawngroupID BETWEEN 5003917 AND 5003921;

DELETE FROM zone_state_spawns WHERE zone_id = 412;

COMMIT;
