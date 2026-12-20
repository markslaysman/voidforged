# Sunday step: load the owlbear model (paludal_chr) in every zone, for Paragon Echoes (Beastlord race 206). User go 2026-12-17.
# owb is only in paludal_chr (Paludal Caverns, potimeb), so owlbears elsewhere showed as a Doug (GM test in ecommons 12-17).
# Client-only: adds one line to Resources/GlobalLoad.txt right after the sdc_chr (creeper) line.
# Install as ~/voidforged/sunday/queue/31_owlbear_global.sh. The file is built at apply time from whatever is live
# then, so it stacks on top of earlier steps' patches.
RUN_AFTER_FAILURE=1

PATCH_LINE=' - Owlbears now show their proper model in every zone'
GL=Resources/GlobalLoad.txt

live_obj() {  # live_obj <manifest path>: the live object file for it
	local m
	m=$(awk -F'\t' -v p="$1" '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)
	echo "$VF/patch/objects/${m:0:2}/$m"
}

build_client() {  # build_client <out dir>: the live GlobalLoad.txt plus the paludal_chr line (CRLF like the rest)
	mkdir -p "$1/Resources"
	python3 - "$(live_obj $GL)" "$1/$GL" <<'EOF'
import sys
d = open(sys.argv[1], 'rb').read()
line = b'3,0,TFFFC,paludal_chr,Loading Owlbears...\r\n'
after = b'3,0,TFFFC,sdc_chr,Loading Creepers...\r\n'
if line in d:
    sys.exit('paludal_chr is already in the live GlobalLoad.txt')
if d.count(after) != 1:
    sys.exit('sdc_chr line not found once in the live GlobalLoad.txt')
open(sys.argv[2], 'wb').write(d.replace(after, after + line))
EOF
}

ready() {
	have_file "$(live_obj $GL)" &&
	have_file "$(live_obj paludal_chr.s3d)" &&
	rm -rf /tmp/owlbear_check && build_client /tmp/owlbear_check && echo "  ok: client file builds"
}

apply() {
	local out=$D/build old new day m
	rm -rf $out
	build_client $out || return 1
	mkdir -p $out/patch
	m=$(md5sum "$out/$GL" | cut -d' ' -f1)
	mkdir -p $out/patch/objects/${m:0:2}
	cp "$out/$GL" $out/patch/objects/${m:0:2}/$m
	old=$(grep -m1 $'^version\t' $VF/patch/manifest.txt | cut -f2)
	day=$(TZ=America/Chicago date +%Y.%m.%d)
	if [[ $old == $day.* ]]; then new=$day.$(( ${old##*.} + 1 )); else new=$day.1; fi
	awk -F'\t' -v OFS='\t' -v new=$new -v line="$PATCH_LINE" -v out=$out -v gl=$GL '
		function fl(p,   cmd, m, s) {
			cmd = "md5sum \"" out "/" p "\" | cut -d\" \" -f1"; cmd | getline m; close(cmd)
			cmd = "stat -c %s \"" out "/" p "\""; cmd | getline s; close(cmd)
			print "F", m, s, p
		}
		$1=="version" { print "version", new; next }
		$1=="F" && $4==gl { fl($4); next }
		$1=="message" && !done && $2 ~ /^Welcome/ {
			print; print "message", "Patch " new ":"; print "message", "CLIENT PATCH REQUIRED: run the patcher before you log in."
			print "message", line; print "message", ""; done=1; next }
		{ print }' $VF/patch/manifest.txt > $out/patch/manifest.txt
	publish_patch $out/patch
}

verify() {
	[ "$DRY" = 1 ] && return 0  # nothing was applied
	expect "GlobalLoad.txt in manifest" "$(awk -F'\t' -v p=$GL '$1=="F" && $4==p {print $2}' $VF/patch/manifest.txt)" "$(md5sum $D/build/$GL | cut -d' ' -f1)"
}

undo() {
	local old
	old=$(ls -t $VF/patch/manifest_*.bak 2>/dev/null | head -1)
	[ -n "$old" ] && grep -q "Creepers that showed up" $VF/patch/manifest.txt && cp "$old" $VF/patch/manifest.txt && echo "  manifest restored from $(basename $old)"
}
