-- ============================================================================
-- SILAN BREACH: Guilan Guiter (npc_types 1230987) | The Shifting Canopy
-- quests/rzsilan/1230987.lua
-- A clipped Fyros field commander who grows very quiet when he speaks of home.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Guilan Guiter, Burning Spear. I need a steady hand for [Red Blades], and news from [Burning Desert].",
    ["Red Blades"] = "Arken's Goo Heads took our chronal surveyor. Kill Arken at their northern camp and bring me the Surveyor's Lens.",
    ["early"] = "Aryu must finish tracing the echo-stone first. Without that reading, the Lens is just a bit of glass.",
    ["lens"] = "See that thin line eating across the glass? That's my country. I'll send the Lens to Chiang while you find Faecan Delared at the edge of Kitins Jungle.",
    ["Burning Desert"] = "The Burning Spear lost contact with our Fyros shard. The breach is wearing the land away, and I need someone on the far side. Say [passage] when you're ready.",
    ["passage"] = "Hold your breath until the heat hits you. Give my people my word that we still keep the gate.",
    ["refusal"] = "I can't open the road without your Frontier Passage Flag. Your current orders are {step}. {hint}",
    ["done"] = "Chiang has the Lens. Save your strength for the road.",
    ["returned"] = "Keep that in your pack. I have no orders for it.",
    ["not_ready"] = "The waystone is dark. Keep your flag and come back when the passage is clear.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "red blades" then
        say(step < 5 and "early" or step == 5 and "Red Blades" or "done")
    elseif msg == "burning desert" then
        if not S.flagged(client) then return say("refusal", S.orders(client)) end
        say("Burning Desert")
    elseif msg == "passage" then
        if not S.flagged(client) then return say("refusal", S.orders(client)) end
        if not S.may_travel(client) then return say("not_ready") end
        say("passage")
        client:MovePC(unpack(S.desert))
    end
end

local function hand_in(e)
    local client = e.other
    local step = S.step(client)
    local function say(key, fields) S.say(e.self, lines, key, fields) end
    if step ~= 5 then return say(step < 5 and "early" or "done") end
    -- Arken hands a no-trade Lens to each eligible group member on the kill.
    if not S.take(e, {"lens"}) then return say("returned") end
    S.put(client, "lens", 1)
    S.advance(client, 6)
    say("lens")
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

