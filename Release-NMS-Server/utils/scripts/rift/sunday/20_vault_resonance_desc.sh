# Sunday step: a description for Vault Resonance (44690), whose blank effects made the client say "mana regen by zero"
# (user 2026-11-24). It points players at #vaultres (new command; ready checks the image has its text) and
# #mystats. Install as ~/voidforged/sunday/queue/20_vault_resonance_desc.sh with queue/20_vault_resonance_desc.d/
# (change.sql, revert.sql, dbstr.txt, build_client.py). Client files are built at apply time from whatever is live
# then, so it stacks on top of earlier steps' patches.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Vault Resonance has a description; type #vaultres to see which vault clickies it carries'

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
	image_has 'Vault Resonance carries' &&
	expect "Vault Resonance spell present" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id = 44690;')" 1 &&
	expect "description id free" "$(db_value "SELECT COUNT(*) FROM db_str WHERE id = 1144690 AND type = 6 AND value NOT LIKE 'Carries the stats%';")" 0 &&
	rm -rf /tmp/vaultres_check && build_client /tmp/vaultres_check >/dev/null && echo "  ok: client files build"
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
	expect "descnum set" "$(db_value 'SELECT descnum FROM spells_new WHERE id = 44690;')" 1144690 &&
	expect "description text" "$(db_value 'SELECT COUNT(*) FROM db_str WHERE id = 1144690 AND type = 6;')" 1 &&
	expect "client spells in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Vault Resonance has a description" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
