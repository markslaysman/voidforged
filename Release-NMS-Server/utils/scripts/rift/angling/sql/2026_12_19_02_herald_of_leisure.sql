-- Herald of Leisure (1210303) takes over Apocrypha's Bazaar spawn (user 2026-12-19: drop world-buff sales).
-- Swaps the spawnentry so the new NPC stands at Apocrypha's spot. Ops: check the SELECT returns exactly 1 row first.
-- SELECT se.spawngroupID, se.npcID FROM spawnentry se JOIN npc_types n ON n.id=se.npcID JOIN spawn2 s ON s.spawngroupID=se.spawngroupID WHERE n.name='Apocrypha' AND s.zone='bazaar';
START TRANSACTION;
INSERT INTO npc_types (id,name,race,size,gender,level,`class`,hp,bodytype,npc_faction_id,special_abilities,show_name)
 VALUES (1210303,'Herald_of_Leisure',1,6,0,65,1,10000,1,0,'19,1^20,1^24,1^35,1',1);
CREATE TEMPORARY TABLE vf_apoc AS SELECT se.spawngroupID FROM spawnentry se JOIN npc_types n ON n.id=se.npcID
 JOIN spawn2 s ON s.spawngroupID=se.spawngroupID WHERE n.name='Apocrypha' AND s.zone='bazaar';
UPDATE spawnentry se JOIN vf_apoc a ON a.spawngroupID=se.spawngroupID
 JOIN npc_types n ON n.id=se.npcID AND n.name='Apocrypha' SET se.npcID=1210303;
COMMIT;
