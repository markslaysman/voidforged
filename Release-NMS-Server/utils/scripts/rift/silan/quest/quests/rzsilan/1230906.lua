-- a Goo-touched slaveni, raised by a Goo seep (1230907). Tells its seep when it dies.
local scaling = require("expansion_scaling")

function event_spawn(e)
	scaling.apply(e.self)
end

function event_death_complete(e)
	local seep = eq.get_entity_list():GetNPCByID(tonumber(e.self:GetEntityVariable("seep")) or 0)
	if seep and seep.valid then
		local killer = e.other
		if killer and killer.valid and not killer:IsClient() and killer:GetOwner().valid then killer = killer:GetOwner() end
		if killer and killer.valid and killer:IsClient() then seep:SetEntityVariable("killer", tostring(killer:GetID())) end
		seep:SetEntityVariable("left", tostring((tonumber(seep:GetEntityVariable("left")) or 1) - 1))
		eq.signal(seep:GetNPCTypeID(), 1, 0)
	end
end
