-- ============================================================================
-- GREATER RIFT CORE MODULE (rift_core.lua)
-- Deploy to: quests/lua_modules/rift_core.lua
--
-- Every rift script does `local rift = require("rift_core")`.
-- EQEmu runs each quest script in its own sandbox, so a global function
-- defined in one script is NOT visible from another. A require'd module is
-- shared by every script in the same zone process, and each instance runs in
-- its own zone process, so the state below is effectively per-rift.
-- ============================================================================

local rift = {}

-- ----------------------------------------------------------------------------
-- Configuration: every server-specific value lives in rift_config.lua
-- ----------------------------------------------------------------------------
local cfg = require("rift_config")

local SPECIAL_CASTING_RESIST_DIFFICULTY = 43 -- SpecialAbility::CastingResistDifficulty
local SPECIAL_COUNTER_AVOID_DAMAGE      = 44 -- SpecialAbility::CounterAvoidDamage (param 0: all avoidance)
local SPECIAL_FLEEING_IMMUNITY          = 21 -- SpecialAbility::FleeingImmunity

-- base + per_tier * tier, never past max (the penetration settings in rift_config.lua)
local function by_tier(c, tier)
    return math.floor(math.min(c.base + c.per_tier * tier, c.max))
end
rift.CONFIG = cfg

rift.HUB_ZONE_ID = cfg.hub.zone_id
rift.HUB_X, rift.HUB_Y, rift.HUB_Z, rift.HUB_H = cfg.hub.x, cfg.hub.y, cfg.hub.z, cfg.hub.h

rift.INSTANCE_VERSION = cfg.instance_version
rift.TIME_LIMIT       = cfg.time_limit
rift.INSTANCE_GRACE   = cfg.instance_grace
rift.TARGET_PROGRESS  = cfg.target_progress
rift.MAX_TIER         = cfg.max_tier

rift.NPC = {
    CONTROLLER = cfg.npc.controller,
    GUARDIAN   = cfg.npc.guardian,
    PYLON      = cfg.npc.pylon,
    PORTAL     = cfg.npc.portal,
    VENDOR     = cfg.npc.vendor,
    KEEPER     = cfg.npc.keeper,
    MELEE      = cfg.npc.melee,
    CASTER     = cfg.npc.caster,
    DISRUPT    = cfg.npc.disrupt,
    ELITE      = cfg.npc.elite,
    DEFENDER   = cfg.npc.defender,
}

rift.PROGRESS = { TRASH = cfg.progress.trash, ELITE = cfg.progress.elite }

-- Clear reward: amount = BASE + PER_TIER * tier, +SPEED_BONUS% if cleared in under SPEED_SECONDS
rift.REWARD = {
    CURRENCY_ID   = cfg.reward.currency_id,
    CURRENCY_NAME = cfg.reward.currency_name,
    BASE          = cfg.reward.base,
    PER_TIER      = cfg.reward.per_tier,
    SPEED_SECONDS = cfg.reward.speed_seconds,
    SPEED_BONUS   = cfg.reward.speed_bonus,
    PLATINUM_PER_TIER = cfg.reward.platinum_per_tier or 0,
    FORTUNE_TRIBUTE_ID   = cfg.reward.fortune_tribute_id or 0,
    FORTUNE_PCT_PER_TIER = cfg.reward.fortune_pct_per_tier or 0,
}

local PYLON_THRESHOLDS = cfg.pylon_at
local TIME_WARNINGS    = cfg.time_warnings
local PROGRESS_STEP    = cfg.progress_step

-- Data bucket keys (all written with an expiry so they clean themselves up)
function rift.key_tier(instance_id)  return "gr_tier_"   .. instance_id end
function rift.key_start(instance_id) return "gr_start_"  .. instance_id end
function rift.key_active(char_id)    return "gr_active_" .. char_id end
function rift.key_deepest(char_id)   return "gr_deepest_" .. char_id end -- no expiry: progression
function rift.key_state(instance_id) return "gr_state_"  .. instance_id end -- progress, so a zone crash doesn't reset it

-- ----------------------------------------------------------------------------
-- Per-instance state
-- ----------------------------------------------------------------------------
local state = { instance_id = -1 }

-- "x,y,z,h" <-> { x, y, z, h }
local function loc_string(loc) return loc and string.format("%.1f,%.1f,%.1f,%.1f", loc[1], loc[2], loc[3], loc[4]) or "" end
local function parse_loc(s)
    local x, y, z, h = (s or ""):match("^([^,]+),([^,]+),([^,]+),([^,]+)$")
    return x and { tonumber(x), tonumber(y), tonumber(z), tonumber(h) } or nil
end

