# Sunday step: correct descriptions for the Hold the Line spells 44850-44863 (user 2026-12-14). They were copies of
# stock spells and kept those spells' descnum, so the Warden's charms showed the wrong text. Install as
# ~/voidforged/sunday/queue/25_htl_spell_desc.sh with queue/25_htl_spell_desc.d/ (change.sql, revert.sql,
# dbstr.txt, build_client.py). Also adds spells 44885-44891 (copies of Costume Change) so the 7 scripted HtL
# items show their own text; their clickeffect moves at the same time as the client gets the spells. Client files are built at apply time from whatever is live then.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Hold the Line charm and spell descriptions corrected'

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
	have_file "$(live_obj spells_us.txt)" && have_file "$(live_obj dbstr_us.txt)" && have_file "$(live_obj Resources/dbstr_us.txt)" &&
		expect "HtL spells present" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44850 AND 44863;')" 14 &&
	expect "description ids free" "$(db_value 'SELECT COUNT(*) FROM db_str WHERE ((id BETWEEN 1144850 AND 1144863) OR (id BETWEEN 1144885 AND 1144891)) AND type = 6;')" 0 &&
	expect "spell ids free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44885 AND 44891;')" 0 &&
	rm -rf /tmp/htldesc_check && build_client /tmp/htldesc_check >/dev/null && echo "  ok: client files build"
}

apply() {
	local out=$D/build old new day f m
	rm -rf $out
	build_client $out || return 1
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
	expect "descnum set" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44850 AND 44863 AND descnum = 1100000 + (id % 100000);')" 14 &&
	expect "description text" "$(db_value 'SELECT COUNT(*) FROM db_str WHERE ((id BETWEEN 1144850 AND 1144863) OR (id BETWEEN 1144885 AND 1144891)) AND type = 6;')" 21 &&
	expect "item clicks moved" "$(db_value 'SELECT COUNT(*) FROM items WHERE id IN (810011,810013,810014,810015,810020,810025,810026) AND clickeffect BETWEEN 44885 AND 44891;')" 7 &&
	expect "client spells in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Hold the Line charm and spell descriptions" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
