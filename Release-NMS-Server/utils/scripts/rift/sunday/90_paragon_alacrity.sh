# Sunday step: Paragon of Alacrity, the AA line that lowers the 10 minute discipline/AA cooldown cap toward 5 minutes
# (user 2026-11-24). Install as ~/voidforged/sunday/queue/90_paragon_alacrity.sh with queue/90_paragon_alacrity.d/
# from utils/scripts/rift/sunday/make_paragon_alacrity_step.py (change.sql, revert.sql, dbstr.txt, build_client.py).
# Needs the build with the cooldown cap; the client strings are built at apply time from whatever is live then.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Disciplines and AAs now have at most a 10 minute cooldown; full tier sets and the new Paragon of Alacrity AA bring that down to 5 minutes'

live_obj() {  # live_obj <manifest path>: the live object file for it
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

build_client() {  # build_client <out dir>
	python3 $D/build_client.py $D/dbstr.txt "$(live_obj dbstr_us.txt)" "$(live_obj Resources/dbstr_us.txt)" "$1"
}

ready() {
	have_file $D/change.sql && have_file $D/revert.sql && have_file $D/dbstr.txt && have_file $D/build_client.py &&
	have_file "$(live_obj dbstr_us.txt)" && have_file "$(live_obj Resources/dbstr_us.txt)" &&
	image_has AbilityReuseCapSeconds &&
	expect "Alacrity ids free" "$(db_value 'SELECT (SELECT COUNT(*) FROM aa_ability WHERE id = 17812) + (SELECT COUNT(*) FROM aa_ranks WHERE id BETWEEN 19600 AND 19604) + (SELECT COUNT(*) FROM aa_rank_effects WHERE rank_id BETWEEN 19600 AND 19604);')" 0 &&
	rm -rf /tmp/alacrity_check && build_client /tmp/alacrity_check >/dev/null && echo "  ok: client files build"
}

apply() {
	local out=$D/build old new day f m
	rm -rf $out
	build_client $out || return 1
	apply_sql $D/change.sql || return 1

	mkdir -p $out/patch
	for f in dbstr_us.txt Resources/dbstr_us.txt; do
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
		$1=="F" && ($4=="dbstr_us.txt" || $4=="Resources/dbstr_us.txt") { fl($4); next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."
			print "message", line; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	[ "$DRY" = 1 ] && return 0  # nothing was applied
	expect "Alacrity ranks" "$(db_value 'SELECT COUNT(*) FROM aa_ranks WHERE id BETWEEN 19600 AND 19604;')" 5 &&
	expect "rank 5 total" "$(db_value 'SELECT base1 FROM aa_rank_effects WHERE rank_id = 19604 AND effect_id = 9007;')" 25 &&
	expect "rank costs" "$(db_value 'SELECT GROUP_CONCAT(cost ORDER BY id) FROM aa_ranks WHERE id BETWEEN 19600 AND 19604;')" "100,200,300,400,500" &&
	expect "client strings in manifest" "$(awk -F'\t' '$1=="F" && $4=="dbstr_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/dbstr_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Paragon of Alacrity" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
