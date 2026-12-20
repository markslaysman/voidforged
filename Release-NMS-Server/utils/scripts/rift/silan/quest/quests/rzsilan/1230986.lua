-- ============================================================================
-- SILAN BREACH: Chiang the Strong (npc_types 1230986) | The Shifting Canopy
-- quests/rzsilan/1230986.lua
-- A veteran who gives short orders and remembers each refugee by name.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "Mind the ladle. Everyone here takes a turn at the cookfire, even a commander. Do you bring a [writ], news of [Calibration] or [Two Camps], or word of the [Breach Warden]?",
    ["writ"] = "Let me see the seal on your Triune Writ. I'll keep it with the expedition papers.",
    ["no_writ"] = "Speak to the Herald of the Triune at the Breach Scar first. I need a name to put beside yours on the watch bill.",
    ["filed"] = "A true seal. Now for [Calibration].",
    ["Calibration"] = "Bring me a rendor hide, a ragus fang, a cray shell and a javing talon together. Look for the herds and their hunters on the Hunting Grounds, then try Shining Lake and the Shattered Ruins.",
    ["early_parts"] = "First hand me the Triune Writ. Then we'll see what you can do.",
    ["parts"] = "Good cuts, all of them. You're steady enough to walk between [Two Camps].",
    ["Two Camps"] = "Speak to both the Kami Envoy and the Karavan Envoy at their posts. Hear what each wants done to the tear, and do the work for both.",
    ["early_posts"] = "Finish [Calibration] before you go courting either power.",
    ["kami_left"] = "The Karavan have their cores. The Kami still need your help in the Blight Zone.",
    ["karavan_left"] = "The Kami have seen your work. The Karavan still want their cores from the ruins.",
    ["both"] = "One wants a scar grown shut, the other a road cut through it. Find Aryu Ken and ask about the [Throne Room].",
    ["Throne Room"] = "Look for the tower in the Shattered Ruins. Aryu knows whose voice still carries from the top.",
    ["Breach Warden"] = "Your Writ, the drone cores, the echo-stone and the Surveyor's Lens are all here. Say [forge] and I'll fit them into a Seam Key.",
    ["early_key"] = "I need all the expedition reports before I can make that key. Finish the work on your orders first.",
    ["forge"] = "There. Give this Seam Key to the Herald at the Breach Scar when your company is ready.",
    ["issued"] = "The key is already in your keeping. Take your company to the Herald at the Breach Scar.",
    ["flag"] = "I heard the last stone fall from here. By my authority, you bear the Frontier Passage Flag. Report to Guilan Guiter at the east gate.",
    ["done"] = "Your Frontier Passage Flag stands. Guilan Guiter can open the way to Burning Desert.",
    ["waiting"] = "The roots are moving at the Scar. Bring down the Breach Warden, then come back to me.",
    ["returned"] = "Those goods aren't on your orders. Keep them.",
    ["not_ready"] = "I can't cut the key just yet. Your proofs are safe here.",
}

local function key_request(client, step, say, forge)
    if S.flagged(client) then return say("done") end
    if step ~= 7 or not S.proofs(client) then return say("early_key") end
    if S.has(client, "victory") then return say("hail") end
    if S.get(client, "encounter") ~= "" then return say("waiting") end
    if S.has(client, "key") then
        S.reissue(client, "key")
        return say("issued")
    end
    if not forge then return say("Breach Warden") end
    if not S.valid(S.items.key) then return say("not_ready") end
    client:SummonItem(S.items.key)
    S.put(client, "key", 1)
    say("forge")
end

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        if S.flagged(client) then return say("done") end
        if step == 7 and S.has(client, "victory") and S.proofs(client) then
            S.put(client, "frontier_flag", 1)
            -- Flag is a character bucket only (no item). Rewards arrive with the Silan gear / Sap Shard layer.
            return say("flag")
        end
        say("hail")
    elseif msg == "writ" then
        if step == 1 then S.reissue(client, "writ") end
        say(step == 1 and "writ" or step < 1 and "no_writ" or "filed")
    elseif msg == "calibration" then
        say(step < 2 and "early_parts" or step == 2 and "Calibration" or "parts")
    elseif msg == "two camps" then
        if step < 3 then say("early_posts")
        elseif step > 3 then say("both")
        elseif S.has(client, "kami") then say("karavan_left")
        elseif S.has(client, "karavan") then say("kami_left")
        else say("Two Camps") end
    elseif msg == "breach warden" then
        return key_request(client, step, say, false)
    elseif msg == "throne room" then
        say("Throne Room")
    elseif msg == "forge" then
        return key_request(client, step, say, true)
    end
end

local function hand_in(e)
    local client = e.other
    local step = S.step(client)
    local function say(key, fields) S.say(e.self, lines, key, fields) end
    if step == 1 then
        if not S.take(e, {"writ"}) then return say("returned") end
        S.put(client, "writ", 1)
        S.advance(client, 2)
        say("filed")
    elseif step == 2 then
        if not S.take(e, {"hide", "fang", "shell", "talon"}) then return say("returned") end
        S.advance(client, 3)
        -- Sap Shards and Rangers of Silan faction arrive with the currency layer.
        say("parts")
    else say(step == 0 and "no_writ" or "returned") end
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

