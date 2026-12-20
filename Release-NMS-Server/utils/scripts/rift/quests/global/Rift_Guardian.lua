-- ============================================================================
-- RIFT GUARDIAN CONTROLLER (rift_guardian.lua)
-- Deploy to: quests/global/Rift_Guardian.lua   (npc_types.name Rift_Guardian, ID rift.NPC.GUARDIAN)
-- ============================================================================

local rift = require("rift_core")
local affixes = require("champion_affixes")

-- Anachronisms: echoes of the zone's own bosses, torn from another point in time. Only models
-- loaded for this zone render (others show as the default model), so the pool is per zone.
local APPEARANCES = require("rift_appearances")

-- The zone's named bosses; if it has none, its biggest native creature
local function pick_model()
    local zone = eq.get_zone_short_name()
    local bosses = APPEARANCES.bosses[zone] or {}
    -- Tight (size-capped) zones leave out models too tall at any size, as champions do (2026-12-17: the
    -- Lord Nagafen dragon look in soldungb stood above the tunnels and could not be fought)
    if APPEARANCES.size_cap[zone] then
        local fits = {}
        for _, entry in ipairs(bosses) do
            if not (APPEARANCES.cap_skip_races or {})[entry.race] then table.insert(fits, entry) end
        end
        bosses = fits
    end
    if #bosses > 0 then
        return bosses[math.random(1, #bosses)]
    end

    local biggest = nil
    for _, entry in ipairs(APPEARANCES.zones[zone] or {}) do
        if not biggest or entry.size > biggest.size then biggest = entry end
    end
    return biggest
end

-- Timers and spells are set in rift_config.lua
local cfg = require("rift_config").guardian

local ENRAGE_MS         = cfg.enrage_ms
local PULSE_MS          = cfg.pulse_ms
local HATE_WIPE_EVERY   = cfg.hate_wipe_every   -- mechanic 3 fires every Nth pulse

local BURN = cfg.burn

local SPELL = {
    ENRAGE      = cfg.spells.enrage,
    ENERGY_WAVE = cfg.spells.energy_wave,
}

-- Mechanic 4: a buff from a discipline or activated AA counts as a burn (not nukes or instant heals)
local function is_burn(spell_id)
    local spell = eq.get_spell(spell_id)
    return spell and spell:GoodEffect() ~= 0 and spell:BuffDuration() > 0
end

-- Stacks are a list of expiry times; damage moves by the ratio between the old and new count, so it
-- stays on top of whatever else changed it (tier scaling, the Enraged affix)
local function set_burn_stacks(npc, expiries)
    local old = tonumber(npc:GetEntityVariable("burn_stacks")) or 0
    local new = #expiries
    npc:SetEntityVariable("burn_expiry", table.concat(expiries, ","))
    if new == old then return end
    local ratio = (100 + new * BURN.stack_pct) / (100 + old * BURN.stack_pct)
    npc:ModifyNPCStat("min_hit", tostring(math.floor(npc:GetMinDMG() * ratio)))
    npc:ModifyNPCStat("max_hit", tostring(math.floor(npc:GetMaxDMG() * ratio)))
    npc:SetEntityVariable("burn_stacks", tostring(new))
end

local function burn_scan(npc)
    local now = os.time()
    local expiries = {}
    for t in string.gmatch(npc:GetEntityVariable("burn_expiry"), "%d+") do
        if tonumber(t) > now then table.insert(expiries, tonumber(t)) end
    end

    local gained = 0
    for ent in npc:GetHateListClients(BURN.range).entries do
        local client = ent.ent
        if client.valid then
            -- the server logs this player's disciplines and AAs while burn_watch is set (spells.cpp)
            client:SetEntityVariable("burn_watch", "1")
            for id in string.gmatch(client:GetEntityVariable("burn_log"), "%d+") do
                if is_burn(tonumber(id)) and #expiries < BURN.max_stacks then
                    table.insert(expiries, now + math.floor(BURN.stack_ms / 1000))
                    gained = gained + 1
                end
            end
            client:SetEntityVariable("burn_log", "")
        end
    end

    set_burn_stacks(npc, expiries)
    if gained > 0 then
        npc:Emote(string.format(" feeds on your fury and grows stronger! (%d)", #expiries))
    end
end

local CLEAR_MS, CLEAR_BATCH = 250, 8 -- ~32 leftover mobs removed per second

function event_spawn(e)
    local npc = e.self

    local model = pick_model()
    if model then
        npc:SendIllusionPacket({
            race        = model.race,
            gender      = model.gender,
            texture     = model.texture,
            helmtexture = model.helmtexture,
            size        = APPEARANCES.size_cap[eq.get_zone_short_name()] or math.max(model.size, 12),
        })
        -- Player-race looks (e.g. Clugg the ogre) draw armor per slot, not from the illusion's
        -- texture, so send each armor piece or the boss shows up naked.
        local PLAYER_RACES = { [1]=1,[2]=1,[3]=1,[4]=1,[5]=1,[6]=1,[7]=1,[8]=1,[9]=1,[10]=1,[11]=1,[12]=1,
                               [128]=1,[130]=1,[330]=1,[522]=1 }
        if PLAYER_RACES[model.race] then
            npc:WearChange(0, model.helmtexture or 0, model.tint or 0) -- tint = 0xRRGGBB (Clugg: Secret_Santa red)
            for slot = 1, 6 do -- chest, arms, wrists, hands, legs, feet
                npc:WearChange(slot, model.texture or 0, model.tint or 0)
            end
        end
        local name = model.exact_name and model.name or ("Anachronism of " .. model.name)
        npc:TempName((string.gsub(name, " ", "_")))
        if model.bodytype then
            npc:SetBodyType(model.bodytype, true)
        end
    end

    local top = require("rift_config")
    rift.apply_tier_scaling(npc, rift.get_tier(), true, top.high_tier_hp and top.high_tier_hp.guardian,
        top.high_tier_dmg and top.high_tier_dmg.guardian)

    -- 1 = PBAOE pulses, 2 = adds at 50%, 3 = hate-wipe phase shift, 4 = burns feed the boss
    local mechanic = math.random(1, 4)
    npc:SetEntityVariable("boss_mechanic", tostring(mechanic))
    npc:SetEntityVariable("pulse_count", "0")

    eq.set_timer("boss_pulse", mechanic == 1 and (cfg.energy_wave_ms or PULSE_MS) or PULSE_MS)
    eq.set_timer("rift_clear", CLEAR_MS) -- leftover trash goes a batch at a time (rift.clear_step)
    if mechanic == 4 then
        eq.set_timer("burn_scan", BURN.scan_ms)
    end

    -- Some Guardians also roll a champion affix on top of their mechanic (no extra HP, never Splitter)
    affixes.try_initialize(npc, { chance = cfg.affix_chance, hp_mult = 1, exclude = cfg.affix_exclude, count = cfg.affix_count,
                                  title = "Guardian" })
end

-- Enrage clock starts on first engage, not on spawn
function event_combat(e)
    if e.joined and not e.self:EntityVariableExists("enrage_started") then
        e.self:SetEntityVariable("enrage_started", "1")
        e.self:SetEntityVariable("log_engaged", tostring(os.time()))
        rift.log("guardian_engage", string.format("hp %d min_hit %d max_hit %d spellscale %d mechanic %s",
            e.self:GetMaxHP(), e.self:GetMinDMG(), e.self:GetMaxDMG(), math.floor(e.self:GetSpellScale()),
            e.self:GetEntityVariable("boss_mechanic")))
        eq.set_timer("enrage_timer", ENRAGE_MS)
        if e.self:GetEntityVariable("boss_mechanic") == "4" then
            rift.announce(13, string.format("%s hungers for your fury. Every burn you fire makes it stronger!",
                e.self:GetCleanName()))
        end
    end
end

function event_timer(e)
    local npc = e.self

    if string.sub(e.timer, 1, 6) == "affix_" then
        affixes.on_timer(e)
        return
    end

    if e.timer == "rift_clear" then
        if rift.clear_step(CLEAR_BATCH) then eq.stop_timer("rift_clear") end
        return
    end

    if e.timer == "enrage_timer" then
        eq.stop_timer("enrage_timer")
        rift.announce(13, string.format("%s ENRAGES! Its power reaches critical levels!", npc:GetCleanName()))
        npc:SpellFinished(SPELL.ENRAGE, npc)

    elseif e.timer == "burn_scan" then
        burn_scan(npc)

    elseif e.timer == "boss_pulse" and npc:IsEngaged() then
        local mechanic = tonumber(npc:GetEntityVariable("boss_mechanic")) or 1
        local pulses = (tonumber(npc:GetEntityVariable("pulse_count")) or 0) + 1
        npc:SetEntityVariable("pulse_count", tostring(pulses))

        if mechanic == 1 then
            npc:Emote(" unleashes a devastating wave of energy!")
            npc:SpellFinished(SPELL.ENERGY_WAVE, npc)

        elseif mechanic == 2 then
            if npc:GetHPRatio() < 50 and not npc:EntityVariableExists("adds_spawned") then
                npc:SetEntityVariable("adds_spawned", "1")
                rift.announce(13, string.format("%s summons guardians to its aid!", npc:GetCleanName()))
                rift.spawn_minion(rift.NPC.MELEE, npc:GetX() + 10, npc:GetY(), npc:GetZ(), 0)
                rift.spawn_minion(rift.NPC.MELEE, npc:GetX() - 10, npc:GetY(), npc:GetZ(), 0)
            end

        elseif mechanic == 3 then
            if pulses % HATE_WIPE_EVERY == 0 then
                npc:Emote(" phases out of time and forgets its attackers!")
                npc:WipeHateList()
            end
        end
    end
end

-- Warded and the other affixes that react to hits; the return value overrides the damage
function event_damage_taken(e)
    return affixes.on_damage(e)
end

-- Vampiric heals itself for part of what it deals
function event_damage_given(e)
    affixes.on_damage_given(e)
end

function event_death(e)
    local engaged = tonumber(e.self:GetEntityVariable("log_engaged"))
    rift.log("guardian_death", string.format("fight %d", engaged and (os.time() - engaged) or -1))
    affixes.on_death(e.self)
    for ent in e.self:GetHateListClients().entries do
        if ent.ent.valid then
            ent.ent:DeleteEntityVariable("burn_watch")
            ent.ent:DeleteEntityVariable("burn_log")
        end
    end
end

function event_death_complete(e)
    local npc = e.self
    rift.complete(npc:GetX(), npc:GetY(), npc:GetZ(), npc:GetHeading())
end
