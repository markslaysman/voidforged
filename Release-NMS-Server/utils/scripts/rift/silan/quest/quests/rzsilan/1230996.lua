-- ============================================================================
-- SILAN BREACH: Soulbinder Rhenna (npc_types 1230996) | The Shifting Canopy
-- quests/rzsilan/1230996.lua
-- A calm expedition cleric who uses the familiar words of a Norrathian blessing.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Rest a moment, traveler. Say [bind my soul] to bind here in Breach Camp, or ask about the [Scar].",
    ["bind my soul"] = "Let the stone remember your step and the root remember your name. May you find your way back to Breach Camp.",
    ["Scar"] = "It looks quiet from here. When the stone begins to knit itself together, give the Scar a wide berth.",
    ["returned"] = "Keep what you have. I need nothing from your pack.",
    ["not_ready"] = "The binding here is unsettled. Keep your old bond for now.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "bind my soul" then
        if not S.camp or #S.camp ~= 4 then return say("not_ready") end
        client:SetBindPoint(911, 0, unpack(S.camp))
        say("bind my soul")
    elseif msg == "scar" then
        say("Scar")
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

