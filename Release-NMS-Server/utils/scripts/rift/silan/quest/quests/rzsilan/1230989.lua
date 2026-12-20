-- ============================================================================
-- SILAN BREACH: Nomis Merclao (npc_types 1230989) | The Shifting Canopy
-- quests/rzsilan/1230989.lua
-- A Zoraï scholar who teaches by asking visitors to look closely.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Watch the ink on this page. It runs uphill when the [Sap] rises. Have you come for [spells] or for a lesson on the [Zoraï]?",
    ["Sap"] = "Sap feeds Atys from root to crown. Since the crossing, it pulses in time with your Chronal Fabric.",
    ["spells"] = "I keep spells for the sixty-sixth through seventieth levels. Look through the scrolls for those your calling permits.",
    ["Zoraï"] = "My people listen for illness in the roots. Here a sick root sometimes answers before we ask.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "sap" then
        say("Sap")
    elseif msg == "spells" then
        say("spells")
    elseif msg == "zoraï" then
        say("Zoraï")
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

