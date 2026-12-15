-- ============================================================================
-- LAST STAND: The Void player script
-- Deploy to: quests/thevoida/player.lua (runs alongside global_player.pl)
-- A player who died in a stand in the last 2 minutes (ls_home_<char id>) is put beside the Warden after
-- respawning here, then shown their result once the stand is over (it ends 5 s after its last death, or
-- later if the rest of the party fights on: this waits up to a minute, and the Warden repeats it anyway).
-- ============================================================================

local ls  = require("laststand_core")
local cfg = ls.cfg

local POLL_MS, MAX_POLLS, FRESH_SECONDS = 3000, 20, 120

local polls = {}

function event_enter_zone(e)
    ls.sync_titles(e.self)   -- moving titles (record holder, weekly champion) follow their holder
    ls.pay_owed(e.self)      -- banked by their team while they were out of a stand
    local id = e.self:CharacterID()
    polls[id] = nil
    local died_at = tonumber(eq.get_data(ls.key_home(id)))
    if not died_at then return end
    if os.time() - died_at > FRESH_SECONDS then
        eq.delete_data(ls.key_home(id))   -- bound elsewhere and back much later: don't move them now
        return
    end
    eq.set_timer("ls_home", 1500)
end

function event_timer(e)
    if e.timer ~= "ls_home" then return end
    local client, id = e.self, e.self:CharacterID()
    if not polls[id] then
        polls[id] = 0
        local h = cfg.hub
        client:MovePC(h.zone_id, h.x, h.y, h.z, h.h)
        client:Message(15, "You fell holding the line and wake beside the Warden.")
    end
    polls[id] = polls[id] + 1
    local died_at = tonumber(eq.get_data(ls.key_home(id))) or 0
    local run_over = (tonumber(eq.get_data(ls.key_last_at(id))) or 0) >= died_at
    if not run_over and polls[id] < MAX_POLLS then
        eq.set_timer("ls_home", POLL_MS)
        return
    end
    eq.stop_timer("ls_home")
    polls[id] = nil
    eq.delete_data(ls.key_home(id))
    local last = eq.get_data(ls.key_last(id)) or ""
    if run_over and last ~= "" then client:Message(15, last) end
end

-- The stand they fell in just banked: pay their share now
function event_signal(e)
    if e.signal == ls.OWED_SIGNAL then ls.pay_owed(e.self) end
end
