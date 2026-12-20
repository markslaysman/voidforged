-- ============================================================================
-- SILAN BREACH: Unnoirin Cepao (npc_types 1230988) | The Shifting Canopy
-- quests/rzsilan/1230988.lua
-- A cheerful hostess who can hear a loose purse string across camp.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Welcome to Breach Camp. Take a breath before you choose a [road], and let me mind your [bank] while you do.",
    ["road"] = "Chiang the Strong keeps the watch in the center of camp. For Burning Desert, find Guilan Guiter at the east gate.",
    ["bank"] = "I keep the ledgers here. Use my banking window to put away anything you would hate to lose on the road.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "road" then
        say("road")
    elseif msg == "bank" then
        say("bank")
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

