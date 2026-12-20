-- The Void: Succor/Evacuate (and #zone thevoida with no coordinates) land on the zone safe point. Move it from
-- -79, -158, 33 to the spot rifts return players to (rift_config.lua hub, same as the map waypoint).
-- xereau "[Reminder] Move the Void succor point", user go 2026-12-17 (ideas sweep). zone.cpp/zoning.cpp read the
-- safe point at zone boot, so it takes effect when The Void zone next starts (Sunday reboot).
-- Revert: UPDATE zone SET safe_x = -79, safe_y = -158, safe_z = 33, safe_heading = 0 WHERE id = 396 AND short_name = 'thevoida';
UPDATE zone SET safe_x = 25.33, safe_y = 78.03, safe_z = 1.21, safe_heading = 241.75
 WHERE id = 396 AND short_name = 'thevoida' AND safe_x = -79 AND safe_y = -158;
SELECT id, short_name, safe_x, safe_y, safe_z, safe_heading FROM zone WHERE short_name = 'thevoida';
