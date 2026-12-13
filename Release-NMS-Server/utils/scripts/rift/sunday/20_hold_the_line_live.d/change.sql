-- Hold the Line goes live: the Warden lets everyone in (GM-only switch off). 1210000.lua reads htl_mode.
DELETE FROM data_buckets WHERE `key` = 'htl_mode' AND character_id = 0 AND npc_id = 0 AND bot_id = 0 AND account_id = 0;
INSERT INTO data_buckets (`key`, value, expires) VALUES ('htl_mode', 'on', 0);
-- Fresh start (user 2026-12-12): wipe test-phase Chronal Marks and every record/run/weekly bucket.
DELETE FROM character_alt_currency WHERE currency_id = 4;
DELETE FROM inventory WHERE item_id = 810000;
DELETE FROM data_buckets WHERE (`key` LIKE 'ls\_%' OR `key` LIKE 'htl\_%') AND `key` <> 'htl_mode';
