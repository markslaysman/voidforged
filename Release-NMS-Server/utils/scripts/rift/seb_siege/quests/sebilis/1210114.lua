-- SEB: wave raider. The controller scales it and points it at the players holding the flag.
local seb = require("seb_core")

function event_spawn(e)
    seb.scale(e.self)   -- before the spawn reaches clients, so it cons at level 75
    eq.set_timer("seek", 3000)
end

function event_timer(e)
    if e.timer == "seek" and not e.self:IsEngaged() then seb.aggro(e.self) end
end
