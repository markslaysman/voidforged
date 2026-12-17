-- ============================================================================
-- Herald of Events (npc_types 1210100), The Void: event hub for Siege of Sebilis and Exodus
-- Deploy to: quests/thevoida/1210100.lua
-- Starts a siege of Sebilis for the hailer's party and sends players back into a running one.
-- Exodus (rift/exodus) lives in lua_modules/exodus_hub.lua; this script hands it its words, the greeting box and
-- the claim on hail. Loaded with pcall: without the Exodus files the Herald runs Seb alone.
-- ============================================================================

local seb = require("seb_core")
local cfg = seb.cfg
local exo_ok, exhub = pcall(require, "exodus_hub")
if not exo_ok then exhub = nil end

local function link(text) return "[" .. eq.say_link(text, true, text) .. "]" end

local function active_instance(client)
    local inst = tonumber(eq.get_data(seb.key_active(client:CharacterID())))
    if inst and eq.get_data(seb.key_run(inst)) ~= "" then return inst end
    return nil
end

local function may_begin(client)
    if client:IsRaidGrouped() then
        local raid = client:GetRaid()
        if raid.valid and not raid:IsLeader(client) then return false end
    elseif client:IsGrouped() then
        local group = client:GetGroup()
        if group.valid and not group:IsLeader(client) then return false end
    end
    return true
end

