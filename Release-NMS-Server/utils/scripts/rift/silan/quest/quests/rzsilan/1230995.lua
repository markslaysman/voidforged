-- ============================================================================
-- SILAN BREACH: Karavan Envoy (npc_types 1230995) | The Shifting Canopy
-- quests/rzsilan/1230995.lua
-- Speaks evenly, as if dictating a field report to an unseen scribe.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Remain clear of the instruments. I can explain the [Karavan] position or accept a report on the [drones].",
    ["Karavan"] = "The breach could carry a signal between worlds. If the Kami seal it, we lose the chance to learn who might answer.",
    ["drones"] = "Our scout drones have gone rogue on the roads of the Shattered Ruins. Recover three drone cores and hand them to me.",
    ["early"] = "Chiang must send you to both posts before I release the survey orders.",
    ["partial"] = "I have logged {count} of three cores. Search the ruin roads for the rest.",
    ["cores"] = "Three cores, all recording the same missing instant. I'll forward them to Chiang. The Kami will hear of your help.",
    ["done"] = "The cores have gone to Chiang. Our instruments are aligned again.",
    ["next_kami"] = "The Kami still need your help. Ask their envoy what must be cleansed.",
    ["next_aryu"] = "Both reports are in. Ask Aryu Ken in Breach Camp about the Throne Room.",
    ["returned"] = "These do not match the requisition. Take them back.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "karavan" then
        say("Karavan")
    elseif msg == "drones" then
        if step < 3 then return say("early") end
        if S.has(client, "karavan") or step > 3 then return say("done") end
        S.put(client, "karavan_started", 1)
        say("drones")
    end
end

local function hand_in(e)
    local client = e.other
    local step = S.step(client)
    local function say(key, fields) S.say(e.self, lines, key, fields) end
    if step < 3 then return say("early") end
    if step > 3 or S.has(client, "karavan") then return say("done") end
    if not S.has(client, "karavan_started") then return say("drones") end
    local count = S.collect(e, "core", "cores", 3)
    if not count then return say("returned") end
    if count < 3 then return say("partial", {count = count}) end
    say("cores")
    say(S.report(client, "karavan"))
end

function event_say(e)
    speak(e)
    S.sync(e.other, e.self)
end

function event_trade(e)
    local item_lib = require("items")
    hand_in(e)
    item_lib.return_items(e.self, e.other, e.trade)
    S.sync(e.other, e.self)
end

