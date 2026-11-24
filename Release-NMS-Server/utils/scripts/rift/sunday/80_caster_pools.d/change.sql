-- Caster pool version 2 (user 2026-11-23). Cleric, Druid, Shaman, Necromancer, Wizard, Magician, Enchanter:
-- heroic corruption retired from the random pool, Spell Haste % / Mana Efficiency % / Twincast % added (weight 100).
-- Items remember the pool version they were bought with (custom_data dyn_pv), so owned items keep their lines.
-- Needs the zone build that reads added_version / retired_version (it loads everything as version 1 without them).
ALTER TABLE dynamic_affix_pool
  ADD COLUMN IF NOT EXISTS added_version TINYINT UNSIGNED NOT NULL DEFAULT 1,
  ADD COLUMN IF NOT EXISTS retired_version TINYINT UNSIGNED NOT NULL DEFAULT 0;
START TRANSACTION;
INSERT INTO dynamic_affix_pool (class_id, affix, guaranteed, weight, min_value, max_value, slot_mask, added_version, retired_version) VALUES
(2, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(2, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(2, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0),
(6, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(6, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(6, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0),
(10, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(10, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(10, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0),
(11, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(11, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(11, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0),
(12, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(12, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(12, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0),
(13, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(13, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(13, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0),
(14, 'spell_haste_pct', 0, 100, 1, 5, 0, 2, 0),
(14, 'mana_efficiency_pct', 0, 100, 1, 6, 0, 2, 0),
(14, 'twincast_pct', 0, 100, 1, 3, 0, 2, 0);
UPDATE dynamic_affix_pool SET retired_version = 2 WHERE affix = 'heroic_corruption' AND guaranteed = 0 AND class_id IN (2, 6, 10, 11, 12, 13, 14);
INSERT IGNORE INTO dynamic_affix_suffixes (affix, suffix) VALUES
('spell_haste_pct', 'of Quickening'), ('mana_efficiency_pct', 'of Thrift'), ('twincast_pct', 'of Echoes');
COMMIT;
