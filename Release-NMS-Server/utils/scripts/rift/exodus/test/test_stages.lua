-- Tests for exodus_stages through a small fake core (exo) over a fake world.
-- Run from the exodus folder: python test/run.py test/test_stages.lua
local cfg = require("exodus_config")
-- (these tests check the explicit wording; the vague (live) lines have their own tests below)
cfg.text.hints = "explicit"
local riddle = require("exodus_riddle")
local stages = require("exodus_stages")

local failed = 0
local function check(group, ok, what)
    if not ok then failed = failed + 1; print("  FAIL " .. group .. ": " .. what) end
end
local function eqv(group, got, want, what)
    check(group, got == want, what .. " got " .. tostring(got) .. " want " .. tostring(want))
end

-- ---------------------------------------------------------------------------- fake world
local W   -- current world

local doors = {}
eq = {
    get_entity_list = function()
        return { FindDoor = function(_, id)
            local d = { valid = true, id = id }
            function d:SetDisableTimer(v) doors[self.id] = doors[self.id] or {}; doors[self.id].disable = v end
            function d:ForceOpen(sender, alt) doors[self.id] = doors[self.id] or {}; doors[self.id].open = true end
            return d
        end }
    end,
}

local function fake_client(id, name, spot)
    local c = { id = id, name = name, x = spot[1], y = spot[2], z = spot[3], hp = 1000, in_zone = true }
    function c:CharacterID() return self.id end
    function c:GetCleanName() return self.name end
    function c:GetX() return self.x end
    function c:GetY() return self.y end
    function c:GetZ() return self.z end
    function c:GetHP() return self.hp end
    function c:IsDead() return self.hp <= 0 end
    function c:IsClient() return true end
    function c:CastToClient() return self end
    return c
end

local function move(c, spot, dx) c.x, c.y, c.z = spot[1] + (dx or 0), spot[2], spot[3] end

local function hate_list(npc)
    local i = 0
    return { entries = function()
        i = i + 1
        local h = npc.hate[i]
        if not h then return nil end
        return { ent = h.ent, hate = h.hate }
    end }
end

