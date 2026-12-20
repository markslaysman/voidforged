-- Put Apocrypha back (replace <APOC_ID> with the npcID ops recorded before the swap).
START TRANSACTION;
UPDATE spawnentry SET npcID=<APOC_ID> WHERE npcID=1210303;
DELETE FROM npc_types WHERE id=1210303;
COMMIT;
