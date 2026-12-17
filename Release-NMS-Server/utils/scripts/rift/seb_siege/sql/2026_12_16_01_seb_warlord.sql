-- Seb: Captain Cuddles (npc 1210104), the damage sample before the first flag (seb_config.sample).
-- The Toybox Teddy Bear (race 10100, in the Hailstone creature pack since 12-13), ogre-sized, guild tag "Tickle Me!".
-- Built from froglok_dar_knight 89042's row (stats only; seb_core rescales him), no loot. Rerunnable; no restart needed.
DELETE FROM npc_types WHERE id = 1210104;
CREATE TEMPORARY TABLE sb_npc SELECT * FROM npc_types WHERE id = 89042;
UPDATE sb_npc SET id = 1210104, name = 'Captain_Cuddles', lastname = 'Tickle Me!', race = 10100, gender = 2,
    texture = 0, helmtexture = 0, size = 9, loottable_id = 0, runspeed = 0, walkspeed = 0;   -- size 9 = ogre height (user 12-16)
INSERT INTO npc_types SELECT * FROM sb_npc;
DROP TEMPORARY TABLE sb_npc;
SELECT id, name, lastname, race, gender, level, size FROM npc_types WHERE id IN (89042, 1210104);
