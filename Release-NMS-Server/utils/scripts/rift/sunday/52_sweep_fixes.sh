# Sunday step (12-20): patch notes + client text for the 12-17 bug sweep (server side already applied 12-17 by ops:
# overhaste +100, HtL spell messages, necro pet ladder, soldungb Guardian look, instant-spell stacking C++ in the
# Sat build) and the Necropotence shade look (Sat build). Copies the live DB's spell messages / haste values and the
# Chronal Fury description (25%) into spells_us.txt + both dbstr_us.txt, then publishes one client patch.
# Install as ~/voidforged/sunday/queue/52_sweep_fixes.sh with queue/52_sweep_fixes.d/build_client.py
RUN_AFTER_FAILURE=1

PATCH_LINES=(
	" - Haste from Cascading Rage, Hollow Refrain, Unmaking Frenzy and Chronal Fury now speeds you up instead of slowing you"
	" - Area Taunt and Enhanced Area Taunt now reuse every 18 seconds and no longer fail on half the mobs in range"
	" - Instant procs and disciplines are no longer blocked by your own debuffs"
	" - Child of Bertoxxulous pets at the top two ranks now have their proper level and stats"
	" - Necropotence now raises the dead as small shades, like Shadow Curse"
	" - Rift Guardians in Solusek's dungeon no longer take a form too large for its tunnels"
	" - Some Hold the Line spell messages and descriptions corrected"
)

SPELL_IDS_SQL='SELECT id FROM spells_new_bak_2026_12_17_overhaste UNION SELECT id FROM spells_new WHERE id IN (44850,44852,44856,44861,44862,44863)'

live_obj() {
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

build_client() {  # build_client <out dir>
	mkdir -p "$1"
	{ echo "SELECT id, IFNULL(cast_on_you,''), IFNULL(cast_on_other,''), IFNULL(spell_fades,''),"
	  echo " effect_base_value1,effect_base_value2,effect_base_value3,effect_base_value4,effect_base_value5,effect_base_value6,"
	  echo " effect_base_value7,effect_base_value8,effect_base_value9,effect_base_value10,effect_base_value11,effect_base_value12"
	  echo " FROM spells_new WHERE id IN ($SPELL_IDS_SQL);"; } | dbq > "$1/spells.tsv" || return 1
	echo "SELECT id, type, value FROM db_str WHERE id = 1144852 AND type = 6;" | dbq > "$1/dbstr.tsv" || return 1
	python3 $D/build_client.py "$1/spells.tsv" "$1/dbstr.tsv" "$(live_obj spells_us.txt)" "$(live_obj dbstr_us.txt)" \
		"$(live_obj Resources/dbstr_us.txt)" "$1"
}

ready() {
	have_file $D/build_client.py &&
	have_file "$(live_obj spells_us.txt)" && have_file "$(live_obj dbstr_us.txt)" && have_file "$(live_obj Resources/dbstr_us.txt)" &&
	expect_at_least "overhaste backup rows" "$(db_value 'SELECT COUNT(*) FROM spells_new_bak_2026_12_17_overhaste;')" 1 &&
	expect "haste values fixed" "$(db_value "SELECT COUNT(*) FROM spells_new WHERE id IN (SELECT id FROM spells_new_bak_2026_12_17_overhaste) AND (effect_base_value1 BETWEEN 1 AND 99 AND effectid1=119);")" 0 &&
	expect "Chronal Fury text says 25%" "$(db_value "SELECT COUNT(*) FROM db_str WHERE id=1144852 AND type=6 AND value LIKE '%haste by 25%%';")" 1 &&
	rm -rf /tmp/sweep_check && build_client /tmp/sweep_check && echo "  ok: client files build"
}

apply() {
	local out=$D/build old new day f m
	rm -rf $out
	build_client $out || return 1
	mkdir -p $out/patch
	for f in spells_us.txt dbstr_us.txt Resources/dbstr_us.txt; do
		m=$(md5sum "$out/$f" | cut -d' ' -f1)
		mkdir -p $out/patch/objects/${m:0:2}
		cp "$out/$f" $out/patch/objects/${m:0:2}/$m
	done
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	printf '%s\n' "${PATCH_LINES[@]}" > $out/lines.txt
	awk -F'\t' -v OFS='\t' -v new=$new -v out=$out '
		function fl(p,   cmd, m, s) {
			cmd = "md5sum \"" out "/" p "\" | cut -d\" \" -f1"; cmd | getline m; close(cmd)
			cmd = "stat -c %s \"" out "/" p "\""; cmd | getline s; close(cmd)
			print "F", m, s, p
		}
		$1=="version" { print "version", new; next }
		$1=="F" && ($4=="spells_us.txt" || $4=="dbstr_us.txt" || $4=="Resources/dbstr_us.txt") { fl($4); next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."
			while ((getline l < (out "/lines.txt")) > 0) print "message", l
			print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "patch notes" "$(grep -c "instead of slowing you" $VF/patch/manifest.txt)" 1 &&
	expect "client spells in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "instead of slowing you" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
