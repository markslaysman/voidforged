# Sunday step (12-13): Nemesis goes live (user 2026-12-12; credit Bonehead). Adds npc_types 1200026 and deploys
# the repo rift scripts that carry the Nemesis hooks: rift_core.lua (also brings the Hold the Line skip-ticket and
# momentum hooks), Rift_Anachronism.lua (SunnyD drop OFF), 459000.lua (Zebuxoruk), nemesis.lua, nemesis_config.lua
# with birth_pct 1. Its patch note goes out with 20_hold_the_line_live's publish (only if this step deployed).
# Runs before the server starts, so no #reloadquest is needed.
# Install as ~/voidforged/sunday/queue/15_nemesis_live.sh with its .d/.
RUN_AFTER_FAILURE=1

FILES="lua_modules/rift_core.lua lua_modules/nemesis.lua lua_modules/nemesis_config.lua quests/global/Rift_Anachronism.lua quests/thevoida/459000.lua"

ready() {
	local f
	for f in $FILES; do have_file $D/$(basename $f) || return 1; done
	have_file $D/2026_12_06_02_nemesis.sql &&
	expect "template npc 1200023 present" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id = 1200023;')" 1 &&
	expect "birth_pct on in shipped config" "$(grep -c '^    birth_pct     = 1,' $D/nemesis_config.lua)" 1 &&
	expect "SunnyD drop off" "$(grep -c '^local SUNNYD_CHANCE = 0 ' $D/Rift_Anachronism.lua)" 1 &&
	for f in $FILES; do docker run --rm -v $D/$(basename $f):/g/k.lua alpine:3.19 sh -c "apk add -q lua5.1 >/dev/null && luac5.1 -p /g/k.lua" || { echo "  LUA ERROR $f"; return 1; }; done &&
	echo "  ok: lua syntax"
}

apply() {
	local f
	apply_sql $D/2026_12_06_02_nemesis.sql || return 1
	for f in $FILES; do deploy $D/$(basename $f) $f || return 1; done
}

verify() {
	[ "$DRY" = 1 ] && return 0
	expect "npc 1200026" "$(db_value 'SELECT COUNT(*) FROM npc_types WHERE id = 1200026;')" 1 &&
	expect "nemesis_config live" "$(grep -c '^    birth_pct     = 1,' $RT/lua_modules/nemesis_config.lua)" 1
}

undo() {
	local f
	for f in $FILES; do undeploy $f; done
}
