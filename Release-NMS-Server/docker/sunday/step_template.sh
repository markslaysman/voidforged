# Copy to ~/voidforged/sunday/queue/NN_name.sh (data files in queue/NN_name.d/, seen here as $D), then run
# ~/voidforged/sunday/run.sh --dry-run. Delete the parts a step doesn't need.

# Set to 1 only if this step doesn't depend on any step before it
RUN_AFTER_FAILURE=0

ready() {
	image_has SyncRiftHeart &&            # C++ this step needs is in the image that will start
	have_file $D/change.sql &&
	have_file $D/459000.lua
}

apply() {
	apply_sql $D/change.sql &&
	deploy $D/459000.lua quests/thevoida/459000.lua
}

verify() {
	expect "npc 1200024 rows" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id = 1200024;')" 1
}

undo() {
	undeploy quests/thevoida/459000.lua
	apply_sql $D/revert.sql
}
