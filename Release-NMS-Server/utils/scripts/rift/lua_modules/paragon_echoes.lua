-- ============================================================================
-- PARAGON ECHOES (paragon_echoes.lua)
-- Deploy to: lua_modules/paragon_echoes.lua   Settings: paragon_echoes_config.lua
--
-- Called from C++ (NPC::Death -> NmsParagonEchoOnKill -> on_kill) only when the killing blow came from the
-- character, its pet or its echo, the mob was not grey, and the character owns at least one echo line rank.
-- Spawning, stat copy, gear and cleanup are in zone/nms_paragon.cpp.
-- ============================================================================
local M = {}

local last_spawn = {}  -- [char_id .. ":" .. class_id] = os.time()

local function cfg()
    return require("paragon_echoes_config")
end

local function pick_model(c, line)
    local m = line.models[math.random(#line.models)]
    local race, tex = m, -1
    if type(m) == "table" then race, tex = m[1], m[2] or -1 end
    return race, tex, (c.model_scale and c.model_scale[race]) or 1.0
end

function M.on_kill(client, killer, npc)
    local c = cfg()
    if not c.enabled or not client.valid then return end
    if client:Admin() < (c.gm_status or 0) then return end
    if c.blocked_zones[eq.get_zone_short_name()] then return end

    if not c.echo_kills_roll and killer.valid and killer:GetEntityVariable("paragon_echo") ~= "" then
        return
    end

    local total = client:CountParagonEchoes(0)
    for _, line in ipairs(c.lines) do
        if total >= c.max_echoes_total then return end
        if client:CountZoneParagonEchoes() >= c.max_echoes_per_zone then return end

        local slots = client:GetParagonEchoSlots(line.class_id)  -- 0 unless the character has this class and line
        if slots > 0 and client:CountParagonEchoes(line.class_id) < slots then
            local chance = c.proc_chance_pct
            if c.proc_chance_by_rank and c.proc_chance_by_rank[slots] then chance = c.proc_chance_by_rank[slots] end

            local key = client:CharacterID() .. ":" .. line.class_id
            local ready = (c.spawn_cooldown_sec or 0) <= 0 or os.time() - (last_spawn[key] or 0) >= c.spawn_cooldown_sec

            if ready and math.random(100) <= chance then
                local race, tex, scale = pick_model(c, line)
                local name = string.format(c.name_format, client:GetCleanName())
                if client:SpawnParagonEcho(line.class_id, race, tex, scale, name, c.spawn_message) then
                    last_spawn[key] = os.time()
                    total = total + 1
                end
            end
        end
    end
end

-- For GM testing: #lua or a quest can call require("paragon_echoes").dismiss(client)
function M.dismiss(client)
    if client and client.valid then client:DismissParagonEchoes() end
end

return M
