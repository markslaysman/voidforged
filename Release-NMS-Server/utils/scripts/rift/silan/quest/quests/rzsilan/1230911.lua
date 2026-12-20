-- a Fabric Shard: split off by the Breach Warden at 75/50/25%. Kill both within 30 seconds or the Warden heals.
local scaling = require("expansion_scaling")

function event_spawn(e)
	scaling.apply(e.self)
end

function event_death_complete(e)
	eq.signal(1230910, 1, 0)
end
