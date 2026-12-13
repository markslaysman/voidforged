-- a tear in the world (Silan Breach): invisible marker over the flooded scar; loops the Portal swirl (spell anim 252)
function event_spawn(e)
	eq.set_timer("tear", 3500)
	e.self:SendSpellEffect(252, 3500, 0, true, 3000)
end

function event_timer(e)
	if e.timer == "tear" then
		e.self:SendSpellEffect(252, 3500, 0, true, 3000)
	end
end
