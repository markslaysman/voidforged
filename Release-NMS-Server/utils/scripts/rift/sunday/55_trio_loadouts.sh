# Sunday step (12-20): Trio Loadouts goes live (Bonehead's package, user go 2026-12-17). The prestige C++ is in the
# Saturday 12-19 image. With the world down and before it first boots, this runs Bonehead's one-time orphan AA
# cleanup (195 rows / 7 characters on live 12-17, archived in character_alternate_abilities_orphans_20261216), creates
# character_aa_free_points, and deploys Vision of Ayonae + NMS_multiclass_utils.
# GM-only (user 2026-12-17): Ayonae's trio menu needs status 100 ($TRIO_MIN_STATUS). NO patch note here; add the
# note crediting Bonehead only when it goes live for players.
# Before anything changes it snapshots every character (trio_snap_20261220_* tables): restore_char.sql puts one
# character back (gear, AAs, spells, classes, buckets) if a swap breaks them.
# Install as ~/voidforged/sunday/queue/55_trio_loadouts.sh with its .d/.
RUN_AFTER_FAILURE=1


ready() {
	have_file $D/orphan_aa_cleanup.sql && have_file $D/aa_free_points.sql && have_file $D/revert_cleanup.sql &&
	have_file $D/snapshot.sql && have_file $D/restore_char.sql &&
	expect "no old snapshot" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_name LIKE 'trio\\_snap\\_20261220\\_%';")" 0 &&
	have_file $D/Vision_of_Ayonae.pl && have_file $D/NMS_multiclass_utils.pl &&
	image_has TrioSwapMaxSaved &&
	expect "prestige world never booted" "$(db_value "SELECT COUNT(*) FROM rule_values WHERE rule_name LIKE 'Custom:TrioSwap%';")" 0 &&
	expect "cleanup not run yet" "$(db_value "SELECT COUNT(*) FROM data_buckets WHERE \`key\` = 'trio_prestige_orphan_cleanup_done';")" 0
}

apply() {
	apply_sql $D/snapshot.sql || return 1   # safety copy of every character first (restore_char.sql puts one back)
	apply_sql $D/orphan_aa_cleanup.sql || return 1
	apply_sql $D/aa_free_points.sql || return 1
	deploy $D/Vision_of_Ayonae.pl quests/bazaar/Vision_of_Ayonae.pl || return 1
	deploy $D/NMS_multiclass_utils.pl plugins/NMS_multiclass_utils.pl || return 1
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "snapshot tables" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_name LIKE 'trio\\_snap\\_20261220\\_%';")" 12 &&
	expect "cleanup marker" "$(db_value "SELECT COUNT(*) FROM data_buckets WHERE \`key\` = 'trio_prestige_orphan_cleanup_done';")" 1 &&
	expect "free points table" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_name = 'character_aa_free_points';")" 1 &&
	cmp -s $D/Vision_of_Ayonae.pl $RT/quests/bazaar/Vision_of_Ayonae.pl &&
	cmp -s $D/NMS_multiclass_utils.pl $RT/plugins/NMS_multiclass_utils.pl
}

undo() {
	apply_sql $D/revert_cleanup.sql
	undeploy quests/bazaar/Vision_of_Ayonae.pl
	undeploy plugins/NMS_multiclass_utils.pl
}