local function new_world(n, opts)
    opts = opts or {}
    doors = {}
    W = { clients = {}, byid = {}, npcs = {}, next_id = 100, t = 1000, msgs = {}, all = {}, alarms = {},
          stages_set = {}, checkpoints = {}, finished = 0, spawns = {}, logs = {} }
    local R = { stage = "staging", roster = {}, flags = { guided = false }, mobs = {}, alarm = 0,
                test = opts.test or false, difficulty = opts.difficulty or "normal", D = 1000, hit_at = {},
                director = { picks = { cantor_pad = 2 } } }
    W.R = R
    for i = 1, n do
        local c = fake_client(i, "Name" .. i, cfg.spots.arrive)
        W.clients[i], W.byid[i] = c, c
        R.roster[i] = { name = "Name" .. i, status = "active" }
        W.msgs[i] = {}
    end
    local exo = { cfg = cfg }
    W.exo = exo
    function exo.R() return W.R end
    function exo.now() return W.t end
    function exo.rand(a, b) return math.random(a, b) end
    function exo.msg(c, color, text)
        check("fake", not string.find(text, "%", 1, true), "raw % in message: " .. text)
        table.insert(W.msgs[c.id], text)
    end
    function exo.tell_all(color, text)
        check("fake", not string.find(text, "%", 1, true), "raw % in message: " .. text)
        table.insert(W.all, text)
    end
    function exo.link(text, label) return "[" .. label .. "|" .. text .. "]" end
    function exo.members()
        local out = {}
        for id, m in pairs(W.R.roster) do
            local c = W.byid[id]
            out[#out + 1] = { id = id, name = m.name, status = m.status, client = (c and c.in_zone) and c or nil }
        end
        table.sort(out, function(a, b) return a.id < b.id end)
        return out
    end
    function exo.active_clients()
        local out = {}
        for _, m in ipairs(exo.members()) do
            if m.client and m.status == "active" then out[#out + 1] = m.client end
        end
        return out
    end
    function exo.living_clients()
        local out = {}
        for _, c in ipairs(exo.active_clients()) do if c.hp > 0 then out[#out + 1] = c end end
        return out
    end
    function exo.n() return W.R.size_override or n end
    function exo.near(c, spot, range)
        range = range or cfg.interact_range
        local dx, dy = c.x - spot[1], c.y - spot[2]
        return dx * dx + dy * dy <= range * range and math.abs(c.z - spot[3]) <= cfg.interact_z
    end
    function exo.spawn(kind, spot, tag)
        W.next_id = W.next_id + 1
        local npc = { id = W.next_id, kind = kind, tag = tag, hate = {}, alive = true, x = spot[1], y = spot[2] }
        function npc:GetHateList() return hate_list(self) end
        function npc:TempName(s) self.name = s end
        function npc:GetX() return self.x end
        function npc:GetY() return self.y end
        function npc:AddToHateList(c, h) table.insert(self.hate, { ent = c, hate = h }) end
        W.npcs[npc.id] = npc
        W.R.mobs[npc.id] = { kind = kind, tag = tag }
        W.spawns[#W.spawns + 1] = { kind = kind, tag = tag }
        return npc
    end
    function exo.mobs_of(k)
        local out = {}
        for id, npc in pairs(W.npcs) do
            if npc.alive and (npc.kind == k or npc.tag == k) then out[#out + 1] = npc end
        end
        table.sort(out, function(a, b) return a.id < b.id end)
        return out
    end
    function exo.depop(k)
        for _, npc in ipairs(exo.mobs_of(k)) do npc.alive = false; W.R.mobs[npc.id] = nil end
    end
    function exo.set_stage(name)
        table.insert(W.stages_set, name)
        W.R.stage = name
        stages.enter(exo, W.R, name)
    end
    function exo.checkpoint(name)
        if not W.checkpoints[name] then W.checkpoints[name] = true end
    end
    function exo.add_alarm(n, reason)
        W.R.alarm = math.min(cfg.alarm.max, W.R.alarm + n)
        table.insert(W.alarms, reason)
    end
    function exo.finish() W.finished = W.finished + 1 end
    function exo.fail(why) W.failed = why end
    function exo.send_out(c) c.in_zone = false; W.sent_out = (W.sent_out or 0) + 1 end
    function exo.leave_behind(id) W.R.roster[id].status = "retired"; W.left_behind = (W.left_behind or 0) + 1 end
    function exo.log(event, fields) table.insert(W.logs, event) end
    return W
end

local function say(c, text) return stages.on_say(W.exo, W.R, c, text) end
local function tick(k) for _ = 1, (k or 1) do W.t = W.t + 1; stages.tick(W.exo, W.R, W.t) end end
local function last(c) local m = W.msgs[c.id]; return m[#m] or "" end
local function told(pat)
    for _, s in ipairs(W.all) do if string.find(s, pat, 1, true) then return true end end
    return false
end
local function count_spawns(tag)
    local n = 0
    for _, s in ipairs(W.spawns) do if s.tag == tag then n = n + 1 end end
    return n
end
local function kill(npc)
    npc.alive = false
    local info = W.R.mobs[npc.id]
    W.R.mobs[npc.id] = nil
    npc.hate = {}   -- the engine wipes the hate list before death_complete
    stages.on_npc_death(W.exo, W.R, info, npc)
end
local function plain(t, seen)
    for k, v in pairs(t) do
        local tk, tv = type(k), type(v)
        if tk ~= "string" and tk ~= "number" then return false end
        if tv == "table" then if not plain(v, seen) then return false end
        elseif tv ~= "string" and tv ~= "number" and tv ~= "boolean" then return false end
    end
    return true
end
local function copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = copy(v) end
    return o
end

local results = {}
local function test(name, f)
    local f0 = failed
    local ok, err = pcall(f)
    if not ok then failed = failed + 1; print("  ERROR " .. name .. ": " .. tostring(err)) end
    if W and W.R then
        check(name, plain(W.R.riddle or {}) and plain(W.R.towers or {}) and plain(W.R.winch or {}) and
            plain(W.R.gate or {}) and plain(W.R.exit or {}), "stage state is plain data")
    end
    print(string.format("%-42s %s", name, failed == f0 and "ok" or "FAILED"))
end

-- Captains with hate lists, ending in stage lock; A (1) and B (2) become readers
local function to_lock(n)
    math.randomseed(7)
    new_world(n or 3)
    local A, B = W.clients[1], W.clients[2]
    W.exo.set_stage("captains")
    local veyr = W.exo.spawn("veyr", cfg.spots.veyr, "veyr")
    veyr.hate = { { ent = B, hate = 50 }, { ent = A, hate = 100 } }
    tick()
    kill(veyr)
    check("captains", #W.exo.mobs_of("wave_chamber") >= 1 and #W.exo.mobs_of("orra") == 0, "the chamber guard before Orra")
    for _, g in ipairs(W.exo.mobs_of("wave_chamber")) do kill(g) end
    tick()
    local orra = W.exo.mobs_of("orra")[1]
    orra.hate = { { ent = A, hate = 100 }, { ent = B, hate = 90 } }
    tick()
    kill(orra)
end

local function wrong_answer(r)
    local p = (r.answer.post % 3) + 1
    return p, r.answer.gesture
end

-- ---------------------------------------------------------------------------- captains + lock
test("captains: readers from hate lists, lock", function()
    to_lock(3)
    local g = "captains"
    eqv(g, W.R.stage, "lock", "stage")
    eqv(g, W.R.riddle.readers.a, 1, "reader a (Veyr snapshot top)")
    eqv(g, W.R.riddle.readers.b, 2, "reader b (Orra top other than a)")
    check(g, string.find(table.concat(W.msgs[1], "\n"), W.R.riddle.clue_a, 1, true) ~= nil, "A got clue_a")
    check(g, string.find(table.concat(W.msgs[2], "\n"), W.R.riddle.clue_b, 1, true) ~= nil, "B got clue_b")
    eqv(g, #W.exo.mobs_of("post"), 3, "three posts")
    eqv(g, W.exo.mobs_of("post_2")[1].name, "Oath_Post_II", "post name")
end)

test("captains: fallback readers, solo test", function()
    math.randomseed(3)
    new_world(1, { test = true })
    W.exo.set_stage("captains")
    kill(W.exo.spawn("veyr", cfg.spots.veyr, "veyr"))
    for _, g in ipairs(W.exo.mobs_of("wave_chamber")) do kill(g) end
    tick()
    kill(W.exo.mobs_of("orra")[1])
    eqv("fallback", W.R.riddle.readers.a, 1, "a")
    eqv("fallback", W.R.riddle.readers.b, 1, "b (same character)")
    eqv("fallback", W.R.stage, "lock", "stage")
end)

test("lock: wrong answer, stale nonce, right", function()
    to_lock(3)
    local g = "lock"
    local r = W.R.riddle
    local C = W.clients[3]
    move(C, cfg.spots.posts[1])
    local n0 = r.nonce
    local p, ges = wrong_answer(r)
    check(g, say(C, "exo answer " .. p .. " " .. ges .. " " .. n0), "handled")
    eqv(g, W.R.alarm, cfg.lock.wrong_alarm, "alarm after wrong")
    check(g, r.nonce ~= n0, "nonce changed")
    eqv(g, r.lockout_until, W.t + cfg.lock.lockout_seconds, "lockout")
    -- stale click: no penalty
    say(C, "exo answer " .. p .. " " .. ges .. " " .. n0)
    eqv(g, W.R.alarm, cfg.lock.wrong_alarm, "stale nonce no alarm")
    check(g, string.find(last(C), "out of date", 1, true), "stale message")
    -- right answer during lockout is refused
    local right = "exo answer " .. r.answer.post .. " " .. r.answer.gesture .. " "
    say(C, right .. r.nonce)
    check(g, string.find(last(C), "silent", 1, true), "lockout message")
    eqv(g, W.R.stage, "lock", "still lock")
    -- a reader may not answer with 3+ active
    W.t = W.t + cfg.lock.lockout_seconds
    move(W.clients[1], cfg.spots.posts[1])
    say(W.clients[1], right .. r.nonce)
    check(g, string.find(last(W.clients[1]), "reader", 1, true), "reader refused")
    -- too far
    move(C, cfg.spots.arrive, 200)
    say(C, right .. r.nonce)
    check(g, string.find(last(C), "Too far", 1, true), "too far")
    move(C, cfg.spots.posts[2])
    say(C, "EXO Answer " .. r.answer.post .. " " .. string.upper(r.answer.gesture) .. " " .. r.nonce)
    eqv(g, W.R.stage, "towers", "stage towers")
    check(g, W.checkpoints.lock, "checkpoint lock")
    check(g, doors[cfg.spots.lock_door] and doors[cfg.spots.lock_door].open, "door opened")
    eqv(g, #W.alarms, 1, "one alarm only")
    check(g, say(C, right .. r.nonce), "repeat click handled")
    eqv(g, W.R.alarm, cfg.lock.wrong_alarm, "repeat click no alarm")
    check(g, not say(C, "exo status"), "exo status not ours")
    check(g, not say(C, "hello"), "plain text not ours")
end)

test("lock: hint and guide timing, Silver flag", function()
    to_lock(3)
    local g = "hint"
    local r = W.R.riddle
    local C = W.clients[3]
    W.t = r.open_at + 5
    say(C, "exo hint")
    check(g, string.find(last(C), "25 seconds", 1, true), "hint not yet: " .. last(C))
    W.t = r.open_at + cfg.lock.hint_seconds
    say(C, "exo hint")
    check(g, told(r.hint), "hint told")
    say(C, "exo guide")
    check(g, string.find(last(C), "guided answer comes in", 1, true), "guide not yet")
    W.t = r.open_at + cfg.lock.guided_seconds
    say(C, "exo guide confirm")
    check(g, string.find(last(C), "first", 1, true), "confirm needs the first click")
    eqv(g, W.R.flags.guided, false, "not guided yet")
    say(C, "exo guide")
    check(g, string.find(last(C), "Silver", 1, true), "cost stated")
    eqv(g, W.R.flags.guided, false, "first click does not guide")
    say(C, "exo guide confirm")
    eqv(g, W.R.flags.guided, true, "guided flag")
    check(g, told(r.guided), "guided text told")
    move(C, cfg.spots.posts[1])
    local lines = stages.status_lines(W.exo, W.R, C)
    local grid = 0
    for _, l in ipairs(lines) do if string.find(l, "^Post ") then grid = grid + 1 end end
    eqv(g, grid, 3, "answer grid lines")
    check(g, string.find(table.concat(lines, "\n"), "exo answer 1 bow " .. r.nonce, 1, true), "nonce in link")
end)

test("lock: reader linkdead hands fragment on", function()
    to_lock(4)
    W.R.roster[2].status = "linkdead"
    W.clients[2].in_zone = false
    tick()
    eqv("reader", W.R.riddle.readers.b, 3, "fragment b moved")
    check("reader", string.find(table.concat(W.msgs[3], "\n"), W.R.riddle.clue_b, 1, true), "new reader told")
end)

-- ---------------------------------------------------------------------------- towers
local function to_towers(n, opts)
    math.randomseed(11)
    new_world(n or 2, opts)
    W.exo.set_stage("towers")
    move(W.clients[1], cfg.spots.standards.west)
    if W.clients[2] then move(W.clients[2], cfg.spots.standards.east) end
end

local NEED = cfg.towers.hold_seconds
local function kill_vor() for _, v in ipairs(W.exo.mobs_of("vor")) do kill(v) end end

-- west at t0, east at t0 + gap; tick until both could be full
local function pair(gap)
    local A, B = W.clients[1], W.clients[2]
    say(A, "exo channel west")
    tick(gap)
    say(B, "exo channel east")
    tick(NEED + 1)
end

test("towers: spawns, both held to full + Vor dead = pass; waves on their cadence", function()
    to_towers(2)
    eqv("towers", #W.exo.mobs_of("sentry"), 2, "sentries")
    eqv("towers", #W.exo.mobs_of("vor"), 1, "vor")
    eqv("towers", #W.exo.mobs_of("standard"), 2, "standards")
    pair(2)
    check("towers", W.R.towers.fill.west >= NEED and W.R.towers.fill.east >= NEED, "both full")
    eqv("towers", W.R.stage, "towers", "Vor still up: no pass")
    check("towers", told("bring down Jailer Vor"), "told about Vor")
    eqv("towers", count_spawns("wave_towers"), 0, "a duo holding: nobody free, no tower wave")
    kill_vor()
    tick()
    eqv("towers", W.R.stage, "winch", "stage winch")
    check("towers", W.checkpoints.towers, "checkpoint towers")
end)

test("towers: waves sized for the members not holding, lured onto them; none at all for 1 or 2; winch alike", function()
    to_towers(3)
    local A, B, C = W.clients[1], W.clients[2], W.clients[3]
    say(A, "exo channel west")
    say(B, "exo channel east")
    tick(cfg.waves.towers.every + 1)
    local waves = W.exo.mobs_of("wave_towers")
    eqv("waves", #waves, stages.wave_size(cfg, "towers", 1), "sized for one free member")
    check("waves", #waves > 0 and waves[1].hate[1] and waves[1].hate[1].ent == C, "it goes for the free member, not a holder")
    -- a duo, holding or not: no tower wave at all
    to_towers(2)
    tick(3 * cfg.waves.towers.every + 1)
    eqv("waves", count_spawns("wave_towers"), 0, "a duo never gets a tower wave")
end)

test("towers: a side fills only while the partner holds (sync window), and decays unattended", function()
    to_towers(2)
    local A, B = W.clients[1], W.clients[2]
    say(A, "exo channel west")
    tick(cfg.towers.sync_seconds + 5)
    local f = W.R.towers.fill.west
    check("sync", f <= 1, "alone: no fill beyond the first second (" .. f .. ")")
    say(B, "exo channel east")
    tick(20)
    check("sync", W.R.towers.fill.west >= 19 and W.R.towers.fill.east >= 19, "both fill together")
    A.x = A.x + 6
    tick()
    local w0 = W.R.towers.fill.west
    tick(10)
    check("sync", W.R.towers.fill.west < w0 and W.R.towers.fill.west >= w0 - 10 * cfg.towers.decay_per_second - 1e-6, "west decays slowly")
    check("sync", W.R.towers.fill.east > 20 and W.R.towers.fill.east <= 20 + cfg.towers.sync_seconds + 1, "east stops after the sync window")
end)

test("towers: channel broken by movement and damage (fill kept)", function()
    to_towers(2)
    local A, B = W.clients[1], W.clients[2]
    say(A, "exo channel west")
    say(B, "exo channel east")
    tick(10)
    A.x = A.x + 6
    tick()
    check("break", W.R.towers.ch.west == nil and W.R.towers.fill.west >= 9, "moved breaks, fill kept")
    check("break", told("moved"), "move told")
    W.R.hit_at[2] = W.t
    tick()
    check("break", W.R.towers.ch.east == nil, "damage breaks")
    check("break", told("was struck"), "damage told")
    move(A, cfg.spots.standards.west)
    say(A, "exo channel west")
    A.hp = 0
    tick()
    check("break", W.R.towers.ch.west == nil and told("fell"), "death breaks")
end)

test("towers: same character, normal vs test mode", function()
    to_towers(2)
    local A = W.clients[1]
    say(A, "exo channel west")
    say(A, "exo channel west")
    check("solo", string.find(last(A), "already channelling", 1, true), "already channelling")
    move(A, cfg.spots.standards.east)
    say(A, "exo channel east")
    check("solo", string.find(last(A), "Another member", 1, true), "refused outside test")
    check("solo", W.R.towers.ch.east == nil, "no east channel")

    to_towers(1, { test = true })
    A = W.clients[1]
    say(A, "exo channel west")
    tick(NEED)
    check("solo", W.R.towers.fill.west >= NEED, "west full alone in test")
    move(A, cfg.spots.standards.east)
    say(A, "exo channel east")
    check("solo", W.R.towers.ch.east ~= nil, "allowed in test")
    tick(NEED)
    kill_vor(); tick()
    eqv("solo", W.R.stage, "winch", "test pair passes")
end)

test("towers: Heroic bell right / wrong / expiry", function()
    to_towers(2, { difficulty = "heroic" })
    kill_vor()
    pair(1)
    eqv("bell", W.R.stage, "towers", "bell holds the stage")
    local b = W.R.towers.bell
    check("bell", b ~= nil, "bell generated")
    say(W.clients[1], "exo bell " .. b.answer_index)
    eqv("bell", W.R.flags.bell, true, "right")
    eqv("bell", W.R.alarm, 0, "no alarm")
    eqv("bell", W.R.stage, "winch", "on to winch")

    to_towers(2, { difficulty = "heroic" })
    kill_vor()
    pair(1)
    b = W.R.towers.bell
    say(W.clients[2], "exo bell " .. ((b.answer_index % 4) + 1))
    eqv("bell", W.R.flags.bell, false, "wrong")
    eqv("bell", W.R.alarm, cfg.bell.alarm, "alarm once")
    eqv("bell", W.R.stage, "winch", "on to winch after miss")

    to_towers(2, { difficulty = "heroic" })
    kill_vor()
    pair(1)
    move(W.clients[1], cfg.spots.arrive)
    say(W.clients[1], "exo bell 1")
    check("bell", string.find(last(W.clients[1]), "Too far", 1, true), "far refused")
    tick(cfg.bell.seconds)
    eqv("bell", W.R.flags.bell, false, "expiry")
    eqv("bell", W.R.alarm, cfg.bell.alarm, "expiry alarm once")
    tick(5)
    eqv("bell", W.R.alarm, cfg.bell.alarm, "still once")
end)

-- ---------------------------------------------------------------------------- winch
local function to_winch(n, opts)
    new_world(n or 2, opts)
    W.exo.set_stage("winch")
    move(W.clients[1], cfg.spots.winch)
end

local function segment(c)
    for _, g in ipairs(W.exo.mobs_of("wave_winch")) do kill(g) end   -- (a wave jams the winch until cleared)
    say(c, "exo winch")
    tick(cfg.winch.segment_seconds)
end

test("winch: segments, spawns, lever and confirm", function()
    to_winch(2)
    local g = "winch"
    local A, B = W.clients[1], W.clients[2]
    eqv(g, count_spawns("winch_0"), 1, "spawn at 0")
    eqv(g, #W.exo.mobs_of("winch"), 1, "winch prop")
    -- broken segment does not count
    say(A, "exo winch")
    tick(2)
    A.x = A.x + 6
    tick()
    eqv(g, W.R.winch.segments, 0, "broken segment not counted")
    move(A, cfg.spots.winch)
    say(B, "exo winch")
    check(g, string.find(last(B), "Too far", 1, true), "too far")
    for i = 1, 12 do
        segment(A)
        if i == 2 then
            tick()
            say(A, "exo winch")
            check(g, string.find(last(A), "jammed", 1, true) ~= nil and W.R.winch.seg == nil, "a wave jams the winch")
        end
        if i == 3 then eqv(g, count_spawns("winch_cantor1"), 0, "no cantor at 30") end
        if i == 4 then eqv(g, count_spawns("winch_cantor1"), 1, "cantor at 40") end
    end
    eqv(g, W.R.winch.segments, 12, "12 segments")
    eqv(g, count_spawns("winch_0"), 1, "0 once")
    eqv(g, count_spawns("winch_cantor1"), 1, "40 once")
    eqv(g, count_spawns("winch_cantor2"), 0, "one cantor for a small raid")
    local n36, at36 = stages.cantors(cfg, 36)
    local n18, at18 = stages.cantors(cfg, 18)
    local n6, at6 = stages.cantors(cfg, 6)
    eqv(g, n36 * 100 + at36, 310, "36: 3 cantors at 10 s")
    eqv(g, n18 * 100 + at18, 230, "18: 2 cantors at 30 s")
    eqv(g, n6 * 100 + at6, 140, "6: 1 cantor at 40 s")
    local per = stages.wave_size(cfg, "winch", 2)
    eqv(g, count_spawns("wave_winch"), per * 5, "a wave every 2 segments (2..10)")
    eqv(g, count_spawns("winch_far"), 1, "far sentry")
    eqv(g, #W.exo.mobs_of("lever"), 1, "lever")
    local cantor = W.exo.mobs_of("winch_cantor1")[1]
    eqv(g, cantor.y, cfg.spots.cantor_pads[2][2], "cantor on picked pad")
    say(A, "exo winch")
    check(g, string.find(last(A), "warded pike", 1, true), "full")
    -- lever, confirm too late: segments kept
    move(B, cfg.spots.lever)
    say(B, "exo lever")
    W.t = W.t + cfg.winch.lever_confirm_seconds + 1
    say(A, "exo confirm")
    check(g, string.find(last(A), "Too late", 1, true), "too late")
    eqv(g, W.R.winch.segments, 12, "segments kept")
    eqv(g, W.R.stage, "winch", "still winch")
    -- same character may not confirm outside test
    move(A, cfg.spots.lever)
    say(A, "exo lever")
    move(A, cfg.spots.winch)
    say(A, "exo confirm")
    check(g, string.find(last(A), "at the ring and the pikes at once", 1, true), "same char refused")
    tick(cfg.winch.lever_confirm_seconds + 1)
    check(g, W.R.winch.lever == nil and W.R.stage == "winch", "lever expires on tick")
    -- build 8 names: exo ring / exo break the ring, exo draw draws the last pike
    say(B, "exo break")
    check(g, W.R.winch.lever ~= nil, "exo break breaks the ring")
    W.t = W.t + 3
    say(A, "exo draw")
    eqv(g, W.R.stage, "gate", "gate")
    check(g, W.checkpoints.winch, "checkpoint winch")
end)

test("winch: test mode solo lever and confirm", function()
    to_winch(1, { test = true })
    W.R.winch.segments = 12
    local A = W.clients[1]
    say(A, "exo lever")
    check("winch-test", string.find(last(A), "not wound", 1, true) == nil, "lever usable")
    -- lever prop only after the progress check ran
    stages.enter(W.exo, W.R, "winch")
    move(A, cfg.spots.lever)
    say(A, "exo lever")
    W.t = W.t + 30
    move(A, cfg.spots.winch)
    say(A, "exo confirm")
    eqv("winch-test", W.R.stage, "gate", "solo confirm in test")
end)

-- ---------------------------------------------------------------------------- gate + exit
test("gate: Thane's death -> exit", function()
    new_world(2)
    W.exo.set_stage("gate")
    local thane = W.exo.mobs_of("thane")[1]
    check("gate", thane ~= nil, "thane up")
    eqv("gate", #W.exo.mobs_of("oathguard"), 0, "no guard below 75")
    kill(thane)
    check("gate", W.checkpoints.thane, "checkpoint thane")
    eqv("gate", W.R.stage, "exit", "exit")

    new_world(2)
    W.R.alarm = 75
    W.exo.set_stage("gate")
    eqv("gate", #W.exo.mobs_of("oathguard"), 1, "guard at 75")
end)

test("exit (proximity_counts = true, the old rule): hold, missing, linkdead, retired, finish", function()
    cfg.exit.proximity_counts = true
    new_world(4)
    local g = "exit"
    W.R.deadline = W.t + 1000
    W.exo.set_stage("exit")
    for i = 1, 3 do move(W.clients[i], cfg.spots.exit) end
    move(W.clients[4], cfg.spots.exit, 100)
    tick()
    eqv(g, W.R.exit.held, 0, "outside blocks")
    check(g, told("Name4"), "missing named")
    move(W.clients[4], cfg.spots.exit, 10)
    tick(4)
    eqv(g, W.R.exit.held, 4, "held 4")
    move(W.clients[2], cfg.spots.exit, 50)
    tick()
    eqv(g, W.R.exit.held, 0, "step out resets")
    move(W.clients[2], cfg.spots.exit)
    W.R.roster[3].status = "linkdead"
    W.clients[3].in_zone = false
    tick(cfg.exit.hold_seconds + 1)
    eqv(g, W.finished, 0, "linkdead blocks")
    W.R.roster[3].status = "retired"
    tick(cfg.exit.hold_seconds)
    eqv(g, W.finished, 1, "finished")
    check(g, W.checkpoints.exit, "checkpoint exit")
    tick(5)
    eqv(g, W.finished, 1, "finish once")
    cfg.exit.proximity_counts = false
end)

test("exit (build 8): the Way Out: hail/leave each, standing in the circle is not enough, settle when all are out", function()
    new_world(3)
    local g = "way out"
    W.R.deadline = W.t + 1000
    W.exo.set_stage("exit")
    eqv(g, #W.exo.mobs_of("way_out"), 1, "the Way Out stands at the exit")
    for i = 1, 3 do move(W.clients[i], cfg.spots.exit) end
    tick(cfg.exit.hold_seconds + 2)
    eqv(g, W.finished, 0, "standing in the circle does not finish")
    local A, B, C = W.clients[1], W.clients[2], W.clients[3]
    move(C, cfg.spots.exit, 100)
    say(C, "exo leave")
    check(g, string.find(last(C), "Too far", 1, true), "too far from it")
    say(A, "exo leave")
    check(g, W.R.roster[1].escaped and not A.in_zone and told("Name1 steps through"), "A out")
    say(B, "exo leave")
    eqv(g, W.finished, 0, "C still in the castle")
    -- C goes down for good (retired by core): nobody left who could follow -> the run settles
    W.R.roster[3].status = "retired"
    tick()
    eqv(g, W.finished, 1, "settled when nobody is left")
    check(g, W.checkpoints.exit, "checkpoint exit")

    -- a linkdead member (inside the return grace) is waited for until the Way Out closes, then carried out with
    -- the raid (build 14: finished, never left behind); with someone out it is a success
    new_world(2)
    W.R.deadline = W.t + 1000
    W.exo.set_stage("exit")
    move(W.clients[1], cfg.spots.exit)
    say(W.clients[1], "exo leave")
    W.R.roster[2].status = "linkdead"
    W.clients[2].in_zone = false
    tick(5)
    eqv(g, W.finished, 0, "a linkdead member is waited for")
    tick(cfg.exit.open_seconds)
    eqv(g, W.finished, 1, "closed: settled")
    eqv(g, W.left_behind or 0, 0, "the linkdead member is not left behind")
    check(g, W.R.roster[2].escaped and W.R.roster[2].carried and W.R.roster[2].status == "linkdead", "carried out")
    check(g, not told("Left behind: Name2"), "not named as left behind")

    -- nobody out when it closes: the run fails
    new_world(1)
    W.R.deadline = W.t + 1000
    W.exo.set_stage("exit")
    tick(cfg.exit.open_seconds + 1)
    eqv(g, W.failed, "time ran out", "nobody out: failed")
    eqv(g, W.finished, 0, "no finish")

    -- test runs: open_seconds x time scale; the window never runs past the deadline
    new_world(1, { test = true })
    W.exo.time_scale = function() return 0.25 end
    W.R.deadline = W.t + 5
    W.exo.set_stage("exit")
    eqv(g, W.R.exit.closes_at, W.t + 5, "capped at the deadline")
end)

test("exit: the clock wins a tie", function()
    new_world(1)
    W.R.deadline = W.t + 3
    W.exo.set_stage("exit")
    move(W.clients[1], cfg.spots.exit)
    tick(10)
    eqv("tie", W.finished, 0, "no finish after the deadline")
end)

-- ---------------------------------------------------------------------------- reload
test("reload: re-enter keeps winch segments and riddle facts", function()
    to_lock(3)
    local r0 = copy(W.R.riddle)
    -- simulated reload in lock: state copied, world mobs gone, stage re-entered
    local R2 = copy(W.R)
    for _, npc in pairs(W.npcs) do npc.alive = false end
    W.R = R2
    W.R.mobs = {}
    stages.enter(W.exo, W.R, "lock")
    eqv("reload", W.R.riddle.answer.post, r0.answer.post, "answer post kept")
    eqv("reload", W.R.riddle.oath, r0.oath, "oath kept")
    eqv("reload", W.R.riddle.nonce, r0.nonce, "nonce kept")
    eqv("reload", W.R.riddle.readers.b, r0.readers.b, "readers kept")
    eqv("reload", #W.exo.mobs_of("post"), 3, "posts respawned")

    to_winch(2)
    for _ = 1, 9 do segment(W.clients[1]) end   -- progress 45: 0, 20, 40 spawned
    kill(W.exo.mobs_of("winch_0")[1])
    local R3 = copy(W.R)
    for _, npc in pairs(W.npcs) do npc.alive = false end
    W.R = R3
    W.R.mobs = {}
    stages.enter(W.exo, W.R, "winch")
    eqv("reload", W.R.winch.segments, 9, "segments kept")
    eqv("reload", count_spawns("winch_0"), 1, "killed mob not back")
    eqv("reload", count_spawns("winch_cantor1"), 2, "live mob respawned once")
    eqv("reload", #W.exo.mobs_of("winch"), 1, "winch prop back")
    stages.enter(W.exo, W.R, "winch")
    eqv("reload", count_spawns("winch_cantor1"), 2, "enter twice: no duplicates")
end)

test("prompts: once per 15 s per prop", function()
    to_winch(2)
    local A = W.clients[1]
    local n0 = #W.msgs[1]
    stages.prompts(W.exo, W.R, W.t)
    stages.prompts(W.exo, W.R, W.t + 5)
    eqv("prompts", #W.msgs[1] - n0, 1, "one prompt")
    check("prompts", string.find(last(A), "exo pikes", 1, true), "pikes link")
    stages.prompts(W.exo, W.R, W.t + 15)
    eqv("prompts", #W.msgs[1] - n0, 2, "again after 15 s")
    eqv("prompts", #W.msgs[2], 0, "B far: no prompt")
end)

test("winch: a solo never gets a winch wave (nobody free beside the turner); a duo does", function()
    for _, n in ipairs({ 1, 2 }) do
        to_winch(n)
        for _ = 1, cfg.waves.winch.every_segments do segment(W.clients[1]) end
        tick()
        eqv("waves", count_spawns("wave_winch"), n == 1 and 0 or stages.wave_size(cfg, "winch", 1), n .. " members")
    end
end)

-- ---------------------------------------------------------------------------- the live (vague) wording
test("vague: a broken hold gutters; the tower floor and the jammed winch tell, never instruct", function()
    cfg.text.hints = "vague"
    to_towers(2)
    local A, B = W.clients[1], W.clients[2]
    check("vague", told("Two cold standards stand on the tower floor."), "towers entry tells")
    check("vague", not told("exo channel"), "no command named")
    say(A, "exo channel west")
    say(B, "exo channel east")
    check("vague", string.find(last(A), "The west standard's flame answers you.", 1, true) ~= nil, "the channel answers")
    tick(3)
    A.x = A.x + 6
    tick()
    check("vague", told("The west standard's flame gutters."), "a break gutters")
    check("vague", not told("percent"), "no percent")
    to_winch(2)
    local C = W.clients[1]
    W.exo.spawn("sentry", cfg.spots.winch, "wave_winch")
    say(C, "exo winch")
    check("vague", last(C) == "The pikes will not move.", "jam: " .. last(C))
    cfg.text.hints = "explicit"
end)

print(failed == 0 and "ALL OK" or (failed .. " check(s) failed"))
return failed == 0
