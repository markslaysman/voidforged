# Sunday step (DRAFT 2026-12-19, not queued): Timestream Angling content + 7 client spells. Event stays DISABLED
# (angling_config.lua enabled=false, source_hook_installed=false) until the GM test pass (README step 7).
# Needs: the forage.cpp patch in a built zone binary (Saturday build), locations surveyed (SURVEY_CHECKLIST.md),
# user's model picks folded into angling_config.lua and change.sql. Install as ~/voidforged/sunday/queue/60_timestream_angling.sh
# with queue/60_timestream_angling.d/ (change.sql, revert.sql, build_client.py, lua/ tree).
# TODO(ops): build_client.py - write the 7 spells_us.txt lines for 44905-44911 from the new spells_new rows
# (pattern: 25_htl_spell_desc.d/build_client.py, which copies Costume Change lines). No dbstr lines needed.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - New spell data for an upcoming event'

live_obj() {
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

ready() {
	have_file $D/change.sql && have_file $D/revert.sql && have_file $D/build_client.py &&
	have_file "$(live_obj spells_us.txt)" &&
	expect "oot v77 free" "$(db_value 'SELECT COUNT(*) FROM zone WHERE zoneidnumber=69 AND version=77;')" 0 &&
	expect "npc ids free" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id BETWEEN 1210300 AND 1210303;')" 0 &&
	expect "item ids free" "$(db_value 'SELECT COUNT(*) FROM items WHERE id BETWEEN 982000 AND 982018;')" 0 &&
	expect "spell ids free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44905 AND 44911;')" 0 &&
	expect "title sets free" "$(db_value 'SELECT COUNT(*) FROM titles WHERE title_set BETWEEN 300500 AND 300509;')" 0 &&
	expect "alt currency 4 exists" "$(db_value 'SELECT COUNT(*) FROM alternate_currency WHERE id=4;')" 1
}

apply() {
	local out=$D/build old new day m
	backup_db_tables zone npc_types items spells_new titles 2>/dev/null || echo "  note: take a DB backup first if this helper is missing"
	apply_sql $D/change.sql || return 1
	rm -rf $out && python3 $D/build_client.py "$(live_obj spells_us.txt)" $out || return 1
	for f in lua_modules/angling.lua lua_modules/angling_config.lua lua_modules/angling_fish.lua lua_modules/angling_hub.lua \
		lua_modules/angling_sea.lua lua_modules/angling_store.lua oot/v77/player.lua oot/v77/Captain_Ysolde_Brinewright.lua; do
		deploy $D/lua/$f quests/$f || return 1
	done
	mkdir -p $out/patch
	m=$(md5sum "$out/spells_us.txt" | cut -d' ' -f1); mkdir -p $out/patch/objects/${m:0:2}; cp "$out/spells_us.txt" $out/patch/objects/${m:0:2}/$m
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v out=$out '
		$1=="version" { print "version", new; next }
		$1=="F" && $4=="spells_us.txt" { cmd="md5sum \"" out "/spells_us.txt\" | cut -d\" \" -f1"; cmd|getline m; close(cmd)
			cmd="stat -c %s \"" out "/spells_us.txt\""; cmd|getline s; close(cmd); print "F", m, s, $4; next }
		$1=="message" && !done && $2 ~ /^Welcome/ { print; print "message", "Patch " new ":"
			print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."; print "message", line; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
	# Hub = Herald of Leisure (1210303, Bazaar). Ops records Apocrypha's npcID, runs 2026_12_19_02_herald_of_leisure.sql,
	# deploys lua/bazaar/Herald_of_Leisure.lua to quests/bazaar/, repops bazaar. Event stays off.
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "oot v77 row" "$(db_value 'SELECT COUNT(*) FROM zone WHERE zoneidnumber=69 AND version=77;')" 1 &&
	expect "npcs" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id BETWEEN 1210300 AND 1210302;')" 3 &&
	expect "items" "$(db_value 'SELECT COUNT(*) FROM items WHERE id BETWEEN 982000 AND 982018;')" 19 &&
	expect "spells" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44905 AND 44911;')" 7 &&
	expect "titles" "$(db_value 'SELECT COUNT(*) FROM titles WHERE title_set BETWEEN 300500 AND 300509;')" 10 &&
	expect "still disabled" "$(grep -c '^  enabled *= false' $RT/quests/lua_modules/angling_config.lua)" 1 &&
	expect "client spells in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local f; for f in lua_modules/angling.lua lua_modules/angling_config.lua lua_modules/angling_fish.lua lua_modules/angling_hub.lua \
		lua_modules/angling_sea.lua lua_modules/angling_store.lua oot/v77/player.lua oot/v77/Captain_Ysolde_Brinewright.lua; do undeploy quests/$f; done
	local old; old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "upcoming event" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
