-- ============================================================================
-- SILAN BREACH: Faecan Delared (npc_types 1230993) | The Shifting Canopy
-- quests/rzsilan/1230993.lua
-- A scout who speaks softly and points before naming a threat.
-- ============================================================================
local S = require("silan_core")
local lines = {
    ["hail"] = "See that bark lifting? Something is working underneath it. Ask me about the [scouts] or the [Kitins].",
    ["Kitins"] = "The kipees taste the trail, and the kipestas watch it from above. The Great Swarming taught us what comes after the scouts.",
    ["scouts"] = "Go into Kitins Jungle and bring me six kipee pheromone glands. I'll use the scent to find what the scouts report to.",
    ["early"] = "Guilan needs his Surveyor's Lens back first. I won't send you into those roots blind.",
    ["partial"] = "I've marked {count} of six glands on the tally. Bring the rest before the trail cools.",
    ["glands"] = "The scent leads under the broken roots in Kitins Jungle. You may hunt the [Brood-Scout] or go straight to Chiang for the Breach Warden.",
    ["Brood-Scout"] = "Follow the kipee trail to the Kirosta Brood-Scout. Watch the ground when it starts to split.",
    ["untracked"] = "I need the scent from all six glands to pick out that trail.",
    ["returned"] = "Keep that. I can't follow a trail with it.",
}

local function speak(e)
    local npc, client = e.self, e.other
    local msg = e.message:lower():match("^%s*(.-)%s*$")
    local function say(key, fields) S.say(npc, lines, key, fields) end
    local step = S.step(client)
    if msg:match("^hail%f[%A]") then
        say("hail")
    elseif msg == "scouts" then
        say(step < 6 and "early" or step == 6 and "scouts" or "glands")
    elseif msg == "kitins" then
        say("Kitins")
    elseif msg == "brood-scout" then
        say(S.count(client, "glands") == 6 and "Brood-Scout" or "untracked")
        -- Brood-Scout (1230909) kill records silan_brood_scout; bonus item comes with the named-item layer.
    end
end

local function hand_in(e)
    local client = e.other
    local step = S.step(client)
    local function say(key, fields) S.say(e.self, lines, key, fields) end
    if step ~= 6 then return say(step < 6 and "early" or "returned") end
    local count = S.collect(e, "gland", "glands", 6)
    if not count then return say("returned") end
    if count < 6 then return say("partial", {count = count}) end
    S.advance(client, 7)
    say("glands")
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

