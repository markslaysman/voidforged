# Sunday step: the Fungal Infusion (2644) description names its endurance and curse cure (user 2026-11-25). The stock
# text only said "increasing your mana by #1"; the spell also gives endurance and removes 4 x 25 curse counters.
# Only this spell uses description 2644. Client: both dbstr_us.txt files; DB: db_str 2644 type 6.
# Install as ~/voidforged/sunday/queue/40_fungal_infusion_desc.sh with queue/40_fungal_infusion_desc.d/
# (change.sql, revert.sql, dbstr.txt, build_client.py). Client files are built at apply time from whatever is live
# then, so it stacks on top of earlier steps' patches.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Fungal Infusion (Fungus Covered Vial and Pod of Red Fungus) now says it also restores endurance and cures curses'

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
	expect "description 2644 used only by Fungal Infusion" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE descnum = 2644;')" 1 &&
	rm -rf /tmp/fungal_check && build_client /tmp/fungal_check >/dev/null && echo "  ok: client files build"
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
	expect "description text" "$(db_value "SELECT COUNT(*) FROM db_str WHERE id = 2644 AND type = 6 AND value LIKE '%curse counters%';")" 1 &&
	expect "client dbstr in manifest" "$(awk -F'\t' '$1=="F" && $4=="dbstr_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/dbstr_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Fungal Infusion (Fungus Covered Vial" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
