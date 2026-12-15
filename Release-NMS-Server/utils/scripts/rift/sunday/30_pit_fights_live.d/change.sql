-- Pit Fights goes live: Bookie/Usher visible, fights + bets open to everyone. arena_core reads ab_mode.
DELETE FROM data_buckets WHERE `key` = 'ab_mode' AND character_id = 0 AND npc_id = 0 AND bot_id = 0 AND account_id = 0;
INSERT INTO data_buckets (`key`, value, expires) VALUES ('ab_mode', 'on', 0);

-- open arena2 to players (Watch the fight)
UPDATE zone SET min_status = 0 WHERE short_name = 'arena2';
