DELETE FROM data_buckets WHERE `key` = 'htl_mode' AND character_id = 0 AND npc_id = 0 AND bot_id = 0 AND account_id = 0;
INSERT INTO data_buckets (`key`, value, expires) VALUES ('htl_mode', 'gm', 0);
