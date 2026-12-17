-- ============================================================================
-- LAST STAND (laststand_core.lua)
-- Deploy to: lua_modules/laststand_core.lua
--
-- Shared by the Warden (quests/thevoida/1210000.lua), the instance controller
-- (quests/global/Last_Stand_Controller.lua) and the player scripts (quests/thevoida/player.lua,
-- quests/anguish/v60/player.lua). One run per instance; its live state is this module's table inside that
-- instance's zone process, saved to a bucket after every cleared wave so a quest reload or zone crash
-- resumes the run (the wave in progress restarts).
--
-- Data buckets:
--   ls_run_<instance id>            "bracket|players|start tier"   written by the Warden
--   ls_state_<instance id>          saved progress (see save_state)
--   ls_active_<char id>             "<instance id>"   in a stand and allowed to "return" (deleted on death)
--   ls_best_<bracket>               "tier|wave|names|epoch"        server record (highest tier cleared)
--   ls_deepest_<bracket>_<char id>  "tier"                         personal record
--   ls_daily_<char id>              epoch, 24 h                    daily bonus used
--   ls_home_<char id>               epoch, 1 h                     died in a stand: The Void moves them to the Warden
--   ls_last_<char id>               summary line of their last stand
--   ls_last_at_<char id>            epoch that stand ended
-- Stat scaling is the rift's own (rift_core.apply_tier_scaling); looks come from rift_appearances.
-- ============================================================================

local cfg  = require("laststand_config")
local rift = require("rift_core")
local APPEARANCES = require("rift_appearances")

local ls = { cfg = cfg }

-- ---------------------------------------------------------------------------- keys, numbers, records
function ls.key_run(instance_id)        return "ls_run_" .. instance_id end
function ls.key_state(instance_id)      return "ls_state_" .. instance_id end
function ls.key_active(char_id)         return "ls_active_" .. char_id end
function ls.key_best(bracket)           return "ls_best_" .. bracket end
function ls.key_deepest(bracket, char)  return "ls_deepest_" .. bracket .. "_" .. char end
function ls.key_daily(char_id)          return "ls_daily_" .. char_id end
function ls.key_home(char_id)           return "ls_home_" .. char_id end
function ls.key_fallen(inst, char_id)   return "ls_fallen_" .. inst .. "_" .. char_id end   -- died (or left) in this stand
function ls.key_seen(inst, char_id)     return "ls_seen_" .. inst .. "_" .. char_id end     -- stood in this stand
function ls.key_owed(char_id)           return "ls_owed_" .. char_id end   -- "marks|plat" banked while out, paid in The Void
ls.OWED_SIGNAL = 7301   -- cross-zone signal: The Void's player script pays what's owed now
function ls.key_last(char_id)           return "ls_last_" .. char_id end
function ls.key_last_at(char_id)        return "ls_last_at_" .. char_id end

-- 1234567 -> "1,234,567"
function ls.commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

