# Sunday step: Void and Back (user go 2026-12-17, ideas sweep; TaurusEQ's idea). A free AA like Bazaar and Back that
# takes you to The Void's rift return spot, and back again when used inside The Void. Needs Void access (Maelin flag).
# AA 17830 / rank 19650 (reuse timer 82) / spell 44892 "Void Portal" (copy of Bazaar Portal 5824). AA data loads at
# zone boot, so this runs in the Sunday window before the zones start. Install as
# ~/voidforged/sunday/queue/20_void_and_back.sh with queue/20_void_and_back.d/ (change.sql, revert.sql, dbstr.txt,
# build_client.py, 44892.pl). Client files are built at apply time from whatever is live then.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - New ability: Void and Back, a free trip to The Void and back (Alternate Advancement window, once you can enter The Void)'

live_obj() {  # live_obj <manifest path>: the live object file for it
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

build_client() {  # build_client <out dir>
	python3 $D/build_client.py $D/dbstr.txt "$(live_obj spells_us.txt)" "$(live_obj dbstr_us.txt)" \
		"$(live_obj Resources/dbstr_us.txt)" "$1"
}

ready() {
	have_file $D/change.sql && have_file $D/revert.sql && have_file $D/dbstr.txt && have_file $D/build_client.py &&
	have_file $D/44892.pl &&
	have_file "$(live_obj spells_us.txt)" && have_file "$(live_obj dbstr_us.txt)" && have_file "$(live_obj Resources/dbstr_us.txt)" &&
	expect "template spell 5824 present" "$(db_value "SELECT COUNT(*) FROM spells_new WHERE id = 5824 AND name = 'Bazaar Portal';")" 1 &&
	expect "template AA 331/1000 present" "$(db_value 'SELECT COUNT(*) FROM aa_ability a JOIN aa_ranks r ON r.id = a.first_rank_id WHERE a.id = 331 AND r.id = 1000;')" 1 &&
	expect "spell id free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id = 44892;')" 0 &&
	expect "AA ids free" "$(db_value 'SELECT (SELECT COUNT(*) FROM aa_ability WHERE id = 17830) + (SELECT COUNT(*) FROM aa_ranks WHERE id = 19650);')" 0 &&
	expect "reuse timer 82 free" "$(db_value 'SELECT COUNT(*) FROM aa_ranks WHERE spell_type = 82;')" 0 &&
	expect "string ids free" "$(db_value 'SELECT COUNT(*) FROM db_str WHERE (id = 19650 AND type IN (1,2,4)) OR (id = 1144892 AND type = 6);')" 0 &&
	rm -rf /tmp/voidback_check && build_client /tmp/voidback_check >/dev/null && echo "  ok: client files build"
}

apply() {
	local out=$D/build old new day f m
	rm -rf $out
	build_client $out || return 1
	apply_sql $D/change.sql || return 1
	deploy $D/44892.pl quests/global/spells/44892.pl || return 1

	mkdir -p $out/patch
	for f in spells_us.txt dbstr_us.txt Resources/dbstr_us.txt; do
		m=$(md5sum "$out/$f" | cut -d' ' -f1)
		mkdir -p $out/patch/objects/${m:0:2}
		cp "$out/$f" $out/patch/objects/${m:0:2}/$m
	done
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v out=$out '
		function fl(p,   cmd, m, s) {
			cmd = "md5sum \"" out "/" p "\" | cut -d\" \" -f1"; cmd | getline m; close(cmd)
			cmd = "stat -c %s \"" out "/" p "\""; cmd | getline s; close(cmd)
			print "F", m, s, p
		}
		$1=="version" { print "version", new; next }
		$1=="F" && ($4=="spells_us.txt" || $4=="dbstr_us.txt" || $4=="Resources/dbstr_us.txt") { fl($4); next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."
			print "message", line; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	[ "$DRY" = 1 ] && return 0  # nothing was applied
	expect "Void Portal spell" "$(db_value "SELECT COUNT(*) FROM spells_new WHERE id = 44892 AND teleport_zone = 'thevoida' AND descnum = 1144892;")" 1 &&
	expect "AA linked" "$(db_value 'SELECT COUNT(*) FROM aa_ability a JOIN aa_ranks r ON r.id = a.first_rank_id WHERE a.id = 17830 AND r.id = 19650 AND r.spell = 44892 AND r.spell_type = 82;')" 1 &&
	expect "strings" "$(db_value 'SELECT COUNT(*) FROM db_str WHERE (id = 19650 AND type IN (1,2,4)) OR (id = 1144892 AND type = 6);')" 4 &&
	have_file $RT/quests/global/spells/44892.pl &&
	expect "client spells in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	undeploy quests/global/spells/44892.pl
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Void and Back" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
