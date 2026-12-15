# Sunday step (12-20): Pit Fights goes live (user 2026-12-15). Sets bucket ab_mode=on and adds the patch note
# crediting Bonehead to today's patch block (published earlier in the run by 25_htl_spell_desc). No client files.
# Install as ~/voidforged/sunday/queue/30_pit_fights_live.sh with its .d/ (change.sql, revert.sql).
RUN_AFTER_FAILURE=1

PATCH_LINE=' - NEW: Pit Fights! Visit the Bookie in The Void to bet on arena brawls every 4 hours, and climb the weekly ladder (thanks Bonehead!)'

ready() {
	have_file $D/change.sql && have_file $D/revert.sql &&
	have_file $RT/lua_modules/arena_core.lua && have_file $RT/lua_modules/arena_config.lua &&
	expect "Bookie npc present" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id = 1220000;')" 1
}

apply() {
	apply_sql $D/change.sql || return 1
	[ "$DRY" = 1 ] && return 0
	local day; day=$(TZ=America/Chicago date +%Y.%m.%d)
	cp $VF/patch/manifest.txt $VF/patch/manifest_$(date +%Y%m%d%H%M%S)_pitfights.bak
	# insert after the CLIENT PATCH REQUIRED line of today's newest block; else after "Patch <today>.N:"
	awk -F'\t' -v OFS='\t' -v day="$day" -v line="$PATCH_LINE" '
		$1=="message" && $2 ~ ("^Patch " day "\\.") && !done { inblk=1; print; next }
		inblk && $1=="message" && $2 ~ /^CLIENT PATCH REQUIRED/ { print; print "message", line; done=1; inblk=0; next }
		inblk { print "message", line; done=1; inblk=0 }
		{ print }
		END { if (!done) print "  WARN: no patch block for " day " - add the Pit Fights note by hand" > "/dev/stderr" }' \
		$VF/patch/manifest.txt > $D/manifest.new && mv $D/manifest.new $VF/patch/manifest.txt
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "ab_mode on" "$(db_value "SELECT value FROM data_buckets WHERE \`key\` = 'ab_mode' AND character_id = 0;")" on &&
	expect "patch note" "$(grep -c 'NEW: Pit Fights' $VF/patch/manifest.txt)" 1
}

undo() {
	apply_sql $D/revert.sql
	local old; old=$(ls -t $VF/patch/manifest_*_pitfights.bak 2>/dev/null | head -1)
	[ -n "$old" ] && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
