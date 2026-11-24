# Sunday step: caster dynamic item pools, version 2 (user 2026-11-23). Cleric, Druid, Shaman, Necromancer, Wizard,
# Magician and Enchanter lose heroic corruption from their random pool and gain Spell Haste %, Mana Efficiency % and
# Twincast %. Owned items keep their lines (pool versioning, custom_data dyn_pv). Install as
# ~/voidforged/sunday/queue/80_caster_pools.sh with queue/80_caster_pools.d/ (backup.sql, change.sql, revert.sql).
# It runs before the server starts, so no zone ever loads the new rows with an old build.
RUN_AFTER_FAILURE=1

ready() {
	have_file $D/backup.sql && have_file $D/change.sql && have_file $D/revert.sql &&
	image_has mana_efficiency_pct &&
	image_has added_version &&
	expect "new caster lines absent" "$(db_value "SELECT COUNT(*) FROM dynamic_affix_pool WHERE affix IN ('spell_haste_pct', 'mana_efficiency_pct', 'twincast_pct');")" 0 &&
	expect "caster heroic corruption lines" "$(db_value "SELECT COUNT(*) FROM dynamic_affix_pool WHERE affix = 'heroic_corruption' AND guaranteed = 0 AND class_id IN (2, 6, 10, 11, 12, 13, 14);")" 7 &&
	expect "no old backup table" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'peq' AND table_name LIKE '%_bak_2026_11_29' AND table_name LIKE 'dynamic_affix%';")" 0
}

apply() {
	apply_sql $D/backup.sql || return 1
	apply_sql $D/change.sql
}

verify() {
	[ "$DRY" = 1 ] && return 0  # nothing was applied
	expect "new caster lines" "$(db_value "SELECT COUNT(*) FROM dynamic_affix_pool WHERE affix IN ('spell_haste_pct', 'mana_efficiency_pct', 'twincast_pct') AND added_version = 2 AND weight = 100;")" 21 &&
	expect "heroic corruption retired" "$(db_value "SELECT COUNT(*) FROM dynamic_affix_pool WHERE affix = 'heroic_corruption' AND retired_version = 2;")" 7 &&
	expect "other classes untouched" "$(db_value "SELECT COUNT(*) FROM dynamic_affix_pool WHERE retired_version <> 0 OR added_version <> 1;")" 28 &&
	expect "suffixes" "$(db_value "SELECT COUNT(*) FROM dynamic_affix_suffixes WHERE affix IN ('spell_haste_pct', 'mana_efficiency_pct', 'twincast_pct');")" 3
}

undo() {
	apply_sql $D/revert.sql
}
