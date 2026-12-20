-- Echo of the High Syndic (Throne Room tower): each eligible group member on step 4 gets their own echo-stone.
local scaling = require("expansion_scaling")
local S = require("silan_core")

function event_spawn(e)
	scaling.apply(e.self)
end

function event_death_complete(e)
	S.kill_proof(e, 4, S.items.stone, "stone", "The Syndic's voice settles into a warm stone in your hand.")
end
