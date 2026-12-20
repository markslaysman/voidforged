-- Breach Warden (Breach Scar), spawned by the Herald via lua_modules/silan_scar.lua. One group, ~6 minutes.
--  * 75/50/25%: splits off two Fabric Shards; if they are not both dead in 30 s the Warden heals 10%.
--  * every 30 s: stone-and-root slam on everyone in front of it within 60 units.
--  * 50%: roots its current target.
-- Death or reset resolves the run for every enrolled character (silan_scar.finish).
local scaling = require("expansion_scaling")
local scar = require("silan_scar")

local SHARD = 1230911
local ROOT_SPELL = 230      -- Root
local SLAM_DAMAGE = 9000    -- level 65 tanks ~75-80k HP, casters ~64-72k
local SLAM_RANGE = 60
local HEAL_PCT = 10

local function shards_up(npc)
	return eq.get_entity_list():IsMobSpawnedByNpcTypeID(SHARD)
end

local function clear_shards()
	for npc in eq.get_entity_list():GetNPCList().entries do
		if npc.valid and npc:GetNPCTypeID() == SHARD then npc:Depop(false) end
	end
end

local function finish(e, killed)
	local token = e.self:GetEntityVariable("silan_token")
	e.self:SetEntityVariable("silan_token", "")
	scar.finish(token, killed)
end

function event_spawn(e)
	scaling.apply(e.self)
	e.self:Shout("WHO TURNS THE SEAM? The Scar remembers its keepers!")
	eq.set_next_hp_event(75)
	eq.set_timer("idle", 600000) -- nobody engages within 10 minutes: the run is lost
end

function event_combat(e)
	if e.joined then
		eq.stop_timer("idle")
		eq.stop_timer("leash")
		eq.set_timer("slam", 30000)
	else
		eq.stop_timer("slam")
		eq.set_timer("leash", 60000)
	end
end

function event_hp(e)
	local n = e.hp_event
	e.self:Emote("cracks, and two Fabric Shards tear loose from its body!")
	for i = 1, 2 do
		local a = (i == 1) and 15 or -15
		local s = eq.spawn2(SHARD, 0, 0, e.self:GetX() + a, e.self:GetY() + a, e.self:GetZ(), e.self:GetHeading())
		local top = e.self:GetHateTop()
		if s and s.valid and top and top.valid then s:AddToHateList(top, 1) end
	end
	eq.set_timer("shards", 30000)
	if n == 50 then
		local top = e.self:GetHateTop()
		if top and top.valid then
			e.self:Emote("drives roots up through the ground around " .. top:GetCleanName() .. "!")
			e.self:SpellFinished(ROOT_SPELL, top)
		end
	end
	if n == 75 then eq.set_next_hp_event(50) elseif n == 50 then eq.set_next_hp_event(25) end
end

function event_signal(e)
	if e.signal == 1 and not shards_up(e.self) then
		eq.stop_timer("shards")
		e.self:Emote("staggers as the last Fabric Shard shatters.")
	end
end

function event_timer(e)
	if e.timer == "slam" then
		e.self:Emote("rears up and slams stone and root into the ground before it!")
		local facing = e.self:GetHeading()
		for ent in e.self:GetHateList().entries do
			local m = ent.ent
			if m.valid and m:IsClient() and e.self:CalculateDistance(m) <= SLAM_RANGE then
				local d = math.abs(e.self:CalculateHeadingToTarget(m:GetX(), m:GetY()) - facing) % 512
				if d > 256 then d = 512 - d end
				if d <= 85 then m:Damage(e.self, SLAM_DAMAGE, 0, 0) end -- ~60 degree half-cone
			end
		end
	elseif e.timer == "shards" then
		eq.stop_timer("shards")
		if shards_up(e.self) then
			clear_shards()
			e.self:HealDamage(math.floor(e.self:GetMaxHP() * HEAL_PCT / 100))
			e.self:Emote("draws the Fabric Shards back into itself and knits whole!")
		end
	elseif e.timer == "leash" or e.timer == "idle" then
		eq.stop_timer(e.timer)
		if not e.self:IsEngaged() then
			clear_shards()
			finish(e, false)
			e.self:Depop(false)
		end
	end
end

function event_death_complete(e)
	eq.stop_timer("slam"); eq.stop_timer("shards")
	clear_shards()
	finish(e, true)
end
