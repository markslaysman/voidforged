# Sunday step (12-20): Corpus quest creature models for Hailstone players, races 10303-10318 (Shadow Demon 10307
# left out): Cow, Sheep, Baphomet, Bloodhorn Tyrant, Red Mane Beast Warrior, Big Balls Bull + still props (Runestone,
# Brazier [unlit material], Wood Crates, Farm Cart, Magic Scroll, Imperial Crown, Stone Well, Wooden Bucket, Wooden
# Crate). Built 2026-12-17 with zonekit ryzom_m2.py, ids 70000+/20000+ like 46_creature_ids.
#
# Additions only. No archive already in the manifest is rebuilt, replaced or removed, with one exception:
#   archives/patch-voidforged-corpus.MPQ  NEW archive: the 15 models (45 files, Creature\Ryzom\<Name>\, no path
#                                         shared with any shipped archive)
#   archives/patch-voidforged.MPQ         the creature tables: must stay in this archive, because Hailstone searches it
#                                         before any patch-voidforged-*.MPQ and VoidPatcher 1.4.1's BYO merge
#                                         (WowPackMerge.cs) reads only this file. Rebuilt append-only from 46's copy:
#                                         AnimationData.dbc byte-identical, CreatureDisplayInfo/CreatureModelData = 46's
#                                         rows + 46's string block byte-identical, then 15 new rows + new strings
#                                         (proved 12-17 against base/archives/patch-voidforged.MPQ, md5 below)
#   m2/eq_race_model_overrides.txt        append-only: 46's file is a byte prefix of the new one (checked below)
#   voidforged-creatures-credits.txt      append-only: 45's file is a byte prefix of the new one (checked below)
# extras, fauna-ad/eg/hm/nz, goo, people, assets.txt: untouched. No NPC looks change (quest stays on stock models).
# No LEGO, no BYO, nothing at race 20000+. Patcher line, F/I/S/D lines untouched, so KeepPrefixes (VF/prisbre),
# stray handling and the BYO layer (patch-zz-local / patch-az-*) behave as before.
# Licences: CC0 / CC BY / CC BY-NC, plus Big Balls Bull 10316, Wooden Bucket 10317, Wooden Crate 10318 under Sketchfab
# Free Standard, shipped like Monster Orc 10302 on the user's say-so 12-17.
# Must run after 46_creature_ids. Hold the Line effect: none. undo() puts the previous manifest back byte for byte
# (players' race list / tables / credits revert to the old md5s on next patch; the unreferenced corpus archive stays).
# Install as ~/voidforged/sunday/queue/47_corpus_creatures.sh with its .d/ (pack/ = ships, base/ = what we extend).
RUN_AFTER_FAILURE=1

PATCH_LINE=' - New creature models added'
CHANGED='archives/patch-voidforged.MPQ m2/eq_race_model_overrides.txt voidforged-creatures-credits.txt'
ADDED='archives/patch-voidforged-corpus.MPQ'
NEW_RACES='10303 10304 10305 10306 10308 10309 10310 10311 10312 10313 10314 10315 10316 10317 10318'

live_h() { awk -F'\t' -v p="$1" '$1=="H" && $4==p {print $2}' $VF/patch/manifest.txt; }
md5() { md5sum < "$1" | cut -d' ' -f1; }

ready() {
	local f r ov=$D/pack/m2/eq_race_model_overrides.txt old new live
	for f in $CHANGED $ADDED; do have_file $D/pack/$f || return 1; done
	for f in $CHANGED; do have_file $D/base/$f || return 1; done
	[ "$(md5 $D/pack/archives/patch-voidforged.MPQ)" = 011a1c115e27ba529071fa09f8b60500 ] || { echo "  pack tables are not the proved build"; return 1; }
	[ "$(md5 $D/base/archives/patch-voidforged.MPQ)" = 85d055fe0581cab229cdc566d4e51f1c ] || { echo "  base tables are not 46's"; return 1; }
	# each changed file extends exactly what is live now (46's / 45's), or is ours already (re-run)
	for f in $CHANGED; do
		live=$(live_h $f); old=$(md5 $D/base/$f); new=$(md5 $D/pack/$f)
		[ "$live" = "$old" ] || [ "$live" = "$new" ] || { echo "  live $f is $live, not the base we extend ($old): 45/46 not live, or changed since"; return 1; }
	done
	# the new archive's name is not already in use
	live=$(live_h $ADDED); [ -z "$live" ] || [ "$live" = "$(md5 $D/pack/$ADDED)" ] || { echo "  $ADDED already in the manifest with other content"; return 1; }
	# append-only text files: old file is a byte prefix of the new one
	for f in m2/eq_race_model_overrides.txt voidforged-creatures-credits.txt; do
		cmp -s -n $(stat -c %s $D/base/$f) $D/base/$f $D/pack/$f || { echo "  $f is not append-only"; return 1; }
	done
	# race ids: all new, unused by the shipped race list, none of the base races dropped
	for r in $NEW_RACES; do
		tr -d '\r' < $ov | grep -q "^\[race $r\]$" || { echo "  race $r missing"; return 1; }
		! tr -d '\r' < $D/base/m2/eq_race_model_overrides.txt | grep -q "^\[race $r\]$" || { echo "  race $r already shipped"; return 1; }
	done
	[ "$(tr -d '\r' < $ov | grep -c '^\[race ')" = $(( $(tr -d '\r' < $D/base/m2/eq_race_model_overrides.txt | grep -c '^\[race ') + 15 )) ] || { echo "  race count is not base + 15"; return 1; }
	! tr -d '\r' < $ov | grep -q '^\[race 10307\]$' || { echo "  Shadow Demon 10307 must stay out"; return 1; }
	! tr -d '\r' < $ov | grep -qE '^\[race (2[0-9]{4}|[3-9][0-9]{4})\]' || { echo "  race 20000+ (BYO) in race list"; return 1; }
	! tr -d '\r' < $ov | grep -qE '^creaturedisplay = [0-9]{1,4}$' || { echo "  race list has low display ids"; return 1; }
	! grep -qai -e lego -e brick $ov $D/pack/voidforged-creatures-credits.txt || { echo "  LEGO in race list or credits"; return 1; }
	! grep -qai -e 'patch-zz' -e 'patch-az-' <(ls -R $D/pack) || { echo "  BYO archive in pack"; return 1; }
}

