-- Arken, chief of the Goo Heads: each eligible group member on step 5 gets their own Surveyor's Lens.
local scaling = require("expansion_scaling")
local S = require("silan_core")

function event_spawn(e)
	scaling.apply(e.self)
end

function event_death_complete(e)
	S.kill_proof(e, 5, S.items.lens, "lens", "You pull the expedition's Surveyor's Lens from Arken's pack.")
end
