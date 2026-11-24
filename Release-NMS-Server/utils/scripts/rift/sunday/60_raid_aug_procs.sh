# Sunday step: raid augment tier copies keep their Legendary proc and every proc steps up per raid tier; the Xeru
# fragment tier copies are rebuilt from their Legendary drop (user 2026-11-23, Vonova's "Aug Upgrades" report).
# Install as ~/voidforged/sunday/queue/60_raid_aug_procs.sh with queue/60_raid_aug_procs.d/ from
# utils/scripts/rift/sunday/make_raid_aug_procs_step.py (backup.sql, change.sql, revert.sql, spells.json, build_client.py).
# The client files are built at apply time from whatever is live then (after step 50's patch), so no patch is undone.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Raid augment tiers now carry their Legendary proc, and their procs get stronger each tier'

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
	expect "new proc ids free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44761 AND 44784;')" 0 &&
	expect "fragment tier copies present" "$(db_value 'SELECT COUNT(*) FROM items WHERE id BETWEEN 965028 AND 965339 AND id MOD 100 BETWEEN 28 AND 39;')" 48 &&
	expect "no old backup table" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'peq' AND table_name = 'items_bak_2026_11_29_raidprocs';")" 0 &&
	expect "source procs present" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id IN (36833,36834,36835,36836,36837,36871,36872);')" 7 &&
	rm -rf /tmp/raidprocs_check && build_client /tmp/raidprocs_check >/dev/null && echo "  ok: client files build"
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
	expect "proc ranks added" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44761 AND 44784 AND descnum >= 1100000;')" 24 &&
	expect "Tempered Healing Fragment from the Legendary" "$(db_value 'SELECT CONCAT(hp, "/", proceffect, "/", focuseffect) FROM items WHERE id = 965036;')" "225/44761/44602" &&
	expect "stock procs left on raid tier copies" "$(db_value 'SELECT COUNT(*) FROM items WHERE id BETWEEN 965000 AND 965399 AND proceffect IN (36833,36834,36835,36836,36837,36871,36872);')" 0 &&
	expect "client spells in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Raid augment tiers now carry" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
