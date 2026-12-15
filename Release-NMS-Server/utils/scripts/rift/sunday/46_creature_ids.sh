# Sunday step: Hailstone creature ids moved clear of WoW's + VoidPatcher 1.4.1 (12-20).
# Our creature tables (pack archives/patch-voidforged.MPQ) now number displays 70000+ and models 20000+, and
# m2/eq_race_model_overrides.txt says creaturedisplay = 70000+ to match (race numbers unchanged; every creature looks
# the same). Players with their own merged WoW creature pack (archives/patch-zz-local.MPQ, BYO, never shipped) stop
# losing our creatures to WoW rows on each patch: 1.4.1 re-merges that file from its own WoW rows + our new rows
# (keeps patch-zz-local.MPQ.bak, leaves it alone on any problem; no-op without one). Built with
# zonekit ryzom_m2.py --renumber. Also (12-15) textures whose alpha was 0 everywhere (Ryzom tint mask) are now opaque:
# fixes the Herald of Events (race 10412) invisible helmet / black head and missing shirt backs, palms, thighs on
# 7 other homins + Gibbai Elder (archives people + fauna-eg rebuilt). The other pack files are unchanged.
# Hold the Line effect: none. Install as ~/voidforged/sunday/queue/46_creature_ids.sh with its .d/.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Creature model data updated'
PACK_FILES='archives/patch-voidforged.MPQ archives/patch-voidforged-people.MPQ archives/patch-voidforged-fauna-eg.MPQ m2/eq_race_model_overrides.txt'

ready() {
	local f
	have_file $D/VoidPatcher.exe || return 1
	for f in $PACK_FILES; do
		have_file $D/pack/$f || return 1
		grep -q $'^H\t.*\t'"$f"'$' $VF/patch/manifest.txt || { echo "  no H line for $f in the live manifest (45_hailstone_creatures not live?)"; return 1; }
	done
	grep -q '^creaturedisplay = 7[0-9]\{4\}' $D/pack/m2/eq_race_model_overrides.txt || { echo "  race list is not renumbered"; return 1; }
	! tr -d '\r' < $D/pack/m2/eq_race_model_overrides.txt | grep -qE '^creaturedisplay = [0-9]{1,4}$' || { echo "  race list has low display ids"; return 1; }
}

apply() {
	local out=$D/build m s old new day f m2 s2
	rm -rf $out && mkdir -p $out
	m=$(md5sum < $D/VoidPatcher.exe | cut -d' ' -f1); s=$(stat -c %s $D/VoidPatcher.exe)
	mkdir -p $out/objects/${m:0:2} && cp $D/VoidPatcher.exe $out/objects/${m:0:2}/$m
	: > $D/hlines.txt
	for f in $PACK_FILES; do
		m2=$(md5sum < $D/pack/$f | cut -d' ' -f1); s2=$(stat -c %s $D/pack/$f)
		mkdir -p $out/objects/${m2:0:2} && cp $D/pack/$f $out/objects/${m2:0:2}/$m2
		printf 'H\t%s\t%s\t%s\n' "$m2" "$s2" "$f" >> $D/hlines.txt
	done
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	echo "$old" > $D/old_version.txt
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v m=$m -v s=$s -v hf="$D/hlines.txt" '
		BEGIN { while ((getline hl < hf) > 0) { split(hl, a, "\t"); h[a[4]] = hl } }
		$1=="version" { print "version", new; next }
		$1=="patcher" { print "patcher", m, s; done_p=1; next }
		$1=="H" && ($4 in h) { print h[$4]; delete h[$4]; next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", line; print "message", ""; done=1; next }
		{ print }
		END { if (!done_p) print "patcher", m, s; for (k in h) print h[k] }' $VF/patch/manifest.txt > $out/manifest.txt
	publish_patch $out || return 1
	[ "$DRY" = 1 ] && { echo "  H lines after:"; grep $'^H\t' $out/manifest.txt | grep -F -e patch-voidforged -e eq_race_model; }
	# publish_patch only checks F objects; the H objects must be in the live store too
	[ "$DRY" = 1 ] || for f in $PACK_FILES; do m2=$(md5sum < $D/pack/$f | cut -d' ' -f1); [ -e $VF/patch/objects/${m2:0:2}/$m2 ] || { echo "  MISSING object for $f"; return 1; }; done
}

verify() {
	local f
	expect "patcher in manifest" "$(awk -F'\t' '$1=="patcher"{print $2}' $VF/patch/manifest.txt)" "$(md5sum < $D/VoidPatcher.exe | cut -d' ' -f1)" || return 1
	for f in $PACK_FILES; do
		expect "H $f" "$(awk -F'\t' -v p="$f" '$1=="H" && $4==p {print $2}' $VF/patch/manifest.txt)" "$(md5sum < $D/pack/$f | cut -d' ' -f1)" || return 1
	done
	expect "H lines unchanged in count" "$(grep -c $'^H\t' $VF/patch/manifest.txt)" "$(grep -c $'^H\t' $VF/patch/manifest_$(cat $D/old_version.txt).bak)"
}

undo() {
	[ -s $D/old_version.txt ] && unpublish_patch "$(cat $D/old_version.txt)"
}
