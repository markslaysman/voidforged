-- Walk-through gate: Silan Breach (east side) -> Burning Desert. Standing within 20 units of the gate moves the player.
local GATE = { x = -1725.5, y = 57.3, z = 112.2 }
local DEST = { zone = 912, x = -2068.9, y = -1.2, z = 29.3, h = 0 }

function event_enter_zone(e)
	eq.set_timer("rzgate", 1000)
end

function event_timer(e)
	if e.timer ~= "rzgate" then return end
	local c = e.self
	local dx, dy = c:GetX() - GATE.x, c:GetY() - GATE.y
	if dx * dx + dy * dy < 400 and math.abs(c:GetZ() - GATE.z) < 30 then
		-- Hailstone-only zones: the server sets nms_hailstone after Hailstone's add-on says hello (Rift Keeper rule)
		if c:GetBucket("nms_hailstone") ~= "1" then
			if c:GetEntityVariable("rzgate_warned") ~= "1" then
				c:SetEntityVariable("rzgate_warned", "1")
				c:Message(13, "The way beyond is closed to you. This land can only be reached with the Hailstone client.")
			end
			return
		end
		c:Message(15, "The way to Burning Desert opens before you.")
		c:MovePC(DEST.zone, DEST.x, DEST.y, DEST.z, DEST.h)
	end
end
