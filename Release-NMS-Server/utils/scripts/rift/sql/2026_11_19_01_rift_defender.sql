-- Rift Defender archetype (npc 1200024): a copy of the Vanguard (1200020) as a Paladin. It heals hurt allies and
-- /shields them; the behaviour is in quests/global/Rift_Anachronism.lua (settings: rift_config.lua defender).
-- No spell list, so it only casts what the script tells it to. Takes 10% of the archetype spawn rolls.
DELETE FROM npc_types WHERE id = 1200024;
CREATE TEMPORARY TABLE rift_defender SELECT * FROM npc_types WHERE id = 1200020;
UPDATE rift_defender SET id = 1200024, class = 3, npc_spells_id = 0;
INSERT INTO npc_types SELECT * FROM rift_defender;
DROP TEMPORARY TABLE rift_defender;

-- Archetype spawn weights: Vanguard 35 -> 30, Evoker 30 -> 25, Dominator 25, Executioner 10, Defender 10
UPDATE spawnentry SET chance = 30 WHERE spawngroupID = 5003834 AND npcID = 1200020;
UPDATE spawnentry SET chance = 25 WHERE spawngroupID = 5003834 AND npcID = 1200021;
DELETE FROM spawnentry WHERE spawngroupID = 5003834 AND npcID = 1200024;
INSERT INTO spawnentry (spawngroupID, npcID, chance, condition_value_filter, min_time, max_time, min_expansion, max_expansion)
VALUES (5003834, 1200024, 10, 1, 0, 0, -1, -1);
