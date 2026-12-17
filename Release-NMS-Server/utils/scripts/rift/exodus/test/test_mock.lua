-- Self-tests of the mock world (test/mock_eq.lua). Run: python test/run.py test/test_mock.lua
local W = require("mock_eq")

local failures, count = 0, 0
local function test(name, fn)
    count = count + 1
    W.reset()
    local ok, err = pcall(fn)
    if ok then print("PASS " .. name) else failures = failures + 1 print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq_(a, b, what) if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end end
local function errors(fn, needle, what)
    local ok, err = pcall(fn)
    if ok then error((what or "call") .. ": expected an error", 2) end
    if needle and not tostring(err):find(needle, 1, true) then error((what or "call") .. ": error lacks '" .. needle .. "': " .. tostring(err), 2) end
end

-- Temporary quest tree for inline scripts
local TMP = os.tmpname() .. "_mockq"
os.execute("mkdir -p '" .. TMP .. "/karnor/v62'")
local function script(name, src)
    local f = assert(io.open(TMP .. "/karnor/v62/" .. name .. ".lua", "w"))
    f:write(src) f:close()
end
local function use_tmp() W.quest_root = TMP end

-- A controller (900001): ticks a counter bucket every second, stops at 3
script("900001", [[
function event_spawn(e) eq.set_timer("tick", 1000) eq.set_data("spawned", tostring(e.self:GetID())) end
function event_timer(e)
    local n = tonumber(eq.get_data("ticks")) or 0
    eq.set_data("ticks", tostring(n + 1))
    if n + 1 >= 3 then eq.stop_timer(e.timer) end
end
]])
-- A fighter (900002): caps hits at 7 (return 7), negative override for spell 1, records death
script("900002", [[
function event_damage_taken(e)
    eq.set_data("last_attacker", tostring(e.entity_id))
    if e.spell_id == 1 then return -1 end
    if e.damage > 7 and eq.get_data("cap") == "1" then return 7 end
    return 0
end
function event_combat(e) eq.set_data("combat", tostring(e.joined)) end
function event_death_complete(e) eq.set_data("died", e.self:GetCleanName() .. "|" .. tostring(e.other.valid)) end
function event_say(e) eq.set_data("heard", e.message .. "|" .. e.other:GetCleanName()) end
]])
-- Player script: rescue once when bucket save=1; zone lines closed; door 26 blocked
script("player", [[
function event_death(e)
    if eq.get_data("save") == "1" then
        eq.set_data("save", "")
        e.self:SetHP(500)
        return 1
    end
    return 0
end
function event_death_complete(e) eq.set_data("pdied", e.self:GetCleanName()) end
function event_damage_taken(e) if e.damage > 1000 and eq.get_data("pcap") == "1" then return 1000 end return 0 end
function event_say(e) eq.set_data("psaid", e.message) end
function event_zone(e) return -1 end
function event_click_door(e) if e.door:GetDoorID() == 26 then return 1 end return 0 end
function event_enter_zone(e) eq.set_data("entered", e.self:GetCleanName()) end
function event_disconnect(e) eq.set_data("left", e.self:GetCleanName()) end
]])

test("unknown methods and eq functions raise errors naming them", function()
    local c = W.add_client{ name = "Alice", char_id = 1 }
    errors(function() c:Frobnicate() end, "Frobnicate", "client:Frobnicate")
    errors(function() return eq.no_such_function end, "no_such_function", "eq.no_such_function")
    errors(function() c:GetBucket("x") end, "exists in the engine", "real but unmocked")
    errors(function() return c.hp end, "'hp'", "unknown field")
end)

