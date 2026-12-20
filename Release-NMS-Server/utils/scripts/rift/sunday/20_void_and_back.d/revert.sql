-- Undo Void and Back (change.sql). Characters that bought it keep a character_alternate_abilities row (aa_id = rank 19650);
-- harmless once the AA is gone, or delete: DELETE FROM character_alternate_abilities WHERE aa_id = 19650;
START TRANSACTION;
DELETE FROM aa_rank_effects WHERE rank_id = 19650;
DELETE FROM aa_ranks WHERE id = 19650;
DELETE FROM aa_ability WHERE id = 17830;
DELETE FROM spells_new WHERE id = 44892;
DELETE FROM db_str WHERE (id = 19650 AND type IN (1, 2, 4)) OR (id = 1144892 AND type = 6);
COMMIT;
