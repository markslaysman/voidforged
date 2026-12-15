-- ============================================================================
-- LAST STAND: wave mobs (npc_types 1210020-1210024, name Last_Stand_Raider)
-- Deploy to: quests/global/Last_Stand_Raider.lua
-- The rift archetypes' behaviour (Rift_Anachronism.lua) for Last Stand: look + tier scaling, champion
-- affixes (15%, Executioners always), and the Defender's heals and shields. No rift progress.
-- Summoner and Splitter are left out: their adds/copies would come in outside the wave's scaling.
-- ============================================================================

local ls = require("laststand_core")
local affixes = require("champion_affixes")
local DEF = require("rift_config").defender

local MELEE, CASTER, ELITE, DEFENDER = 1210020, 1210021, 1210023, 1210024

-- Evoker nukes, as in Rift_Anachronism.lua: the caster's spell list (700060) has no nukes; it casts
-- one of these at its top hate target every 12 seconds instead.
local EVOKER_NUKES = { 3332, 3333, 1636, 2884, 3331, 3335, 3191, 3339 }
local EVOKER_NUKE_MS = 12000
local EXCLUDE = { Summoner = true, Splitter = true }

-- Last Stand wave archetypes near the Defender that it may heal or shield
local function is_ally(mob)
    if not mob.valid or not mob:IsNPC() or mob:IsPet() then return false end
    local id = mob:GetNPCTypeID()
    return id >= MELEE and id <= DEFENDER
end

local function allies_near(npc, range)
    local list = {}
    for mob in npc:GetCloseMobList(range).entries do
        if is_ally(mob) and mob:GetHP() > 0 and npc:CalculateDistance(mob) <= range then
            table.insert(list, mob)
        end
    end
    return list
end

local function defender_heal(npc)
    if not npc:IsEngaged() or npc:IsCasting() then return end
    local best, best_ratio = nil, DEF.heal_below
    for _, mob in ipairs(allies_near(npc, DEF.heal_range)) do
        local ratio = mob:GetHPRatio()
        if ratio < best_ratio then best, best_ratio = mob, ratio end
    end
    if npc:GetHPRatio() < best_ratio then best = npc end
    if best == nil then return end
    npc:SetEntityVariable("defender_heal_target", tostring(best:GetID()))
    npc:CastSpell(DEF.heal_spell, best:GetID(), 0, DEF.heal_cast_ms, 0)
end

local function defender_shield(npc)
    if not npc:IsEngaged() or npc:GetShieldTargetID() ~= 0 then return end
    local best, best_ratio = nil, 101
    for _, mob in ipairs(allies_near(npc, DEF.shield_range)) do
        if mob:GetID() ~= npc:GetID() and mob:GetShielderID() == 0 and mob:GetShieldTargetID() == 0 then
            local ratio = mob:GetHPRatio() - (mob:IsEngaged() and 100 or 0)
            if ratio < best_ratio then best, best_ratio = mob, ratio end
        end
    end
    if best then
        npc:ShieldAbility(best:GetID(), DEF.shield_range, DEF.shield_duration, DEF.shield_mitigation, DEF.shielder_mitigation)
    end
end

function event_spawn(e)
    local npc = e.self
    if not ls.in_arena() then return end
    local tier = ls.setup_npc(npc, false)
    if not tier then return end

    -- Cap (HTL report 2026-12-13): wave mobs were rolling up to 8 affixes at tier 750
    local count = math.min(affixes.count_for_tier(tier), npc:GetNPCTypeID() == ELITE and 4 or 3)
    if npc:GetNPCTypeID() == ELITE then
        affixes.try_initialize(npc, { chance = 100, hp_mult = 1, title = false, count = count, exclude = EXCLUDE, tier = tier })
    else
        affixes.try_initialize(npc, { count = count, exclude = EXCLUDE, tier = tier })
    end

    if npc:GetNPCTypeID() == CASTER then
        eq.set_timer("evoker_nuke", math.random(3000, EVOKER_NUKE_MS))
    end

    if npc:GetNPCTypeID() == DEFENDER then
        eq.set_timer("defender_heal", DEF.heal_ms)
        eq.set_timer("defender_shield", math.floor(DEF.shield_ms / 4))
    end
end

function event_cast(e)
    local npc = e.self
    if npc:GetNPCTypeID() ~= DEFENDER or e.spell:ID() ~= DEF.heal_spell then return end
    local id = tonumber(npc:GetEntityVariable("defender_heal_target")) or 0
    local target = eq.get_entity_list():GetMobID(id)
    if target.valid and target:GetHP() > 0 then
        target:HealDamage(math.floor(target:GetMaxHP() * DEF.heal_pct / 100), npc)
    end
end

function event_timer(e)
    if e.timer == "evoker_nuke" then
        eq.set_timer("evoker_nuke", EVOKER_NUKE_MS)
        local top = e.self:IsEngaged() and e.self:GetHateTop()
        if top and top.valid and not e.self:IsCasting() then
            e.self:CastSpell(EVOKER_NUKES[math.random(#EVOKER_NUKES)], top:GetID())
        end
        return
    elseif e.timer == "defender_heal" then
        defender_heal(e.self)
        return
    elseif e.timer == "defender_shield" then
        if e.self:IsEngaged() then
            defender_shield(e.self)
            eq.set_timer("defender_shield", DEF.shield_ms)
        else
            eq.set_timer("defender_shield", math.floor(DEF.shield_ms / 4))
        end
        return
    end
    affixes.on_timer(e)
end

function event_damage_taken(e)
    return affixes.on_damage(e)
end

function event_damage_given(e)
    affixes.on_damage_given(e)
end

function event_death(e)
    affixes.on_death(e.self)
end
