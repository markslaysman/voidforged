-- Ryzom expansion open zones (plan 2026-12-10): mobs keep their level-based stats, and each zone adds rift tier
-- scaling on spawn at a fixed tier. Named/boss mobs (level 68+) use the boss steps.
local rift = require("rift_core")

local M = {}

M.ZONE_TIER = {
    rzsilan  = 500,
    rzdesert = 520,
    -- rzverdant = 540, rzwither = 560, rzabyss = 580 (when their spawns are built)
}

function M.apply(npc)
    local tier = M.ZONE_TIER[eq.get_zone_short_name()]
    if tier then
        rift.apply_tier_scaling(npc, tier, npc:GetLevel() >= 68)
    end
end

return M