test("every mock method is a real engine binding", function()
    local missing = {}
    for _, m in ipairs(W.methods()) do
        local real = W.real_binding(m.kind, m.name)
        if real == nil then error("engine source not found at " .. W.engine_src) end
        if not real then missing[#missing + 1] = m.kind .. ":" .. m.name end
    end
    eq_(table.concat(missing, " "), "", "methods without a binding")
end)

test("argument types and static types are checked like luabind", function()
    errors(function() eq.set_data("k", 5) end, "no matching overload", "number as string")
    errors(function() eq.set_data("k", "v", 60) end, "no matching overload", "number TTL")
    errors(function() eq.set_timer("t") end, "no matching overload", "missing arg")
    local mob = eq.spawn2(900099, 0, 0, 0, 0, 0, 0)
    errors(function() mob:ModifyNPCStat("max_hp", "10") end, "cast first", "Mob lacks NPC methods")
    local npc = mob:CastToNPC()
    errors(function() npc:ModifyNPCStat("max_hp", 10) end, "no matching overload", "stat value must be a string")
    errors(function() npc:ModifyNPCStat("max_hpp", "10") end, "unknown stat", "typo in stat name")
    errors(function() npc:CastToClient() end, "CastToClient on a npc", "bad cast")
    local c = W.add_client{ name = "Alice", char_id = 1 }
    errors(function() npc:AddToHateList(nil, 1) end, "no matching overload", "nil is not a Mob")
    npc:AddToHateList(c, 1)
    errors(function() c.Message(15, "x") end, "'.' instead of ':'", "dot call")
end)

test("data buckets honour TTL against mock time", function()
    eq.set_data("a", "1", "10")
    eq.set_data("b", "2", "2m")
    eq.set_data("c", "3")
    eq_(eq.get_data("a"), "1", "fresh")
    W.advance(10)
    eq_(eq.get_data("a"), "1", "at expiry second (expires < now only after)")
    W.advance(1)
    eq_(eq.get_data("a"), "", "expired")
    eq_(eq.get_data("b"), "2", "2m still live")
    W.advance(110)
    eq_(eq.get_data("b"), "", "2m expired")
    eq_(eq.get_data("c"), "3", "no TTL")
    eq_(eq.delete_data("c"), true, "delete returns true")
    eq_(eq.get_data("c"), "", "deleted")
    eq_(eq.get_data("never"), "", "unset")
    eq_(os.time(), W.time, "os.time follows W.time")
end)

test("timers fire through the owning NPC's script and stop", function()
    use_tmp()
    local mob = eq.spawn2(900001, 0, 0, 0, 0, 0, 0)
    eq_(eq.get_data("spawned"), tostring(mob:GetID()), "event_spawn ran")
    W.advance(2)
    eq_(eq.get_data("ticks"), "2", "two ticks")
    W.advance(5)
    eq_(eq.get_data("ticks"), "3", "stopped at three")
    errors(function() eq.set_timer("x", 1000) end, "outside any quest event", "timer with no owner")
end)

test("spawn2 runs the versioned script and returns a Mob", function()
    use_tmp()
    W.npc_types[900002] = { name = "Captain_Veyr", hp = 1000 }
    local mob = eq.spawn2(900002, 0, 0, 1, 2, 3, 4)
    eq_(mob:GetCleanName(), "Captain Veyr", "name from template")
    eq_(mob:GetMaxHP(), 1000, "hp from template")
    eq_(mob:GetX() + mob:GetY() + mob:GetZ() + mob:GetHeading(), 10, "position")
    eq_(mob:IsNPC(), true, "IsNPC")
    eq_(mob:CastToNPC():GetNPCTypeID(), 900002, "type id")
    eq_(eq.spawn2(900003, 0, 0, 0, 0, 0, 0):GetMaxHP(), W.default_hp, "default HP, no script")
end)

test("hits: override, negative override, hate, death events, invalid after death", function()
    use_tmp()
    local c = W.add_client{ name = "Alice", char_id = 1 }
    W.npc_types[900002] = { name = "a_sentry", hp = 100 }
    local npc = W.spawn(900002, 0, 0, 0, 0)
    local id = npc:GetID()
    eq.set_data("cap", "1")
    eq_(W.hit(c, npc, 50), 7, "capped to 7")
    eq_(npc:GetHP(), 93, "hp after capped hit")
    eq_(eq.get_data("combat"), "true", "event_combat joined")
    eq_(eq.get_data("last_attacker"), tostring(c:GetID()), "entity_id")
    eq_(npc:GetHateTop():GetID(), c:GetID(), "attacker on hate list")
    eq_(W.hit(c, npc, 50, 1), 0, "negative override -> 0")
    eq.set_data("cap", "")
    W.hit(c, npc, 500)
    eq_(eq.get_data("died"), "a sentry|true", "death_complete with other")
    eq_(npc.valid, false, "dead npc invalid")
    eq_(eq.get_entity_list():GetMobID(id).valid, false, "lookup invalid")
end)

test("npc:Kill and npc:Damage route through the death path", function()
    use_tmp()
    local c = W.add_client{ name = "Alice", char_id = 1 }
    W.npc_types[900002] = { name = "a_sentry", hp = 100 }
    local a = W.spawn(900002, 0, 0, 0, 0)
    a:Kill()
    eq_(eq.get_data("died"), "a sentry|true", "Kill fires death_complete (other = self)")
    local b = W.spawn(900002, 0, 0, 0, 0)
    b:Damage(c, 200000, 0, 0, false)
    eq_(b.valid, false, "lethal Damage kills")
end)

test("player death: cancel by script, real death, Damage from an NPC", function()
    use_tmp()
    local c = W.add_client{ name = "Alice", char_id = 1, hp = 5000 }
    local npc = W.spawn(900002, 0, 0, 0, 0)
    eq.set_data("pcap", "1")
    eq_(W.npc_hits(npc, c, 3000), 1000, "player damage_taken override")
    eq_(c:GetHP(), 4000, "hp after override")
    eq.set_data("pcap", "")
    eq.set_data("save", "1")
    W.npc_hits(npc, c, 9999)
    eq_(c.valid, true, "rescued: still in zone")
    eq_(c:GetHP(), 500, "hp as the script set it")
    eq_(c:IsDead(), false, "not dead")
    c:Damage(npc, 9999, 0, 0, false)
    eq_(eq.get_data("pdied"), "Alice", "death_complete fired")
    eq_(c.valid, false, "dead client left the zone")
    eq_(c.zoned_to.zone_id, "bind", "went to bind")
end)

test("printf hazard detection", function()
    local c = W.add_client{ name = "Alice", char_id = 1 }
    errors(function() c:Message(15, "50% done") end, "printf hazard", "raw percent")
    c:Message(15, "50%% done")
    eq_(c.log[#c.log].text, "50% done", "%% collapsed")
    eq_(W.messages[#W.messages].text, "50% done", "global log")
    errors(function() c:SendMarqueeMessage(15, "50%% done", 3000) end, "would show literally", "marquee is not formatted")
    c:SendMarqueeMessage(15, "50% done", 3000)
    local npc = W.spawn(900003, 0, 0, 0, 0)
    errors(function() npc:Say("100% sure") end, "printf hazard", "npc say")
    npc:Say("hello")
    eq_(W.saw(c, "hello"), true, "npc say heard nearby")
    errors(function() eq.world_wide_message(15, "5% off") end, "printf hazard", "world message")
end)

test("entity list iteration and lookups", function()
    local a = W.add_client{ name = "Alice", char_id = 1 }
    W.add_client{ name = "Bob", char_id = 2 }
    W.add_client{ name = "Cara", char_id = 3 }
    local n1 = W.spawn(900003, 0, 0, 0, 0)
    W.spawn(900004, 0, 0, 0, 0)
    local list, names, nn = eq.get_entity_list(), {}, 0
    for cl in list:GetClientList().entries do names[#names + 1] = cl:CharacterID() end
    for n in list:GetNPCList().entries do if n.valid and n:GetNPCTypeID() >= 900003 then nn = nn + 1 end end
    eq_(table.concat(names, ","), "1,2,3", "clients")
    eq_(nn, 2, "npcs")
    eq_(list:GetClientByCharID(2):GetCleanName(), "Bob", "by char id")
    eq_(list:GetMobID(a:GetID()):IsClient(), true, "GetMobID gives a Mob")
    errors(function() list:GetMobID(a:GetID()):CharacterID() end, "cast first", "Mob has no CharacterID")
    eq_(list:GetNPCByNPCTypeID(900003):GetID(), n1:GetID(), "by type id")
    eq_(list:IsMobSpawnedByNpcTypeID(900004), true, "spawned check")
    errors(function() return list:GetClientList().count end, "entries", "list has only entries")
end)

test("invalid and stale objects", function()
    local list = eq.get_entity_list()
    local bad = list:GetMobID(424242)
    eq_(bad.valid, false, "missing id")
    errors(function() bad:GetX() end, "invalid mob", "method on invalid")
    local npc = W.spawn(900003, 0, 0, 0, 0)
    local held = list:GetMobID(npc:GetID())
    held:CastToNPC():Depop()
    eq_(held.valid, false, "depopped")
    errors(function() held:GetX() end, "stale", "method on stale")
    eq_(list:GetClientByCharID(77).valid, false, "missing client")
end)

test("movement over time, root, GMMove", function()
    local npc = W.spawn(900003, 0, 0, 0, 0)
    npc:CastToNPC():MoveTo(100, 0, 0, 128, true)
    W.advance(2)
    eq_(npc:GetX(), 80, "40 units/s")
    eq_(npc:IsMoving(), true, "moving")
    W.advance(1)
    eq_(npc:GetX(), 100, "arrived")
    eq_(npc:GetHeading(), 128, "heading on arrival")
    npc:RunTo(0, 0, 0)
    npc.rooted = true
    W.advance(3)
    eq_(npc:GetX(), 100, "rooted stays")
    npc.rooted = false
    npc:GMMove(5, 6, 7, 8)
    eq_(npc:GetX() + npc:GetY() + npc:GetZ(), 18, "GMMove teleports")
    eq_(npc:IsMoving(), false, "GMMove clears destination")
end)

test("MovePC / MovePCInstance within and out of the zone", function()
    local c = W.add_client{ name = "Alice", char_id = 1 }
    c:MovePCInstance(102, 1000, 10, 20, 30, 0)
    eq_(c:GetX(), 10, "same instance teleports")
    c:MovePC(102, 1, 2, 3, 0)
    eq_(c.valid, false, "MovePC leaves the instance (instance 0)")
    eq_(c.zoned_to.instance_id, 0, "recorded")
end)

test("raids and groups as the Warden uses them", function()
    local a = W.add_client{ name = "Alice", char_id = 1 }
    local b = W.add_client{ name = "Bob", char_id = 2 }
    local d = W.add_client{ name = "Dan", char_id = 4 }
    W.make_raid(a, { b })
    eq_(a:IsRaidGrouped(), true, "raid grouped")
    eq_(a:GetRaid():IsLeader(a), true, "leader")
    eq_(b:GetRaid():IsLeader(b), false, "not leader")
    eq_(a:GetRaid():GetMember(1):CharacterID(), 2, "raid member is a Client")
    eq_(a:GetRaid():GetMember(5).valid, false, "empty slot")
    eq_(d:GetRaid().valid, false, "no raid")
    W.make_group(d, { W.add_client{ name = "Eve", char_id = 5 } })
    local m = d:GetGroup():GetMember(1)
    errors(function() m:CharacterID() end, "cast first", "group member is a Mob")
    eq_(m:CastToClient():CharacterID(), 5, "cast to client")
end)

test("hate lists", function()
    local a = W.add_client{ name = "Alice", char_id = 1 }
    local b = W.add_client{ name = "Bob", char_id = 2 }
    local npc = W.spawn(900003, 0, 0, 0, 0)
    eq_(npc:IsEngaged(), false, "idle")
    npc:AddToHateList(a, 10)
    npc:AddToHateList(b, 50)
    eq_(npc:GetHateTop():GetID(), b:GetID(), "top")
    local n = 0
    for h in npc:GetHateList().entries do n = n + h.hate end
    eq_(n, 60, "entries")
    eq_(npc:CastToNPC():IsOnHatelist(a), true, "IsOnHatelist")
    eq.get_entity_list():RemoveFromHateLists(b)
    eq_(npc:GetHateTop():GetID(), a:GetID(), "removed from hate lists")
    npc:WipeHateList()
    eq_(npc:IsEngaged(), false, "wiped")
    eq_(npc:GetHateTop().valid, false, "no top")
end)

test("say, doors, zone lines, enter/disconnect through the player script", function()
    use_tmp()
    local c = W.add_client{ name = "Alice", char_id = 1, x = 0 }
    local near = W.spawn(900002, 50, 0, 0, 0)
    W.spawn(900002, 900, 0, 0, 0)
    W.say(c, "hail")
    eq_(eq.get_data("psaid"), "hail", "player event_say")
    eq_(eq.get_data("heard"), "hail|Alice", "npc in range heard")
    eq_(near.valid, true, "npc alive")
    W.add_door{ door_id = 26 }
    W.add_door{ door_id = 27 }
    eq_(W.click_door(c, 26), 1, "door 26 blocked")
    eq_(W.state(W.door(26)).open, false, "still shut")
    W.click_door(c, 27)
    eq_(W.state(W.door(27)).open, true, "door 27 opens")
    eq.get_entity_list():GetDoorsByDoorID(26):ForceOpen(c)
    eq_(W.state(W.door(26)).open, true, "ForceOpen")
    eq_(W.try_zone(c, 103), -1, "zone line refused")
    eq_(c.valid, true, "still here")
    W.disconnect(c)
    eq_(eq.get_data("left"), "Alice", "event_disconnect")
    eq_(c.valid, false, "gone")
    W.enter_zone(c)
    eq_(eq.get_data("entered"), "Alice", "event_enter_zone")
end)

test("instances and zone identity", function()
    W.set_zone("karnor", 102, 62, 1500)
    eq_(eq.get_zone_instance_id(), 1500, "instance id")
    eq_(eq.get_zone_instance_version(), 62, "version")
    local id = eq.create_instance("karnor", 62, 7200)
    eq.assign_to_instance_by_char_id(id, 7)
    eq_(eq.check_instance_by_char_id(id, 7), true, "assigned")
    eq_(eq.get_characters_in_instance(id)[1], 7, "listed")
    eq.update_instance_timer(id, 10)
    W.advance(11)
    eq_(eq.check_instance_by_char_id(id, 7), false, "expired")
end)

test("W.allow adds verified methods only; reset reloads exodus_ modules", function()
    local c = W.add_client{ name = "Alice", char_id = 1 }
    W.allow("client", "GetBucket", function(e, k) return "v:" .. k end, { "s" })
    eq_(c:GetBucket("x"), "v:x", "allowed method")
    errors(function() W.allow("client", "MadeUpMethod", function() end) end, "not a real engine binding", "fake")
    package.loaded["exodus_fake"] = true
    W.reset()
    eq_(package.loaded["exodus_fake"], nil, "cleared")
end)

os.execute("rm -rf '" .. TMP .. "'")
os.remove(TMP:gsub("_mockq$", ""))
print(string.format("%d/%d mock self-tests passed", count - failures, count))
return failures == 0
