-- Ryzom expansion: rift tier scaling on spawn (lua_modules/expansion_scaling.lua)
local scaling = require("expansion_scaling")

function event_spawn(e)
	scaling.apply(e.self)
end
