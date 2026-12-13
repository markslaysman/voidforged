# Sunday step: the Berserker 9-piece non-visible set proc goes from Burst of Ice to Void Rage, a short melee damage
# buff (1 tick, or 2 ticks on a lucky roll) that steps up per gear tier (user 2026-12-10, xereau's idea). Install as
# ~/voidforged/sunday/queue/10_void_rage.sh with queue/10_void_rage.d/ from
# utils/scripts/rift/sunday/make_void_rage_step.py (backup.sql, change.sql, revert.sql, spells.json, build_client.py).
# Client files are built at apply time from whatever is live then.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Berserker non-visible set (9 pieces): Burst of Ice is replaced by Void Rage, a short burst of melee damage that grows with gear tier'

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
	expect "new void rage ids free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44870 AND 44884;')" 0 &&
	expect "description ids free" "$(db_value 'SELECT COUNT(*) FROM db_str WHERE type = 6 AND id IN (1144870,1144873,1144876,1144879,1144882);')" 0 &&
	expect "template spell present" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id = 44751 AND effectid2 = 182 AND short_buff_box = 1 AND targettype = 3;')" 1 &&
	expect "berserker rows on Burst of Ice" "$(db_value 'SELECT COUNT(*) FROM armor_set_bonuses WHERE set_id IN (1116,1216,1316,1416,1516) AND min_pieces = 9 AND spell_id IN (23758,23759,33238,33239,33240);')" 5 &&
	expect "no old backup table" "$(db_value "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = 'peq' AND table_name = 'armor_set_bonuses_bak_2026_12_13_voidrage';")" 0 &&
	rm -rf /tmp/voidrage_check && build_client /tmp/voidrage_check >/dev/null && echo "  ok: client files build"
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
			print "message", line; print "message", " - Rogue armor set: the 6-piece critical bonus now covers every melee skill it should, including piercing, at every tier"; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	[ "$DRY" = 1 ] && return 0  # nothing was applied
	expect "void rage spells added" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44870 AND 44884;')" 15 &&
	expect "trigger links" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id IN (44870,44873,44876,44879,44882) AND effectid1 = 340 AND effect_limit_value1 = id + 1 AND effectid2 = 340 AND effect_limit_value2 = id + 2;')" 5 &&
	expect "berserker rows on Void Rage" "$(db_value 'SELECT COUNT(*) FROM armor_set_bonuses WHERE set_id IN (1116,1216,1316,1416,1516) AND min_pieces = 9 AND spell_id IN (44870,44873,44876,44879,44882);')" 5 &&
	expect "client spells in manifest" "$(awk -F'	' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Burst of Ice is replaced by Void Rage" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
