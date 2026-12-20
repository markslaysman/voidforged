-- ============================================================================
-- SILAN BREACH: Milles Dodoine (npc_types 1230990) | The Shifting Canopy
-- quests/rzsilan/1230990.lua
-- A quick-talking Tryker trader with an eye for what others throw away.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Wipe your boots on that rag, friend. A [Tryker] can make a living from what sticks to them. Looking for [supplies]?",
    ["Tryker"] = "We travel light and mend often. A good cord and a dry pocket will see you through most of Silan.",
    ["supplies"] = "I buy Silan components and stock supplies for the workbench. Bring your Sap Shards if you want a look at the finer goods.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "tryker" then
        say("Tryker")
    elseif msg == "supplies" then
        say("supplies")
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