apply() {
	local out=$D/build old new day f m2 s2
	rm -rf $out && mkdir -p $out
	: > $D/hlines.txt
	for f in $CHANGED $ADDED; do
		m2=$(md5 $D/pack/$f); s2=$(stat -c %s $D/pack/$f)
		mkdir -p $out/objects/${m2:0:2} && cp $D/pack/$f $out/objects/${m2:0:2}/$m2
		printf 'H\t%s\t%s\t%s\n' "$m2" "$s2" "$f" >> $D/hlines.txt
	done
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	echo "$old" > $D/old_version.txt
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v hf="$D/hlines.txt" '
		BEGIN { while ((getline hl < hf) > 0) { split(hl, a, "\t"); h[a[4]] = hl } }
		$1=="version" { print "version", new; next }
		$1=="H" && ($4 in h) { print h[$4]; delete h[$4]; next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", line; print "message", ""; done=1; next }
		{ print }
		END { for (k in h) print h[k] }' $VF/patch/manifest.txt > $out/manifest.txt
	check_manifest_diff $VF/patch/manifest.txt $out/manifest.txt || return 1
	publish_patch $out || return 1
	[ "$DRY" = 1 ] && { echo "  H lines after:"; grep $'^H\t' $out/manifest.txt; }
	# publish_patch only checks F objects; the H objects must be in the live store too
	[ "$DRY" = 1 ] || for f in $CHANGED $ADDED; do m2=$(md5 $D/pack/$f); [ -e $VF/patch/objects/${m2:0:2}/$m2 ] || { echo "  MISSING object for $f"; return 1; }; done
}

# Before vs after: patcher/F/I/S/D lines identical; H lines differ only by the 3 changed paths (replaced) and the new
# archive (added); nothing removed.
check_manifest_diff() {
	local a=$1 b=$2 p
	diff <(grep -vE $'^(version|message|H)\t' $a) <(grep -vE $'^(version|message|H)\t' $b) >/dev/null || { echo "  non-H manifest lines changed (patcher/F/I/S/D)"; return 1; }
	p=$(diff <(grep $'^H\t' $a | sort) <(grep $'^H\t' $b | sort) | grep '^[<>]' | cut -f4 | sort -u | tr '\n' ' ')
	[ "$p" = "$(echo $CHANGED $ADDED | tr ' ' '\n' | sort | tr '\n' ' ')" ] || { echo "  H lines changed beyond ours: $p"; return 1; }
	[ "$(grep -c $'^H\t' $b)" = $(( $(grep -c $'^H\t' $a) + 1 )) ] || { echo "  H line count is not +1"; return 1; }
	echo "  manifest diff ok: only $CHANGED replaced, $ADDED added"
}

verify() {
	local f
	[ "$DRY" = 1 ] && return 0
	for f in $CHANGED $ADDED; do expect "H $f" "$(live_h $f)" "$(md5 $D/pack/$f)" || return 1; done
	check_manifest_diff $VF/patch/manifest_$(cat $D/old_version.txt).bak $VF/patch/manifest.txt
}

undo() {
	[ -s $D/old_version.txt ] || return 0
	unpublish_patch "$(cat $D/old_version.txt)" &&
	cmp -s $VF/patch/manifest_$(cat $D/old_version.txt).bak $VF/patch/manifest.txt && echo "  manifest byte-identical to before" &&
	for f in $CHANGED; do expect "H $f back to base" "$(live_h $f)" "$(md5 $D/base/$f)" || return 1; done
}
