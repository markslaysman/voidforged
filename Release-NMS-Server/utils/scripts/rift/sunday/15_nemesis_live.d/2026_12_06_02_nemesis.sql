-- Nemesis: the Nemesis body, npc_types 1200026, a copy of the rift Executioner (1200023).
-- Its name stays Rift_Anachronism so quests/global/Rift_Anachronism.lua runs it; the script sets its real
-- name, look, stats and affixes from the Nemesis record. Rerunnable. Nothing else: all state is data buckets.

DROP TEMPORARY TABLE IF EXISTS nemesis_tmp;
CREATE TEMPORARY TABLE nemesis_tmp AS SELECT * FROM npc_types WHERE id = 1200023;
UPDATE nemesis_tmp SET id = 1200026, lastname = '';
-- Only replaces 1200026 if the Executioner row exists to copy
DELETE FROM npc_types WHERE id = 1200026 AND (SELECT COUNT(*) FROM nemesis_tmp) = 1;
INSERT INTO npc_types SELECT * FROM nemesis_tmp;
DROP TEMPORARY TABLE nemesis_tmp;

-- Check: expect 1200026 | Rift_Anachronism | 67
SELECT id, name, level FROM npc_types WHERE id = 1200026;
