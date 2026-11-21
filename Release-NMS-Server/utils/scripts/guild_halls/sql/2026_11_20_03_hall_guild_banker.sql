-- Every guild hall has the guild bank: a Hall Guild Banker (npc 1200126, class 66) in the T1 hall, both the High Keep
-- copy (highkeep v60) and the stripped hall zone (highpasskeep v60). The bank itself only opens in the guild's
-- current hall copy once the server build with GuildBankManager::CanUseHere is live (zone/guild_mgr.cpp).
-- Hall copies already running keep their old spawns until they restart.

START TRANSACTION;

CREATE TEMPORARY TABLE gh_npc SELECT * FROM npc_types WHERE id = 1200120;   -- Hall_Banker: same look and flags
UPDATE gh_npc SET id = 1200126, name = 'Hall_Guild_Banker', lastname = 'Guild Bank', class = 66;
INSERT INTO npc_types SELECT * FROM gh_npc;
DROP TEMPORARY TABLE gh_npc;

INSERT INTO spawngroup (id, name) VALUES (5003922, 'Hall_Guild_Banker');
INSERT INTO spawnentry (spawngroupID, npcID, chance) VALUES (5003922, 1200126, 100);
INSERT INTO spawn2 (spawngroupID, zone, version, x, y, z, heading, respawntime, variance, pathgrid, path_when_zone_idle, _condition, cond_value, animation, min_expansion, max_expansion) VALUES
	(5003922, 'highkeep',     60, -163.00, 88.00, 65.63, 256.00, 30, 0, 0, 0, 0, 1, 0, -1, -1),
	(5003922, 'highpasskeep', 60, -163.00, 88.00, 65.63, 256.00, 30, 0, 0, 0, 0, 1, 0, -1, -1);

-- Saved state of guild hall copies only (open-world High Keep is instance 0 and is left alone)
DELETE FROM zone_state_spawns WHERE zone_id IN (6, 412) AND instance_id > 0;

COMMIT;
