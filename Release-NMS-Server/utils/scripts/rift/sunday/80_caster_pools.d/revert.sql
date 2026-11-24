-- Undo of 80_caster_pools: new lines out, heroic corruption back. The version columns stay (the new zone build reads them).
START TRANSACTION;
DELETE FROM dynamic_affix_pool WHERE affix IN ('spell_haste_pct', 'mana_efficiency_pct', 'twincast_pct') AND class_id IN (2, 6, 10, 11, 12, 13, 14);
UPDATE dynamic_affix_pool SET retired_version = 0 WHERE affix = 'heroic_corruption' AND class_id IN (2, 6, 10, 11, 12, 13, 14);
DELETE FROM dynamic_affix_suffixes WHERE affix IN ('spell_haste_pct', 'mana_efficiency_pct', 'twincast_pct');
COMMIT;
