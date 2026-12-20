local sea=require("angling_sea")
local S=require("angling_store")
function event_spawn(e) eq.set_timer("angling",require("angling_config").tick_ms) end
function event_timer(e) if e.timer=="angling" then sea.tick(e.self) end end
function event_say(e)
  if e.message:lower()=="supplies" then S.supply(e.other)
  else S.tell(e.other,"Say 'supplies' if your rod breaks or you run out of bait.") end
end
