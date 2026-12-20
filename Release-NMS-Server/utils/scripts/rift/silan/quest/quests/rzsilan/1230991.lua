-- ============================================================================
-- SILAN BREACH: Sterga Hamla (npc_types 1230991) | The Shifting Canopy
-- quests/rzsilan/1230991.lua
-- A precise Matis artisan who judges a traveler by the condition of their tools.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Don't lean on the frame. That [fibre] took all morning to draw straight. Have you brought [Sap Shards] or come to learn about the [Matis]?",
    ["fibre"] = "Strip slaveni fibre along the grain. A twisting cut leaves a weak spot you won't find until the cord takes weight.",
    ["Sap Shards"] = "Hold one to the light. See the grain of the root inside it? I'll take them in exchange for my wares.",
    ["Matis"] = "My people built the city you see broken on the hill. Even now you can fit a fallen lintel back into its place without a finger's breadth to spare.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "fibre" then
        say("fibre")
    elseif msg == "sap shards" then
        say("Sap Shards")
    elseif msg == "matis" then
        say("Matis")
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

