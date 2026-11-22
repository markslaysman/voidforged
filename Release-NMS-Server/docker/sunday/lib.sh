#!/bin/bash
# Helpers for Sunday steps (sourced by run.sh; a step file uses these in its ready/apply/verify/undo functions).
VF=~/voidforged
RT=$VF/runtime
SUNDAY=$VF/sunday
STAMP=${STAMP:-$(date -u +%Y%m%d)}

# SQL on stdin against peq. -N -B: no column headers, tab separated, so a COUNT(*) reads back as just the number.
dbq() {
	docker exec -i "$(docker ps --format '{{.Names}}' | grep -m1 db)" \
		sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -N -B peq' "$@"
}

# The single value a query returns (last line)
db_value() { echo "$1" | dbq | tail -1; }

# expect <what> <actual> <wanted>: logs both, fails when they differ
expect() {
	if [ "$2" = "$3" ]; then
		echo "  ok: $1 = $2"
	else
		echo "  MISMATCH: $1 is '$2', wanted '$3'"
		return 1
	fi
}

# expect_at_least <what> <actual> <minimum>
expect_at_least() {
	if [ -n "$2" ] && [ "$2" -ge "$3" ] 2>/dev/null; then
		echo "  ok: $1 = $2 (>= $3)"
	else
		echo "  MISMATCH: $1 is '$2', wanted at least $3"
		return 1
	fi
}

# The server image that will start after the steps contains this symbol/string
image_has() {
	local n
	n=$(docker run --rm --entrypoint sh voidforged-server:latest -c "grep -c '$1' /opt/vf/bin/zone" 2>/dev/null)
	if [ -n "$n" ] && [ "$n" != 0 ]; then
		echo "  ok: image has $1"
	else
		echo "  MISSING: image has no $1"
		return 1
	fi
}

# The file a step ships exists (use in ready)
have_file() {
	if [ -e "$1" ]; then echo "  ok: have $(basename "$1")"; else echo "  MISSING: $1"; return 1; fi
}

# apply_sql <file>: runs it (a dry run rolls it back); the file should use its own transaction
apply_sql() {
	[ -e "$1" ] || { echo "  MISSING: $1"; return 1; }
	if [ "$DRY" = 1 ]; then dry_sql "$1"; else dbq < "$1" && echo "  applied $(basename "$1")"; fi
}

# dry_sql <file>: runs it inside a transaction that is rolled back. Files with DDL can't be rolled back, so those
# are only checked for being present.
dry_sql() {
	if grep -qiE '^\s*(CREATE|ALTER|DROP|TRUNCATE|RENAME)\s' "$1"; then
		echo "  (has DDL, not dry-run: $(basename "$1"))"
		return 0
	fi
	{ echo "START TRANSACTION;"; grep -viE '^\s*(START TRANSACTION|BEGIN|COMMIT)\s*;' "$1"; echo "ROLLBACK;"; } | dbq >/dev/null \
		&& echo "  ok: dry run $(basename "$1")"
}

# deploy <source> <path under runtime>: backs up the live file as .bak_<date>_sunday, copies, compares
deploy() {
	local dst=$RT/$2
	[ -e "$1" ] || { echo "  MISSING: $1"; return 1; }
	if [ "$DRY" = 1 ]; then echo "  would deploy $2"; return 0; fi
	[ -e "$dst" ] && cp -p "$dst" "$dst.bak_${STAMP}_sunday"
	cp "$1" "$dst" && cmp -s "$1" "$dst" && echo "  deployed $2"
}

# undeploy <path under runtime>: puts back the backup deploy made (a new file is removed)
undeploy() {
	local dst=$RT/$1
	if [ -e "$dst.bak_${STAMP}_sunday" ]; then
		cp -p "$dst.bak_${STAMP}_sunday" "$dst" && echo "  restored $1"
	else
		rm -f "$dst" && echo "  removed $1"
	fi
}

# publish_patch <dir with manifest.txt and objects/>: every F line's object must exist (empty files count),
# objects go in first, the manifest last. The old manifest is kept as manifest_<old version>.bak.
publish_patch() {
	local dir=$1 live=$VF/patch missing=0 t m s p old
	[ -s "$dir/manifest.txt" ] || { echo "  MISSING: $dir/manifest.txt"; return 1; }
	while IFS=$'\t' read -r t m s p; do
		[ "$t" = F ] || continue
		[ -e "$dir/objects/${m:0:2}/$m" ] || [ -e "$live/objects/${m:0:2}/$m" ] || { echo "  MISSING object for $p"; missing=1; }
	done < "$dir/manifest.txt"
	[ $missing = 0 ] || return 1
	echo "  ok: every manifest file has its object ($(grep -m1 $'^version\t' "$dir/manifest.txt" | cut -f2))"
	[ "$DRY" = 1 ] && return 0
	old=$(grep -m1 $'^version\t' "$live/manifest.txt" | cut -f2)
	cp "$live/manifest.txt" "$live/manifest_$old.bak"
	[ -d "$dir/objects" ] && cp -r --update=none "$dir/objects/." "$live/objects/"
	cp "$dir/manifest.txt" "$live/manifest.txt.new" && mv "$live/manifest.txt.new" "$live/manifest.txt"
	echo "  published $(grep -m1 $'^version\t' "$live/manifest.txt" | cut -f2) (old one kept as manifest_$old.bak)"
}

# unpublish_patch <old version>: puts the previous manifest back
unpublish_patch() {
	[ -s "$VF/patch/manifest_$1.bak" ] && cp "$VF/patch/manifest_$1.bak" "$VF/patch/manifest.txt" && echo "  manifest $1 restored"
}
