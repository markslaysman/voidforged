-- Silan Breach player script (The Shifting Canopy). Replaces the old walk-through gate: travel to Burning Desert
-- is Guilan Guiter's translocator only (user 2026-12-19), flag + Hailstone checked in silan_core.may_travel.
local S = require("silan_core")

function event_enter_zone(e)
    S.sync(e.self)
end

function event_loot(e)
    if e.item and e.item.valid and S.step(e.self) == 2 then S.sync(e.self, nil, e.item:GetID()) end
end
