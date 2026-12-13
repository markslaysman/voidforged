# Sunday step: VoidPatcher 1.4.0 + the Voidforged creature pack for Hailstone players.
# 1.4.0 reads "H md5 size path" manifest lines and installs them into the player's active Hailstone texture pack
# (hailstone.ini display.texture_folder; empty = textures\default), only when a Hailstone folder is set in the
# patcher. Older patchers skip H lines. The pack is the Ryzom creature build (races 10000+): archives/*.MPQ,
# m2/assets.txt, m2/eq_race_model_overrides.txt, credits file.
# Install as ~/voidforged/sunday/queue/45_hailstone_creatures.sh with its .d/ (VoidPatcher.exe, pack/).
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Hailstone players: the patcher now installs the new creature models into Hailstone (set your Hailstone folder in the patcher once)'

ready() {
	have_file $D/VoidPatcher.exe &&
	have_file $D/pack/m2/eq_race_model_overrides.txt &&
	have_file $D/pack/m2/assets.txt &&
	[ -n "$(ls $D/pack/archives/*.MPQ 2>/dev/null)" ] || { echo "  pack archive missing"; return 1; }
}

apply() {
	local out=$D/build m s old new day f rel
	rm -rf $out && mkdir -p $out
	# the patcher itself
	m=$(md5sum < $D/VoidPatcher.exe | cut -d' ' -f1); s=$(stat -c %s $D/VoidPatcher.exe)
	mkdir -p $out/objects/${m:0:2} && cp $D/VoidPatcher.exe $out/objects/${m:0:2}/$m
	# the pack files, as H lines (paths relative to the pack folder)
	: > $D/hlines.txt
	(cd $D/pack && find . -type f | sed 's|^\./||' | sort) | while read -r rel; do
		f=$D/pack/$rel
		m2=$(md5sum < "$f" | cut -d' ' -f1); s2=$(stat -c %s "$f")
		mkdir -p $out/objects/${m2:0:2} && cp "$f" $out/objects/${m2:0:2}/$m2
		printf 'H\t%s\t%s\t%s\n' "$m2" "$s2" "$rel" >> $D/hlines.txt
	done
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v xf="$D/extra_notes.txt" -v m=$m -v s=$s -v hf="$D/hlines.txt" '
		$1=="version" { print "version", new; next }
		$1=="patcher" { print "patcher", m, s; done_p=1; next }
		$1=="H" { next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", line; while ((getline xl < xf) > 0) if (xl != "") print "message", xl; print "message", ""; done=1; next }
		{ print }
		END { if (!done_p) print "patcher", m, s; while ((getline hl < hf) > 0) print hl }' $VF/patch/manifest.txt > $out/manifest.txt
	publish_patch $out
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "patcher in manifest" "$(awk -F'\t' '$1=="patcher"{print $2}' $VF/patch/manifest.txt)" "$(md5sum < $D/VoidPatcher.exe | cut -d' ' -f1)"
	expect "H lines in manifest" "$(grep -c $'^H\t' $VF/patch/manifest.txt)" "$(cd $D/pack && find . -type f | wc -l)"
}

undo() {
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q $'^H\t' $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
