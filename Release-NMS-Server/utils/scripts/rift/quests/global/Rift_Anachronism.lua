-- ============================================================================
-- RIFT ARCHETYPE MORPH ENGINE (rift_archetypes.lua)
-- Deploy to: quests/global/Rift_Anachronism.lua   (npc_types.name Rift_Anachronism, IDs 1200020-1200024)
--
-- All five archetype npc_types share the DB name "Rift_Anachronism" so this
-- one script serves them all in any rift zone.
-- Archetypes should carry no loot so their corpses vanish immediately
-- (rule NPC:EmptyNPCCorpseDecayTimeMS = 0).
-- ============================================================================

local rift = require("rift_core")
local affixes = require("champion_affixes")
local DEF = require("rift_config").defender
local nemesis = require("nemesis")
local NEMESIS_TYPE = require("nemesis_config").npc_type

-- Every spawn takes a random look from the creatures native to this zone (plus the client's global
-- models). The client only draws models loaded for the current zone; anything else shows as the
-- default model, so the pool is per zone.
local APPEARANCES = require("rift_appearances")

local function zone_pool()
    local zone = eq.get_zone_short_name()
    local skip = (APPEARANCES.zone_skip_races or {})[zone] or {}
    local pool = {}
    for _, entry in ipairs(APPEARANCES.zones[zone] or {}) do
        if not skip[entry.race] then table.insert(pool, entry) end
    end
    -- Themed zones (theme_only) use only their own looks, never the global pool
    if not (APPEARANCES.theme_only or {})[zone] then
        for _, entry in ipairs(APPEARANCES.global) do
            if not skip[entry.race] then table.insert(pool, entry) end
        end
    end

    -- Tight (size-capped) zones also leave out models too tall at any size
    if APPEARANCES.size_cap[eq.get_zone_short_name()] then
        local fits = {}
        for _, entry in ipairs(pool) do
            if not (APPEARANCES.cap_skip_races or {})[entry.race] then table.insert(fits, entry) end
        end
        pool = fits
    end
    return pool
end

local ARCHETYPE_SUFFIX = {
    [rift.NPC.MELEE]   = "Vanguard",
    [rift.NPC.CASTER]  = "Evoker",
    [rift.NPC.DISRUPT] = "Dominator",
    [rift.NPC.ELITE]   = "Executioner",
    [rift.NPC.DEFENDER] = "Defender",
}