function ls.bracket_for(count)
    for _, b in ipairs(cfg.brackets) do
        if count <= b.max_players then return b.name end
    end
    return cfg.brackets[#cfg.brackets].name
end

function ls.get_best(bracket)
    local raw = eq.get_data(ls.key_best(bracket)) or ""
    local tier, wave, names, at = raw:match("^(%d+)|(%d+)|([^|]*)|(%d+)$")
    if not tier then return nil end
    return { tier = tonumber(tier), wave = tonumber(wave), names = names, at = tonumber(at) }
end

function ls.get_deepest(bracket, char_id)
    return tonumber(eq.get_data(ls.key_deepest(bracket, char_id))) or 0
end

-- The run's first tier from its members' rift records (char ids): start_pct of the weakest (or of the
-- average, with start_from = "average"), stepped down
function ls.start_tier_for(char_ids)
    local lowest, total = nil, 0
    for _, id in ipairs(char_ids) do
        local d = rift.get_deepest(id)
        total = total + d
        if not lowest or d < lowest then lowest = d end
    end
    local base = lowest or 0
    if cfg.start_from == "average" and #char_ids > 0 then base = total / #char_ids end
    local t = math.floor(base * cfg.start_pct / 100 / cfg.start_step) * cfg.start_step
    return math.max(cfg.start_min, t)
end

local S = nil   -- this zone's run (see ls.start)

-- A wave's tier; `start` defaults to the running stand's
function ls.step_for(start) return math.max(cfg.step_min, math.floor(start * cfg.step_pct / 100)) end
function ls.tier_for(wave, start)
    start = start or (S and S.start_tier) or cfg.start_min
    return math.max(1, start + ls.step_for(start) * (wave - 1))
end
function ls.is_boss_wave(wave) return wave % cfg.boss_every == 0 end

function ls.wave_reward(wave)
    local tier = ls.tier_for(wave)
    local r = cfg.reward
    return math.floor(r.shards_base + r.shards_per_tier * tier), math.floor(r.platinum_per_tier * tier)
end

-- "A, B and C" up to four names, then "A, B, C and 9 others"
function ls.short_names(names)
    table.sort(names)
    if #names <= 4 then
        if #names <= 1 then return names[1] or "" end
        return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
    end
    return table.concat(names, ", ", 1, 3) .. " and " .. (#names - 3) .. " others"
end

-- ---------------------------------------------------------------------------- run state (instance only)
--   S = { bracket, players, start_tier, started, wave, cleared, phase, phase_at, queue, mobs = {entity id = true},
--         track, pot = {char id = {s, p}}, paid = {char id = {s, p}}, bonus = {char id = true}, record,
--         empty_since, last_regroup, out_since, back_since, enrage_steps, over }

local function now() return os.time() end

local function clients()
    local out = {}
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid then out[#out + 1] = c end
    end
    return out
end

local function is_alive(c) return c:GetHP() > 0 and not c:IsDead() end

local function living(list)
    local out = {}
    for _, c in ipairs(list) do
        if is_alive(c) then out[#out + 1] = c end
    end
    return out
end

local function tell_all(color, msg)
    for _, c in ipairs(clients()) do c:Message(color, msg) end
end

function ls.in_arena()
    return eq.get_zone_short_name() == cfg.zone.short_name
        and eq.get_zone_instance_version() == cfg.zone.version
        and eq.get_zone_instance_id() > 0
end

-- Saved progress: "cleared;started;record tier;record wave;pots;paid;bonus;record names"
-- pots / paid: "char:shards:plat,...", bonus: "char,char". Saved after each cleared wave.
local function pairs_string(t)
    local out = {}
    for id, v in pairs(t) do out[#out + 1] = string.format("%d:%d:%d", id, v.s, v.p) end
    return table.concat(out, ",")
end

local function parse_pairs(str)
    local t = {}
    for id, s, p in (str or ""):gmatch("(%d+):(%d+):(%d+)") do t[tonumber(id)] = { s = tonumber(s), p = tonumber(p) } end
    return t
end

local function save_state()
    local bonus = {}
    for id in pairs(S.bonus) do bonus[#bonus + 1] = tostring(id) end
    local r = S.record or { tier = 0, wave = 0, names = "" }
    local value = table.concat({ S.cleared, S.started, r.tier, r.wave, pairs_string(S.pot), pairs_string(S.paid),
        table.concat(bonus, ","), r.names }, ";")
    eq.set_data(ls.key_state(eq.get_zone_instance_id()), value, tostring(cfg.instance_seconds))
end

-- Mobs a crashed or reloaded run left behind
local function depop_leftovers()
    local first, last = cfg.npc.boss, cfg.npc.archetypes[#cfg.npc.archetypes]
    for n in eq.get_entity_list():GetNPCList().entries do
        if n.valid and n:GetNPCTypeID() >= first and n:GetNPCTypeID() <= last then n:Depop() end
    end
end

-- Boots (or resumes) the instance's run. False when the instance has no run (never begun, or over).
function ls.start()
    local instance_id = eq.get_zone_instance_id()
    local bracket, players, start_tier = (eq.get_data(ls.key_run(instance_id)) or ""):match("^(%a+)|(%d+)|(%d+)")
    if not bracket then S = nil; return false end
    S = {
        bracket = bracket, players = tonumber(players), start_tier = tonumber(start_tier), started = now(),
        wave = 0, cleared = 0, phase = "waiting", phase_at = now(), queue = 0, mobs = {}, track = {},
        pot = {}, paid = {}, bonus = {}, record = nil,
        empty_since = nil, last_regroup = 0, out_since = {}, back_since = {}, enrage_steps = 0, over = false,
    }
    local saved = eq.get_data(ls.key_state(instance_id)) or ""
    local cleared, started, rtier, rwave, pots, paid, bonus, rnames =
        saved:match("^(%d+);(%d+);(%d+);(%d+);([^;]*);([^;]*);([^;]*);(.*)$")
    if cleared then
        S.cleared, S.wave, S.started = tonumber(cleared), tonumber(cleared), tonumber(started)
        S.pot, S.paid = parse_pairs(pots), parse_pairs(paid)
        for id in bonus:gmatch("%d+") do S.bonus[tonumber(id)] = true end
        if tonumber(rtier) > 0 then S.record = { tier = tonumber(rtier), wave = tonumber(rwave), names = rnames } end
        depop_leftovers()
        S.phase, S.phase_at = "break", now()
        tell_all(15, string.format("The line resumes after wave %d. The next wave comes in %d seconds.", S.cleared, cfg.break_seconds))
    else
        save_state()
    end
    return true
end

-- ---------------------------------------------------------------------------- spawning
local function pick_archetype(wave)
    local ids, weights, total = cfg.npc.archetypes, cfg.archetype_weights, 0
    for i, id in ipairs(ids) do
        if not (id == cfg.npc.elite and wave < cfg.elite_from) then total = total + weights[i] end
    end
    local roll = math.random(1, total)
    for i, id in ipairs(ids) do
        if not (id == cfg.npc.elite and wave < cfg.elite_from) then
            roll = roll - weights[i]
            if roll <= 0 then return id end
        end
    end
    return ids[1]
end

local function apply_look(npc, pool, size_mult)
    if not pool or #pool == 0 then return end
    local look = pool[math.random(1, #pool)]
    npc:SendIllusionPacket({
        race = look.race, gender = look.gender, texture = look.texture,
        helmtexture = look.helmtexture, size = math.floor(look.size * (size_mult or 1) + 0.5),
    })
    if look.bodytype then npc:SetBodyType(look.bodytype, true) end
    npc:TempName((string.gsub(look.name, " ", "_")))
end

-- Every living player goes on the mob's hate list (so it never loses interest), one picked at random on top
local function aggro(npc)
    local alive = living(clients())
    if #alive == 0 then return end
    for _, c in ipairs(alive) do npc:AddToHateList(c, 1) end
    local target = alive[math.random(1, #alive)]
    npc:AddToHateList(target, 100)
    npc:SetTarget(target)
end

local function enrage_npc(npc, steps)
    if steps <= 0 then return end
    local mult = (1 + cfg.enrage.damage_pct / 100) ^ steps
    npc:ModifyNPCStat("min_hit", tostring(math.floor(npc:GetMinDMG() * mult)))
    npc:ModifyNPCStat("max_hit", tostring(math.floor(npc:GetMaxDMG() * mult)))
end

-- Called from the wave mobs' own scripts (Last_Stand_Raider.lua, Last_Stand_Champion.lua) in event_spawn,
-- so looks, scaling and champion affixes are set up in the mob's own script (affix timers belong to it).
-- Registers the mob with the wave and returns its tier, or nil when no stand is running here.
function ls.setup_npc(npc, is_boss)
    if not S or S.over then return nil end
    S.mobs[npc:GetID()] = true   -- tracked first, so a later error can't leave an uncounted mob
    S.track[npc:GetID()] = { best = 1e9, best_at = now() }
    local is_elite = npc:GetNPCTypeID() == cfg.npc.elite
    if is_boss then
        -- 2026-12-13: a fixed champion look (cfg.champion_look) wins over the borrowed raid boss look
        apply_look(npc, cfg.champion_look and { cfg.champion_look } or (APPEARANCES.bosses and APPEARANCES.bosses[cfg.look_zone]), 1)
    else
        apply_look(npc, APPEARANCES.zones and APPEARANCES.zones[cfg.look_zone], is_elite and 1.33 or 1)
    end
    local tier = ls.tier_for(S.wave)
    -- 2026-12-11: elites and champions get their own high-tier HP ramp, not the rift Guardian's x8
    local ramps = cfg.high_tier_hp or {}
    local ramp = is_elite and ramps.elite or (is_boss and ramps.champion) or nil
    local dmg = (not is_elite and is_boss and cfg.high_tier_dmg and cfg.high_tier_dmg.champion) or nil
    if is_elite then dmg = { from_tier = 1e9, to_tier = 1e9 + 1, max_mult = 1 } end  -- elites: no Guardian damage ramp
    rift.apply_tier_scaling(npc, tier, is_boss or is_elite, ramp, dmg)
    if cfg.see_invisible then
        npc:ModifyNPCStat("see_invis", "1")
        npc:ModifyNPCStat("see_invis_undead", "1")
    end
    return tier
end

-- After the mob's own event_spawn (scaling, affixes) has run: late enrage and aggro
function ls.after_spawn(npc)
    if not S then return end
    npc:SetSpecialAbility(21, 1)      -- SpecialAbility::FleeingImmunity: Hold the Line mobs never run
    enrage_npc(npc, S.enrage_steps)   -- late arrivals of an enraged wave come in enraged too
    aggro(npc)
end

local function spawn_one(npc_type_id, is_boss)
    local g, spread = cfg.gate, cfg.gate_spread
    local x = g[1] + math.random(-spread, spread)
    local y = g[2] + math.random(-spread, spread)
    local mob = eq.spawn2(npc_type_id, 0, 0, x, y, g[3], g[4])
    if not mob or not mob.valid then return end
    ls.after_spawn(mob:CastToNPC())
end

local function wave_size(wave)
    local b = S.bracket
    return math.min(cfg.wave_base[b] + math.floor(wave / cfg.per_waves), cfg.wave_cap[b])
end

local function next_boss_wave(wave)
    return (math.floor(wave / cfg.boss_every) + 1) * cfg.boss_every
end

local function begin_wave()
    S.wave = S.cleared + 1
    S.mobs, S.track, S.enrage_steps = {}, {}, 0
    S.phase, S.phase_at = "wave", now()
    local size, tier = wave_size(S.wave), ls.tier_for(S.wave)
    if ls.is_boss_wave(S.wave) then
        spawn_one(cfg.npc.boss, true)
        S.queue = math.floor(size * cfg.boss_adds)
        tell_all(13, string.format("Wave %d (tier %d): a champion of Anguish leads the charge. Kill it and its escort to bank your pot!", S.wave, tier))
    else
        S.queue = size
        tell_all(15, string.format("Wave %d (tier %d): %d raiders charge from the east.", S.wave, tier, size))
    end
end

local function mobs_alive()
    local list, n = eq.get_entity_list(), 0
    for id in pairs(S.mobs) do
        local m = list:GetMobID(id)
        if m.valid and not m:IsCorpse() and m:GetHP() > 0 then n = n + 1 else S.mobs[id] = nil end
    end
    return n
end

-- ---------------------------------------------------------------------------- weeks and titles
-- Weeks run Sunday 12:00 UTC to Sunday 12:00 UTC (the weekly reboot is 06:00 Central). No reset job: each
-- week's numbers live in their own buckets and last week's are read when needed.
local WEEK_ANCHOR = 1764504000   -- Sunday 2025-11-30 12:00 UTC (any past Sunday 12:00 UTC works)
function ls.week_now() return math.floor((os.time() - WEEK_ANCHOR) / 604800) end
function ls.key_week_best(week)          return "htl_wbest_" .. week end            -- "tier|char id|name": solo, the week's best
function ls.key_my_week(week, char_id)   return "htl_mybest_" .. week .. "_" .. char_id end  -- tier, any bracket
local WEEK_TTL = tostring(21 * 86400)

local function week_best(week)
    local tier, id, name = (eq.get_data(ls.key_week_best(week)) or ""):match("^(%d+)|(%d+)|(.*)$")
    if not tier then return nil end
    return { tier = tonumber(tier), char_id = tonumber(id), name = name }
end
ls.week_best = week_best

-- Titles (title sets, see the SQL): personal bests are kept; the record and weekly titles move
ls.TITLES = cfg.titles

local function grant(c, set)
    if set and not c:CheckTitle(set) then
        c:EnableTitleSet(set)
        return true
    end
    return false
end

-- The record holder's and last week's champion's titles: given to the holder, taken from anyone else.
-- Runs in a player script (eq.remove_title acts on the script's client).
function ls.sync_titles(c)
    local t, id = cfg.titles, c:CharacterID()
    local holders = {
        [t.record] = tonumber(eq.get_data("htl_title_record")),
        [t.weekly] = (week_best(ls.week_now() - 1) or {}).char_id,
    }
    for set, holder in pairs(holders) do
        if holder == id then
            if grant(c, set) then c:Message(15, "A Hold the Line title is yours: check your titles.") end
        elseif c:CheckTitle(set) then
            eq.remove_title(set)
        end
    end
end

-- Weekly bests (chest size: any bracket) and solo titles, after each cleared wave
local function record_week_and_titles(tier, alive)
    local week = ls.week_now()
    for _, c in ipairs(alive) do
        local key = ls.key_my_week(week, c:CharacterID())
        if tier > (tonumber(eq.get_data(key)) or 0) then eq.set_data(key, tostring(tier), WEEK_TTL) end
    end
    if S.bracket ~= "solo" then return end   -- titles are solo only (user 2026-12-05)
    local c = alive[1]
    if not c then return end
    for _, step in ipairs(cfg.titles.steps) do
        if tier >= step.tier and grant(c, step.set) then
            c:Message(15, string.format("New title earned: %s.", step.name))
        end
    end
    local wb = week_best(week)
    if not wb or tier > wb.tier then
        eq.set_data(ls.key_week_best(week), string.format("%d|%d|%s", tier, c:CharacterID(), c:GetCleanName()), WEEK_TTL)
    end
end

-- ---------------------------------------------------------------------------- records and rewards
local function record_wave(wave, alive)
    local tier = ls.tier_for(wave)
    local names = {}
    for _, c in ipairs(alive) do
        names[#names + 1] = c:GetCleanName()
        local key = ls.key_deepest(S.bracket, c:CharacterID())
        if tier > (tonumber(eq.get_data(key)) or 0) then
            eq.set_data(key, tostring(tier))
            c:Message(15, string.format("New personal best (%s): tier %d.", S.bracket, tier))
        end
    end
    record_week_and_titles(tier, alive)
    local best = ls.get_best(S.bracket)
    if #names > 0 and (not best or tier > best.tier) then
        if S.bracket == "solo" and alive[1] then
            eq.set_data("htl_title_record", tostring(alive[1]:CharacterID()))
            if grant(alive[1], cfg.titles.record) then alive[1]:Message(15, "You hold the solo record: the Unyielding title is yours.") end
        end
        local who = ls.short_names(names):gsub("[|;]", "")
        eq.set_data(ls.key_best(S.bracket), string.format("%d|%d|%s|%d", tier, wave, who, now()))
        if not S.record then tell_all(15, string.format("New server record (%s): tier %d!", S.bracket, tier)) end
        S.record = { tier = tier, wave = wave, names = who }   -- announced server-wide once, when the run ends
    end
end

-- Players who died in this stand: they're out of the fight but share what the team goes on to earn
local function fallen_ids()
    local inst, out = eq.get_zone_instance_id(), {}
    for _, char_id in ipairs(eq.get_characters_in_instance(inst) or {}) do
        if eq.get_data(ls.key_fallen(inst, char_id)) == "1" then out[#out + 1] = char_id end
    end
    return out
end

-- Each player's own pot: only waves they were alive for at the clear count, so leaving and coming back
-- (or joining late) never collects waves somebody else fought.
local function add_to_pots(wave, alive)
    local shards, plat = ls.wave_reward(wave)
    local function add(id)
        local p = S.pot[id] or { s = 0, p = 0 }
        p.s, p.p = p.s + shards, p.p + plat
        S.pot[id] = p
    end
    for _, c in ipairs(alive) do add(c:CharacterID()) end
    for _, id in ipairs(fallen_ids()) do add(id) end   -- the fallen earn whatever the team finishes
end

local function bank(alive)
    local r = cfg.reward
    for _, c in ipairs(alive) do
        local id = c:CharacterID()
        local pot = S.pot[id]
        if pot and (pot.s > 0 or pot.p > 0) then
            -- Daily bonus: the run in which a character first banks in a rolling 24 hours pays
            -- daily_bonus_mult times on EVERY bank of that run, so going deeper pays more than banking once
            local mult = 1
            if (r.daily_bonus_mult or 1) > 1 then
                if not S.bonus[id] and (eq.get_data(ls.key_daily(id)) or "") == "" then
                    S.bonus[id] = true
                    eq.set_data(ls.key_daily(id), tostring(now()), tostring(r.daily_bonus_seconds or 86400))
                    c:Message(15, string.format("Daily bonus! Everything you bank for the rest of this run pays x%d.", r.daily_bonus_mult))
                end
                if S.bonus[id] then mult = r.daily_bonus_mult end
            end
            local shards, plat = pot.s * mult, pot.p * mult
            local paid = S.paid[id] or { s = 0, p = 0 }
            paid.s, paid.p = paid.s + shards, paid.p + plat
            S.paid[id] = paid
            if shards > 0 then c:AddAlternateCurrencyValue(r.currency_id, shards) end
            if plat > 0 then c:AddMoneyToPP(0, 0, 0, plat, true) end
            c:Message(15, string.format("Banked: %s %s%s. This run so far: %s marks.",
                ls.commas(shards), r.currency_name, mult > 1 and (" (x" .. mult .. " daily bonus)") or "",
                ls.commas(paid.s)))
            S.pot[id] = nil
        end
    end
    -- The fallen are in The Void: their share goes to an owed bucket that The Void pays out (signal now, or
    -- when they next enter The Void). Same daily bonus rule as the living.
    for _, id in ipairs(fallen_ids()) do
        local pot = S.pot[id]
        if pot and (pot.s > 0 or pot.p > 0) then
            local mult = 1
            if (r.daily_bonus_mult or 1) > 1 then
                if not S.bonus[id] and (eq.get_data(ls.key_daily(id)) or "") == "" then
                    S.bonus[id] = true
                    eq.set_data(ls.key_daily(id), tostring(now()), tostring(r.daily_bonus_seconds or 86400))
                end
                if S.bonus[id] then mult = r.daily_bonus_mult end
            end
            local shards, plat = pot.s * mult, pot.p * mult
            local paid = S.paid[id] or { s = 0, p = 0 }
            paid.s, paid.p = paid.s + shards, paid.p + plat
            S.paid[id] = paid
            local os_, op = (eq.get_data(ls.key_owed(id)) or "0|0"):match("^(%d+)|(%d+)$")
            eq.set_data(ls.key_owed(id), string.format("%d|%d", (tonumber(os_) or 0) + shards, (tonumber(op) or 0) + plat))
            eq.cross_zone_signal_client_by_char_id(id, ls.OWED_SIGNAL)
            S.pot[id] = nil
        end
    end
end

-- Pays a character what their team banked while they were out (called in The Void)
function ls.pay_owed(client)
    local key = ls.key_owed(client:CharacterID())
    local s_, p_ = (eq.get_data(key) or ""):match("^(%d+)|(%d+)$")
    if not s_ then return end
    eq.delete_data(key)
    local shards, plat = tonumber(s_), tonumber(p_)
    if shards > 0 then client:AddAlternateCurrencyValue(cfg.reward.currency_id, shards) end
    if plat > 0 then client:AddMoneyToPP(0, 0, 0, plat, true) end
    client:Message(15, string.format("Your team held the line without you: %s %s banked for you.",
        ls.commas(shards), cfg.reward.currency_name))
end

local function wave_cleared(alive)
    S.cleared = S.wave
    add_to_pots(S.wave, alive)
    do   -- the fallen share the team's depth for the weekly chest too (not records or titles)
        local week, tier = ls.week_now(), ls.tier_for(S.wave)
        for _, id in ipairs(fallen_ids()) do
            local key = ls.key_my_week(week, id)
            if tier > (tonumber(eq.get_data(key)) or 0) then eq.set_data(key, tostring(tier), WEEK_TTL) end
        end
    end
    record_wave(S.wave, alive)
    if ls.is_boss_wave(S.wave) then
        tell_all(15, string.format("The champion falls! Wave %d cleared.", S.wave))
        bank(alive)
    else
        for _, c in ipairs(alive) do
            local pot = S.pot[c:CharacterID()] or { s = 0, p = 0 }
            c:Message(15, string.format("Wave %d cleared. Unbanked: %s marks. The champion comes on wave %d.",
                S.wave, ls.commas(pot.s), next_boss_wave(S.wave)))
        end
    end
    save_state()
    S.phase, S.phase_at = "break", now()
end

local function end_run(reason)
    S.over, S.phase = true, "over"
    for id in pairs(S.mobs) do
        local m = eq.get_entity_list():GetMobID(id)
        if m.valid and m:IsNPC() then m:Depop() end
    end
    S.mobs = {}
    local fell_on = S.cleared + 1
    -- Per character: what was actually paid to them, and what they lose
    local function summary_for(char_id)
        local paid, pot = S.paid[char_id] or { s = 0, p = 0 }, S.pot[char_id]
        local bonus = S.bonus[char_id] and string.format(" (daily bonus x%d included)", cfg.reward.daily_bonus_mult) or ""
        local lost = (pot and (pot.s > 0 or pot.p > 0))
            and string.format(" Lost unbanked: %s marks.", ls.commas(pot.s)) or ""
        return string.format("Hold the Line over (%s): %s on wave %d (tier %d) after clearing %d, starting from tier %d (%s). You earned %s marks%s.%s",
            reason, reason == "time ran out" and "stopped" or "fell", fell_on, ls.tier_for(fell_on), S.cleared, S.start_tier,
            S.bracket, ls.commas(paid.s), bonus, lost)
    end
    if S.record and cfg.announce_server_best then
        eq.world_wide_message(15, string.format("[Hold the Line] %s set a new %s record: tier %d (wave %d)!",
            S.record.names, S.bracket, S.record.tier, S.record.wave))
    end
    local instance_id = eq.get_zone_instance_id()
    eq.delete_data(ls.key_run(instance_id))
    eq.delete_data(ls.key_state(instance_id))
    -- Everyone assigned to the run, here or not: The Void's player script shows the summary to those who died
    -- (quests/thevoida/player.lua); everyone still here sees it now; the Warden repeats it under "records"
    for _, char_id in ipairs(eq.get_characters_in_instance(instance_id) or {}) do
        if tonumber(eq.get_data(ls.key_active(char_id))) == instance_id then eq.delete_data(ls.key_active(char_id)) end
        eq.set_data(ls.key_last(char_id), summary_for(char_id) .. " (" .. os.date("!%Y-%m-%d %H:%M UTC") .. ")")
        eq.set_data(ls.key_last_at(char_id), tostring(now()))
    end
    for _, c in ipairs(clients()) do c:Message(15, summary_for(c:CharacterID())) end
    eq.update_instance_timer(instance_id, 120)   -- two minutes to read the result and walk out
end

-- A player who dies in a stand is out of it: no "return" (there are no corpses to rez), and The Void puts
-- them beside the Warden when they respawn there. Called from quests/anguish/v60/player.lua and the tick.
function ls.on_death(client)
    local id, instance_id = client:CharacterID(), eq.get_zone_instance_id()
    if tonumber(eq.get_data(ls.key_active(id))) == instance_id then eq.delete_data(ls.key_active(id)) end
    eq.set_data(ls.key_home(id), tostring(now()), "3600")
    eq.set_data(ls.key_fallen(instance_id, id), "1", tostring(cfg.instance_seconds))
end

-- Leaving alive counts as falling (user 2026-12-15): anyone who has stood in this stand and is no longer in
-- the zone is marked fallen, so they share what the team banks and can't come back in. Only players seen here
-- count (ls_seen bucket, survives a quest reload), so a party member who never entered earns nothing.
local function mark_absent(present)
    local inst, here = eq.get_zone_instance_id(), {}
    S.seen = S.seen or {}
    for _, c in ipairs(present) do
        local id = c:CharacterID()
        here[id] = true
        if not S.seen[id] then
            S.seen[id] = true
            eq.set_data(ls.key_seen(inst, id), "1", tostring(cfg.instance_seconds))
        end
    end
    for _, id in ipairs(eq.get_characters_in_instance(inst) or {}) do
        if not here[id] and eq.get_data(ls.key_fallen(inst, id)) ~= "1"
            and (S.seen[id] or eq.get_data(ls.key_seen(inst, id)) == "1") then
            if tonumber(eq.get_data(ls.key_active(id))) == inst then eq.delete_data(ls.key_active(id)) end
            eq.set_data(ls.key_home(id), tostring(now()), "3600")
            eq.set_data(ls.key_fallen(inst, id), "1", tostring(cfg.instance_seconds))
        end
    end
end

-- No rez (cfg.allow_rez false): anyone who died in this stand and is standing in it alive again was rezzed
-- back in. They go to the Warden and stop counting. Kept in a bucket, so it holds through a quest reload.
local function remove_rezzed(present)
    if cfg.allow_rez then return present end
    local inst, keep = eq.get_zone_instance_id(), {}
    for _, c in ipairs(present) do
        local id = c:CharacterID()
        if is_alive(c) and eq.get_data(ls.key_fallen(inst, id)) == "1" then
            c:Message(13, "You fell holding the line. Once you're out, you're out: back to the Warden. You still share whatever your team banks.")
            eq.set_data(ls.key_home(id), tostring(now()), "3600")   -- The Void shows the result when it's over
            local h = cfg.hub
            c:MovePC(h.zone_id, h.x, h.y, h.z, h.h)
        else
            keep[#keep + 1] = c
        end
    end
    return keep
end

-- ---------------------------------------------------------------------------- anti-exploit rules
-- 2D distance from (x, y) to the lane: the segment start -> gate
local function lane_distance(x, y)
    local ax, ay, bx, by = cfg.start[1], cfg.start[2], cfg.gate[1], cfg.gate[2]
    local dx, dy = bx - ax, by - ay
    local t = ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)
    t = math.max(0, math.min(1, t))
    local px, py = ax + t * dx, ay + t * dy
    return math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
end

-- 1. Arena boundary. Time outside only resets after forgive_seconds back inside.
local function enforce_arena(controller, alive)
    local a = cfg.arena
    local seen = {}
    for _, c in ipairs(alive) do
        local id = c:CharacterID()
        seen[id] = true
        if lane_distance(c:GetX(), c:GetY()) > a.radius then
            S.back_since[id] = nil
            local since = S.out_since[id]
            if not since then
                S.out_since[id] = now()
                c:Message(13, string.format("You are leaving the battlefield! Get back within %d seconds.", a.grace_seconds))
            else
                local out = now() - since
                if out >= a.return_seconds then
                    S.out_since[id] = nil
                    local s = cfg.start
                    c:Message(13, "The palace drags you back to the fight.")
                    c:MovePCInstance(cfg.zone.zone_id, eq.get_zone_instance_id(), s[1], s[2], s[3], s[4])
                elseif out >= a.grace_seconds then
                    c:Message(13, "The palace burns you for straying!")
                    c:Damage(controller, math.max(1, math.floor(c:GetMaxHP() * a.damage_pct / 100)), 0, 0, false)
                end
            end
        elseif S.out_since[id] then
            S.back_since[id] = S.back_since[id] or now()
            if now() - S.back_since[id] >= a.forgive_seconds then
                S.out_since[id], S.back_since[id] = nil, nil
            end
        end
    end
    for id in pairs(S.out_since) do
        if not seen[id] then S.out_since[id], S.back_since[id] = nil, nil end
    end
end

-- 2. Blink: mobs that make no progress toward their target appear beside it
local function enforce_reach()
    local b, list = cfg.blink, eq.get_entity_list()
    for id, tr in pairs(S.track) do
        local m = list:GetMobID(id)
        if not (m.valid and m:GetHP() > 0) then
            S.track[id] = nil
        else
            local t = m:GetHateTop()
            if t.valid then
                local d = m:CalculateDistance(t:GetX(), t:GetY(), t:GetZ())
                if d <= b.reach_distance or d < tr.best - b.progress_units then
                    tr.best, tr.best_at = d, now()
                elseif now() - tr.best_at >= b.stuck_seconds then
                    m:GMMove(t:GetX() + math.random(-8, 8), t:GetY() + math.random(-8, 8), t:GetZ(), m:GetHeading())
                    if t:IsClient() then
                        t:CastToClient():Message(13, m:GetCleanName() .. " tears through the palace to reach you!")
                    end
                    tr.best, tr.best_at = 0, now()
                end
            end
        end
    end
end

-- 3. Enrage: a wave that drags on hits harder every step (later spawns of the wave come in enraged)
local function enforce_enrage()
    local e = cfg.enrage
    local after = ls.is_boss_wave(S.wave) and e.boss_after_seconds or e.after_seconds
    local age = now() - S.phase_at
    if age < after then return end
    local steps = 1 + math.floor((age - after) / e.step_seconds)
    if steps <= S.enrage_steps then return end
    local list = eq.get_entity_list()
    for id in pairs(S.mobs) do
        local m = list:GetMobID(id)
        if m.valid and m:IsNPC() and m:GetHP() > 0 then enrage_npc(m:CastToNPC(), steps - S.enrage_steps) end
    end
    S.enrage_steps = steps
    tell_all(13, string.format("The palace grows impatient: the raiders hit %d%% harder.",
        math.floor(((1 + e.damage_pct / 100) ^ steps - 1) * 100 + 0.5)))
end

-- ---------------------------------------------------------------------------- the master tick (1 s)
-- Returns false when the controller should stop ticking (no run here, or it's over).
function ls.tick(controller)
    if not S then
        if not ls.start() then return false end   -- a quest reload cleared the module: resume from the bucket
    end
    if S.over then return false end
    local present = remove_rezzed(clients())
    local alive = living(present)

    -- Dead players are out of the stand (backup for the death event)
    S.dead_seen = S.dead_seen or {}
    for _, c in ipairs(present) do
        local id = c:CharacterID()
        if not is_alive(c) and not S.dead_seen[id] then S.dead_seen[id] = true; ls.on_death(c) end
    end
    mark_absent(present)

    if S.phase ~= "waiting" then
        -- Wipe: nobody alive inside for wipe_seconds
        if #alive == 0 then
            S.empty_since = S.empty_since or now()
            if now() - S.empty_since >= cfg.wipe_seconds then end_run("everyone fell"); return false end
        else
            S.empty_since = nil
        end
        -- The instance is about to expire: end properly so the result, records and announcement happen
        if now() - S.started >= cfg.instance_seconds - cfg.end_margin then end_run("time ran out"); return false end
        if controller then enforce_arena(controller, alive) end
    end

    if S.phase == "waiting" then
        if #present > 0 then
            S.phase, S.phase_at = "prep", now()
            tell_all(15, string.format("Hold the Line: %s, starting at tier %d and climbing %d a wave. The first wave comes in %d seconds.",
                S.bracket, S.start_tier, ls.step_for(S.start_tier), cfg.prep_seconds))
        end
    elseif S.phase == "prep" then
        if now() - S.phase_at >= cfg.prep_seconds then begin_wave() end
    elseif S.phase == "wave" then
        enforce_reach()
        enforce_enrage()
        for _ = 1, cfg.spawn_per_tick do
            if S.queue <= 0 then break end
            S.queue = S.queue - 1   -- before spawning: an error never repeats the same spawn forever
            spawn_one(pick_archetype(S.wave), false)
        end
        if (now() - S.last_regroup) * 1000 >= cfg.regroup_ms then
            S.last_regroup = now()
            for id in pairs(S.mobs) do
                local m = eq.get_entity_list():GetMobID(id)
                if m.valid and not m:IsEngaged() then aggro(m:CastToNPC()) end
            end
        end
        if S.queue <= 0 and mobs_alive() == 0 and #alive > 0 then wave_cleared(alive) end
    elseif S.phase == "break" then
        if now() - S.phase_at >= cfg.break_seconds then begin_wave() end
    end
    return true
end

-- ---------------------------------------------------------------------------- Best Line of the Week
function ls.key_claimed(week, char_id) return "htl_claimed_" .. week .. "_" .. char_id end

-- Last week's chest for this character: tier (capped), or nil when there is none or it was claimed
function ls.chest_for(char_id)
    local week = ls.week_now() - 1
    local tier = tonumber(eq.get_data(ls.key_my_week(week, char_id)))
    if not tier or (eq.get_data(ls.key_claimed(week, char_id)) or "") ~= "" then return nil end
    return math.min(tier, cfg.chest.cap_tier), week
end

local function roll_pool(pool)
    local total = 0
    for _, e in ipairs(pool) do total = total + e.weight end
    local r = math.random(1, total)
    for _, e in ipairs(pool) do
        r = r - e.weight
        if r <= 0 then return e end
    end
    return pool[1]
end

-- Opens the chest: marks plus rolls on the pool. Items go to the player (SummonItem, bags/cursor).
function ls.claim_chest(c)
    local tier, week = ls.chest_for(c:CharacterID())
    if not tier then return false end
    local ch = cfg.chest
    eq.set_data(ls.key_claimed(week, c:CharacterID()), tostring(os.time()), tostring(21 * 86400))   -- first: no double claims
    local marks = tier * ch.marks_per_tier
    c:AddAlternateCurrencyValue(cfg.reward.currency_id, marks)
    local got = {}
    for _ = 1, math.max(1, math.floor(tier / ch.rolls_per)) do
        local e = roll_pool(ch.pool)
        c:SummonItem(e.item, 1)
        got[e.name] = (got[e.name] or 0) + 1
    end
    local list = {}
    for name, n in pairs(got) do list[#list + 1] = (n > 1 and (n .. "x ") or "") .. name end
    table.sort(list)
    c:Message(15, string.format("Best Line of the Week (tier %d): %s %s, and %s.", tier, ls.commas(marks),
        cfg.reward.currency_name, table.concat(list, ", ")))
    return true
end

function ls.status() return S end

return ls
