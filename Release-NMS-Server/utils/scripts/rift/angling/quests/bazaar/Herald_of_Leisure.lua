-- Herald of Leisure (npc 1210303, Bazaar): shared host for no-level-requirement events. Replaces Apocrypha's
-- spawn (user 2026-12-19: world-buff sales dropped). Its location is the Timestream Angling return point.
local hub=require("angling_hub")
function event_spawn(e) eq.set_timer("vf_angling",require("angling_config").tick_ms) end
function event_timer(e) if e.timer=="vf_angling" then hub.tick(e.self) end end
function event_say(e)
  if hub.say(e) then return end
  if e.message:lower():find("hail") then
    e.other:Message(15,"Herald of Leisure says, 'Welcome. Pastimes for anyone, any age. Ask me about [angling] when a voyage is boarding.'")
  end
end