-- Rift archetypes near the Defender that it may heal or shield (never players' pets or other NPCs)
local function is_ally(mob)
    if not mob.valid or not mob:IsNPC() or mob:IsPet() then return false end
    local id = mob:GetNPCTypeID()
    return ARCHETYPE_SUFFIX[id] ~= nil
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
            -- prefer an ally that is fighting, then the most hurt
            local ratio = mob:GetHPRatio() - (mob:IsEngaged() and 100 or 0)
            if ratio < best_ratio then best, best_ratio = mob, ratio end
        end
    end
    if best then
        npc:ShieldAbility(best:GetID(), DEF.shield_range, DEF.shield_duration, DEF.shield_mitigation, DEF.shielder_mitigation)
    end
end

-- Evoker nukes (2026-12-07): its spell list (700060, a rift-only copy of the Default Wizard
-- List) has no nukes; it casts one of these at its top hate target every 12 seconds instead.
local EVOKER_NUKES = { 3332, 3333, 1636, 2884, 3331, 3335, 3191, 3339 }
local EVOKER_NUKE_MS = 12000

function event_spawn(e)
    local npc = e.self
    if not rift.in_rift() then return end

    -- The Nemesis body (nemesis_config npc_type): spawned by nemesis.spawn, or restored by the zone's saved state
    if npc:GetNPCTypeID() == NEMESIS_TYPE then
        local ok, id = pcall(nemesis.body_id, npc)
        if ok and id then
            ApplyRandomAppearance(npc)
            local done, err = pcall(nemesis.init, npc, id)
            if not done then
                pcall(eq.debug, "[Nemesis] init failed: " .. tostring(err))
                eq.set_timer("rift_depop", 100)
            end
        else
            eq.set_timer("rift_depop", 100)
        end
        return
    end

    -- A mob restored by the zone's saved state mid-escape lost its timer: it's an ordinary mob again
    npc:DeleteEntityVariable("nemesis_escaping")

    -- Respawns after the Guardian is up remove themselves
    if rift.spawn_blocked() then
        eq.set_timer("rift_depop", 100)
        return
    end

    local is_elite = (npc:GetNPCTypeID() == rift.NPC.ELITE)

    -- 1. Dynamic appearance
    ApplyRandomAppearance(npc)

    -- 2. Tier stat scaling (elites use the faster boss curve)
    rift.apply_tier_scaling(npc, rift.get_tier(), is_elite)

    -- 3. Executioners always roll affixes (their name already says Executioner, so no title and no
    --    extra HP); 15% of other archetypes become champions. Summoned adds and copies never do.
    if is_elite then
        affixes.try_initialize(npc, { chance = 100, hp_mult = 1, title = false })
    else
        affixes.try_initialize(npc)
    end

    if npc:GetNPCTypeID() == rift.NPC.CASTER then
        eq.set_timer("evoker_nuke", math.random(3000, EVOKER_NUKE_MS))
    end

    if npc:GetNPCTypeID() == rift.NPC.DEFENDER then
        eq.set_timer("defender_heal", DEF.heal_ms)
        eq.set_timer("defender_shield", math.floor(DEF.shield_ms / 4))
    end
end

-- The Defender's heal lands when its cast finishes; the spell's own small heal is just the look
function event_cast(e)
    local npc = e.self
    if npc:GetNPCTypeID() ~= rift.NPC.DEFENDER or e.spell:ID() ~= DEF.heal_spell then return end
    local id = tonumber(npc:GetEntityVariable("defender_heal_target")) or 0
    local target = eq.get_entity_list():GetMobID(id)
    if target.valid and target:GetHP() > 0 then
        target:HealDamage(math.floor(target:GetMaxHP() * DEF.heal_pct / 100), npc)
    end
end

function event_timer(e)
    if e.timer == "rift_depop" then
        eq.stop_timer(e.timer)
        e.self:Depop(false)
        return
    elseif e.timer == "evoker_nuke" then
        eq.set_timer("evoker_nuke", EVOKER_NUKE_MS)
        local top = e.self:IsEngaged() and e.self:GetHateTop()
        if top and top.valid and not e.self:IsCasting() then
            e.self:CastSpell(EVOKER_NUKES[math.random(#EVOKER_NUKES)], top:GetID())
        end
        return
    elseif e.timer == "nemesis_escape" then
        -- A new Nemesis leaves; its spawn point refills as usual
        eq.stop_timer(e.timer)
        e.self:Depop(true)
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

-- Warded absorbs hits and Splitter watches its HP here; the return value overrides the damage
function event_damage_taken(e)
    return affixes.on_damage(e)
end

-- Vampiric heals itself for part of what it deals
function event_damage_given(e)
    affixes.on_damage_given(e)
end

-- SunnyD quest parts: 0.1% per rift mob kill, one of the four at random (added to the corpse)
local SUNNYD_PARTS = { 810100, 810101, 810102, 810103 }
local SUNNYD_CHANCE = 0      -- 1 in N; 0 = OFF (SunnyD on hold, user 2026-12-12; design value 1000)

function event_death(e)
    affixes.on_death(e.self)
    if SUNNYD_CHANCE > 0 and rift.in_rift() and not affixes.is_summoned(e.self) and math.random(SUNNYD_CHANCE) == 1 then
        e.self:AddItem(SUNNYD_PARTS[math.random(#SUNNYD_PARTS)], 1)
    end
end

-- A rift mob killed a player: maybe a Nemesis is born, or a Nemesis grows (nemesis.lua)
function event_slay(e)
    local ok, err = pcall(nemesis.on_slay, e.self, e.other)
    if not ok then pcall(eq.debug, "[Nemesis] slay failed: " .. tostring(err)) end
end

function event_death_complete(e)
    local npc = e.self
    if not rift.in_rift() then return end

    -- A champion's summoned adds and Splitter copies give no progress, so they can't be farmed
    if affixes.is_summoned(npc) then return end

    -- A Nemesis pays its bounty (and counts as an elite for progress, below)
    if nemesis.is_nemesis(npc) then
        local ok, err = pcall(nemesis.on_death, npc)
        if not ok then pcall(eq.debug, "[Nemesis] death failed: " .. tostring(err)) end
    end

    local amount = rift.PROGRESS.TRASH
    if npc:GetNPCTypeID() == rift.NPC.ELITE or affixes.get(npc) then
        amount = rift.PROGRESS.ELITE
    end

    rift.add_progress(amount, npc:GetX(), npc:GetY(), npc:GetZ(), npc:GetHeading())
end

function ApplyRandomAppearance(npc)
    local pool = zone_pool()
    if #pool == 0 then return end
    local entry = pool[math.random(1, #pool)]

    -- Executioners (elites) stand a third taller than their kind so they're easy to spot. Tight zones
    -- cap everything: regulars at 3/4 of the cap, Executioners at 9/10, leaving the top for the Guardian
    local cap  = APPEARANCES.size_cap[eq.get_zone_short_name()]
    local size = entry.size
    if npc:GetNPCTypeID() == NEMESIS_TYPE then
        size = math.min(math.floor(size * 1.5 + 0.5), cap and math.floor(cap * 0.95) or 18)
    elseif npc:GetNPCTypeID() == rift.NPC.ELITE then
        size = math.min(math.floor(size * 1.33 + 0.5), cap and math.floor(cap * 0.9) or 16)
    elseif cap then
        size = math.min(size, math.floor(cap * 0.75))
    end

    npc:SendIllusionPacket({
        race        = entry.race,
        gender      = entry.gender,
        texture     = entry.texture,
        helmtexture = entry.helmtexture,
        size        = size,
    })

    -- The look's real creature type (Undead, Animal...) so body-type-limited spells work on it
    if entry.bodytype then
        npc:SetBodyType(entry.bodytype, true)
    end

    local suffix = ARCHETYPE_SUFFIX[npc:GetNPCTypeID()]
    if suffix then
        npc:TempName((string.gsub(entry.name .. " " .. suffix, " ", "_")))
    end
end
