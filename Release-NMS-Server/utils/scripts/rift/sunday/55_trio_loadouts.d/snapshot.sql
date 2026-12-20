-- Trio Loadouts safety snapshot (user 2026-12-17): every character's state right BEFORE the orphan AA cleanup and
-- the first prestige boot. Restore one character with restore_char.sql (character offline). Tables trio_snap_20261220_*.
-- Refuses to overwrite an existing snapshot.
CREATE TABLE trio_snap_20261220_character_data AS SELECT * FROM character_data;
CREATE TABLE trio_snap_20261220_character_alternate_abilities AS SELECT * FROM character_alternate_abilities;
CREATE TABLE trio_snap_20261220_character_spells AS SELECT * FROM character_spells;
CREATE TABLE trio_snap_20261220_character_disciplines AS SELECT * FROM character_disciplines;
CREATE TABLE trio_snap_20261220_character_memmed_spells AS SELECT * FROM character_memmed_spells;
CREATE TABLE trio_snap_20261220_character_skills AS SELECT * FROM character_skills;
CREATE TABLE trio_snap_20261220_character_buffs AS SELECT * FROM character_buffs;
CREATE TABLE trio_snap_20261220_character_bandolier AS SELECT * FROM character_bandolier;
CREATE TABLE trio_snap_20261220_character_pet_info AS SELECT * FROM character_pet_info;
CREATE TABLE trio_snap_20261220_character_pet_inventory AS SELECT * FROM character_pet_inventory;
CREATE TABLE trio_snap_20261220_inventory AS SELECT * FROM inventory;
CREATE TABLE trio_snap_20261220_data_buckets AS SELECT * FROM data_buckets;
