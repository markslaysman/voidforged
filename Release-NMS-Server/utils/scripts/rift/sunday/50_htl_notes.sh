# Sunday step (12-20): patch note only. Hold the Line changes went live 12-15 (Lua + anguish v60 exp 4.0);
# this adds their line to today's patch block (published earlier in the run by 46_creature_ids). No client files.
# Install as ~/voidforged/sunday/queue/50_htl_notes.sh
RUN_AFTER_FAILURE=1

PATCH_LINE=" - Hold the Line: waves now start from your party's average rift record, and the event earns double experience"

ready() { have_file $VF/patch/manifest.txt; }

apply() {
	[ "$DRY" = 1 ] && return 0
	local day; day=$(TZ=America/Chicago date +%Y.%m.%d)
	cp $VF/patch/manifest.txt $VF/patch/manifest_$(date +%Y%m%d%H%M%S)_htlnotes.bak
	awk -F'\t' -v OFS='\t' -v day="$day" -v line="$PATCH_LINE" '
		$1=="message" && $2 ~ ("^Patch " day "\\.") && !done { inblk=1; print; next }
		inblk && $1=="message" && $2 ~ /^CLIENT PATCH REQUIRED/ { print; print "message", line; done=1; inblk=0; next }
		inblk { print "message", line; done=1; inblk=0 }
		{ print }
		END { if (!done) print "  WARN: no patch block for " day " - add the Hold the Line note by hand" > "/dev/stderr" }' \
		$VF/patch/manifest.txt > $D/manifest.new && mv $D/manifest.new $VF/patch/manifest.txt
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "patch note" "$(grep -c "average rift record, and the event earns double" $VF/patch/manifest.txt)" 1
}

undo() {
	local old; old=$(ls -t $VF/patch/manifest_*_htlnotes.bak 2>/dev/null | head -1)
	[ -n "$old" ] && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
