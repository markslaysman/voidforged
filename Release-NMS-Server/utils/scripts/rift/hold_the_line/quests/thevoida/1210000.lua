-- ============================================================================
-- LAST STAND: the Warden (npc_types 1210000), The Void
-- Deploy to: quests/thevoida/1210000.lua
-- Starts a stand for the hailer's party, sends players back in, and shows the records.
-- ============================================================================

local ls  = require("laststand_core")
local cfg = ls.cfg

local function link(text) return "[" .. eq.say_link(text, true, text) .. "]" end

-- GM-only switch (data bucket htl_mode): anything but "on" means only GMs (status >= GM_STATUS) can use the
-- Warden, and only GMs are taken into a stand. GMs say "htl open", "htl gm" or "htl status" to the Warden.
local GM_STATUS = 100
local function is_gm(client) return client:Admin() >= GM_STATUS end
local function is_open() return eq.get_data("htl_mode") == "on" end
local function may_use(client) return is_open() or is_gm(client) end

local function active_instance(client)
    return tonumber(eq.get_data(ls.key_active(client:CharacterID())))
end

-- Solo, or the group/raid leader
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

-- The leader plus raid/group members in The Void within party_range of the Warden. Members who already
-- have a stand going stay behind (listed in `skipped`).
local function party_of(npc, client)
    local party, skipped, seen = { client }, {}, { [client:CharacterID()] = true }
    local function add(m)
        if not (m and m.valid) or seen[m:CharacterID()] then return end
        seen[m:CharacterID()] = true
        if m:CalculateDistance(npc) > cfg.party_range then return end
        if not may_use(m) then skipped[#skipped + 1] = m:GetCleanName(); return end
        if active_instance(m) then skipped[#skipped + 1] = m:GetCleanName(); return end
        party[#party + 1] = m
    end
    if client:IsRaidGrouped() then
        local raid = client:GetRaid()
        if raid.valid then
            for i = 0, 71 do add(raid:GetMember(i)) end
        end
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

local function show_records(client)
    for _, b in ipairs(cfg.brackets) do
        local best = ls.get_best(b.name)
        local mine = ls.get_deepest(b.name, client:CharacterID())
        local label = b.name:sub(1, 1):upper() .. b.name:sub(2)
        if best then
            client:Message(15, string.format("%s record: tier %d (wave %d), %s. Your best: tier %d.", label, best.tier, best.wave, best.names, mine))
        else
            client:Message(15, string.format("%s record: none yet. Your best: tier %d.", label, mine))
        end
    end
    local last = eq.get_data(ls.key_last(client:CharacterID())) or ""
    if last ~= "" then client:Message(15, "Your last run: " .. (last:gsub("^Hold the Line over ", "", 1))) end
end

local function begin(npc, client)
    if active_instance(client) then
        npc:Say("Your stand is still going. " .. link("return") .. " to it, or " .. link("abandon") .. " it.")
        return
    end
    if not may_begin(client) then
        npc:Say("Only your leader can begin a stand for your party.")
        return
    end
    local party, skipped = party_of(npc, client)
    local ids = {}
    for _, m in ipairs(party) do ids[#ids + 1] = m:CharacterID() end
    local bracket, start = ls.bracket_for(#party), ls.start_tier_for(ids)
    local z = cfg.zone
    local instance_id = eq.create_instance(z.short_name, z.version, cfg.instance_seconds)
    if instance_id <= 0 then
        npc:Say("The palace will not open. Try again in a moment.")
        return
    end
    eq.set_data(ls.key_run(instance_id), bracket .. "|" .. #party .. "|" .. start, tostring(cfg.instance_seconds))
    npc:Say(string.format("A %s stand: %d of you, starting at tier %d and climbing %d a wave. Hold the courtyard as long as you can.",
        bracket, #party, start, ls.step_for(start)))
    if #skipped > 0 then
        npc:Say(ls.short_names(skipped) .. " already " .. (#skipped == 1 and "has" or "have") .. " a stand going and stay behind.")
    end
    local s = cfg.start
    for _, m in ipairs(party) do
        eq.assign_to_instance_by_char_id(instance_id, m:CharacterID())
        eq.set_data(ls.key_active(m:CharacterID()), tostring(instance_id), tostring(cfg.instance_seconds))
        m:MovePCInstance(z.zone_id, instance_id, s[1], s[2], s[3], s[4])
    end
end

-- Lockout Reset Tokens (item 810016): handed to the Warden, each is a credit for one lockout of the player's
-- choice (any expedition lockout, including any added later)
local LOCKOUT_TOKEN = 810016
local REROLL_TOKEN = 810017

local function key_credit(char_id) return "htl_lockout_credit_" .. char_id end

local function lockout_list(client)
    local list = {}
    for name, events in pairs(client:GetExpeditionLockouts()) do
        for event, secs in pairs(events) do list[#list + 1] = { name = name, event = event, secs = secs } end
    end
    table.sort(list, function(a, b) return a.name .. a.event < b.name .. b.event end)
    return list
end

local function show_lockouts(npc, client)
    local credits = tonumber(eq.get_data(key_credit(client:CharacterID()))) or 0
    local list = lockout_list(client)
    if #list == 0 then
        npc:Say(string.format("You have no lockouts. Your %d reset%s will keep.", credits, credits == 1 and "" or "s"))
        return
    end
    client:Message(15, string.format("Lockout resets: %d. Pick one to clear:", credits))
    for i, l in ipairs(list) do
        client:Message(15, string.format("%s %s - %s (%dh %dm left)", link("lockout " .. i), l.name, l.event,
            math.floor(l.secs / 3600), math.floor(l.secs % 3600 / 60)))
    end
end

function event_say(e)
    local npc, client, msg = e.self, e.other, e.message

    if is_gm(client) and msg:findi("^htl ") then
        if msg:findi("^htl open") then
            eq.set_data("htl_mode", "on")
        elseif msg:findi("^htl gm") then
            eq.set_data("htl_mode", "gm")
        end
        client:Message(15, "Hold the Line is " .. (is_open() and "OPEN to everyone" or "GM ONLY")
            .. ". Say htl open, htl gm or htl status.")
        return
    end
    if not may_use(client) then
        if msg:findi("hail") then npc:Say("The line is not yet drawn. Return another day.") end
        return
    end

    if msg:findi("hail") then
        npc:Say(string.format("%s. Mata Muram's palace stands empty, but its halls remember the war. "
            .. "Step into the courtyard and they come, wave after wave, until no one is left standing.", client:GetCleanName()))
        if active_instance(client) then
            npc:Say("Your stand is still going. " .. link("return") .. " to it, or " .. link("abandon") .. " it.")
        else
            npc:Say("Will you " .. link("begin") .. " to hold the line? I can also tell you " .. link("how it works") .. " or show you the " .. link("records") .. ".")
        end
        if ls.chest_for(client:CharacterID()) then
            npc:Say("Your Best Line of the Week chest is waiting. Shall I hand you your " .. link("chest") .. "?")
        end
        if client:CountItem(REROLL_TOKEN) > 0 then
            npc:Say("You carry a Rift Reroll Token. I can " .. link("reroll") .. " one line of your gear with it.")
        end

    elseif msg:findi("how it works") then
        local mine = ls.start_tier_for({ client:CharacterID() })
        npc:Say("Come alone, with a group or with a raid. Your leader begins the stand for everyone in your party standing near me, "
            .. "and your number sets your bracket: solo, group or raid.")
        npc:Say(string.format("The first wave matches half the " .. (cfg.start_from == "average" and "average rift record of your party" or "rift record of the weakest among you") .. ", and each wave after is a tenth of that start fiercer, "
            .. "so you meet the first champion close to your rift best. Alone, you would start at tier %d and climb %d a wave, meeting it at tier %d.",
            mine, ls.step_for(mine), ls.tier_for(cfg.boss_every, mine)))
        npc:Say(string.format("Every wave you clear adds Chronal Marks to your pot. Every %dth wave a champion leads the charge: "
            .. "kill it and its escort and your pot is paid out. Once a day, the run in which you first bank pays double on every bank.", cfg.boss_every))
        npc:Say(string.format("Stay in the fight. Stray more than %d paces and the palace burns you, then drags you back. "
            .. "Raiders who can't reach you tear through the walls, and a wave left alive too long grows stronger.", cfg.arena.radius))
        npc:Say("Fall or leave, and your stand is over: there is no coming back in. You still share every wave your team "
            .. "clears and everything it banks, paid to you here in The Void. "
            .. "The stand ends when no one is left. Records count the highest tier cleared, not the wave.")

    elseif msg:findi("records") then
        show_records(client)

    elseif msg:findi("^lockouts?$") then
        show_lockouts(npc, client)

    elseif msg:findi("^lockout %d+") then
        local credits = tonumber(eq.get_data(key_credit(client:CharacterID()))) or 0
        local pick = lockout_list(client)[tonumber(msg:match("%d+"))]
        if credits < 1 then
            npc:Say("Hand me a Lockout Reset Token first.")
        elseif not pick then
            show_lockouts(npc, client)
        else
            eq.set_data(key_credit(client:CharacterID()), tostring(credits - 1))
            client:RemoveExpeditionLockout(pick.name, pick.event)
            npc:Say(string.format("Done. %s (%s) is open to you again.", pick.name, pick.event))
        end

    elseif msg:findi("^reroll") then
        -- #reroll (zone/gm_commands/reroll.cpp) does the work; it only spends tokens while the Warden is targeted
        npc:Say("Pick an item, then the line to reroll. It keeps its stat and rolls a new value in its range. "
            .. "You will see the new value beside the old and choose which to keep, but the token is spent either way.")
        client:Message(15, "[" .. eq.say_link("#reroll", true, "Show my items") .. "]")

    elseif msg:findi("chest") then
        if not ls.claim_chest(client) then
            local wb = ls.week_best(ls.week_now())
            npc:Say("You have no chest waiting. Each week's best line earns a chest the week after; a week without a run earns nothing."
                .. (wb and string.format(" This week's best solo line: tier %d by %s.", wb.tier, wb.name) or ""))
        end

    elseif msg:findi("^begin") then
        begin(npc, client)

    elseif msg:findi("^return") then
        local id = active_instance(client)
        if id then
            local s, z = cfg.start, cfg.zone
            client:MovePCInstance(z.zone_id, id, s[1], s[2], s[3], s[4])
        else
            npc:Say("You have no stand to return to.")
        end

    elseif msg:findi("^abandon") then
        local id = active_instance(client)
        if id then
            eq.delete_data(ls.key_active(client:CharacterID()))
            eq.remove_from_instance_by_char_id(id, client:CharacterID())
            npc:Say("Then it is over for you. What you banked is yours; what you hadn't is lost.")
        else
            npc:Say("You have no stand to abandon.")
        end
    end
end

function event_trade(e)
    local item_lib = require("items")
    local id, n = e.other:CharacterID(), 0
    if not may_use(e.other) then item_lib.return_items(e.self, e.other, e.trade); return end
    while item_lib.check_turn_in(e.trade, { item1 = LOCKOUT_TOKEN }) do n = n + 1 end
    if n > 0 then
        eq.set_data(key_credit(id), tostring((tonumber(eq.get_data(key_credit(id))) or 0) + n))
        show_lockouts(e.self, e.other)
    end
    item_lib.return_items(e.self, e.other, e.trade)
end
