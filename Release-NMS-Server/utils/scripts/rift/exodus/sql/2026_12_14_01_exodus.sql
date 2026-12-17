-- Exodus: Escape from Karnor's Castle (2026-12-14). Scripted raid event in an instance copy of Karnor. Safe to rerun:
-- deletes its own rows first.
-- VF 2026-12-16: no Exodus NPC in The Void. The Herald of Events (npc 1210100, Seb siege's SQL) is the hub; its
--   script (seb_siege/quests/thevoida/1210100.lua) loads lua_modules/exodus_hub.lua. id 1210200 stays unused.
-- Uses: npc_types 1210200-1210299, spawngroups 1210200-1210201, zone row karnor version 62 (rifts use version 1,
--   Hold the Line anguish 60, the raid portal 50), doors and zone_points of karnor version 62, titles 300206-300207.
-- Needs (copied from): npc_types 1200000 (rift controller), 1200020 (rift archetype: clean level-65 template, no loot),
--   1200050 (Chronal Artificer), and the karnor version 0 rows of zone, doors (26) and zone_points (2).
-- Special abilities used (common/emu_constants.h, namespace SpecialAbility):
--   1200050 and 1200000 carry 19 MeleeImmunity, 20 MagicImmunity, 24 AggroImmunity (never aggros) and 35 HarmFromClientImmunity:
--     together nothing can hurt it and it never fights, so mobs and players ignore it. The hub keeps them unchanged.
--   Props add 25 BeingAggroImmunity (nothing can be aggroed onto it).
--   Hard control immunity (Veyr, Orra, Thane): 13 MesmerizeImmunity, 14 CharmImmunity, 15 StunImmunity, 17 FearImmunity.
--     Snare (16), slow (12) and root are NOT set: they stay possible.
--   Every fighter: 21 FleeingImmunity (never runs at low health).
-- After applying (this file or the undo): restart the server, world and zones. The zone row, doors, zone points,
--   faction, titles and The Void's spawn list are read at start; a restart is the path that was tested (single
--   #reload types such as "Zone Data", "Doors", "Titles", "Factions" plus a repop were not verified as enough).
--   Lua-only updates (lua_modules/, quests/) need only #reload quest.
-- Undo: sql/2026_12_14_01_exodus_undo.sql
--
-- Rows this install and the undo DELETE OUTRIGHT (check they are free before the first install):
--   npc_types   id 1210200-1210299
--   spawngroup  id 1210200-1210299, with their spawnentry and spawn2 rows (spawngroupID 1210200-1210299)
--   zone        short_name 'karnor' version 62; doors and zone_points of karnor version 62
--   titles      title_set 300206-300299
--   npc_faction id 12102 and its npc_faction_entries
--   zone_state_spawns rows of spawngroup 1210200-1210299 or npc 1210200-1210299 (any zone, any instance)
-- Pre-check (run by hand before the first install; every count should be 0, or only rows an earlier Exodus
-- install made):
--   SELECT 'npc_types' t, COUNT(*) n FROM npc_types WHERE id BETWEEN 1210200 AND 1210299
--   UNION ALL SELECT 'spawngroup', COUNT(*) FROM spawngroup WHERE id BETWEEN 1210200 AND 1210299
--   UNION ALL SELECT 'spawnentry', COUNT(*) FROM spawnentry WHERE spawngroupID BETWEEN 1210200 AND 1210299
--   UNION ALL SELECT 'spawn2', COUNT(*) FROM spawn2 WHERE spawngroupID BETWEEN 1210200 AND 1210299
--   UNION ALL SELECT 'zone karnor v62', COUNT(*) FROM zone WHERE short_name = 'karnor' AND version = 62
--   UNION ALL SELECT 'doors karnor v62', COUNT(*) FROM doors WHERE zone = 'karnor' AND version = 62
--   UNION ALL SELECT 'zone_points karnor v62', COUNT(*) FROM zone_points WHERE zone = 'karnor' AND version = 62
--   UNION ALL SELECT 'titles', COUNT(*) FROM titles WHERE title_set BETWEEN 300206 AND 300299
--   UNION ALL SELECT 'npc_faction 12102', COUNT(*) FROM npc_faction WHERE id = 12102
--   UNION ALL SELECT 'npc_faction_entries 12102', COUNT(*) FROM npc_faction_entries WHERE npc_faction_id = 12102;
--   SELECT id, name FROM npc_types WHERE id BETWEEN 1210200 AND 1210299;   -- (names: is it ours?)
START TRANSACTION;

DELETE FROM spawn2     WHERE spawngroupID BETWEEN 1210200 AND 1210299;
DELETE FROM spawnentry WHERE spawngroupID BETWEEN 1210200 AND 1210299;
DELETE FROM spawngroup WHERE id BETWEEN 1210200 AND 1210299;
DELETE FROM npc_types  WHERE id BETWEEN 1210200 AND 1210299;
DELETE FROM zone       WHERE short_name = 'karnor' AND version = 62;
DELETE FROM doors      WHERE zone = 'karnor' AND version = 62;
DELETE FROM zone_points WHERE zone = 'karnor' AND version = 62;
DELETE FROM titles     WHERE title_set BETWEEN 300206 AND 300299;
DELETE FROM npc_faction_entries WHERE npc_faction_id = 12102;
DELETE FROM npc_faction WHERE id = 12102;
INSERT INTO npc_faction (id, name, primaryfaction, ignore_primary_assist)
  SELECT 12102, 'Exodus_Garrison', primaryfaction, ignore_primary_assist FROM npc_faction WHERE id = 829;

-- The controller: a copy of the rift controller (invisible, untargetable), its own name so its own script runs
CREATE TEMPORARY TABLE ex_npc SELECT * FROM npc_types WHERE id = 1200000;
UPDATE ex_npc SET id = 1210201, name = 'Exodus_Controller';
INSERT INTO npc_types SELECT * FROM ex_npc;
DROP TEMPORARY TABLE ex_npc;

-- Props (seal, post, standard, the gate pikes, the warding ring, the way out) and Venril Sathir: copies of the Chronal Artificer (visible,
-- immune to melee/magic/clients, never aggro, nothing aggroes onto them). Models are ones Karnor itself loads
-- (race/gender/texture/size seen in npc_types 102000-102999): a_cursed_hand / a_construct (166, size 5),
-- Construct_of_Sathir (164, size 4), drolvarg warlord (133, size 11).
CREATE TEMPORARY TABLE ex_npc SELECT * FROM npc_types WHERE id = 1200050;
UPDATE ex_npc SET special_abilities = '19,1^20,1^24,1^25,1^35,1', lastname = '', bodytype = 1, texture = 0, helmtexture = 0;
UPDATE ex_npc SET id = 1210202, name = 'Seal_of_Sathir', race = 421, gender = 2, size = 5;     -- ornate sealed box (Dragorn box): chosen from the live model gallery 2026-12-14
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210203, name = 'an_oath_post', race = 514, gender = 2, size = 5;       -- carved totem
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210204, name = 'a_watch_standard', race = 555, gender = 2, size = 8;   -- banner on a pole
INSERT INTO npc_types SELECT * FROM ex_npc;
-- (build 8: named for their models, signed off in game 2026-12-15: the twelve pikes barring the gate chain and
-- Venril's warding ring. The script's internal kinds stay "winch" and "lever".)
UPDATE ex_npc SET id = 1210205, name = 'the_Gate_Pikes', race = 534, gender = 2, size = 6;     -- a rack of spears (weapon rack 2)
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210206, name = 'the_Warding_Ring', race = 426, gender = 2, size = 5;   -- red spiked ring (501 was too thin)
INSERT INTO npc_types SELECT * FROM ex_npc;
-- The Way Out (build 8): the exit portal, the look of the rift's Rift_Portal (npc_types 1200009: race 329, gender 2,
-- size 12, level 56, class 1, bodytype 1) on the prop template; spawned when Marshal Thane falls, hailed to leave
UPDATE ex_npc SET id = 1210207, name = 'the_Way_Out', race = 329, gender = 2, size = 12;
INSERT INTO npc_types SELECT * FROM ex_npc;
-- Venril Sathir: the look of Karnor's own #Venril_Sathir (npc_types 102112: race 20, gender 2, texture 0, helm 1,
-- size 9) on the prop template: seen, never damaged, tanked or controlled (19, 20, 24, 25, 35); the script moves him
UPDATE ex_npc SET id = 1210221, name = 'Venril_Sathir', race = 20, gender = 2, texture = 0, helmtexture = 1, size = 9;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET helmtexture = 0;
DROP TEMPORARY TABLE ex_npc;

