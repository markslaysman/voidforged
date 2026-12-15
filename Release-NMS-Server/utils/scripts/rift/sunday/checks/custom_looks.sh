#!/bin/bash
# Sunday run guard (2026-12-13): custom creature looks must survive Sunday steps, reboots and stale file copies.
#  1. npc_types.race for every row in custom_looks.tsv; a changed row is put back (outside a dry run)
#  2. Lua modules that exist in both runtime/lua_modules and runtime/quests/lua_modules: the quests copy is
#     brought in line with lua_modules (the copy we deploy to), so a zone reading the other path gets the same looks
#  3. the Clugg rift look list still holds the Whymsydale toys
# Prints "LOOKS OK" or "LOOKS FIXED: ..." / "LOOKS PROBLEM: ..." lines; exit 1 only on a problem it could not fix.
SUNDAY=${SUNDAY:-~/voidforged/sunday}
. $SUNDAY/lib.sh
DIR=$(dirname "$0")
fixed="" problem=""

while IFS=$'\t' read -r id race name what; do
	[[ -z "$id" || "$id" == \#* ]] && continue
	cur=$(db_value "SELECT race FROM npc_types WHERE id=$id AND name='$name';")
	if [ -z "$cur" ]; then problem="$problem npc $id ($name) missing;"; continue; fi
	if [ "$cur" != "$race" ]; then
		if [ "$DRY" = 1 ]; then fixed="$fixed npc $id race $cur (would set $race);"
		else
			echo "UPDATE npc_types SET race=$race WHERE id=$id AND name='$name';" | dbq >/dev/null && fixed="$fixed npc $id race $cur -> $race;"
		fi
	fi
done < "$DIR/custom_looks.tsv"

for f in $RT/lua_modules/*.lua; do
	b=$(basename "$f"); q=$RT/quests/lua_modules/$b
	[ -f "$q" ] || continue
	if ! cmp -s "$f" "$q"; then
		if [ "$DRY" = 1 ]; then fixed="$fixed quests/lua_modules/$b differs (would sync);"
		else cp "$q" "$q.bak_$(date +%Y%m%d)_lookguard"; cp "$f" "$q"; fixed="$fixed quests/lua_modules/$b synced;"; fi
	fi
done

grep -q 'race = 10100' $RT/lua_modules/rift_appearances.lua || problem="$problem Clugg rift (vfyule) toy looks missing from rift_appearances.lua;"

[ -n "$fixed" ] && echo "LOOKS FIXED:$fixed"
[ -n "$problem" ] && { echo "LOOKS PROBLEM:$problem"; exit 1; }
[ -z "$fixed" ] && echo "LOOKS OK"
exit 0
