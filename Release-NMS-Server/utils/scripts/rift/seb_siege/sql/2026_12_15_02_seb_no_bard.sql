-- Seb siege: remove An_Undead_Bard (npc 89168) from Trakanon's lair, event version 61 only.
-- Rerunnable. Normal sebilis (version 0) keeps its bard. Takes effect on the next instance.
DELETE FROM spawn2 WHERE zone='sebilis' AND version=61 AND id=3439651;
SELECT COUNT(*) AS bard_left FROM spawn2 s JOIN spawnentry se ON se.spawngroupID=s.spawngroupID
WHERE s.zone='sebilis' AND s.version=61 AND se.npcID=89168;