-- Fighters: copies of the rift archetype 1200020 (clean level-65 template, no loot, no spells, no special attacks).
-- Common: level 70, AC 335, all five resists 40, hp 100000 and damage 10-20 (the script overrides both), one attack
-- per round, no loot/spells/merchant, no kill experience (exp_mod 0).
-- npc_faction_id 12102 is Exodus's own: same primary faction as the rift archetypes' 829 (so proximity aggro works as
-- it does for rift mobs; with faction 0 it never fires), but with no npc_faction_entries, so kills change no faction.
-- bodytype stays 1 (humanoid) so no undead-only effects apply to the skeleton and spectre models.
-- Models: drolvarg 133, spectre 146 (helm 1) and skeleton 161 are Karnor's own races, gender 2, texture 0.
CREATE TEMPORARY TABLE ex_npc SELECT * FROM npc_types WHERE id = 1200020;
UPDATE ex_npc SET lastname = '', level = 70, AC = 335, MR = 40, CR = 40, FR = 40, PR = 40, DR = 40, hp = 100000,
  mindmg = 10, maxdmg = 20, attack_count = 1, loottable_id = 0, npc_spells_id = 0, npc_spells_effects_id = 0,
  merchant_id = 0, npc_faction_id = 12102, exp_mod = 0, special_abilities = '', gender = 2, texture = 0, helmtexture = 0;

