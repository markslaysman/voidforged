-- Put ONE character back to the 12-20 pre-Trio snapshot: classes, AAs, spells, discs, gems, skills, buffs,
-- bandolier, pets, every inventory/bank slot and character buckets (GestaltClasses, trio_saved, trio_gems_*...).
-- The character MUST be offline (camped out), or the zone will save over it.
-- Usage on the box: edit the SET line, then run it like any other SQL file. Anything the character earned after
-- 12-20 (loot, AAs, plat) is lost, so use it only for a broken swap.
SET @cid := 0;  -- <== character id
START TRANSACTION;
DELETE FROM character_data WHERE id = @cid AND @cid > 0;
INSERT INTO character_data SELECT * FROM trio_snap_20261220_character_data WHERE id = @cid AND @cid > 0;
DELETE FROM character_alternate_abilities WHERE id = @cid AND @cid > 0;
INSERT INTO character_alternate_abilities SELECT * FROM trio_snap_20261220_character_alternate_abilities WHERE id = @cid AND @cid > 0;
DELETE FROM character_spells WHERE id = @cid AND @cid > 0;
INSERT INTO character_spells SELECT * FROM trio_snap_20261220_character_spells WHERE id = @cid AND @cid > 0;
DELETE FROM character_disciplines WHERE id = @cid AND @cid > 0;
INSERT INTO character_disciplines SELECT * FROM trio_snap_20261220_character_disciplines WHERE id = @cid AND @cid > 0;
DELETE FROM character_memmed_spells WHERE id = @cid AND @cid > 0;
INSERT INTO character_memmed_spells SELECT * FROM trio_snap_20261220_character_memmed_spells WHERE id = @cid AND @cid > 0;
DELETE FROM character_skills WHERE id = @cid AND @cid > 0;
INSERT INTO character_skills SELECT * FROM trio_snap_20261220_character_skills WHERE id = @cid AND @cid > 0;
DELETE FROM character_buffs WHERE character_id = @cid AND @cid > 0;
INSERT INTO character_buffs SELECT * FROM trio_snap_20261220_character_buffs WHERE character_id = @cid AND @cid > 0;
DELETE FROM character_bandolier WHERE id = @cid AND @cid > 0;
INSERT INTO character_bandolier SELECT * FROM trio_snap_20261220_character_bandolier WHERE id = @cid AND @cid > 0;
DELETE FROM character_pet_info WHERE char_id = @cid AND @cid > 0;
INSERT INTO character_pet_info SELECT * FROM trio_snap_20261220_character_pet_info WHERE char_id = @cid AND @cid > 0;
DELETE FROM character_pet_inventory WHERE char_id = @cid AND @cid > 0;
INSERT INTO character_pet_inventory SELECT * FROM trio_snap_20261220_character_pet_inventory WHERE char_id = @cid AND @cid > 0;
DELETE FROM inventory WHERE character_id = @cid AND @cid > 0;
INSERT INTO inventory SELECT * FROM trio_snap_20261220_inventory WHERE character_id = @cid AND @cid > 0;
DELETE FROM data_buckets WHERE character_id = @cid AND @cid > 0;
INSERT INTO data_buckets (`key`, value, expires, account_id, character_id, npc_id, bot_id, zone_id, instance_id) SELECT `key`, value, expires, account_id, character_id, npc_id, bot_id, zone_id, instance_id FROM trio_snap_20261220_data_buckets WHERE character_id = @cid AND @cid > 0;
COMMIT;
SELECT @cid AS restored_character, (SELECT name FROM character_data WHERE id = @cid) AS name;
