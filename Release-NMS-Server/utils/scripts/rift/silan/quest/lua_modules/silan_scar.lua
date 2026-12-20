-- Breach Scar encounter adapter for The Shifting Canopy (see silan_core.lua, "Scar adapter contract").
-- The Herald takes the Seam Key (user 2026-12-19), this spawns the Breach Warden by the tear and enrolls
-- the key holder's group. The Warden script (quests/rzsilan/1230910.lua) resolves the run.
local M = {}
M.WARDEN, M.SHARD = 1230910, 1230911
M.SPAWN = { -560.0, -150.0, 106.0, 384.0 } -- beside the tear (1230985), facing the Herald
M.LOCK = "silan_warden_lock"
M.LOCK_TIME = "18h"

local function core() return require("silan_core") end

function M.warden_up()
    return eq.get_entity_list():IsMobSpawnedByNpcTypeID(M.WARDEN)
end

function M.reserve(e)
    local c = e.other
    if M.warden_up() then return nil end
    if c:GetBucket(M.LOCK) ~= "" then
        c:Message(13, "The Scar will not answer you again so soon.")
        return nil
    end
    return tostring(os.time()) .. "_" .. tostring(c:CharacterID())
end

function M.cancel(token) end

function M.start(e, token)
    local S = core()
    local herald = e.self
    local w = eq.spawn2(M.WARDEN, 0, 0, M.SPAWN[1], M.SPAWN[2], M.SPAWN[3], M.SPAWN[4])
    if not w or not w.valid then return false end
    w:SetEntityVariable("silan_token", token)
    local n = 0
    for _, c in ipairs(S.party(e.other, herald:GetX(), herald:GetY(), herald:GetZ(), 200)) do
        if c:GetBucket(M.LOCK) == "" and S.enroll(c, token) then
            c:SetBucket(M.LOCK, "1", M.LOCK_TIME)
            c:Message(15, "The Scar tears open. The Breach Warden has come for you.")
            n = n + 1
        end
    end
    if n == 0 then w:Depop(false); return false end
    return true
end

-- Called by the Warden on death (killed = true) or on reset/despawn (killed = false).
function M.finish(token, killed)
    if not token or token == "" then return end
    local S = core()
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid and S.get(c, "encounter") == token then
            S.resolve(c, token, killed)
            if killed then
                c:Message(15, "The Breach Warden falls. Report to Chiang the Strong.")
            else
                c:Message(13, "The Scar closes. Ask Chiang the Strong to [forge] another Seam Key when the Scar will answer you again.")
            end
        end
    end
end

return M
