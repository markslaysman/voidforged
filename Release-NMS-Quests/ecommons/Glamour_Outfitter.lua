-- Glamour Outfitters (East Commons tunnel): try a glamour on before buying it.
--
-- Hail the outfitter for a clickable catalog of its own wares: pick a slot, page through that slot's glamours and
-- click a name to try it on (2026-11-20). Saying "preview" with glamour item links still works too. Each one shows on
-- you for PREVIEW_SECONDS, then your real look comes back; trying another restarts the clock, so a whole outfit can
-- be put together. "take it off" (preview off) ends it early. Only you see it: the look change goes to your client
-- alone, and nothing is equipped, charged or saved.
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

-- Put the given glamour items on the client. Returns the names shown and whether one was a robe.
local function try_on(client, item_ids, offhand)
	local id = client:GetID()
	local shown, robe = {}, false
	for _, item_id in ipairs(item_ids) do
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
	return shown, robe
end

-- (Re)start the PREVIEW_SECONDS clock and say what is on
local function start_clock(client, shown, robe)
	local id = client:GetID()
	eq.stop_timer(TIMER .. id)
	eq.set_timer(TIMER .. id, PREVIEW_SECONDS * 1000)
	client:Message(MT.Yellow, string.format("Previewing %s for %d seconds. Only you can see it.",
		table.concat(shown, ", "), PREVIEW_SECONDS))
	if robe then
		client:Message(MT.Yellow, "Some races cannot wear robes; if nothing changed, yours is one of them.")
	end
end

-- ---------------------------------------------------------------------------------------------------------------
-- Clickable catalog: slot buttons, then that slot's glamours from THIS outfitter's merchant list, PAGE_SIZE a page.
-- Built once per outfitter (npc type) per zone process; #reload quest rebuilds it after a merchant list change.
-- ---------------------------------------------------------------------------------------------------------------
local PAGE_SIZE = 10
local CATEGORIES = {   -- the material slots behind each button, in menu order
	{ key = "head",    label = "Head",                slots = { [0] = true } },
	{ key = "chest",   label = "Chest",               slots = { [1] = true } },
	{ key = "arms",    label = "Arms",                slots = { [2] = true } },
	{ key = "wrist",   label = "Wrists",              slots = { [3] = true } },
	{ key = "hands",   label = "Hands",               slots = { [4] = true } },
	{ key = "legs",    label = "Legs",                slots = { [5] = true } },
	{ key = "feet",    label = "Feet",                slots = { [6] = true } },
	{ key = "weapons", label = "Weapons and shields", slots = { [7] = true, [8] = true } },
}
local catalogs = {}       -- npc type id -> { [category key] = { { id =, name = }, ... } }
local offhand_pref = {}   -- client entity id -> true: weapon glamours go in the off hand

local function load_catalog(npc)
	local npc_type = npc:GetNPCTypeID()
	if catalogs[npc_type] then return catalogs[npc_type] end

	local catalog = {}
	for _, c in ipairs(CATEGORIES) do catalog[c.key] = {} end

	local db = Database()
	local stmt = db:prepare("SELECT m.item FROM npc_types n JOIN merchantlist m ON m.merchantid = n.merchant_id " ..
		"WHERE n.id = ? ORDER BY m.slot")
	stmt:execute({ npc_type })
	local row = stmt:fetch_array()
	while row do
		local item = Item(tonumber(row[1]))
		if valid(item) and item:Name():find("^Glamour %- ") then
			local slot = glamour_look(item, false)
			for _, c in ipairs(CATEGORIES) do
				if slot and c.slots[slot] then
					local name = item:Name():gsub("^Glamour %- ", "")
					table.insert(catalog[c.key], { id = item:ID(), name = name })
					break
				end
			end
		end
		row = stmt:fetch_array()
	end
	stmt:close()
	db:close()

	catalogs[npc_type] = catalog
	return catalog
end

local function link(text, label)
	return "[" .. eq.say_link(text, true, label) .. "]"
end

