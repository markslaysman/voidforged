# Sunday step: Berserker cries cast a song-window group buff instead of taking the group's discipline slot.
# Install as ~/voidforged/sunday/queue/50_berserker_cries.sh with queue/50_berserker_cries.d/ holding
# gen_berserker_cries.py, change.sql and revert.sql (both from gen_berserker_cries.py).
# The client file is built at apply time from whatever spells_us.txt is live then, so other patches aren't undone.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Berserker cries (Battle Cry line, Cry Havoc, Cry Carnage) now give the group a short buff instead of replacing their running discipline'

live_spells() {
	local m
	m=$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

ready() {
	have_file $D/gen_berserker_cries.py &&
	have_file $D/change.sql &&
	have_file $D/revert.sql &&
	have_file "$(live_spells)" &&
	expect "new cry ids free" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44751 AND 44760;')" 0 &&
	python3 $D/gen_berserker_cries.py "$(live_spells)" /tmp/cries_check >/dev/null && echo "  ok: client file builds"
}

apply() {
	local out=$D/build old new m s
	rm -rf $out
	python3 $D/gen_berserker_cries.py "$(live_spells)" $out || return 1
	apply_sql $D/change.sql || return 1

	m=$(md5sum $out/spells_us.txt | cut -d' ' -f1)
	s=$(stat -c %s $out/spells_us.txt)
	mkdir -p $out/patch/objects/${m:0:2}
	cp $out/spells_us.txt $out/patch/objects/${m:0:2}/$m
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v m=$m -v s=$s -v new=$new -v line="$PATCH_LINE" '
		$1=="version" { print "version", new; next }
		$1=="F" && $4=="spells_us.txt" { print "F", m, s, $4; next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."
			print "message", line; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	expect "cry buffs added" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id BETWEEN 44751 AND 44760 AND short_buff_box = 1 AND IsDiscipline = 0;')" 10 &&
	expect "cry discs now self + trigger" "$(db_value 'SELECT COUNT(*) FROM spells_new WHERE id IN (5027,5028,5029,5030,5031,5032,8003,36556,36557,36558) AND targettype = 6 AND effectid1 = 374;')" 10 &&
	expect "client file in manifest" "$(awk -F'\t' '$1=="F" && $4=="spells_us.txt" {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/spells_us.txt | cut -d' ' -f1)"
}

undo() {
	apply_sql $D/revert.sql
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Berserker cries" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
