-- SEB: Captain Cuddles (npc_types 1210104, Toybox teddy bear), the run's damage sample (seb_config.sample).
-- Stands at the zone-in before the first flag; can't die, never swings. seb_core measures each member's damage.
local seb = require("seb_core")

function event_spawn(e)        seb.warlord_spawn(e.self) end
function event_damage_taken(e) return seb.warlord_damage(e) end