local function show_menu(npc, client)
	local catalog = load_catalog(npc)
	local buttons = {}
	for _, c in ipairs(CATEGORIES) do
		local n = #catalog[c.key]
		if n > 0 then buttons[#buttons + 1] = link("glamours " .. c.key .. " 1", string.format("%s (%d)", c.label, n)) end
	end
	if #buttons == 0 then
		client:Message(MT.Yellow, "I have no glamours to try on right now.")
		return
	end
	client:Message(MT.Yellow, string.format("Try on my glamours, %s: pick a slot, then click a name. Each lasts %d " ..
		"seconds, and only you can see it.", client:GetCleanName(), PREVIEW_SECONDS))
	client:Message(MT.White, table.concat(buttons, "  "))
end

local function show_page(npc, client, key, page)
	local list = load_catalog(npc)[key]
	local label
	for _, c in ipairs(CATEGORIES) do if c.key == key then label = c.label end end
	if not list or #list == 0 then
		show_menu(npc, client)
		return
	end

	local pages = math.ceil(#list / PAGE_SIZE)
	page = math.max(1, math.min(page, pages))
	local entries = {}
	for i = (page - 1) * PAGE_SIZE + 1, math.min(page * PAGE_SIZE, #list) do
		entries[#entries + 1] = link(string.format("try %d %s %d", list[i].id, key, page), list[i].name)
	end

	local nav = {}
	if page > 1 then nav[#nav + 1] = link(string.format("glamours %s %d", key, page - 1), "< back") end
	if page < pages then nav[#nav + 1] = link(string.format("glamours %s %d", key, page + 1), "next >") end
	if key == "weapons" then
		nav[#nav + 1] = link(string.format("hands %s %d", key, page),
			offhand_pref[client:GetID()] and "weapons go in: off hand" or "weapons go in: main hand")
	end
	nav[#nav + 1] = link("glamours", "slots")
	nav[#nav + 1] = link("preview off", "take it off")

	client:Message(MT.Yellow, string.format("%s, page %d of %d:", label, page, pages))
	client:Message(MT.White, table.concat(entries, "  "))
	client:Message(MT.White, table.concat(nav, "  "))
end

-- "preview" with item links (the original way); no links shows the catalog
local function preview(e)
	local client = e.other
	local offhand = e.message:findi("offhand") or e.message:findi("off hand")
	local ids = {}
	for hex in e.message:gmatch("\18%x(%x%x%x%x%x%x%x%x)") do
		ids[#ids + 1] = tonumber(hex, 16)
	end
	local shown, robe = try_on(client, ids, offhand)
	if #shown == 0 then
		show_menu(e.self, client)
		return
	end
	start_clock(client, shown, robe)
end

function event_say(e)
	local client = e.other
	local msg = e.message

	local item_id, key, page = msg:match("^try (%d+) (%a+) (%d+)$")
	if item_id then
		-- only this outfitter's own wares
		for _, entry in ipairs(load_catalog(e.self)[key] or {}) do
			if entry.id == tonumber(item_id) then
				local shown, robe = try_on(client, { entry.id }, offhand_pref[client:GetID()])
				if #shown > 0 then start_clock(client, shown, robe) end
				break
			end
		end
		return
	end

	key, page = msg:match("^glamours (%a+) (%d+)$")
	if key then
		show_page(e.self, client, key, tonumber(page))
		return
	end

	key, page = msg:match("^hands (%a+) (%d+)$")
	if key then
		local id = client:GetID()
		offhand_pref[id] = not offhand_pref[id] or nil
		show_page(e.self, client, key, tonumber(page))
		return
	end

	if msg:findi("^glamours$") then
		show_menu(e.self, client)
	elseif msg:findi("preview") then
		if msg:findi("off") and not msg:find("\18") then
			end_preview(client:GetID())
			eq.stop_timer(TIMER .. client:GetID())
			e.self:Say("Back to your usual look.")
			return
		end
		preview(e)
	elseif msg:findi("hail") then
		e.self:Say("Welcome, " .. client:GetCleanName() .. "! Care to see a glamour on yourself before you buy?")
		show_menu(e.self, client)
	end
end

function event_timer(e)
	local id = tonumber(e.timer:match("^" .. TIMER .. "(%d+)$"))
	if id then
		eq.stop_timer(e.timer)
		end_preview(id)
	end
end
