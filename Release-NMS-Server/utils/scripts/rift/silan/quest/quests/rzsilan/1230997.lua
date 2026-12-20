-- ============================================================================
-- SILAN BREACH: Quartermaster Dolm (npc_types 1230997) | The Shifting Canopy
-- quests/rzsilan/1230997.lua
-- A practical supply officer who counts everything, including excuses.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Packs on the ground, please. I can sort out your [provisions] or point you to the [stations].",
    ["provisions"] = "Food, drink, reagents, ammunition. If you're heading for the jungle, check your quiver before you leave.",
    ["stations"] = "The workstations are here in Breach Camp. Milles buys raw parts and Sterga can show you what to make of them.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "provisions" then
        say("provisions")
    elseif msg == "stations" then
        say("stations")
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

