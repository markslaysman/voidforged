-- ============================================================================
-- SILAN BREACH: Aryu Ken (npc_types 1230992) | The Shifting Canopy
-- quests/rzsilan/1230992.lua
-- A breathless courier who slows down whenever a message concerns the dead.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Keep your voice low. Something in the [Throne Room] has been repeating my name since dawn. Have you seen the [ruins]?",
    ["ruins"] = "A Matis city stood there before the walls gave way. If you find a relic, remember where it lay.",
    ["Throne Room"] = "Climb the tower in the Shattered Ruins and kill the Echo of the High Syndic. Bring me its echo-stone before the voice comes back.",
    ["early"] = "I need reports from both envoys first. Chiang can tell you whose word is missing.",
    ["stone"] = "There, where the voice breaks, the seam is thinnest. I'll carry the echo-stone to Chiang. Ask Guilan Guiter about Red Blades.",
    ["done"] = "The echo-stone is safe with Chiang. For once the tower is quiet.",
    ["returned"] = "I can't send this to Chiang. Take it back.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "throne room" then
        say(step < 4 and "early" or step == 4 and "Throne Room" or "done")
    elseif msg == "ruins" then
        say("ruins")
    end
end

local function hand_in(e)
    local client = e.other
    local step = S.step(client)
    local function say(key, fields) S.say(e.self, lines, key, fields) end
    if step ~= 4 then return say(step < 4 and "early" or "done") end
    -- The echo-stone is a no-trade quest item handed to each eligible group member on the kill; the charm is separate loot.
    if not S.take(e, {"stone"}) then return say("returned") end
    S.put(client, "stone", 1)
    S.advance(client, 5)
    say("stone")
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

