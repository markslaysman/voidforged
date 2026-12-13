# Sunday step (12-13): Hold the Line goes live (user 2026-12-12). Wipes all Chronal Marks and HTL records first. Sets bucket htl_mode=on (Warden open to all),
# ships the Chronal Mark currency name (alt currency 4, dbstr 4^17/4^18) and arena2_chr.txt (+ rzm, the arena
# Bookie's ogre model), and adds the patch note crediting Bonehead. Client files build from whatever is live
# then, so it stacks on top of 10_void_rage's patch.
# Install as ~/voidforged/sunday/queue/20_hold_the_line_live.sh with its .d/ (change.sql, revert.sql, dbstr.txt,
# build_client.py, arena2_chr.txt).
RUN_AFTER_FAILURE=1

PATCH_LINE=' - NEW: Hold the Line! Talk to the Warden in The Void to hold back endless waves solo, in a group or as a raid. Every 10th wave banks your Chronal Marks, and the best stands make the weekly records (thanks Bonehead!)'
PATCH_LINE2=' - Client data updates'
# Added only when 15_nemesis_live deployed Nemesis switched on
NEM_LINE=' - NEW: Nemesis! A rift creature that kills a player may escape with a name, hunt other rifts and grow stronger with every death. Kill one someone else made to claim its bounty (thanks Bonehead!)'

live_obj() {
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

build_client() {
	python3 $D/build_client.py $D/dbstr.txt "$(live_obj dbstr_us.txt)" "$(live_obj Resources/dbstr_us.txt)" "$1" &&
	cp $D/arena2_chr.txt "$1/arena2_chr.txt"
}

ready() {
	have_file $D/change.sql && have_file $D/revert.sql && have_file $D/dbstr.txt && have_file $D/build_client.py &&
	have_file $D/arena2_chr.txt &&
	have_file "$(live_obj dbstr_us.txt)" && have_file "$(live_obj Resources/dbstr_us.txt)" &&
	expect "Warden npc present" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id = 1210000;')" 1 &&
	rm -rf /tmp/htl_check && build_client /tmp/htl_check >/dev/null && echo "  ok: client files build"
}

apply() {
	local out=$D/build old new day f m
	rm -rf $out
	build_client $out || return 1
	apply_sql $D/change.sql || return 1
	mkdir -p $out/patch
	for f in dbstr_us.txt Resources/dbstr_us.txt arena2_chr.txt; do
		m=$(md5sum "$out/$f" | cut -d' ' -f1)
		mkdir -p $out/patch/objects/${m:0:2}
		cp "$out/$f" $out/patch/objects/${m:0:2}/$m
	done
	local nem=""
	grep -q '^    birth_pct     = 1,' $RT/lua_modules/nemesis_config.lua 2>/dev/null && nem="$NEM_LINE"
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v line2="$PATCH_LINE2" -v nem="$nem" -v out=$out '
		function fl(p,   cmd, m, s) {
			cmd = "md5sum \"" out "/" p "\" | cut -d\" \" -f1"; cmd | getline m; close(cmd)
			cmd = "stat -c %s \"" out "/" p "\""; cmd | getline s; close(cmd)
			print "F", m, s, p
		}
		$1=="version" { print "version", new; next }
		$1=="F" && ($4=="dbstr_us.txt" || $4=="Resources/dbstr_us.txt" || $4=="arena2_chr.txt") { fl($4); next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."
			print "message", line; if (nem != "") print "message", nem; print "message", line2; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "marks wiped" "$(db_value 'SELECT COUNT(*) FROM character_alt_currency WHERE currency_id = 4;')" 0 &&
	expect "records wiped" "$(db_value "SELECT COUNT(*) FROM data_buckets WHERE \`key\` LIKE 'ls\\_%' OR \`key\` LIKE 'htl\\_%';")" 1 &&
	expect "htl_mode on" "$(db_value "SELECT value FROM data_buckets WHERE \`key\` = 'htl_mode' AND character_id = 0;")" on &&
	expect "client dbstr in manifest" "$(awk -F'\t' '$1=="F" && $4=="dbstr_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/dbstr_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Hold the Line" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
