-- ============================================================================
-- LAST STAND: the champion (npc_types 1210010, name Last_Stand_Champion)
-- Deploy to: quests/global/Last_Stand_Champion.lua
-- The Rift Guardian's mechanics (Rift_Guardian.lua) for Last Stand: one of 1 energy-wave pulses,
-- 2 two raiders at 50%, 3 hate-wipe phase shift, 4 burns feed it; the enrage timer; 50% roll a champion
-- affix. No rift completion: the stand's own wave logic counts its death.
-- ============================================================================

local ls = require("laststand_core")
local affixes = require("champion_affixes")
local cfg = require("rift_config").guardian

local BURN = cfg.burn
local RAIDER_MELEE = 1210020
local EXCLUDE = { Splitter = true, Summoner = true, Warded = true }  -- Warded out 2026-12-11: its 10% ward can't be broken at high HP

local function is_burn(spell_id)
    local spell = eq.get_spell(spell_id)
    return spell and spell:GoodEffect() ~= 0 and spell:BuffDuration() > 0
end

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

local function tell_zone(color, msg)
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid then c:Message(color, msg) end
    end
end

function event_spawn(e)
    local npc = e.self
    if not ls.in_arena() then return end
    local tier = ls.setup_npc(npc, true)
    if not tier then return end

    local mechanic = math.random(1, 4)
    npc:SetEntityVariable("boss_mechanic", tostring(mechanic))
    npc:SetEntityVariable("pulse_count", "0")
    eq.set_timer("boss_pulse", mechanic == 1 and (cfg.energy_wave_ms or cfg.pulse_ms) or cfg.pulse_ms)
    if mechanic == 4 then eq.set_timer("burn_scan", BURN.scan_ms) end

    affixes.try_initialize(npc, { chance = cfg.affix_chance, hp_mult = 1, exclude = EXCLUDE,
                                  title = "Champion", count = math.min(affixes.count_for_tier(tier), 3) })  -- at most 3 (2026-12-11)
end

function event_combat(e)
    if e.joined and not e.self:EntityVariableExists("enrage_started") then
        e.self:SetEntityVariable("enrage_started", "1")
        eq.set_timer("enrage_timer", cfg.enrage_ms)
        if e.self:GetEntityVariable("boss_mechanic") == "4" then
            tell_zone(13, string.format("%s hungers for your fury. Every burn you fire makes it stronger!", e.self:GetCleanName()))
        end
    end
end

function event_timer(e)
    local npc = e.self
    if string.sub(e.timer, 1, 6) == "affix_" then
        affixes.on_timer(e)
        return
    end

    if e.timer == "enrage_timer" then
        eq.stop_timer("enrage_timer")
        tell_zone(13, string.format("%s ENRAGES! Its power reaches critical levels!", npc:GetCleanName()))
        npc:SpellFinished(cfg.spells.enrage, npc)

    elseif e.timer == "burn_scan" then
        burn_scan(npc)

    elseif e.timer == "boss_pulse" and npc:IsEngaged() then
        local mechanic = tonumber(npc:GetEntityVariable("boss_mechanic")) or 1
        local pulses = (tonumber(npc:GetEntityVariable("pulse_count")) or 0) + 1
        npc:SetEntityVariable("pulse_count", tostring(pulses))

        if mechanic == 1 then
            npc:Emote(" unleashes a devastating wave of energy!")
            npc:SpellFinished(cfg.spells.energy_wave, npc)

        elseif mechanic == 2 then
            if npc:GetHPRatio() < 50 and not npc:EntityVariableExists("adds_spawned") then
                npc:SetEntityVariable("adds_spawned", "1")
                tell_zone(13, string.format("%s calls raiders to its aid!", npc:GetCleanName()))
                -- Raiders join the wave (Last_Stand_Raider.lua registers and scales them)
                for _, dx in ipairs({ 10, -10 }) do
                    local add = eq.spawn2(RAIDER_MELEE, 0, 0, npc:GetX() + dx, npc:GetY(), npc:GetZ(), 0)
                    if add and add.valid then ls.after_spawn(add:CastToNPC()) end
                end
            end

        elseif mechanic == 3 then
            if pulses % cfg.hate_wipe_every == 0 then
                npc:Emote(" phases out of time and forgets its attackers!")
                npc:WipeHateList()
            end
        end
    end
end

function event_damage_taken(e)
    return affixes.on_damage(e)
end

function event_damage_given(e)
    affixes.on_damage_given(e)
end

function event_death(e)
    affixes.on_death(e.self)
    for ent in e.self:GetHateListClients().entries do
        if ent.ent.valid then
            ent.ent:DeleteEntityVariable("burn_watch")
            ent.ent:DeleteEntityVariable("burn_log")
        end
    end
end