-- The leader plus raid/group members within party_range of the Herald; members already in a siege stay behind
local function party_of(npc, client)
    local party, skipped, seen = { client }, {}, { [client:CharacterID()] = true }
    local function add(m)
        if not (m and m.valid) or seen[m:CharacterID()] then return end
        seen[m:CharacterID()] = true
        if m:CalculateDistance(npc) > cfg.party_range then return end
        if active_instance(m) then skipped[#skipped + 1] = m:GetCleanName(); return end
        party[#party + 1] = m
    end
    if client:IsRaidGrouped() then
        local raid = client:GetRaid()
        if raid.valid then for i = 0, 71 do add(raid:GetMember(i)) end end
    elseif client:IsGrouped() then
        local group = client:GetGroup()
        if group.valid then
            for i = 0, 5 do
                local m = group:GetMember(i)
                if m.valid and m:IsClient() then add(m:CastToClient()) end
            end
        end
    end
    return party, skipped
end

local function begin(npc, client)
    if active_instance(client) then
        npc:Say("Your siege is still going. " .. link("return") .. " to it.")
        return
    end
    if not may_begin(client) then
        npc:Say("Only your leader can begin a siege for your party.")
        return
    end
    local party, skipped = party_of(npc, client)
    local ids = {}
    for _, m in ipairs(party) do ids[#ids + 1] = m:CharacterID() end
    local z = cfg.zone
    local inst = eq.create_instance(z.short_name, z.version, cfg.instance_seconds)
    if inst <= 0 then
        npc:Say("The way to Sebilis will not open. Try again in a moment.")
        return
    end
    eq.set_data(seb.key_run(inst), #party .. "|" .. client:CharacterID(), tostring(cfg.instance_seconds))
    seb.add_run(inst)
    eq.set_data("nozone_" .. inst, "1", tostring(cfg.instance_seconds))   -- players can't #zone out of a siege (C++ #zone check)
    npc:Say(string.format("%d of you. Take %d camps, then kill Trakanon, all within %d minutes. The clock starts when you arrive.",
        #party, cfg.camps_to_win, math.floor(cfg.time_limit / 60)))
    if #skipped > 0 then
        npc:Say(table.concat(skipped, ", ") .. " already " .. (#skipped == 1 and "has" or "have") .. " a siege going and stay behind.")
    end
    local s = cfg.start
    for _, m in ipairs(party) do
        eq.assign_to_instance_by_char_id(inst, m:CharacterID())
        eq.set_data(seb.key_active(m:CharacterID()), tostring(inst), tostring(cfg.instance_seconds))
        m:MovePCInstance(z.zone_id, inst, s[1], s[2], s[3], s[4])
    end
end

local function records(client)
    for _, b in ipairs({ { "solo", 1 }, { "group", 2 }, { "raid", 7 } }) do
        local v = eq.get_data(seb.key_best(b[2])) or ""
        local secs, names = v:match("^(%d+)|(.*)$")
        if secs then
            client:Message(15, string.format("Fastest %s siege: %d:%02d, %s.", b[1],
                math.floor(secs / 60), secs % 60, names))
        else
            client:Message(15, string.format("Fastest %s siege: none yet.", b[1]))
        end
    end
end

-- Exodus's claim greeting box (a member owed marks from an Exodus that ended is greeted and paid on approach)
function event_spawn(e)
    if exhub then exhub.on_spawn(e.self) end
end

function event_enter(e)
    if exhub then exhub.on_enter(e.self, e.other) end
end

function event_say(e)
    local npc, client, msg = e.self, e.other, e.message
    -- Exodus first: its GM commands start "exo ", its links "exodus" (Seb's words below match anywhere in a line)
    if exhub and exhub.on_say(npc, client, msg) then return end
    -- GM: "seb close <inst>" or "seb close all" ends stuck runs (no rewards)
    if client:Admin() >= cfg.gm_status then
        local arg = msg:lower():match("^%s*seb close%s+(%w+)")
        if arg then
            local list = arg == "all" and seb.runs() or { tonumber(arg) }
            if #list == 0 or not list[1] then client:Message(15, "No open Seb runs."); return end
            for _, inst in ipairs(list) do seb.close_run(inst) end
            client:Message(15, string.format("Closed Seb run%s: %s. Players inside return to The Void; the instance shuts in %d s.",
                #list == 1 and "" or "s", table.concat(list, ", "), cfg.close_seconds))
            return
        elseif msg:lower():match("^%s*seb runs") then
            local list = seb.runs()
            client:Message(15, #list == 0 and "No open Seb runs." or ("Open Seb runs: " .. table.concat(list, ", ")))
            return
        end
    end
    -- Seb is limited to accounts at cfg.min_status or above (GM testing); Exodus has its own switch (exo_mode)
    local seb_open = client:Admin() >= (cfg.min_status or 0)
    if msg:findi("hail") then
        -- an Exodus claim (marks owed from an ended escape) is paid on any hail, open or not
        if exhub then exhub.claim(client) end
        -- Event hub: one link per event open to this player; add new events to this list as they are finished
        local links = {}
        if seb_open then links[#links + 1] = link("Siege of Sebilis") end
        local ex = exhub and exhub.menu_link(client)
        if ex then links[#links + 1] = ex end
        if #links == 0 then
            npc:Say("No events are open yet. Come back soon.")
            return
        end
        npc:Say(string.format("%s. I keep the Void's events. Which one? %s", client:GetCleanName(),
            table.concat(links, " ")))
        return
    end
    if not seb_open then return end
    if msg:findi("siege of sebilis") then
        npc:Say(string.format("%s. Sebilis is overrun again. Take back its old camps one by one, and Trakanon will come out to stop you.",
            client:GetCleanName()))
        if active_instance(client) then
            npc:Say("Your siege is still going. " .. link("return") .. " to it, or " .. link("abandon") .. " it (leader only, no rewards).")
        else
            npc:Say("Will you " .. link("begin") .. " a siege? I can tell you " .. link("how it works") .. " or show the " .. link("records") .. ".")
        end
    elseif msg:findi("begin") then
        begin(npc, client)
    elseif msg:findi("abandon") then
        local inst = active_instance(client)
        if not inst then npc:Say("You have no siege going."); return end
        local leader = seb.run_leader(inst)
        if leader and leader ~= client:CharacterID() and client:Admin() < cfg.gm_status then
            npc:Say("Only the one who began this siege can call it off.")
            return
        end
        seb.close_run(inst)
        eq.delete_data(seb.key_active(client:CharacterID()))
        npc:Say("The siege is called off. Anyone still inside comes back here. You may " .. link("begin") .. " again in a moment.")
    elseif msg:findi("return") then
        local inst = active_instance(client)
        if not inst then npc:Say("You have no siege going."); return end
        local s = cfg.start
        client:MovePCInstance(cfg.zone.zone_id, inst, s[1], s[2], s[3], s[4])
    elseif msg:findi("how it works") then
        client:Message(15, string.format("A Battlefield flag appears at one of Sebilis's old camps. Fight your way there, clear the camp, and stand by the flag."))
        client:Message(15, string.format("Hold it through %d waves and the camp is yours; the flag moves to another camp. Take %d camps and Trakanon wakes in his lair.",
            cfg.waves_per_camp, cfg.camps_to_win))
        client:Message(15, string.format("Kill him within %d minutes of arriving. If everyone leaves the flag for %d seconds during a hold, that camp's waves start over.",
            math.floor(cfg.time_limit / 60), cfg.leave_seconds))
        local m = cfg.marks
        client:Message(15, string.format("Everything inside is level %d. Each camp taken pays %d %s; killing Trakanon in time pays %d more, plus %d for every %d minutes left on the clock.",
            cfg.npc_level, m.per_flag, m.currency_name, m.trakanon + m.in_time, m.speed_per_step, m.speed_step / 60))
    elseif msg:findi("records") then
        records(client)
    end
end
