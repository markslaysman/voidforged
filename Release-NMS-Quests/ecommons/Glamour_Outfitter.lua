-- Glamour Outfitters (East Commons tunnel): try a glamour on before buying it.
--
-- Say "preview" with one or more glamour item links (shift-click them in the merchant window). Each one shows on
-- you for PREVIEW_SECONDS, then your real look comes back; previewing again restarts the clock, so a whole outfit
-- can be put together. "preview off" ends it early. Only you see it: the look change goes to your client alone,
-- and nothing is equipped, charged or saved.
--
-- The preview and the restore are raw OP_WearChange packets queued to the one client. Mob:WearChange would show
-- the look to everyone and keep it as the slot's texture profile, and Mob:SendWearChange skips a client whose
-- last packet it thinks already matches (it never sees these), so the real look is worked out here the same way
-- the server and glamour_looks.lua work it out.

local PREVIEW_SECONDS = 30
local TIMER = "glamour_preview"

-- Inventory slot bit -> material (texture) slot
local ARMOR = {
	{ bit = 4, material = 0, inv = 2 },        -- head
	{ bit = 131072, material = 1, inv = 17 },  -- chest
	{ bit = 128, material = 2, inv = 7 },      -- arms
	{ bit = 512, material = 3, inv = 9 },      -- wrist
	{ bit = 1024, material = 3, inv = 9 },     -- wrist (second slot; the server shows the first)
	{ bit = 4096, material = 4, inv = 12 },    -- hands
	{ bit = 262144, material = 5, inv = 18 },  -- legs
	{ bit = 524288, material = 6, inv = 19 },  -- feet
}
local PRIMARY = { bit = 8192, material = 7, inv = 13 }
local SECONDARY = { bit = 16384, material = 8, inv = 14 }
local INV_FOR_MATERIAL = { [0] = 2, 17, 7, 9, 12, 18, 19, 13, 14 }

local previews = {}  -- client entity id -> { [material slot] = true }

local function valid(o)
	return o ~= nil and o.valid
end

local function has_bit(mask, bit)
	return math.floor(mask / bit) % 2 == 1
end

-- Augment types 20 and 21 (ornamentation, armor glamour) are bits 19 and 20 of AugType
local function is_glamour_type(aug_type)
	return math.floor(aug_type / 524288) % 4 ~= 0
end

local function idfile_number(idfile)
	return tonumber((idfile or ""):match("^IT(%d+)$")) or 0
end

local function send_look(client, slot, material, color, hero_forge_model)
	if color >= 2147483648 then color = color - 4294967296 end  -- WriteInt32 takes a signed int
	local p = Packet(Opcode.WearChange, 27)
	p:WriteInt16(0, client:GetID())
	p:WriteInt32(2, material)
	p:WriteInt32(6, 0)
	p:WriteInt32(10, 0)
	p:WriteInt32(14, hero_forge_model)
	p:WriteInt32(18, 0)
	p:WriteInt32(22, color)
	p:WriteInt8(26, slot)
	client:QueuePacket(p)
end

-- The look the slot really has (Mob::GetEquipmentMaterial, and glamour_looks.lua for armor glamours)
local function real_look(client, slot)
	local inst = client:GetInventory():GetItem(INV_FOR_MATERIAL[slot])
	if not valid(inst) then return 0, 0, 0 end
	local item = inst:GetItem()
	if not valid(item) then return 0, 0, 0 end

	local color = inst:GetColor()
	if color == 0 then color = item:Color() end
	local glamour, glamour_color
	for socket = 0, 5 do
		local aug = inst:GetAugment(socket)
		if valid(aug) then
			local a = aug:GetItem()
			if valid(a) and is_glamour_type(a:AugType()) then
				glamour, glamour_color = a, a:Color()
				break
			end
		end
	end

	if slot >= 7 then
		local material = glamour and idfile_number(glamour:IDFile()) or 0
		if material == 0 then material = idfile_number(item:IDFile()) end
		return material, color, 0
	end

	local material = item:Material()
	if glamour then
		material = glamour:Material()
		-- a dye on the item wins over the glamour's own colour
		local worn = inst:GetColor()
		if not (worn ~= 0 and worn ~= item:Color()) and glamour_color ~= 0 then color = glamour_color end
	end
	if material == 1 and client:GetClass() == 7 then material = 4 end  -- monks show leather for cloth
	return material, color, client:GetHerosForgeModel(slot)
end

local function restore(client, slots)
	if not valid(client) then return end
	for slot in pairs(slots) do
		send_look(client, slot, real_look(client, slot))
	end
end

local function end_preview(id)
	local slots = previews[id]
	previews[id] = nil
	if slots then
		restore(eq.get_entity_list():GetClientByID(id), slots)
	end
end

-- The material slot and look a glamour shows as, or nil
local function glamour_look(item, offhand)
	local slots = item:Slots()
	for _, s in ipairs(ARMOR) do
		if has_bit(slots, s.bit) then
			return s.material, item:Material(), item:Color()
		end
	end
	if idfile_number(item:IDFile()) == 0 then return nil end
	local s
	if offhand and has_bit(slots, SECONDARY.bit) then
		s = SECONDARY
	elseif has_bit(slots, PRIMARY.bit) then
		s = PRIMARY
	elseif has_bit(slots, SECONDARY.bit) then
		s = SECONDARY
	end
	if not s then return nil end
	return s.material, idfile_number(item:IDFile()), 0
end

local function preview(e)
	local client = e.other
	local id = client:GetID()
	local offhand = e.message:findi("offhand") or e.message:findi("off hand")
	local shown, robe = {}, false

	for hex in e.message:gmatch("\18%x(%x%x%x%x%x%x%x%x)") do
		local item_id = tonumber(hex, 16)
		local item = Item(item_id)
		if valid(item) and item:Name():find("^Glamour %- ") then
			local slot, material, color = glamour_look(item, offhand)
			if slot then
				previews[id] = previews[id] or {}
				previews[id][slot] = true
				send_look(client, slot, material, color, 0)
				shown[#shown + 1] = item:Name()
				if slot == 1 and material >= 10 and material <= 16 then robe = true end
			end
		end
	end

	if #shown == 0 then
		e.self:Say("Say [preview] along with the glamour, " .. client:GetCleanName() .. ". Shift-click it in my wares to link it.")
		return
	end

	eq.stop_timer(TIMER .. id)
	eq.set_timer(TIMER .. id, PREVIEW_SECONDS * 1000)
	client:Message(MT.Yellow, string.format("Previewing %s for %d seconds. Only you can see it. Say 'preview off' to stop.",
		table.concat(shown, ", "), PREVIEW_SECONDS))
	if robe then
		client:Message(MT.Yellow, "Some races cannot wear robes; if nothing changed, yours is one of them.")
	end
end

function event_say(e)
	if e.message:findi("preview") then
		if e.message:findi("off") and not e.message:find("\18") then
			end_preview(e.other:GetID())
			eq.stop_timer(TIMER .. e.other:GetID())
			e.self:Say("Back to your usual look.")
			return
		end
		preview(e)
	elseif e.message:findi("hail") then
		e.self:Say("Welcome, " .. e.other:GetCleanName() .. "! Care to see a glamour on yourself before you buy? Say [" ..
			eq.say_link("preview", true) .. "] and link the glamour from my wares; you may try on several at once.")
	end
end

function event_timer(e)
	local id = tonumber(e.timer:match("^" .. TIMER .. "(%d+)$"))
	if id then
		eq.stop_timer(e.timer)
		end_preview(id)
	end
end