-- Bosses with hard control immunity (13 mez, 14 charm, 15 stun, 17 fear; no snare/slow)
UPDATE ex_npc SET id = 1210210, name = 'Captain_Veyr', race = 133, size = 14, attack_delay = 30, special_abilities = '13,1^14,1^15,1^17,1^21,1';
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210211, name = 'Captain_Orra', race = 133, size = 13, attack_delay = 30, special_abilities = '13,1^14,1^15,1^17,1^21,1';
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210220, name = 'Marshal_Thane', race = 133, size = 16, attack_delay = 32, special_abilities = '13,1^14,1^15,1^17,1^21,1';
INSERT INTO npc_types SELECT * FROM ex_npc;

-- Everything else: only 21 FleeingImmunity (no event mob runs at low health)
UPDATE ex_npc SET special_abilities = '21,1';
UPDATE ex_npc SET id = 1210212, name = 'an_Ashen_Sentry', race = 133, size = 9,  attack_delay = 30;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210213, name = 'Jailer_Vor',      race = 133, size = 15, attack_delay = 32;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210214, name = 'an_Ash_Cantor',   race = 146, size = 9,  attack_delay = 34, helmtexture = 1;
INSERT INTO npc_types SELECT * FROM ex_npc;
-- Signal Herald: never attacks (damage 1, the script handles the rest), runs like a drolvarg sentry
UPDATE ex_npc SET id = 1210215, name = 'a_Signal_Herald', race = 161, size = 6,  attack_delay = 30, helmtexture = 0, mindmg = 1, maxdmg = 1, runspeed = 1.5;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210216, name = 'a_Hollow_Patrol', race = 161, size = 6,  attack_delay = 30, helmtexture = 1, mindmg = 10, maxdmg = 20, runspeed = 1.25;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210217, name = 'Huntmaster_Iven', race = 133, size = 13, attack_delay = 32, helmtexture = 0;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210218, name = 'an_Oathguard',    race = 133, size = 11, attack_delay = 30;
INSERT INTO npc_types SELECT * FROM ex_npc;
UPDATE ex_npc SET id = 1210219, name = 'a_Wake_Hound',    race = 133, size = 6,  attack_delay = 30;
INSERT INTO npc_types SELECT * FROM ex_npc;
DROP TEMPORARY TABLE ex_npc;

-- The arena: Karnor's Castle at instance version 62, no flag/level/status requirement, no spawns but the controller.
-- Other columns (expansion 1, content flags, canbind 0) stay as in version 0.
CREATE TEMPORARY TABLE ex_zone SELECT * FROM zone WHERE short_name = 'karnor' AND version = 0;
SET @ex_zone_id = (SELECT MAX(id) + 1 FROM zone);
UPDATE ex_zone SET id = @ex_zone_id, version = 62, flag_needed = '', min_status = 0, min_level = 0;
INSERT INTO zone SELECT * FROM ex_zone;
DROP TEMPORARY TABLE ex_zone;

