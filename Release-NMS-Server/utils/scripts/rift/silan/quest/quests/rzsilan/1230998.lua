-- ============================================================================
-- SILAN BREACH: Herald of the Triune (npc_types 1230998) | The Shifting Canopy
-- quests/rzsilan/1230998.lua
-- Formal and measured, with a catch in the voice whenever the ground moves.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Steady, traveler. That stone came from Norrath, but the root beneath it came from [Atys]. Have you come to take up [The Shifting Canopy] or to use a [Seam Key]?",
    ["Atys"] = "When the Triune bound Zebuxoruk, the Unraveling Loom shook a living island loose. Look down at the stone and you can still see where Silan took hold.",
    ["The Shifting Canopy"] = "The Triune charge you to hold Silan Breach. Carry this Triune Writ to Chiang the Strong at the center of Breach Camp.",
    ["repeat_writ"] = "Chiang will be looking for the seal on your Triune Writ. Hand it to him at the center of camp.",
    ["reported"] = "Chiang has your name on his rolls. Follow his orders until the road is open.",
    ["Seam Key"] = "Gather your company here at the Breach Scar. When all are ready, hand me the Seam Key and stand clear of the roots.",
    ["early"] = "Chiang must first entrust you with a Seam Key. The Scar has taken enough lives already.",
    ["accepted"] = "The key turns of its own accord! Brace yourselves, the Breach Warden is rising!",
    ["victory"] = "The stone lies still. Report to Chiang the Strong for your Frontier Passage Flag.",
    ["waiting"] = "The Scar is stirring. Stay with your company until the Breach Warden falls.",
    ["returned"] = "Keep these safe. They won't turn the lock.",
    ["not_ready"] = "The Scar is silent. Wait for the roots to stir.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "atys" then
        say("Atys")
    elseif msg == "the shifting canopy" then
        if step == 0 then
            if not S.valid(S.items.writ) then return say("not_ready") end
            client:SummonItem(S.items.writ)
            S.advance(client, 1)
            say("The Shifting Canopy")
        else
            if step == 1 then S.reissue(client, "writ") end
            say(step == 1 and "repeat_writ" or "reported")
        end
    elseif msg == "seam key" then
        if S.has(client, "victory") then say("victory")
        elseif S.get(client, "encounter") ~= "" then say("waiting")
        elseif step == 7 and S.has(client, "key") then say("Seam Key")
        else say("early") end
    end
end

local function hand_in(e)
    local client = e.other
    local step = S.step(client)
    local function say(key, fields) S.say(e.self, lines, key, fields) end
    if step ~= 7 or not S.has(client, "key") or not S.proofs(client) then return say("early") end
    if S.flagged(client) or S.has(client, "victory") then return say("victory") end
    if S.get(client, "encounter") ~= "" then return say("waiting") end
    local scar = S.scar
    if not scar or not S.valid(S.items.key) then return say("not_ready") end
    local token = scar.reserve(e)
    if not token or tostring(token) == "" then return say("not_ready") end
    if not S.take(e, {"key"}) then scar.cancel(token); return say("returned") end
    if not scar.start(e, token) then
        scar.cancel(token)
        client:SummonItem(S.items.key)
        return say("not_ready")
    end
    S.put(client, "key", 0)
    say("accepted")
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