-- Saved as "key=value;..." under gr_state_<instance id>, expiring with the instance
local function save_state()
    local pylons = {}
    for threshold in pairs(state.pylons_done) do pylons[#pylons + 1] = tostring(threshold) end
    local value = string.format("progress=%d;step=%d;pylons=%s;boss=%s;over=%d;portal=%s;nem=%d;nemat=%d;nems=%d;nemloc=%s",
        math.floor(state.progress), state.last_step, table.concat(pylons, ","), loc_string(state.boss_loc),
        state.is_over and 1 or 0, loc_string(state.portal_loc),
        state.nem_id, state.nem_at, state.nem_state, loc_string(state.nem_loc)) .. string.format(";nemk=%d", state.nem_kills)
    local expires = state.start_time + rift.TIME_LIMIT + (state.time_added or 0) + rift.INSTANCE_GRACE - os.time()
    if expires > 0 then
        eq.set_data(rift.key_state(state.instance_id), value, tostring(expires))
    end
end

local function load_state(instance_id)
    state = {
        instance_id   = instance_id,
        tier          = tonumber(eq.get_data(rift.key_tier(instance_id))) or 1,
        start_time    = tonumber(eq.get_data(rift.key_start(instance_id))) or os.time(),
        -- seconds added so the Guardian gets cfg.guardian_min_time (clear times still count from the start)
        time_added    = tonumber(eq.get_data("gr_added_" .. instance_id)) or 0,
        progress      = 0,
        last_step     = 0,
        is_active     = false,
        is_over       = false,
        boss_spawned  = false,
        boss_loc      = nil,
        portal_loc    = nil,
        allow_spawn   = false,
        pylons_done   = {},
        warnings_done = {},
        -- Nemesis visit (nemesis.lua): id, the progress % it arrives at, 0 none / 1 waiting / 2 here / 3 gone
        nem_id        = 0,
        nem_at        = 0,
        nem_state     = 0,
        nem_loc       = nil,
        nem_kills     = 0,         -- kills here that counted for its growth (capped per rift)
    }

    -- After a zone crash or restart, pick up where the rift left off
    local saved = {}
    for k, v in (eq.get_data(rift.key_state(instance_id)) or ""):gmatch("(%w+)=([^;]*)") do saved[k] = v end
    state.progress  = tonumber(saved.progress) or 0
    state.last_step = tonumber(saved.step) or 0
    for threshold in (saved.pylons or ""):gmatch("%d+") do state.pylons_done[tonumber(threshold)] = true end
    state.boss_loc     = parse_loc(saved.boss)
    state.boss_spawned = state.boss_loc ~= nil
    state.is_over      = saved.over == "1"
    state.portal_loc   = parse_loc(saved.portal)
    state.nem_id       = tonumber(saved.nem) or 0
    state.nem_at       = tonumber(saved.nemat) or 0
    state.nem_state    = tonumber(saved.nems) or 0
    state.nem_loc      = parse_loc(saved.nemloc)
    state.nem_kills    = tonumber(saved.nemk) or 0


    -- Time warnings already past stay quiet
    local remaining = state.start_time + rift.TIME_LIMIT + (state.time_added or 0) - os.time()
    for _, t in ipairs(TIME_WARNINGS) do
        if remaining < t then state.warnings_done[t] = true end
    end
end

local function ensure_state()
    local instance_id = eq.get_zone_instance_id()
    if state.instance_id ~= instance_id then
        load_state(instance_id)
    end
end

-- ----------------------------------------------------------------------------
-- Helpers
-- ----------------------------------------------------------------------------
local function each_client(fn)
    for client in eq.get_entity_list():GetClientList().entries do
        if client.valid then fn(client) end
    end
end

local function first_client()
    for client in eq.get_entity_list():GetClientList().entries do
        if client.valid then return client end
    end
    return nil
end

-- Message every player in this instance (one zone process == one instance)
-- One line per rift event to /data/logs/rift.log in the server container (for tuning: tiers, Guardian
-- health and fight times, clears and fails). Never lets a logging problem break the rift.
function rift.log(event, extra)
    pcall(function()
        local players = 0
        each_client(function() players = players + 1 end)
        local f = io.open("/data/logs/rift.log", "a")
        if not f then return end
        f:write(string.format("%s UTC %s %s inst %d tier %s players %d %s\n", os.date("!%Y-%m-%d %H:%M:%S"), event,
            eq.get_zone_short_name(), eq.get_zone_instance_id(), tostring(rift.get_tier()), players, extra or ""))
        f:close()
    end)
end

function rift.announce(color, msg)
    each_client(function(client) client:Message(color, msg) end)
end

-- Progression: a character can open any tier up to one past their deepest clear
function rift.get_deepest(char_id)
    return tonumber(eq.get_data(rift.key_deepest(char_id))) or 0
end

-- Hold the Line chest items (quests/global/items/8100xx.lua set these data buckets):
--   htl_skip_<char id>      Rift Skip Ticket armed: the next rift can open SKIP_TIERS past the normal reach,
--                            and clearing it moves the deepest straight there (used up on that clear)
--   htl_fortune_<char id>   Potion of Chronal Fortune: rift clear shards and platinum +FORTUNE_PCT% (1 h)
--   htl_momentum_<char id>  Potion of Chronal Momentum: rift kills give +MOMENTUM_PCT% progress (1 h)
rift.SKIP_TIERS, rift.FORTUNE_PCT, rift.MOMENTUM_PCT = 25, 50, 50
function rift.key_skip(char_id) return "htl_skip_" .. char_id end
function rift.skip_armed(char_id) return (eq.get_data(rift.key_skip(char_id)) or "") ~= "" end

function rift.max_tier(char_id)
    local reach = rift.get_deepest(char_id) + 1
    if rift.skip_armed(char_id) then reach = reach + rift.SKIP_TIERS end
    return math.min(reach, rift.MAX_TIER)
end

function rift.is_allowed_tier(char_id, tier)
    return tier ~= nil and tier >= 1 and tier <= rift.max_tier(char_id)
end

-- Clears a character was carried through beyond their reach: gr_banked_<char id> (no expiry), a comma list of
-- tiers. plugins/raid_portal.pl RiftClaim reads and writes the same bucket.
function rift.key_banked(char_id) return "gr_banked_" .. char_id end

local function load_banked(char_id)
    local set = {}
    for t in (eq.get_data(rift.key_banked(char_id)) or ""):gmatch("%d+") do
        set[tonumber(t)] = true
    end
    return set
end

local function save_banked(char_id, set)
    local list = {}
    for t in pairs(set) do table.insert(list, t) end
    table.sort(list)
    if #list == 0 then
        eq.delete_data(rift.key_banked(char_id))
    else
        eq.set_data(rift.key_banked(char_id), table.concat(list, ","))
    end
end

-- A clear moves a character's deepest tier only one step past it. A carried clear deeper than that is banked,
-- and counts once the character's own deepest reaches the tier below it: each new deepest then pulls in any
-- banked tiers that follow it in an unbroken run (deepest 50, banked 52-60: clearing 51 lands on 60).
local function record_clear(client, tier)
    local char_id = client:CharacterID()
    local deepest = rift.get_deepest(char_id)
    local banked  = load_banked(char_id)

    -- A Rift Skip Ticket makes a clear up to SKIP_TIERS past the normal reach count as the next step
    if tier > deepest + 1 and tier <= deepest + 1 + rift.SKIP_TIERS and rift.skip_armed(char_id) then
        eq.delete_data(rift.key_skip(char_id))
        client:Message(15, string.format("Your Rift Skip Ticket carries you from Tier %d to Tier %d.", deepest, tier))
        deepest = tier - 1
    end
    if tier > deepest + 1 then
        if not banked[tier] then
            banked[tier] = true
            save_banked(char_id, banked)
        end
        client:Message(15, string.format("This Fracture was beyond your own reach; your deepest remains Tier %d. "
            .. "The clear is banked: it counts once your deepest reaches Tier %d.", deepest, tier - 1))
        return
    end
    if tier ~= deepest + 1 then return end

    local new = tier
    while banked[new + 1] and new < rift.MAX_TIER do
        new = new + 1
    end
    for t in pairs(banked) do
        if t <= new then banked[t] = nil end
    end
    save_banked(char_id, banked)

    eq.set_data(rift.key_deepest(char_id), tostring(new))
    -- Character-scoped copy: the tier gear vendors hide items until it reaches their unlock tier
    client:SetBucket(cfg.gear_unlock_bucket, tostring(new))
    -- The Chronal Heart (Zebuxoruk's power source item) grows with it; pcall: SyncRiftHeart is new in the
    -- 2026-11-21 server build
    pcall(function() client:SyncRiftHeart() end)
    if new > tier then
        client:Message(15, string.format("Your banked clears carry you forward from Tier %d to Tier %d.", tier, new))
    end
    client:Message(15, string.format("Your deepest Fracture is now Tier %d. Tier %d is open to you.", new, math.min(new + 1, rift.MAX_TIER)))
    -- Milestones go to the whole server, once per character: the highest one crossed by this step
    local every = cfg.announce_every or 0
    if every > 0 and math.floor(new / every) > math.floor(deepest / every) then
        eq.world_wide_message(335, string.format("%s has completed Chronal Rift %d", client:GetCleanName(), math.floor(new / every) * every))
    end
end

-- True only inside an instance the Rift Keeper created
function rift.in_rift()
    local instance_id = eq.get_zone_instance_id()
    return instance_id > 0 and eq.get_data(rift.key_tier(instance_id)) ~= ""
end

function rift.get_tier()
    ensure_state()
    return state.tier
end

function rift.remaining()
    ensure_state()
    return state.start_time + rift.TIME_LIMIT + (state.time_added or 0) - os.time()
end

function rift.percent()
    ensure_state()
    return math.floor(state.progress * 100 / rift.TARGET_PROGRESS)
end

-- Archetypes that (re)spawn after the Guardian is up should remove themselves
function rift.spawn_blocked()
    ensure_state()
    return state.boss_spawned and not state.allow_spawn
end

-- ----------------------------------------------------------------------------
-- Stat scaling (shared by trash, elites and the Guardian)
-- ----------------------------------------------------------------------------
-- hp_ramp (optional): a { from_tier, to_tier, max_mult } table replacing cfg.high_tier_hp's trash/guardian
-- ramp (Hold the Line passes its own for elites and champions)
function rift.apply_tier_scaling(npc, tier, is_boss, hp_ramp, dmg_ramp)
    -- Spell and melee penetration apply from tier 1 (see rift_config.lua)
    npc:SetSpecialAbility(SPECIAL_CASTING_RESIST_DIFFICULTY, 1)
    npc:SetSpecialAbilityParam(SPECIAL_CASTING_RESIST_DIFFICULTY, 0, -by_tier(cfg.spell_penetration, tier or 1))
    npc:ModifyNPCStat("heroic_strikethrough", tostring(by_tier(cfg.heroic_strikethrough, tier or 1)))
    npc:SetSpecialAbility(SPECIAL_COUNTER_AVOID_DAMAGE, 1)
    npc:SetSpecialAbilityParam(SPECIAL_COUNTER_AVOID_DAMAGE, 0, by_tier(cfg.counter_avoid, tier or 1))
    -- 2026-12-07: fleeing mobs walk through the Evantil maze walls (navmesh/LOS miss them), so no fleeing there
    if eq.get_zone_short_name() == "eviltree" then
        npc:SetSpecialAbility(SPECIAL_FLEEING_IMMUNITY, 1)
    end

    local steps = math.max((tier or 1) - 1, 0) -- tier 1: factors are 1.0, but the melee range still evens out

    local hp_step, dmg_step = 0.15, 0.12   -- 2026-12-05: 0.08 -> 0.04 -> 0.08 -> 0.12 (option B, with the melee range limit)
    if is_boss then
        hp_step, dmg_step = 0.25, 0.15
    end

    local hp_factor  = 1.0 + hp_step * steps
    -- 2026-12-10: high tiers were clearing faster than low ones (tier 401-500 solo: 5 min, Guardian dead in 9 s),
    -- so extra HP ramps in over the top tiers (rift_config high_tier_hp)
    local ht = cfg.high_tier_hp
    if ht or hp_ramp then
        -- the Guardian ramps are passed in by Rift_Guardian.lua only; every other caller (elites, dummies,
        -- expansion bosses) gets the trash ramp (2026-12-12 fix: they had been getting the Guardian's)
        local r = hp_ramp or (ht and ht.trash)
        if r and (tier or 1) > r.from_tier then
            local f = math.min(((tier or 1) - r.from_tier) / (r.to_tier - r.from_tier), 1.0)
            hp_factor = hp_factor * (1.0 + (r.max_mult - 1.0) * f)
        end
    end
    local dmg_factor = 1.0 + dmg_step * steps
    -- 2026-12-12: high-tier Guardians hit harder (cfg.high_tier_dmg.guardian, or the caller's dmg_ramp)
    do
        local r = dmg_ramp
        if r and (tier or 1) > r.from_tier then
            local f = math.min(((tier or 1) - r.from_tier) / (r.to_tier - r.from_tier), 1.0)
            dmg_factor = dmg_factor * (1.0 + (r.max_mult - 1.0) * f)
        end
    end
    local def_factor = 1.0 + 0.03 * steps

    npc:ModifyNPCStat("max_hp",  tostring(math.floor(npc:GetMaxHP() * hp_factor)))
    -- Even out melee (2026-12-05): zone mobs often hit for 10%-100% of their max, which scaled up
    -- into rare one-shots. Keep the average hit, but hold the max to at most 3x the min.
    local min_hit = npc:GetMinDMG() * dmg_factor
    local max_hit = npc:GetMaxDMG() * dmg_factor
    if max_hit > 3 * min_hit then
        local avg = (min_hit + max_hit) / 2
        min_hit, max_hit = avg / 2, avg * 1.5
    end
    npc:ModifyNPCStat("min_hit", tostring(math.floor(min_hit)))
    npc:ModifyNPCStat("max_hit", tostring(math.floor(max_hit)))
    -- Spell damage (nukes, DoTs, champion and Guardian AoEs) scales like melee damage
    npc:ModifyNPCStat("spellscale", tostring(math.floor(100 * dmg_factor)))
    npc:ModifyNPCStat("ac",      tostring(math.floor(npc:GetAC() * def_factor)))
    -- Resists grow by a flat amount, not a factor, so players' spells still land at high tiers
    local resist_add = by_tier(cfg.resist_scaling, tier)
    npc:ModifyNPCStat("mr",      tostring(npc:GetMR() + resist_add))
    npc:ModifyNPCStat("fr",      tostring(npc:GetFR() + resist_add))
    npc:ModifyNPCStat("cr",      tostring(npc:GetCR() + resist_add))
    npc:ModifyNPCStat("pr",      tostring(npc:GetPR() + resist_add))
    npc:ModifyNPCStat("dr",      tostring(npc:GetDR() + resist_add))
    npc:Heal()
end

-- ----------------------------------------------------------------------------
-- Rift lifecycle (driven by the controller NPC's timer)
-- ----------------------------------------------------------------------------
function rift.start()
    ensure_state()

    -- Cleared or failed before a zone restart: just bring the way out back
    if state.is_over then
        local p = state.portal_loc
        if p and not eq.get_entity_list():IsMobSpawnedByNpcTypeID(rift.NPC.PORTAL) then
            eq.spawn2(rift.NPC.PORTAL, 0, 0, p[1], p[2], p[3], p[4])
        end
        return false
    end

    local remaining = rift.remaining()
    if remaining <= 0 then return false end

    state.is_active = true

    -- Nemesis: a fresh rift may host one; a resumed rift brings back one that was already here.
    -- Guarded: a Nemesis error must never stop the rift itself from running.
    local ok, err = pcall(rift.nemesis_on_start)
    if not ok then
        state.nem_state = 3
        save_state()
        pcall(eq.debug, "[Nemesis] start failed: " .. tostring(err))
    end

    -- Resumed after a zone restart with the Guardian already called: bring it back if it didn't return
    if state.boss_spawned then
        local b = state.boss_loc
        if not eq.get_entity_list():IsMobSpawnedByNpcTypeID(rift.NPC.GUARDIAN) then
            eq.spawn2(rift.NPC.GUARDIAN, 0, 0, b[1], b[2], b[3], b[4])
        end
        rift.announce(15, string.format("The Fracture holds. Defeat the Rift Guardian! %d minute(s) remain.",
            math.ceil(remaining / 60)))
        return true
    end

    if state.progress > 0 then
        rift.announce(15, string.format("The Fracture holds. Greater Rift Tier %d resumes at %d%% with %d minute(s) left.",
            state.tier, rift.percent(), math.ceil(remaining / 60)))
        return true
    end

    rift.log("start")
    rift.announce(15, string.format("Greater Rift Tier %d initiated! The Chronal Fabric will hold for %d minute(s).",
        state.tier, math.ceil(remaining / 60)))
    return true
end

-- Returns false once the rift is over so the controller can stop its timer
function rift.tick()
    ensure_state()
    if not state.is_active then return false end

    local remaining = rift.remaining()

    for _, t in ipairs(TIME_WARNINGS) do
        if remaining <= t and not state.warnings_done[t] then
            state.warnings_done[t] = true
            rift.announce(13, string.format("Greater Rift: %d minute(s) remaining! Progress: %d%%",
                math.ceil(remaining / 60), rift.percent()))
        end
    end

    if remaining <= 0 then
        rift.fail()
        return false
    end
    return true
end

-- Called from a dying archetype; x/y/z/h is where it died
function rift.add_progress(amount, x, y, z, h)
    ensure_state()
    if not state.is_active or state.boss_spawned then return end

    -- Potion of Chronal Momentum: any player here with it active speeds the whole rift up
    local momentum = false
    each_client(function(c)
        if (eq.get_data("htl_momentum_" .. c:CharacterID()) or "") ~= "" then momentum = true end
    end)
    if momentum then amount = math.floor(amount * (100 + rift.MOMENTUM_PCT) / 100) end
    state.progress = math.min(rift.TARGET_PROGRESS, state.progress + amount)
    local percent = math.floor(state.progress * 100 / rift.TARGET_PROGRESS)

    -- A Nemesis waiting for this rift arrives where this mob died (guarded like the start hook)
    if state.nem_state == 1 and percent >= state.nem_at then
        local ok, arrived = pcall(function()
            local nemesis = require("nemesis")
            return nemesis.still_ours(state.nem_id, state.instance_id) and nemesis.spawn(state.nem_id, x, y, z, h) ~= nil
        end)
        if ok and arrived then
            state.nem_state = 2
            state.nem_loc = { x, y, z, h }
        else
            state.nem_state = 3
            if not ok then pcall(eq.debug, "[Nemesis] arrival failed: " .. tostring(arrived)) end
        end
        save_state()
    end

    for _, threshold in ipairs(PYLON_THRESHOLDS) do
        if percent >= threshold and not state.pylons_done[threshold] then
            state.pylons_done[threshold] = true
            eq.spawn2(rift.NPC.PYLON, 0, 0, x, y, z, h)
        end
    end

    if state.progress >= rift.TARGET_PROGRESS then
        rift.spawn_guardian(x, y, z, h)
        return
    end

    local step = math.floor(percent / PROGRESS_STEP)
    if step > state.last_step then
        state.last_step = step
        rift.announce(15, string.format("Greater Rift progress: %d%%", step * PROGRESS_STEP))
    end
    save_state()
end

function rift.spawn_guardian(x, y, z, h)
    state.boss_spawned = true
    -- 2026-12-11: the 15 min clock covers the whole rift, so slow zones reached the Guardian with 2-3 min
    -- left. Top the clock up to guardian_min_time; the instance lives on to match.
    local need = (cfg.guardian_min_time or 0) - rift.remaining()
    if need > 0 then
        state.time_added = (state.time_added or 0) + need
        local life = rift.remaining() + rift.INSTANCE_GRACE
        eq.set_data("gr_added_" .. state.instance_id, tostring(state.time_added), tostring(life))
        eq.update_instance_timer(state.instance_id, life)
        for _, t in ipairs(TIME_WARNINGS) do state.warnings_done[t] = rift.remaining() < t end
        rift.announce(15, string.format("The Fabric steadies around the Guardian: you have %d minutes to defeat it!",
            math.floor(rift.remaining() / 60)))
    end
    state.boss_loc = { x, y, z, h }
    save_state()
    rift.announce(15, "An Anachronism tears through the Fabric! Defeat the Rift Guardian to seal the Rift!")

    -- Clear the remaining trash and any unclaimed pylons. Removing 100+ mobs in one go froze clients for
    -- seconds, so they are queued here and the Guardian's "rift_clear" timer removes a few at a time.
    rift.queue_clear()

    eq.spawn2(rift.NPC.GUARDIAN, 0, 0, x, y, z, h)
end

-- ----------------------------------------------------------------------------
-- Nemesis (nemesis.lua; required here only inside functions, since it requires this module)
-- ----------------------------------------------------------------------------
function rift.nemesis_on_start()
    local nemesis = require("nemesis")
    if state.nem_state == 0 and state.progress == 0 and not state.boss_spawned then
        -- Fresh rift: maybe claim one. The lock lasts as long as the instance can.
        local lock_until = state.start_time + rift.TIME_LIMIT + (state.time_added or 0) + rift.INSTANCE_GRACE
        local id, at = nemesis.claim_for_rift(state.instance_id, lock_until, state.tier)
        if id then
            state.nem_id, state.nem_at, state.nem_state = id, at, 1
        else
            state.nem_state = 3
        end
        save_state()
    elseif state.nem_state == 2 and state.nem_loc
        and not eq.get_entity_list():IsMobSpawnedByNpcTypeID(require("nemesis_config").npc_type) then
        -- Zone restarted while it was here. After a crash it is spawned again here. After a clean shutdown the
        -- zone restores it itself (and refuses this spawn), so a nil result just means "wait for that".
        if nemesis.still_ours(state.nem_id, state.instance_id) then
            local l = state.nem_loc
            nemesis.spawn(state.nem_id, l[1], l[2], l[3], l[4])
        else
            state.nem_state = 3
            save_state()
        end
    end
end

-- Kills here that counted for the visiting Nemesis's growth
function rift.nemesis_rift_kills()
    ensure_state()
    return state.nem_kills
end

function rift.nemesis_count_kill()
    ensure_state()
    state.nem_kills = state.nem_kills + 1
    save_state()
end

-- The Nemesis here died
function rift.nemesis_gone()
    ensure_state()
    state.nem_state = 3
    save_state()
end

-- Leftover trash and pylons, removed a batch at a time once the Guardian is up (rift.clear_step)
local clear_queue = {}
local function clear_types()
    return { [rift.NPC.MELEE] = true, [rift.NPC.CASTER] = true, [rift.NPC.DISRUPT] = true,
             [rift.NPC.ELITE] = true, [rift.NPC.DEFENDER] = true, [rift.NPC.PYLON] = true }
end

function rift.queue_clear()
    local types = clear_types()
    clear_queue = {}
    for npc in eq.get_entity_list():GetNPCList().entries do
        if types[npc:GetNPCTypeID()] then table.insert(clear_queue, npc:GetID()) end
    end
end

-- Removes up to n queued mobs; true when the queue is empty. Depop(false) also stops their spawn points.
function rift.clear_step(n)
    local types, list = clear_types(), eq.get_entity_list()
    for _ = 1, n do
        local id = table.remove(clear_queue)
        if id == nil then return true end
        local npc = list:GetNPCByID(id)
        if npc.valid and types[npc:GetNPCTypeID()] then npc:Depop(false) end
    end
    return #clear_queue == 0
end

-- Lets the Guardian (and champions) summon archetype adds without them depopping themselves
function rift.spawn_minion(npc_type_id, x, y, z, h)
    ensure_state()
    state.allow_spawn = true
    local ok, npc = pcall(eq.spawn2, npc_type_id, 0, 0, x, y, z, h)
    state.allow_spawn = false
    if ok then return npc end
    return nil
end

function rift.complete(x, y, z, h)
    ensure_state()
    if not state.is_active then return end
    state.is_active = false

    -- Read by global_npc.pl (plugins/guild_halls.pl) right after this, to pay guild Infamy for the clear
    eq.set_data("gr_cleared_" .. eq.get_zone_instance_id(), tostring(state.tier), "3600")

    local clear_time = os.time() - state.start_time
    rift.log("clear", string.format("time %d", clear_time))
    rift.announce(15, string.format("GREATER RIFT CLEARED! The Chrono-Anchor re-stitches the Fabric. Time: %02d:%02d (Tier %d)",
        math.floor(clear_time / 60), clear_time % 60, state.tier))

    local paid = {}
    each_client(function(client)
        paid[client:CharacterID()] = true
        eq.delete_data(rift.key_active(client:CharacterID()))
        rift.grant_rewards(client, state.tier, clear_time)
        record_clear(client, state.tier)
    end)

    -- Everyone assigned to this rift is paid, not only those in the zone right now: a member who is dead at
    -- bind, camped or linkdead collects on their next zone-in (plugins/raid_portal.pl RiftClaim, from
    -- global_player.pl EVENT_ENTERZONE). A member who said "close" was removed from the instance and isn't paid.
    local instance_id = eq.get_zone_instance_id()
    for _, char_id in ipairs(eq.get_characters_in_instance(instance_id) or {}) do
        if not paid[char_id] then
            eq.delete_data(rift.key_active(char_id))
        end
        -- Only members who entered this rift at least once (global_player.pl EVENT_ENTERZONE marks them)
        if not paid[char_id] and eq.get_data("inst_entered_" .. instance_id .. "_" .. char_id) ~= "" then
            rift.add_pending(char_id, state.tier, clear_time, instance_id)
            -- online elsewhere: global_player.pl EVENT_SIGNAL 4242 claims it now (offline: next login)
            eq.cross_zone_signal_client_by_char_id(char_id, 4242)
        end
    end

    eq.spawn2(rift.NPC.PORTAL, 0, 0, x + 5, y + 5, z, h)
    rift.announce(15, "A rift portal leading back to The Void has opened!")
    state.is_over = true
    state.portal_loc = { x + 5, y + 5, z, h }
    save_state()
end

function rift.fail()
    state.is_active = false
    state.is_over = true
    rift.log("fail", string.format("progress %d%% guardian %s", rift.percent(), state.boss_spawned and "up" or "no"))
    rift.announce(13, string.format("The Rift's energy dissipates... You failed to complete the Rift in time. (Reached %d%%)", rift.percent()))

    -- Portal so nobody is stuck waiting for the instance to expire
    local client = first_client()
    if client then
        state.portal_loc = { client:GetX() + 5, client:GetY() + 5, client:GetZ(), client:GetHeading() }
        eq.spawn2(rift.NPC.PORTAL, 0, 0, state.portal_loc[1], state.portal_loc[2], state.portal_loc[3], state.portal_loc[4])
        rift.announce(15, "A rift portal leading back to The Void has opened!")
    end
    save_state()
end

-- Called once per player in the instance on a clear. Pays alternate currency
-- so players can bank it and buy several rolled items at once from the vendor.
-- Event zone settings (rift_config zone_events) for a zone, default the current one
function rift.zone_event(zone)
    return (cfg.zone_events or {})[zone or eq.get_zone_short_name()]
end

-- false only for an event zone outside its season (month-day range, may wrap the new year)
function rift.in_season(zone)
    local ev = rift.zone_event(zone)
    if not ev or not ev.season then return true end
    local today, a, b = os.date("%m-%d"), ev.season.from, ev.season.to
    if a <= b then return today >= a and today <= b end
    return today >= a or today <= b
end

-- Reward multiplier for clears in the current zone (event zones), 1 elsewhere
function rift.reward_mult()
    local ev = rift.zone_event()
    return (ev and ev.reward_mult) or 1
end

function rift.reward_amount(tier, clear_time)
    local r = rift.REWARD
    local amount = r.BASE + r.PER_TIER * tier
    if clear_time < r.SPEED_SECONDS then
        amount = amount + math.floor(amount * r.SPEED_BONUS / 100)
    end
    return amount * rift.reward_mult()
end

-- Chronal Fortune's tribute tier if it's active for this player in this rift, else 0.
-- Bucket: "<instance id>|<tribute id>:<tier>,..."
local function fortune_tier(client)
    local value = client:GetBucket("chronal_tributes") or ""
    local instance, list = value:match("^(%d+)|(.*)$")
    if tonumber(instance) ~= eq.get_zone_instance_id() then
        return 0
    end
    for id, t in list:gmatch("(%d+):(%d+)") do
        if tonumber(id) == rift.REWARD.FORTUNE_TRIBUTE_ID then
            return tonumber(t)
        end
    end
    return 0
end

function rift.grant_rewards(client, tier, clear_time)
    local r = rift.REWARD
    local amount = rift.reward_amount(tier, clear_time)
    local fortune = fortune_tier(client) * r.FORTUNE_PCT_PER_TIER
    if fortune > 0 then
        local extra = math.floor(amount * fortune / 100)
        amount = amount + extra
        client:Message(15, string.format("Chronal Fortune adds %d%% (%d) to your shards.", fortune, extra))
    end
    local fortune_potion = (eq.get_data("htl_fortune_" .. client:CharacterID()) or "") ~= ""
    if fortune_potion then
        local extra = math.floor(amount * rift.FORTUNE_PCT / 100)
        amount = amount + extra
        client:Message(15, string.format("Your Potion of Chronal Fortune adds %d%% (%d) to your shards.", rift.FORTUNE_PCT, extra))
    end
    client:AddAlternateCurrencyValue(r.CURRENCY_ID, amount)
    client:Message(15, string.format("You receive %d %s. (Total: %d)",
        amount, r.CURRENCY_NAME, client:GetAlternateCurrencyValue(r.CURRENCY_ID)))

    -- Platinum: running rifts leaves no time for farming coin
    local platinum = r.PLATINUM_PER_TIER * tier * rift.reward_mult()
    if fortune_potion then platinum = math.floor(platinum * (100 + rift.FORTUNE_PCT) / 100) end
    if rift.reward_mult() > 1 then
        client:Message(15, string.format("Event rift: rewards x%d!", rift.reward_mult()))
    end
    if platinum > 0 then
        client:AddMoneyToPP(0, 0, 0, platinum, true)
        client:Message(15, string.format("You receive %d platinum.", platinum))
    end
end

-- A clear owed to a member who wasn't in the zone. One entry per clear in gr_pending_<char id> (no expiry),
-- ";"-separated: tier,shards,platinum,instance,fortune id,fortune % per tier,max tier,announce every,
-- currency id,deepest bucket. Chronal Fortune is applied at claim time, from the character's own bucket.
function rift.add_pending(char_id, tier, clear_time, instance_id)
    local r = rift.REWARD
    local entry = table.concat({
        tier, rift.reward_amount(tier, clear_time), r.PLATINUM_PER_TIER * tier * rift.reward_mult(), instance_id,
        r.FORTUNE_TRIBUTE_ID, r.FORTUNE_PCT_PER_TIER, rift.MAX_TIER, cfg.announce_every or 0,
        r.CURRENCY_ID, cfg.gear_unlock_bucket,
    }, ",")
    local key = "gr_pending_" .. char_id
    local old = eq.get_data(key)
    eq.set_data(key, (old ~= nil and old ~= "") and (old .. ";" .. entry) or entry)
end

function rift.send_to_hub(client)
    client:Message(15, "Stepping through the rift, you return to The Void...")
    client:MovePC(rift.HUB_ZONE_ID, rift.HUB_X, rift.HUB_Y, rift.HUB_Z, rift.HUB_H)
end

-- After a "close": if no character is assigned to the instance any more, end it now. Its zone then
-- shuts down about 20 seconds later instead of waiting out the 10-minute empty-zone timer, which
-- frees the zone process for someone else.
function rift.end_instance_if_unheld(instance_id)
    if not instance_id or instance_id == 0 then return end
    local held = eq.get_characters_in_instance(instance_id)
    if held == nil or #held == 0 then
        eq.update_instance_timer(instance_id, 1)
    end
end

return rift