-- Doors: every version 0 door, no key and no lockpick needed (the event's own lock, door 26, is blocked by script).
-- id is auto-increment, so the insert names every column except id.
CREATE TEMPORARY TABLE ex_door SELECT * FROM doors WHERE zone = 'karnor' AND version = 0;
UPDATE ex_door SET version = 62, keyitem = 0, lockpick = 0;
INSERT INTO doors (doorid, zone, version, name, pos_y, pos_x, pos_z, heading, opentype, guild, lockpick, keyitem,
    nokeyring, triggerdoor, triggertype, disable_timer, doorisopen, door_param, dest_zone, dest_instance, dest_x,
    dest_y, dest_z, dest_heading, invert_state, incline, size, buffer, client_version_mask, is_ldon_door,
    close_timer_ms, dz_switch_id, min_expansion, max_expansion, content_flags, content_flags_disabled)
  SELECT doorid, zone, version, name, pos_y, pos_x, pos_z, heading, opentype, guild, lockpick, keyitem,
    nokeyring, triggerdoor, triggertype, disable_timer, doorisopen, door_param, dest_zone, dest_instance, dest_x,
    dest_y, dest_z, dest_heading, invert_state, incline, size, buffer, client_version_mask, is_ldon_door,
    close_timer_ms, dz_switch_id, min_expansion, max_expansion, content_flags, content_flags_disabled
  FROM ex_door;
DROP TEMPORARY TABLE ex_door;

-- Zone points: the two version 0 rows, same technique (id is auto-increment)
CREATE TEMPORARY TABLE ex_zp SELECT * FROM zone_points WHERE zone = 'karnor' AND version = 0;
UPDATE ex_zp SET version = 62;
INSERT INTO zone_points (zone, version, number, y, x, z, heading, target_y, target_x, target_z, target_heading,
    zoneinst, target_zone_id, target_instance, buffer, client_version_mask, min_expansion, max_expansion,
    content_flags, content_flags_disabled, is_virtual, height, width)
  SELECT zone, version, number, y, x, z, heading, target_y, target_x, target_z, target_heading,
    zoneinst, target_zone_id, target_instance, buffer, client_version_mask, min_expansion, max_expansion,
    content_flags, content_flags_disabled, is_virtual, height, width
  FROM ex_zp;
DROP TEMPORARY TABLE ex_zp;

-- Spawns: the controller at the players' arrival point (exodus_config.lua spots.arrive). (No hub spawn: the Herald.)
INSERT INTO spawngroup (id, name) VALUES (1210201, 'exodus_controller');
INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES (1210201, 1210201, 100);
INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime) VALUES
  (1210201, 'karnor', 62, -739, -111, 12.6, 0, 86400);

-- Titles (first clear; Heroic Gold)
INSERT INTO titles (suffix, title_set) VALUES ('the Escapee', 300206), ('the Unseen', 300207);

-- Saved zone state (zone_state_spawns): only Exodus's own rows. A new spawn2 row is picked up on its own (the
-- engine adds spawn2 rows missing from a saved state: zone_save_state.cpp, "this NPC spawn was newly created"),
-- but a row saved for an Exodus spawn2 this file just deleted and re-created (a new id) would still spawn its
-- group at the saved spot. (Also clears any row left from a pre-VF build that had an Exodus hub NPC.)
DELETE FROM zone_state_spawns
  WHERE spawngroup_id BETWEEN 1210200 AND 1210299 OR npc_id BETWEEN 1210200 AND 1210299;
COMMIT;

SELECT
  (SELECT COUNT(*) FROM npc_types WHERE id BETWEEN 1210200 AND 1210299) AS npc_types_19,
  (SELECT COUNT(*) FROM zone WHERE short_name = 'karnor' AND version = 62) AS zone_row_1,
  (SELECT COUNT(*) FROM doors WHERE zone = 'karnor' AND version = 62) AS doors_26,
  (SELECT COUNT(*) FROM zone_points WHERE zone = 'karnor' AND version = 62) AS zone_points_2,
  (SELECT COUNT(*) FROM spawn2 WHERE spawngroupID = 1210200) AS hub_spawn_0,
  (SELECT COUNT(*) FROM spawn2 WHERE spawngroupID = 1210201) AS controller_spawn_1,
  (SELECT COUNT(*) FROM titles WHERE title_set IN (300206, 300207)) AS titles_2;
