-- ============================================================================
-- SILAN BREACH: Kami Envoy (npc_types 1230994) | The Shifting Canopy
-- quests/rzsilan/1230994.lua
-- Speaks in a low, patient cadence, as if waiting for a root to answer.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Your shadow reaches us before your feet. Will you hear the [Kami] or help us [cleanse] the wound?",
    ["Kami"] = "We would grow living bark across the tear. The Karavan would keep it open, and the [Goo] would find its way through.",
    ["Goo"] = "It takes the shape of a living thing and spoils it from within. Here it steals the seasons from a leaf before it falls.",
    ["cleanse"] = "Find four separate patches of Goo in the Blight Zone. Touch each patch and face the two Goo-touched slaveni that rise. Return and say [report].",
    ["report"] = "The roots drink clean again. I will send our word to Chiang, though the Karavan will have little love for what you have done.",
    ["partial"] = "The roots remember {count} of four cleansings. Seek the remaining patches in the Blight Zone.",
    ["early"] = "Chiang has yet to send you to both posts. Hear his orders at Breach Camp first.",
    ["done"] = "You have given the roots room to heal. Chiang has my report.",
    ["next_karavan"] = "Go now to the Karavan post. Their envoy waits for word of the drones.",
    ["next_aryu"] = "Both reports are in. Ask Aryu Ken in Breach Camp about the Throne Room.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "kami" then
        say("Kami")
    elseif msg == "cleanse" then
        if step < 3 then return say("early") end
        if S.has(client, "kami") or step > 3 then return say("done") end
        S.put(client, "kami_started", 1)
        say("cleanse")
    elseif msg == "goo" then
        say("Goo")
    elseif msg == "report" then
        if step < 3 then return say("early") end
        if S.has(client, "kami") or step > 3 then return say("done") end
        if not S.has(client, "kami_started") then return say("cleanse") end
        local count = S.count(client, "cleansed")
        if count < 4 then return say("partial", {count = count}) end
        say("report")
        say(S.report(client, "kami"))
    end
end

function event_say(e)
    speak(e)
    S.sync(e.other, e.self)
end

function event_trade(e)
    local item_lib = require("items")
    S.say(e.self, lines, "returned")
    item_lib.return_items(e.self, e.other, e.trade)
    S.sync(e.other, e.self)
end

