-- SEB: Way Home portal (npc_types 1210103). One stands at the zone-in for the whole run; another opens where the
-- party is fighting when the run ends. Hail -> [leave] (run going: that player leaves, no rewards for them) or
-- [return] (run over). The last player to [leave] closes the run, like [abandon].
local seb = require("seb_core")
local cfg = seb.cfg

local function link(text) return "[" .. eq.say_link(text, true, text) .. "]" end

local function send_home(client)
    eq.delete_data(seb.key_active(client:CharacterID()))
    local h = cfg.hub
    client:MovePC(h.zone_id, h.x, h.y, h.z, h.h)
end

function event_spawn(e)
    e.self:SetSpecialAbility(24, 1)   -- never aggros
    e.self:SetSpecialAbility(35, 1)   -- players can't hurt it
end

function event_say(e)
    local client, msg = e.other, e.message
    if msg:findi("hail") then
        if seb.is_over() then
            e.self:Say("The siege is over. " .. link("return") .. " to The Void?")
        else
            e.self:Say("The siege goes on without you if you " .. link("leave") .. ". You get no rewards from it once you go.")
        end
    elseif msg:findi("return") and seb.is_over() then
        send_home(client)
    elseif msg:findi("leave") and not seb.is_over() then
        if seb.players_inside() <= 1 then
            seb.close_run(eq.get_zone_instance_id())   -- last one out: the run ends, like [abandon]
            client:Message(15, "You were the last one inside. The siege is called off.")
        end
        send_home(client)
    end
end
