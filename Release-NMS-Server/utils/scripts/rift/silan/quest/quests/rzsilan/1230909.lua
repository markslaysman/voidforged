-- Kirosta Brood-Scout (optional): splits off two kipees at 25%; the kill is recorded for each eligible group member.
local scaling = require("expansion_scaling")
local S = require("silan_core")

function event_spawn(e)
	scaling.apply(e.self)
	eq.set_next_hp_event(25)
end

function event_hp(e)
	if e.hp_event == 25 then
		e.self:Emote("splits along its shell seams, and two kipees scramble free!")
		for i = 1, 2 do
			local k = eq.spawn2(1230908, 0, 0, e.self:GetX() + (i == 1 and 8 or -8), e.self:GetY(), e.self:GetZ(), e.self:GetHeading())
			if k and k.valid and e.self:GetHateTop().valid then k:AddToHateList(e.self:GetHateTop(), 1) end
		end
	end
end

function event_death_complete(e)
	local killer = e.other
	if not killer or not killer.valid then return end
	if not killer:IsClient() and killer:GetOwner().valid then killer = killer:GetOwner() end
	if not killer:IsClient() then return end
	for _, c in ipairs(S.party(killer:CastToClient(), e.self:GetX(), e.self:GetY(), e.self:GetZ(), 300)) do
		if S.brood_scout(c) then c:Message(15, "Faecan will want to hear the Brood-Scout is dead.") end
	end
end
