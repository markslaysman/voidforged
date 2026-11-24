# Sunday step: Hopebringer / Hammer of Holy Vengeance tier copies heal the group a little on every proc, and the
# hammer copies proc more (user 2026-11-23). Install as ~/voidforged/sunday/queue/70_heal_trickles.sh with
# queue/70_heal_trickles.d/ from utils/scripts/rift/sunday/make_heal_trickles_step.py (backup.sql, change.sql,
# revert.sql, spells.json, build_client.py). Client files are built at apply time from whatever is live then.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Hopebringer and Hammer of Holy Vengeance tier weapons now heal your group a little on every proc; the hammer procs more often and its ward stacks'

live_obj() {  # live_obj <manifest path>: the live object file for it
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

build_client() {  # build_client <out dir>
	python3 $D/build_client.py $D/spells.json "$(live_obj spells_us.txt)" "$(live_obj dbstr_us.txt)" \
		"$(live_obj Resources/dbstr_us.txt)" "$1"
}

ready() {
	have_file $D/backup.sql && have_file $D/change.sql && have_file $D/revert.sql &&
	have_file $D/spells.json && have_file $D/build_client.py &&
	have_file "$(live_obj spells_us.txt)" && have_file "$(live_obj dbstr_us.txt)" && have_file "$(live_obj Resources/dbstr_us.txt)" &&
	expect "new trickle ids free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44260 AND 44264 OR id BETWEEN 44785 AND 44789;')" 0 &&
	expect "template spell present" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id = 3882 AND targettype = 41;')" 1 &&
	expect "proc spells without recourse" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE (id BETWEEN 44130 AND 44134 OR id BETWEEN 44250 AND 44254) AND RecourseLink = 0;')" 10 &&
	expect "hammer copies at rate 20" "$(db_value 'SELECT COUNT(*) FROM items WHERE proceffect BETWEEN 44250 AND 44254 AND procrate = 20;')" 5 &&
	expect "no old backup table" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'peq' AND table_name LIKE '%_bak_2026_11_29_trickles';")" 0 &&
	rm -rf /tmp/trickles_check && build_client /tmp/trickles_check >/dev/null && echo "  ok: client files build"
}

apply() {
	local out=$D/build old new day f m s
	rm -rf $out
	build_client $out || return 1
	apply_sql $D/backup.sql || return 1
	apply_sql $D/change.sql || return 1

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
	expect "trickle spells added" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE (id BETWEEN 44260 AND 44264 OR id BETWEEN 44785 AND 44789) AND targettype = 41;')" 10 &&
	expect "procs linked" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE (id BETWEEN 44130 AND 44134 AND RecourseLink = id + 655) OR (id BETWEEN 44250 AND 44254 AND RecourseLink = id + 10);')" 10 &&
	expect "Timeless trickle" "$(db_value 'SELECT effect_base_value1 FROM spells_new WHERE id = 44264;')" 300 &&
	expect "hammer copies at rate 200" "$(db_value 'SELECT COUNT(*) FROM items WHERE proceffect BETWEEN 44250 AND 44254 AND procrate = 200;')" 5 &&
	expect "client spells in manifest" "$(awk -F'	' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Hopebringer and Hammer of Holy Vengeance tier weapons" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
