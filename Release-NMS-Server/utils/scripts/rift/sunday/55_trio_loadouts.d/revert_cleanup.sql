-- Puts back the AA rows the one-time cleanup removed (only safe before players buy new AAs).
INSERT IGNORE INTO character_alternate_abilities SELECT * FROM character_alternate_abilities_orphans_20261216;
DELETE FROM data_buckets WHERE `key` = 'trio_prestige_orphan_cleanup_done';
