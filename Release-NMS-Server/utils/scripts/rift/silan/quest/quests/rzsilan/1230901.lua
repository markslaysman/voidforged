-- Silan Breach quest mob (The Shifting Canopy): rift tier scaling on spawn
local scaling = require("expansion_scaling")

function event_spawn(e)
	scaling.apply(e.self)
end
