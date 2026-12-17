-- Unit tests for exodus_director over a small hand-made fake world (no mock_eq needed).
-- Run from the exodus folder: python test/run.py test/test_director.lua

local cfg = require("exodus_config")
-- (these tests check the explicit wording; the vague (live) lines have their own tests below)
cfg.text.hints = "explicit"
local director = require("exodus_director")

local NEXT_ID = 1000   -- entity ids never repeat across tests, as in one zone process

-- ---------------------------------------------------------------------------- fakes
local INVALID = { valid = false }

local function dist2(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

-- A member. Damage() mimics scale.on_player_damage for a marked special (the exact amount lands unless the
-- member is invulnerable) and the death path (W.on_lethal: a rescue or a real death).
local function new_client(W, cid, name, x, maxhp)
    local c = { valid = true, cid = cid, name = name, x = x, y = 0, z = 0, hp = maxhp or 1000, maxhp = maxhp or 1000,
                status = "active", hits = {}, buffs = {}, fx = {}, pushes = {} }
    function c:CharacterID() return self.cid end
    function c:GetX() return self.x end
    function c:GetCleanName() return self.name end
    function c:GetMaxHP() return self.maxhp end
    function c:IsClient() return true end
    function c:CastToClient() return self end
    function c:CalculateDistance(o) return dist2(self, o) end
    function c:SendSpellEffect(id) table.insert(self.fx, id) end
    function c:ApplySpellBuff(id, ticks) self.buffs[id] = ticks; self.applied = (self.applied or 0) + 1 end
    function c:FindBuff(id) return self.buffs[id] ~= nil end
    function c:BuffFadeBySpellID(id) self.buffs[id] = nil end
    function c:DoKnockback(npc, back, up) table.insert(self.pushes, { from = npc:GetID(), back = back, up = up }) end
    function c:Damage(from, amount, spell_id, skill, avoidable, slot, tic)
        local mark = W.R.special_hit and W.R.special_hit[from:GetID()]
        local h = { from = from:GetID(), amount = amount, spell_id = spell_id, skill = skill, avoidable = avoidable,
                    tic = tic or false, class = mark and mark.class }
        table.insert(self.hits, h)
        if self.invul then return end
        if mark and mark.char_id == self.cid then mark.landed = mark.amount end
        self.hp = self.hp - amount
        if self.hp <= 0 and W.on_lethal then W.on_lethal(self) end
    end
    table.insert(W.clients, c)
    return c
end

local function new_npc(W, kind, spot, tag)
    NEXT_ID = NEXT_ID + 1
    local n = { valid = true, id = NEXT_ID, kind = kind, tag = tag, x = spot[1], y = spot[2], z = spot[3],
                h = spot[4], hate = {}, moves = 0, wiped = 0, gm = {}, ratio = 100, stunned = false, mezzed = false,
                hp = 100000, maxhp = 100000, stats = {}, casts = {}, fx = {}, hate_amt = {} }
    function n:GetID() return self.id end
    function n:GetNPCTypeID() return cfg.npc[self.kind] end
    function n:GetX() return self.x end
    function n:GetY() return self.y end
    function n:GetZ() return self.z end
    function n:GetHeading() return self.h end
    function n:GetCleanName() return self.kind end
    function n:CalculateDistance(x, y, z)
        if type(x) == "table" then return dist2(self, x) end
        return math.sqrt((self.x - x) ^ 2 + (self.y - y) ^ 2 + (self.z - z) ^ 2)
    end
    function n:IsEngaged() return #self.hate > 0 end
    function n:GetHateTop() return self.hate[1] or INVALID end
    function n:GetHateAmount(c) return self.hate_amt[c] or 0 end
    function n:GetMaxHP() return self.maxhp end
    function n:GetHP() return self.hp end
    function n:SetHP(v) self.hp = math.min(v, self.maxhp) end
    function n:ModifyNPCStat(k, v) self.stats[k] = v end
    function n:SendBeginCast(id, ms) table.insert(self.casts, { id = id, ms = ms, t = W.t }) end
    function n:SendSpellEffect(id) table.insert(self.fx, id) end
    function n:WipeHateList() self.hate = {}; self.wiped = self.wiped + 1 end
    function n:AddToHateList(c, amt)
        self.hate_amt[c] = (self.hate_amt[c] or 0) + (amt or 0)
        for i, e in ipairs(self.hate) do
            if e == c then
                if amt and amt >= 100 then table.remove(self.hate, i); table.insert(self.hate, 1, c) end
                return
            end
        end
        if amt and amt >= 100 then table.insert(self.hate, 1, c) else table.insert(self.hate, c) end
    end
    function n:SetTarget(c) self.target = c end
    function n:SetRunning(b) self.running = b end
    function n:MoveTo(x, y, z, h, save) self.moves = self.moves + 1; self.dest = { x, y, z } end
    function n:GMMove(x, y, z, h) self.x, self.y, self.z, self.h = x, y, z, h; table.insert(self.gm, { x, y, z }) end
    function n:FaceTarget(c) self.faced = c end
    function n:StopNavigation() self.dest = nil end
    function n:IsStunned() return self.stunned end
    function n:IsMezzed() return self.mezzed end
    function n:GetHPRatio() return self.ratio end
    W.npcs[n.id] = n
    return n
end

local function new_world(opts)
    opts = opts or {}
    local W = { t = 100000, clients = {}, npcs = {}, said = {}, marquees = {}, logs = {}, spawns = {}, aggroed = {} }
    W.R = { stage = opts.stage or "towers", D = 5000, H = opts.H or 10000, difficulty = opts.difficulty or "normal",
            alarm = 0, alarm_fired = {}, flags = {}, mobs = {}, start_n = opts.n or 6, started_at = W.t,
            director = { heralds = {}, pursuit = {}, specials = {}, picks = {} } }
    W.randf = function(a, b) return a end
    local exo = { cfg = cfg }
    W.exo = exo
    function exo.R() return W.R end
    function exo.now() return W.t end
    function exo.rand(a, b) return W.randf(a, b) end
    W.msgs = {}
    function exo.tell_all(color, text) table.insert(W.said, text) end
    function exo.msg(c, color, text) W.msgs[c.name] = W.msgs[c.name] or {}; table.insert(W.msgs[c.name], text) end
    W.pmarquee = {}
    function exo.marquee(c, text) W.pmarquee[c.name] = text; exo.msg(c, 15, text) end
    function exo.names(list) return table.concat(list, ", ") end
    W.slog = {}
    function exo.marquee_all(text) table.insert(W.marquees, text); table.insert(W.said, text) end
    function exo.log(event, fields) table.insert(W.logs, event); table.insert(W.slog, { ev = event, f = fields }) end
    function exo.n() return W.R.size_override or W.R.start_n end
    function exo.living_clients()
        local out = {}
        for _, c in ipairs(W.clients) do
            if c.hp > 0 and c.status == "active" then table.insert(out, c) end
        end
        return out
    end
    function exo.active_clients()
        local out = {}
        for _, c in ipairs(W.clients) do
            if c.status == "active" then table.insert(out, c) end
        end
        return out
    end
    function exo.spawn(kind, spot, tag)
        local n = new_npc(W, kind, spot, tag)
        W.R.mobs[n.id] = { kind = kind, tag = tag }
        table.insert(W.spawns, { kind = kind, tag = tag, spot = spot, id = n.id })
        W.director.on_npc_spawn(exo, W.R, W.R.mobs[n.id], n)
        return n
    end
    function exo.aggro(npc) W.aggroed[npc.id] = true end
    function exo.mob(id)
        local n = W.npcs[id]
        if n and not n.dead and W.R.mobs[id] then return n end
        W.R.mobs[id] = nil
        return nil
    end
    function exo.mobs_of(k)
        local out = {}
        for id, info in pairs(W.R.mobs) do
            local n = W.npcs[id]
            if n and not n.dead and (info.kind == k or info.tag == k) then table.insert(out, n) end
        end
        table.sort(out, function(a, b) return a.id < b.id end)
        return out
    end
    function exo.depop(k)
        for _, n in ipairs(exo.mobs_of(k)) do n.dead = true; W.R.mobs[n.id] = nil end
    end
    function exo.add_alarm(n, reason)   -- mimics core
        local old = W.R.alarm
        W.R.alarm = math.min(cfg.alarm.max, old + n)
        W.director.on_alarm(exo, W.R, old, W.R.alarm)
    end
    W.director = director
    function W.tick(secs)
        for _ = 1, secs or 1 do
            W.t = W.t + 1
            W.director.tick(exo, W.R, W.t)
        end
    end
    function W.kill(npc)
        npc.dead = true
        local info = W.R.mobs[npc.id]
        W.R.mobs[npc.id] = nil
        W.director.on_npc_death(exo, W.R, info, npc)
    end
    function W.count(kind)
        local k = 0
        for _, s in ipairs(W.spawns) do if s.kind == kind then k = k + 1 end end
        return k
    end
    function W.said_has(pat)
        for _, s in ipairs(W.said) do if s:find(pat) then return true end end
        return false
    end
    return W
end

-- ---------------------------------------------------------------------------- harness
local fails, count = 0, 0
local function check(cond, msg) if not cond then error(msg, 2) end end
local function test(name, fn)
    count = count + 1
    local ok, err = pcall(fn)
    if ok then print("ok   " .. name) else fails = fails + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

local function herald_npc(W, i) return W.npcs[W.R.director.heralds[i].id] end
local function to_of(W, i)
    local h = W.R.director.heralds[i]
    return cfg.spots.herald_lanes[i][h.lane][2]
end
-- move the herald a step toward its lane end each tick
local function step_toward(n, to, step)
    local dx, dy = to[1] - n.x, to[2] - n.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d <= step then n.x, n.y = to[1], to[2] else n.x, n.y = n.x + dx / d * step, n.y + dy / d * step end
end

-- ---------------------------------------------------------------------------- picks and heralds
test("picks stored once and stable", function()
    local W = new_world({ stage = "captains" })
    W.randf = function(a, b) return b end
    director.on_stage(W.exo, W.R, "captains")
    local p = W.R.director.picks
    check(p.lanes[1] == 2 and p.lanes[2] == 2 and p.lanes[3] == 2 and p.cantor == 2, "first picks")
    W.randf = function(a, b) return a end
    director.on_stage(W.exo, W.R, "captains")
    check(p.lanes[1] == 2 and p.cantor == 2, "picks changed on a second call")
end)

test("herald killed in time: no alarm, announced", function()
    local W = new_world()
    new_client(W, 1, "Ann", -400)
    director.on_stage(W.exo, W.R, "towers")
    local n = herald_npc(W, 1)
    check(n and W.count("herald") == 1, "herald spawned")
    check(not W.aggroed[n.id], "herald must not be aggro'd")
    check(W.said_has("north lane"), "lane announced")
    check(n.x == cfg.spots.herald_lanes[1][1][1][1], "spawned at lane from")
    W.tick(5)
    W.kill(n)
    check(W.R.alarm == 0 and W.R.director.heralds[1].outcome == "killed", "killed without alarm")
    check(not W.R.flags.runner_escaped and W.said_has("falls"), "kill announced")
    W.tick(30)
    check(W.R.alarm == 0, "no alarm afterwards")
end)

test("herald timeout: +25 and runner_escaped", function()
    local W = new_world()
    director.on_stage(W.exo, W.R, "towers")
    local n, to = herald_npc(W, 1), to_of(W, 1)
    for _ = 1, 19 do step_toward(n, to, 2); W.tick(1) end
    check(W.R.alarm == 0 and not W.R.director.heralds[1].outcome, "not yet at 19 s")
    step_toward(n, to, 2); W.tick(1)
    check(W.R.alarm == 25 and W.R.flags.runner_escaped, "escaped at 20 s")
    check(n.dead and W.R.director.heralds[1].outcome == "escaped", "depopped")
    check(W.R.alarm_fired[25], "threshold reaction fired")
end)

test("herald at the post signals; it escapes only when the clock runs out", function()
    local W = new_world()
    director.on_stage(W.exo, W.R, "towers")
    local n, to = herald_npc(W, 1), to_of(W, 1)
    W.tick(3)
    n.x, n.y = to[1] + 9, to[2]
    W.tick(1)
    check(W.R.alarm == 0 and not W.R.flags.runner_escaped and not n.dead, "arrival is not the escape")
    -- (live 12-16) one that runs on past its post is put back on it and stopped
    n.x, n.y = to[1] + 20, to[2] - 15
    W.tick(1)
    check(n.x == to[1] and n.y == to[2] and n.dest == nil, "held at its post")
    W.tick(19)
    check(W.R.alarm == 25 and W.R.flags.runner_escaped and n.dead, "escapes at the clock")
end)

test("herald never fights: hate wiped and move re-issued", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", -400)
    director.on_stage(W.exo, W.R, "towers")
    local n, to = herald_npc(W, 1), to_of(W, 1)
    local moves = n.moves
    n:AddToHateList(c, 10)
    step_toward(n, to, 3)
    W.tick(1)
    check(n.wiped == 1 and #n.hate == 0, "hate wiped")
    check(n.moves == moves + 1 and n.running and n.dest[1] == to[1], "move re-issued")
end)

test("stuck herald signals and still times out", function()
    local W = new_world()
    director.on_stage(W.exo, W.R, "towers")
    local n = herald_npc(W, 1)
    W.tick(5)
    check(not W.R.director.heralds[1].stuck, "not stuck at 5 s")
    W.tick(1)
    check(W.R.director.heralds[1].stuck and W.said_has("signals"), "stuck at 6 s")
    local moves = n.moves
    W.tick(13)
    check(n.moves == moves, "stays put")
    check(W.R.alarm == 0, "clock not over at 19 s")
    W.tick(1)
    check(W.R.alarm == 25 and n.dead, "times out at 20 s")
end)

test("heralds two and three start at winch and gate", function()
    local W = new_world()
    director.on_stage(W.exo, W.R, "towers")
    W.kill(herald_npc(W, 1))
    W.R.stage = "winch"; director.on_stage(W.exo, W.R, "winch")
    check(W.R.director.heralds[2] and W.count("herald") == 2, "runner two")
    W.R.stage = "gate"; director.on_stage(W.exo, W.R, "gate")
    check(W.R.director.heralds[3] and W.count("herald") == 3, "runner three")
end)

-- ---------------------------------------------------------------------------- alarm thresholds
test("thresholds 25/50/75/100 each fire once", function()
    local W = new_world()
    director.venril_schedule(W.exo, W.R)
    new_client(W, 1, "Ann", -400)
    W.exo.add_alarm(25, "t")
    check(W.count("patrol") == 1, "patrol at 25")
    local sp = W.spawns[#W.spawns].spot
    -- (build 11 correction: the current stage's approach, cfg.adds.approach; a stage without one: the raid's
    -- section's add pad)
    local want = cfg.adds.approach[W.R.stage or ""] or cfg.add_pads.B[1]
    check(sp == want, "patrol at the stage's approach (else the raid's section's add pad B)")
    W.exo.add_alarm(25, "t")
    check(W.count("iven") == 1 and W.count("patrol") == 1, "iven at 50")
    W.exo.add_alarm(25, "t")
    check(W.R.director.guard_pending and W.count("oathguard") == 0, "oathguard pending at 75")
    W.exo.add_alarm(25, "t")
    check(W.said_has("he will come sooner"), "Venril hurried at 100")
    local n_said = #W.said
    W.exo.add_alarm(25, "t")
    director.on_alarm(W.exo, W.R, 100, 100)
    check(W.count("patrol") == 1 and W.count("iven") == 1 and #W.said == n_said, "nothing fires twice")
end)

test("25 deferred during lock, fires on the next stage", function()
    local W = new_world({ stage = "lock" })
    W.exo.add_alarm(25, "wrong")
    W.tick(3)
    check(W.count("patrol") == 0 and #W.R.director.deferred == 1, "deferred")
    W.R.stage = "towers"
    director.on_stage(W.exo, W.R, "towers")
    check(W.count("patrol") == 1 and #W.R.director.deferred == 0, "fired on stage change")
    W.tick(3)
    check(W.count("patrol") == 1, "only once")
end)

test("a second patrol queues while one lives", function()
    local W = new_world()
    director.summon(W.exo, W.R, "patrol")
    director.summon(W.exo, W.R, "patrol")
    check(W.count("patrol") == 1 and #W.R.director.queue == 1, "queued")
    director.summon(W.exo, W.R, "iven")
    check(W.count("iven") == 1, "an elite is independent of the patrol")
    W.tick(5)
    check(W.count("patrol") == 1, "still queued while the first lives")
    W.kill(W.exo.mobs_of("patrol")[1])
    W.tick(1)
    check(W.count("patrol") == 2 and #W.R.director.queue == 0, "spawned after the first died")
end)

test("oathguard waits for Thane", function()
    local W = new_world()
    W.R.alarm = 50; W.R.alarm_fired = { [25] = true, [50] = true }
    W.exo.add_alarm(25, "t")
    W.tick(5)
    check(W.count("oathguard") == 0, "no Thane yet")
    W.exo.spawn("thane", cfg.spots.thane, "thane")
    W.tick(1)
    check(W.count("oathguard") == 1, "spawned with Thane")
    check(W.spawns[#W.spawns].spot == cfg.spots.oathguard, "beside Thane")
    W.tick(5)
    check(W.count("oathguard") == 1, "once")
end)

test("oathguard: stages' own spawn satisfies the threshold", function()
    local W = new_world()
    W.R.alarm = 50; W.R.alarm_fired = { [25] = true, [50] = true }
    W.exo.add_alarm(25, "t")
    W.exo.spawn("thane", cfg.spots.thane, "thane")
    W.exo.spawn("oathguard", cfg.spots.oathguard, "gate")
    W.tick(3)
    check(W.count("oathguard") == 1, "no second oathguard")
end)

-- ---------------------------------------------------------------------------- specials
local SP = cfg.specials
local function engage(W, kind, client)
    local n = W.exo.spawn(kind, { 0, 0, 0, 0 }, kind)
    if client then n:AddToHateList(client, 100) end
    return n
end
local function hits_of(c, class)
    local out = {}
    for _, h in ipairs(c.hits) do if not class or h.class == class then table.insert(out, h) end end
    return out
end
local function logged(W, name)
    for _, l in ipairs(W.slog) do if l.ev == "special" and l.f.name == name then return l.f end end
end
-- a rescue as core does it: HP to 30 percent, then the director hears of it
local function rescuer(W)
    return function(c)
        c.hp = math.floor(c.maxhp * 0.3)
        c.rescued = (c.rescued or 0) + 1
        W.director.on_rescue(W.exo, W.R, c)
    end
end

test("cinder writ: 6 s then every 10 s, 2 s warning with a cast bar, 15-20 percent of the victim's max HP", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0, 2000)
    local orra = engage(W, "orra", c)
    check(W.aggroed[orra.id], "orra aggro'd on spawn")
    W.tick(1)   -- engaged at t0
    local t0 = W.t
    W.tick(3)
    check(not W.said_has("cinder writ"), "no warning before 4 s")
    W.tick(1)
    check(W.said_has("orra marks Ann with a cinder writ!"), "warning at 4 s")
    check(W.msgs.Ann and W.msgs.Ann[1]:find("marks YOU"), "the victim is told")
    check(orra.casts[1] and orra.casts[1].id == 334 and orra.casts[1].ms == 2000, "cosmetic cast bar for the warning")
    W.tick(1)
    check(#c.hits == 0, "no hit at 5 s")
    W.tick(1)
    check(W.t == t0 + 6 and #c.hits == 1, "hit at 6 s")
    local h = c.hits[1]
    check(h.amount == 300 and h.spell_id == 334 and h.skill == 24 and h.avoidable == false and h.class == "spell"
        and not h.tic, "15 percent of 2000 as a spell hit")
    check(c.fx[1] == 276, "Shock of Flame's graphic on the victim")
    check(W.R.special_hit[orra.id] == nil, "mark cleared after")
    check(logged(W, "cinder_writ").amount == 300, "logged")
end)

test("cinder writ burn: 4 percent per 3 s for 12 s, refreshed (never stacked), ends with Orra", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0, 1000)
    local orra = engage(W, "orra", c)
    W.tick(7)                                     -- writ at 6
    check(#hits_of(c, "spell") == 1, "writ")
    W.tick(8)                                     -- burn ticks at +3, +6 (and +9 lands on the next writ's second)
    local burns = hits_of(c, "burn")
    check(#burns == 2 and burns[1].amount == 40 and burns[1].tic == true and burns[1].spell_id == 334, "two burn ticks of 40")
    W.tick(2)                                     -- 15 s: burn tick three; 16 s: writ two (refresh)
    check(#hits_of(c, "spell") == 2 and #hits_of(c, "burn") == 3, "second writ and the third tick")
    check(W.R.director.effects.burn[1].ends == W.t + 12, "refreshed to 12 s from the new writ")
    W.tick(3)
    check(#hits_of(c, "burn") == 4, "one burn, one tick per 3 s (not stacked)")
    W.kill(orra)
    W.tick(6)
    check(#hits_of(c, "burn") == 4 and W.R.director.effects.burn[1] == nil, "Orra's death ends the burn")
end)

test("cinder writ burn ends after 12 s without a new writ, and on a rescue", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0, 1000)
    local orra = engage(W, "orra", c)
    W.tick(7)
    orra.stunned = true                           -- no second writ
    W.tick(15)
    check(#hits_of(c, "burn") == 4 and W.R.director.effects.burn[1] == nil, "four ticks, then over")
    orra.stunned = false
    W.tick(10)
    check(W.R.director.effects.burn[1], "burning again")
    W.on_lethal = rescuer(W)
    c.hp = 30                                     -- the next tick (40) is lethal
    W.tick(3)
    check(c.rescued == 1 and W.R.director.effects.burn[1] == nil, "a lethal tick goes to the rescue, the burn ends")
    orra.stunned = true
    local n = #hits_of(c, "burn")
    W.tick(6)
    check(#hits_of(c, "burn") == n, "no tick after the rescue")
end)

test("cinder writ on Heroic: x 1.15", function()
    local W = new_world({ difficulty = "heroic" })
    local c = new_client(W, 1, "Ann", 0)
    engage(W, "orra", c)
    W.tick(7)
    check(#c.hits == 1 and c.hits[1].amount == 172, "heroic amount " .. tostring(c.hits[1] and c.hits[1].amount))
end)

test("mending chant: at 4 s then every 8 s, fighters within 60 regain 25 percent of their own max; disabled cantors are silent", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    local cantor = engage(W, "cantor", c)
    local near_ = W.exo.spawn("sentry", { 30, 0, 0, 0 }, "a")
    local far = W.exo.spawn("sentry", { 200, 0, 0, 0 }, "b")
    local runner = W.exo.spawn("herald", { 10, 0, 0, 0 }, "h")
    for _, n in ipairs({ cantor, near_, far, runner }) do n.hp = 50000 end
    near_.maxhp, near_.hp = 300000, 100
    W.tick(4)
    check(near_.hp == 100, "not before 4 s")
    W.tick(1)
    check(near_.hp == 75100 and cantor.hp == 75000, "25 percent of each one's own max")
    check(far.hp == 50000 and runner.hp == 50000, "out of range and runners untouched")
    check(W.said_has("mending hymn: 2 of the castle"), "announced")
    check(logged(W, "mending_chant").healed == 2, "logged")
    cantor.stunned = true
    W.tick(8)
    check(near_.hp == 75100, "a stunned cantor does not chant")
    cantor.stunned = false
    W.tick(8)
    check(near_.hp == 150100, "chants again")
    W.kill(cantor)
    W.tick(16)
    check(near_.hp == 150100, "a dead cantor does not chant")
end)

test("frost writ: never an operator (cast or landing); a hit and a snare for 8 s", function()
    local W = new_world()
    local c1 = new_client(W, 1, "Ann", 0)
    local c2 = new_client(W, 2, "Bob", 0)
    local c3 = new_client(W, 3, "Cid", 0)
    W.R.towers = { ch = { west = { char_id = 1 } } }   -- stages' hold tables (R.towers.ch, R.winch.seg)
    W.R.winch = { seg = { char_id = 2 } }
    local seq = { 1, 2, 3 }
    local k = 0
    W.randf = function(a, b) if b > 100 then return a end k = k + 1; return math.min(b, seq[(k - 1) % 3 + 1]) end
    local cantor = engage(W, "cantor", c1)
    W.tick(4)
    local writs = function(c) return #hits_of(c, "spell") end
    check(writs(c3) == 1 and c3.hits[1].amount == 150 and c3.hits[1].spell_id == 656, "Cid takes the writ")
    check(c3.buffs[SP.frost_writ.snare.spell_id] == SP.frost_writ.snare.ticks, "snare buff on Cid")
    c3.buffs[SP.frost_writ.snare.spell_id] = nil     -- cured: put back
    W.tick(1)
    check(c3.buffs[SP.frost_writ.snare.spell_id], "snare re-applied while it lasts")
    W.tick(7)
    check(c3.buffs[SP.frost_writ.snare.spell_id], "still snared at 8 s... (new writ at 11 refreshes)")
    W.tick(29)
    check(writs(c1) == 0 and writs(c2) == 0 and writs(c3) >= 4, "only Cid is hit")
    -- marked at the warning, starts winching before it lands: spared
    W.R.winch = nil; W.R.towers = nil
    W.randf = function(a, b) return a end            -- Ann
    while not W.said_has("cantor marks Ann") do W.tick(1) end
    W.R.towers = { ch = { west = { char_id = 1 } } }
    W.tick(3)
    check(writs(c1) == 0, "spared: became an operator after the mark")
    W.R.towers = nil
    W.tick(8)
    check(writs(c1) == 1, "idle operators are fair game again")
    W.kill(cantor)
    W.tick(1)
    check(next(W.R.director.effects.snare) == nil and not c1.buffs[22717] and not c3.buffs[22717], "the cantor's death lifts its snares")
end)

test("frost writ snare fades after exactly 8 s", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    local cantor = engage(W, "cantor", c)
    W.tick(4)
    cantor.stunned = true                            -- no more writs
    check(c.buffs[22717], "snared")
    W.tick(7)
    check(c.buffs[22717], "7 s: snared")
    W.tick(1)
    check(not c.buffs[22717] and W.R.director.effects.snare[1] == nil, "8 s: faded by the script")
end)

test("turncoat's brand count: 1 per 12 living, rounded up, 1..6; none below 2 living", function()
    local want = { [1] = 0, [2] = 1, [6] = 1, [12] = 1, [13] = 2, [30] = 3, [72] = 6, [100] = 6 }
    for n, k in pairs(want) do
        check(director.charm_count(cfg, n) == k, n .. " living -> " .. k .. ", got " .. director.charm_count(cfg, n))
    end
end)

local function brand_world(n, opts)
    local W = new_world(opts)
    local cs = {}
    for i = 1, n do cs[i] = new_client(W, i, "M" .. i, 0, 10000) end
    local vor = engage(W, "vor", cs[1])
    for i = 2, n do vor:AddToHateList(cs[i], 1) end
    return W, cs, vor
end
local function branded(W)
    local out = {}
    for id in pairs(W.R.director.effects.charm) do out[#out + 1] = id end
    table.sort(out)
    return out
end

local function count_msgs(W, name, needle)
    local n = 0
    for _, m in ipairs(W.msgs[name] or {}) do if m:find(needle, 1, true) then n = n + 1 end end
    return n
end

test("turncoat's brand: 2 s warning naming the victims, lands at 10 s, never the top-hate member", function()
    local W, cs, vor = brand_world(6)
    W.tick(8)
    check(not W.said_has("brands"), "no warning before 8 s")
    W.tick(1)
    check(W.said_has("M2 bears Vor's brand! In 2 seconds"), "raid warned, victim named (top hate M1 skipped)")
    check(W.pmarquee.M2 == "You are branded: get away from your friends!", "personal marquee for the branded member")
    check(vor.casts[1] and vor.casts[1].id == 300 and vor.casts[1].ms == 2000, "cosmetic charm cast bar")
    W.tick(1)
    check(#branded(W) == 0, "not yet at 9 s")
    W.tick(1)
    check(#branded(W) == 1 and branded(W)[1] == 2, "M2 branded at 10 s")
    check(logged(W, "charm").count == 1, "logged")
end)

test("turncoat's brand aura: every 3 s from 3 s after landing, 5 ticks, everyone within 20 takes 10 percent of their own max", function()
    local W, cs, vor = brand_world(6)
    cs[6].x = 100                                      -- out of reach the whole time
    W.tick(11)                                         -- branded at 10 (t = landing)
    local t0 = W.t - 1
    W.tick(2)
    check(#hits_of(cs[1], "charm") == 0, "no tick before 3 s: time to move")
    W.tick(1)
    for i = 1, 5 do
        local h = hits_of(cs[i], "charm")
        if i == 2 then
            check(#h == 0, "the branded member is never hit by their own brand")
        else
            check(#h == 1 and h[1].amount == 1000 and h[1].from == vor.id, "M" .. i .. ": 10 percent of 10000, from Vor")
        end
    end
    check(#hits_of(cs[6], "charm") == 0, "out of reach: nothing")
    local tick = nil
    for _, l in ipairs(W.slog) do if l.f.name == "charm_tick" then tick = l.f end end
    check(tick and tick.hit == 4 and tick.branded == "M2", "each tick logged with the number hit")
    check(count_msgs(W, "M1", "M2's brand burns you: move away!") == 1, "told once")
    cs[3].x = 50                                       -- moves away after the first tick
    W.tick(12)                                         -- ticks at +6 .. +15
    check(#hits_of(cs[1], "charm") == 5, "5 ticks in 15 s: got " .. #hits_of(cs[1], "charm"))
    check(#hits_of(cs[3], "charm") == 1, "moved away after one tick: one hit")
    check(count_msgs(W, "M1", "brand burns you") == 1, "still told only once per brand")
    check(W.R.director.effects.charm[2] == nil, "ended after 15 s")
    check(count_msgs(W, "M2", "yourself again") == 1, "the branded member is told it ended")
end)

test("turncoat's brand aura: near two branded members, a hit from each; Heroic x 1.15", function()
    local W, cs, vor = brand_world(13, { difficulty = "heroic" })
    W.tick(11)
    local b = branded(W)
    check(#b == 2, "two branded")
    W.tick(3)
    local h = hits_of(cs[1], "charm")
    check(#h == 2 and h[1].amount == 1150 and h[2].amount == 1150, "two hits of 10 percent x 1.15")
end)

test("turncoat's brand: alone it is skipped and logged; never every living member", function()
    local W = brand_world(1)
    W.tick(12)
    check(#branded(W) == 0, "solo: nobody")
    local f = logged(W, "charm")
    check(f and f.skipped == "solo", "special name=charm skipped=solo")
end)

test("turncoat's brand: 13 living -> 2 victims, not top hate; already branded never picked again", function()
    local W, cs, vor = brand_world(13)
    W.tick(11)
    local b = branded(W)
    check(#b == 2 and b[1] ~= 1 and b[2] ~= 1, "two, not the tank")
    -- force the next brand while the first ones still hold: none of them picked twice
    W.R.director.specials[vor.id].casts.charm.next = W.t + 2
    W.tick(3)
    local b2 = branded(W)
    check(#b2 == 4, "two more, four distinct: got " .. #b2)
end)

test("turncoat's brand ends on Vor's death, a rescue, a death, a stage change and the run's end", function()
    local W, cs, vor = brand_world(3)
    W.tick(11)
    local who = branded(W)[1]
    W.kill(vor)
    W.tick(1)
    check(#branded(W) == 0, "Vor's death")
    vor = engage(W, "vor", cs[1]); vor:AddToHateList(cs[2], 1); vor:AddToHateList(cs[3], 1)
    W.tick(11)
    who = branded(W)[1]
    check(who, "branded again")
    W.director.on_rescue(W.exo, W.R, cs[who])
    check(#branded(W) == 0 and W.msgs[cs[who].name][#W.msgs[cs[who].name]]:find("yourself again"), "rescue, and told")
    W.R.director.specials[vor.id].casts.charm.next = W.t + 2
    W.tick(3)
    who = branded(W)[1]
    cs[who].hp = 0
    W.tick(1)
    check(#branded(W) == 0, "death")
    cs[who].hp = 10000
    W.R.director.specials[vor.id].casts.charm.next = W.t + 2
    W.tick(3)
    check(#branded(W) == 1, "again")
    W.director.on_stage(W.exo, W.R, "gate")
    check(#branded(W) == 0, "stage change")
    W.R.director.specials[vor.id].casts.charm.next = W.t + 2
    W.tick(3)
    check(#branded(W) == 1, "again")
    W.director.end_effects(W.exo, W.R, "run end")
    check(#branded(W) == 0, "run end / resume")
end)

test("turncoat's brand: a victim rescued between warning and landing is not branded", function()
    local W, cs = brand_world(3)
    W.tick(9)
    local named
    for i = 2, 3 do if W.msgs["M" .. i] then named = i end end
    check(named, "a victim named")
    W.director.on_rescue(W.exo, W.R, cs[named])
    W.tick(2)
    check(#branded(W) == 0, "spared")
end)

test("hunter's mark: at once and every 20 s, one per member, at most 3, bleeding 5 percent per 3 s until Iven dies", function()
    local W = new_world()
    local cs = {}
    for i = 1, 5 do cs[i] = new_client(W, i, "M" .. i, 0, 2000) end
    local iven = engage(W, "iven", cs[1])
    W.tick(1)
    check(W.R.director.effects.bleed[1], "first mark on engagement")
    W.tick(3)
    local b = hits_of(cs[1], "bleed")
    check(#b == 1 and b[1].amount == 100 and b[1].tic and b[1].spell_id == 19247, "5 percent of 2000 per 3 s")
    W.tick(17)
    check(W.R.director.effects.bleed[2], "second mark at 20 s on another member")
    -- one mark bleeds at most max_total_pct in all (40: 8 ticks of 5, the last at 25 s), then it is spent
    W.tick(5)
    local bl = cfg.specials.hunters_mark.bleed
    check(#hits_of(cs[1], "bleed") == bl.max_total_pct / bl.pct and not W.R.director.effects.bleed[1],
        "M1's mark spent at " .. bl.max_total_pct .. " percent: " .. #hits_of(cs[1], "bleed"))
    local most = 0
    for _ = 1, 35 do
        W.tick(1)
        local n = 0
        for _ in pairs(W.R.director.effects.bleed) do n = n + 1 end
        if n > most then most = n end
    end
    check(most <= 3, "never more than 3 marked at once: " .. most)
    local before = #hits_of(cs[1], "bleed")
    W.kill(iven)
    W.tick(9)
    check(#hits_of(cs[1], "bleed") == before and next(W.R.director.effects.bleed) == nil, "Iven's death ends every bleed")
end)

test("hunter's mark: the bleed stops when Iven leaves the fight or its range", function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", 0, 2000)
    local iven = engage(W, "iven", a)
    W.tick(1)
    check(W.R.director.effects.bleed[1], "marked")
    a.x = cfg.specials.hunters_mark.bleed.range + 50   -- out of his range
    W.tick(4)
    check(W.R.director.effects.bleed[1] == nil, "out of range: the bleed ends")
    check(#hits_of(a, "bleed") == 0, "no tick out of range")
end)

test("wake hound fixate: wave target told; re-asserted after a taunt; re-picks when the member falls; bonus noted", function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", -800)
    local b = new_client(W, 2, "Bob", -800)
    W.R.director.venril = { mode = "warn", section = 1, descend_at = W.t + 1, floor = 0, waves = {}, taunted = {},
                            due = { W.t + 900, W.t + 900, W.t + 900, W.t + 900 } }
    W.tick(1)
    local hound
    for id, info in pairs(W.R.mobs) do if info.kind == "hound" then hound = W.npcs[id] break end end
    check(hound, "a wave")
    local fixed = W.R.director.effects.fixate[hound.id]
    check(fixed == 1 and W.msgs.Ann[1]:find("fixes its eyes on YOU"), "Ann is the fixed member, and told")
    hound:AddToHateList(b, 1000000)                  -- a taunt
    check(hound:GetHateTop() == b, "taunted")
    W.tick(1)
    check(hound:GetHateTop() == a and hound.target == a, "back on Ann within a second")
    a.hp = 0
    W.tick(1)
    check(W.R.director.effects.fixate[hound.id] == 2 and hound.target == b, "Ann fell: re-picked Bob")
    W.kill(hound)
    check(W.R.director.effects.fixate[hound.id] == nil, "gone with the hound")
end)

local function judgment_world(n_near)
    local W = new_world()
    local m = new_client(W, 1, "Marked", 0, 100000)
    local others = {}
    for i = 1, 3 do others[i] = new_client(W, 1 + i, "N" .. i, i <= n_near and 10 or 40, 50000) end
    local thane = engage(W, "thane", m)
    return W, m, others, thane
end

test("judgment: 3 s warning (+ personal marquee); alone 100 percent; max(40 / N, 6) split 2 and 4 ways", function()
    for _, k in ipairs({ 0, 1, 3 }) do
        local W, m, others, thane = judgment_world(k)
        W.tick(9)
        check(not W.said_has("judgment"), "no warning before 9 s")
        W.tick(1)
        check(W.said_has("Thane marks Marked for judgment") or W.said_has("marks Marked for judgment"), "warning 3 s ahead")
        check(thane.casts[1].id == 2508 and thane.casts[1].ms == 3000, "cast bar")
        check(W.pmarquee.Marked == "Stand with your friends!", "personal marquee")
        W.tick(3)
        local share = k == 0 and 100 or math.max(40 / (k + 1), 6)
        check(#m.hits == 1 and m.hits[1].amount == math.floor(100000 * share / 100) and m.hits[1].class == "judgment",
            k .. " near: marked takes " .. tostring(m.hits[1] and m.hits[1].amount))
        for i = 1, 3 do
            local want = i <= k and math.floor(50000 * share / 100 + 1e-6) or nil
            local h = others[i].hits[1]
            check((want == nil and h == nil) or (h and h.amount == want), k .. " near: N" .. i)
        end
        check(logged(W, "judgment").shared == k + 1, "logged share count")
    end
    -- many sharing: the 6 percent floor
    local W = new_world()
    local m = new_client(W, 1, "Marked", 0, 100000)
    for i = 1, 9 do new_client(W, 1 + i, "N" .. i, 5, 50000) end
    engage(W, "thane", m)
    W.tick(13)
    check(m.hits[1].amount == 6000, "10 sharing: 6 percent each, not 4")
    -- Heroic alone: 115 percent
    W = new_world({ difficulty = "heroic" })
    m = new_client(W, 1, "Marked", 0, 100000)
    new_client(W, 2, "Far", 300, 100000)
    engage(W, "thane", m)
    W.tick(13)
    check(m.hits[1].amount == 115000, "Heroic alone " .. tostring(m.hits[1] and m.hits[1].amount))
end)

test("judgment: the first mark of a Thane is random, later ones his top hate", function()
    local W = new_world()
    local tank = new_client(W, 1, "Tank", 0, 100000)
    local other = new_client(W, 2, "Other", 5, 100000)
    local thane = engage(W, "thane", tank)
    W.randf = function(a, b) return b end   -- the last living member
    W.tick(10)
    check(W.said_has("marks Other for judgment"), "first: random (Other)")
    W.tick(18)
    check(W.said_has("marks Tank for judgment"), "second: top hate")
end)

test("thane enrage: at enrage.at after engage, melee x2 (scale) and shockwave every 12; kept across a reload", function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", 10, 1000000)
    local b = new_client(W, 2, "Bob", 15, 1000000)
    local thane = engage(W, "thane", a)
    thane.ratio = 60   -- phase 2: shockwaves
    local function tick(n) for _ = 1, n do a.hp, b.hp = a.maxhp, b.maxhp; W.tick(1) end end
    tick(SP.enrage.at)
    check(not W.R.director.thane.enraged, "not before")
    tick(1)
    check(W.R.director.thane.enraged and W.said_has("is enraged"), "enraged, announced")
    local n0 = #hits_of(a, "shockwave")
    tick(50)
    local n1 = #hits_of(a, "shockwave")
    check(n1 - n0 >= 3, "shockwaves about every 12 s: " .. (n1 - n0))
    -- a reload: a new Thane entity, the enrage stays
    local function cp(t) if type(t) ~= "table" then return t end local o = {} for k, v in pairs(t) do o[k] = cp(v) end return o end
    local saved = cp(W.R); saved.mobs = {}; saved.director.specials = {}
    W.R = saved
    engage(W, "thane", a)
    W.tick(1)
    check(W.R.director.thane.enraged and #W.marquees > 0, "still enraged")
end)

test("thane enrage: x time_scale in a test run (0.25: at enrage.at / 4)", function()
    local W = new_world(); W.R.test = true; W.R.time_scale = 0.25
    local a = new_client(W, 1, "Ann", 10, 1e9)
    engage(W, "thane", a)
    local at = SP.enrage.at * 0.25
    for _ = 1, at do a.hp = a.maxhp; W.tick(1) end
    check(not W.R.director.thane.enraged, "not before " .. at)
    a.hp = a.maxhp; W.tick(1)
    check(W.R.director.thane.enraged, "enraged at " .. at .. " s")
end)

test("judgment: the marked member rescued (or fallen) before it lands takes nothing", function()
    local W, m = judgment_world(0)
    W.tick(10)
    W.director.on_rescue(W.exo, W.R, m)
    W.tick(3)
    check(#m.hits == 0, "rescued: no judgment")
    W.tick(15)
    m.hp = 0
    W.tick(3)
    check(#hits_of(m, "judgment") == 0, "fallen: nothing, no error")
end)

test("gate shockwave: every 25 s, 12 percent and a push to members within 20; others untouched", function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", 10, 10000)
    local b = new_client(W, 2, "Bob", 25, 10000)   -- (within judgment's 15 of Ann, outside the shockwave's 20)
    local thane = engage(W, "thane", a)
    thane.ratio = 60   -- phase 2: shockwaves
    W.tick(23)
    check(not W.said_has("raises the gate"), "no warning before 23 s")
    W.tick(1)
    check(W.said_has("raises the gate"), "2 s warning")
    W.tick(2)
    local h = hits_of(a, "shockwave")
    check(#h == 1 and h[1].amount == 1200 and a.pushes[1] and a.pushes[1].back == 15 and a.pushes[1].up == 4, "Ann hit and pushed")
    check(#hits_of(b, "shockwave") == 0 and #b.pushes == 0, "Bob out of range")
end)

test("last stand: below 33 percent, delay down 30 percent, announced once, kept across a resume", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    local thane = engage(W, "thane", c)
    thane.ratio = 34; W.tick(1)
    check(thane.stats.attack_delay == nil, "not at 34")
    thane.ratio = 33; W.tick(1)
    check(thane.stats.attack_delay == "22" and W.said_has("last stand"), "32 x 0.7 = 22")
    local n = 0
    for _, s in ipairs(W.said) do if s:find("last stand") then n = n + 1 end end
    W.tick(5)
    local n2 = 0
    for _, s in ipairs(W.said) do if s:find("last stand") then n2 = n2 + 1 end end
    check(n == n2, "announced once")
    W.kill(thane)
    local fresh = engage(W, "thane", c)               -- a resumed Thane (new entity, full HP)
    W.tick(1)
    check(fresh.stats.attack_delay == "22", "kept across a resume")
    local n3 = 0
    for _, s in ipairs(W.said) do if s:find("last stand") then n3 = n3 + 1 end end
    check(n3 == n2, "not announced again")
end)

test("an invulnerable member avoids the writ and gets no burn", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    c.invul = true
    engage(W, "orra", c)
    W.tick(7)
    check(#c.hits == 1 and c.hp == 1000 and W.R.director.effects.burn[1] == nil and logged(W, "cinder_writ").amount == 0,
        "avoided: nothing landed, no burn")
end)

test("a stunned or dead caster skips", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    local orra = engage(W, "orra", c)
    W.tick(6)
    orra.stunned = true
    W.tick(1)
    check(#hits_of(c, "spell") == 0, "stunned at landing: skipped")
    orra.stunned = false
    W.tick(10)
    check(#hits_of(c, "spell") == 1, "next cast lands")
    orra.mezzed = true
    W.tick(10)
    check(#hits_of(c, "spell") == 1, "mezzed: skipped")
    orra.mezzed = false
    W.tick(8)   -- warning given
    W.kill(orra)
    W.tick(5)
    check(#hits_of(c, "spell") == 1 and W.R.director.specials[orra.id] == nil, "dead: skipped and forgotten")
end)

test("end_effects clears every effect and fades every buff", function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", 0, 1000000)
    local b = new_client(W, 2, "Bob", 0, 1000000)
    local vor = engage(W, "vor", a); vor:AddToHateList(b, 1)
    engage(W, "orra", a)
    engage(W, "cantor", a)
    engage(W, "iven", a)
    W.tick(12)
    local counts = W.director.effect_counts(W.R)
    check(counts.charm == 1 and counts.burn == 1 and counts.bleed >= 1, "effects up: charm " .. tostring(counts.charm) .. " burn " .. tostring(counts.burn) .. " bleed " .. tostring(counts.bleed) .. " snare " .. tostring(counts.snare))
    W.director.end_effects(W.exo, W.R, "run end")
    for k, v in pairs(W.director.effect_counts(W.R)) do check(v == 0, k .. " left") end
    check(next(a.buffs) == nil and next(b.buffs) == nil, "no buffs left")
    check(next(W.R.director.specials) == nil, "schedules dropped")
end)

test("iron call: sentry unless stunned during the rally, once", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    local vor = engage(W, "vor", c)
    W.tick(12)
    check(not W.said_has("iron call"), "not before 12 s")
    W.tick(1)
    check(W.said_has("iron call"), "rally at 12 s")
    W.tick(4)
    check(W.count("sentry") == 0, "not during the rally")
    W.tick(1)
    check(W.count("sentry") == 1 and W.spawns[#W.spawns].tag == "call", "sentry after 5 s")
    check(W.spawns[#W.spawns].spot[1] == vor.x + 6, "beside the caller")
    W.tick(60)
    check(W.count("sentry") == 1, "once per npc")
    local iven = engage(W, "iven", c)
    W.tick(15)
    iven.stunned = true; W.tick(1); iven.stunned = false
    W.tick(5)
    check(W.count("sentry") == 1 and W.said_has("cut short"), "stun breaks the call")
end)

test("Thane's call at 66 percent (2 sentries), once; Veyr's call at 50 percent after the lock, once per run", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", 0)
    local thane = engage(W, "thane", c)
    thane.ratio = 70; W.tick(2)
    check(W.count("sentry") == 0, "not at 70")
    thane.ratio = 66; W.tick(1)
    check(W.count("sentry") == 2, "two at 66")
    thane.ratio = 20; W.tick(3)
    check(W.count("sentry") == 2, "once")
    local veyr = engage(W, "veyr", c)
    veyr.ratio = 49; W.tick(1)
    check(W.count("sentry") == 4 and W.said_has("Captain Veyr calls his guard"), "Veyr: two at 50")
    W.kill(veyr)
    veyr = engage(W, "veyr", c); veyr.ratio = 10; W.tick(2)
    check(W.count("sentry") == 4, "once per run")
end)

test("shockwave waits for phase 2 (below 66 percent); Orra's writ strikes two below half; true damage told", function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", 10, 10000)
    local b = new_client(W, 2, "Bob", 12, 10000)
    local thane = engage(W, "thane", a)
    thane.ratio = 90
    for _ = 1, 60 do a.hp, b.hp = a.maxhp, b.maxhp; W.tick(1) end
    check(not W.said_has("raises the gate"), "no shockwave above 66")
    thane.ratio = 60
    for _ = 1, SP.shockwave.first + 1 do a.hp, b.hp = a.maxhp, b.maxhp; W.tick(1) end
    check(W.said_has("raises the gate"), "shockwave in phase 2")
    W.kill(thane)
    local orra = engage(W, "orra", a)
    orra.ratio = 40
    W.randf = function(x, y) return x end
    for _ = 1, SP.cinder_writ.first + 1 do a.hp, b.hp = a.maxhp, b.maxhp; W.tick(1) end
    check(#hits_of(a, "spell") >= 1 and #hits_of(b, "spell") >= 1, "both struck")
    local told = false
    for _, m in ipairs(W.msgs.Bob or {}) do if m:find("^Cinder Writ hits you for 1,%d%d%d%.$") then told = true end end
    check(told, "true amount told with commas")
end)

-- ---------------------------------------------------------------------------- Venril Sathir
local function venril(W) return W.npcs[W.R.director.venril.id] end
local VC = cfg.venril
local function ENTER(x) return director.venril_enter(cfg, x) end
-- a world whose schedule is exactly cfg.venril.enter (no jitter: the midpoint of the rand range)
local function venril_world(o)
    local W = new_world(o)
    W.randf = function(a, b) return math.floor((a + b) / 2) end
    director.venril_schedule(W.exo, W.R)
    W.randf = function(a, b) return a end
    return W
end

test("venril: schedule = enter x jitter, Heroic earlier, / dial, x test stretch; shown by venril_due_text", function()
    local W = new_world()
    director.venril_schedule(W.exo, W.R)   -- rand returns the low end: -10 percent
    local V = W.R.director.venril
    local lo, hi = 1 - VC.jitter_pct / 100, 1 + VC.jitter_pct / 100
    check(V.base[1] == math.floor(ENTER("A") * lo + 0.5) and V.due[4] == W.R.started_at + math.floor(ENTER("D") * lo + 0.5), "-jitter_pct")
    W = new_world({ difficulty = "heroic" })
    W.randf = function(a, b) return math.floor((a + b) / 2) end
    director.venril_schedule(W.exo, W.R)
    check(W.R.director.venril.base[3] == math.floor(ENTER("C") * (1 - VC.heroic_earlier_pct / 100) + 0.5), "Heroic heroic_earlier_pct earlier")
    W = new_world()
    W.randf = function(a, b) return b end
    cfg.difficulty_dial = 2
    local ok, err = pcall(director.venril_schedule, W.exo, W.R)
    cfg.difficulty_dial = 1
    check(ok, tostring(err))
    check(W.R.director.venril.base[2] == math.floor(ENTER("B") * hi / 2 + 0.5), "+jitter_pct, dial 2 halves it")
    W = new_world(); W.R.test = true; W.R.time_scale = 0.25
    W.randf = function(a, b) return math.floor((a + b) / 2) end
    director.venril_schedule(W.exo, W.R)
    check(W.R.director.venril.base[1] == math.floor(ENTER("A") * 0.25 + 0.5), "test mode x time scale")
    check(ENTER("A") == math.floor((cfg.stage_budgets.captains + cfg.stage_budgets.lock) * VC.sections.A.slack + 0.5), "A from the budgets")
    check(director.venril_due_text(W.exo, W.R):find("^due=A:%d+,B:%d+,C:%d+,D:%d+"), "due text")
end)

test("venril: visible at staging and at each stage's vantage, announced, facing the raid, never aggro'd", function()
    local W = new_world({ stage = "staging" })
    W.R.started_at = nil
    local a = new_client(W, 1, "Ann", -739)
    director.on_stage(W.exo, W.R, "staging")
    local v = venril(W)
    check(v and v.x == VC.watch.staging[1] and v.y == VC.watch.staging[2], "beside the seal before the seal")
    check(not W.aggroed[v.id] and not W.said_has("watches from"), "silent, not aggro'd")
    W.R.started_at = W.t
    W.randf = function(a, b) return math.floor((a + b) / 2) end
    director.venril_schedule(W.exo, W.R)
    for _, stage in ipairs({ "captains", "lock", "towers", "winch", "gate", "exit" }) do
        W.R.stage = stage
        director.on_stage(W.exo, W.R, stage)
        check(venril(W).x == VC.watch[stage][1] and venril(W).y == VC.watch[stage][2], stage .. " vantage")
        check(W.said_has("Venril Sathir watches from " .. VC.place[stage]), stage .. " announced")
        if VC.watch_lines and VC.watch_lines[stage] then check(W.said[#W.said] == VC.watch_lines[stage], stage .. " line") end
        -- (build 8: he faces the stage's working spot, cfg.visit.work: live, at the winch he had turned to a member
        -- at the ring, his back to the pikes)
        local wk, sp = W.exo.cfg.visit.work[stage], VC.watch[stage]
        local want = math.floor((math.atan2(wk[1] - sp[1], wk[2] - sp[2]) / (2 * math.pi) * 512) % 512 + 0.5) % 512
        check(venril(W).h == want, stage .. " faces the working spot: " .. tostring(venril(W).h) .. " vs " .. want)
        check(math.abs(((sp[4] - want + 256) % 512) - 256) <= 2, stage .. " config heading matches: " .. sp[4] .. " vs " .. want)
    end
    check(W.count("venril") == 1, "one Venril throughout")
    local where, nxt = director.venril_state(W.exo, W.R)
    check(where == "watch:A" and tonumber(nxt) == ENTER("A"), "STATE: watch:A next=" .. tostring(nxt))
end)

test("venril (build 13): a time warning waits for the raid's section to hold warn_settle s", function()
    local W = venril_world({ n = 3 })
    local a = new_client(W, 1, "Ann", -100)   -- D
    local b = new_client(W, 2, "Bob", -100)
    local c = new_client(W, 3, "Cid", -100)
    W.t = W.R.started_at + ENTER("C") + 5; W.tick(1)
    check(W.R.director.venril.mode == "watch", "the raid in D (not due): watching")
    a.x, b.x = -200, -200   -- two step back into C (past its due time) for a moment
    W.tick(1)
    check(W.R.director.venril.mode == "watch", "a moment's majority in C: no warning")
    a.x, b.x = -100, -100
    W.tick(1)
    a.x, b.x = -200, -200
    W.tick(VC.warn_settle - 1)
    check(W.R.director.venril.mode == "watch", "still not settled")
    W.tick(2)
    check(W.R.director.venril.mode == "warn", "held for warn_settle: warned")
end)

test("venril: due section -> 20 s warning -> descends; Dominion 25 percent / 3 s in his section only; hounds once; follows", function()
    local W = venril_world({ n = 13 })   -- hounds 2 + floor(13 / 6) = 4
    local a = new_client(W, 1, "Ann", -200)   -- C
    local b = new_client(W, 2, "Bob", -200)
    local c = new_client(W, 3, "Cid", -100)   -- D
    W.t = W.R.started_at + ENTER("C") - 1; W.tick(1)
    check(W.R.director.venril.mode == "warn" and W.marquees[#W.marquees]:find("he comes for section C in 20 seconds"), "warned")
    local where, nxt = director.venril_state(W.exo, W.R)
    check(where == "warn:C" and nxt == "20", "STATE while warned: " .. where .. " " .. nxt)
    W.tick(19)
    check(W.R.director.venril.mode == "warn", "not yet")
    W.tick(1)
    local v = venril(W)
    check(W.R.director.venril.mode == "hunt" and v.x == cfg.sections[3].pad[1], "descended on C's pad")
    check(W.count("hound") == 4 and W.spawns[#W.spawns].tag == "hounds_C", "a wave of 4 in C")
    check(W.R.flags.caught_by_venril, "flagged")
    check(director.venril_state(W.exo, W.R) == "hunt:C", "STATE hunt:C")
    check(director.status_lines(W.exo, W.R)[1]:find("hunts section C"), "status")
    W.tick(2)
    check(#hits_of(a, "dominion") == 0, "first Dominion 3 s after the descent")
    W.tick(1)
    local h = hits_of(a, "dominion")
    check(#h == 1 and h[1].amount == 250 and #hits_of(b, "dominion") == 1 and #hits_of(c, "dominion") == 0, "25 percent, C only")
    W.tick(3)
    check(#hits_of(a, "dominion") == 2, "every 3 s")
    -- the raid leaves C for D (not yet due): he withdraws to watch
    a.x, b.x = -100, -100
    W.tick(1)
    check(W.R.director.venril.mode == "watch" and venril(W).x == VC.watch.towers[1], "back to watching")
    W.tick(6)
    check(#hits_of(a, "dominion") == 2, "no Dominion while watching")
    -- D comes due: he hunts D; leaving D (nowhere ahead) he keeps hunting
    W.t = W.R.started_at + ENTER("D"); W.tick(21)
    check(W.R.director.venril.mode == "hunt" and W.R.director.venril.section == 4 and W.count("hound") == 8, "D hunted")
    -- a member back in C (behind his floor) is never his target
    a.x = -400   -- B
    W.tick(30)
    check(W.R.director.venril.section == 4, "never backwards")
end)

test("venril: the move grace: a section whose stage was done by its due time is not descended on before move_grace after it", function()
    local W = venril_world({ n = 6 })
    local a = new_client(W, 1, "Ann", -200)   -- C
    local due = W.R.started_at + ENTER("C")
    -- towers completed 10 s before C's due time: he warns at the due time and descends move_grace after it
    W.R.checkpoint_at = { towers = due - 10 }
    W.t = due - 1; W.tick(1)
    local V = W.R.director.venril
    check(V.mode == "warn" and V.descend_at == due - 10 + VC.move_grace, "warned at due, descends at completion + grace: " .. tostring(V.descend_at))
    check(W.marquees[#W.marquees]:find("in " .. (VC.move_grace - 10) .. " seconds"), "the warning says the longer wait: " .. W.marquees[#W.marquees])
    W.tick(VC.move_grace - 12)
    check(V.mode == "warn", "not before the grace ends")
    W.tick(2)
    check(V.mode == "hunt", "then he descends")
    -- the stage still open at the due time: no grace
    W = venril_world({ n = 6 })
    new_client(W, 1, "Ann", -200)
    due = W.R.started_at + ENTER("C")
    W.t = due - 1; W.tick(1)
    V = W.R.director.venril
    check(V.mode == "warn" and V.descend_at == due + VC.warn_seconds, "slow raid: warned and hunted as before")
    -- done long before the due time: the plain warning (grace already over)
    W = venril_world({ n = 6 })
    new_client(W, 1, "Ann", -200)
    due = W.R.started_at + ENTER("C")
    W.R.checkpoint_at = { towers = due - 200 }
    W.t = due - 1; W.tick(1)
    V = W.R.director.venril
    check(V.descend_at == due + VC.warn_seconds, "grace long over: plain warning")
end)

test("venril: Dominion ramps per member (25, 40, 55 ... 100) and resets only after 20 s outside", function()
    local W = venril_world({ n = 6 })
    local a = new_client(W, 1, "Ann", -200, 100000)   -- C
    local b = new_client(W, 2, "Bob", -200, 1e12)     -- C: keeps him hunting there (too big to fall)
    W.t = W.R.started_at + ENTER("C") - 1; W.tick(21)
    check(W.R.director.venril.mode == "hunt", "hunting C")
    local want = { 25000, 40000, 55000 }
    for i = 1, 3 do a.hp = a.maxhp; W.tick(3) end
    local h = hits_of(a, "dominion")
    for i = 1, 3 do check(h[i] and h[i].amount == want[i], "tick " .. i .. ": " .. tostring(h[i] and h[i].amount)) end
    local told = false
    for _, m in ipairs(W.msgs.Ann or {}) do if m:find("Venril's Dominion tightens: 55 percent", 1, true) then told = true end end
    check(told, "the victim is told the ramp")
    -- out for 10 s and back: the ramp continues (70); out for 21 s: back to 25
    a.x = -400; W.tick(9); a.x = -200; a.hp = a.maxhp; b.hp = b.maxhp
    for _ = 1, 3 do W.tick(1) if #hits_of(a, "dominion") == 4 then break end end
    h = hits_of(a, "dominion")
    check(h[4] and h[4].amount == 70000, "kept through a short step out: " .. tostring(h[4] and h[4].amount) .. " n=" .. #h ..
        " mode=" .. W.R.director.venril.mode .. " hp=" .. a.hp .. " x=" .. a.x)
    a.x = -400; W.tick(21); a.x = -200; a.hp = a.maxhp; b.hp = b.maxhp
    for _ = 1, 3 do W.tick(1) if #hits_of(a, "dominion") == 5 then break end end
    h = hits_of(a, "dominion")
    check(h[5] and h[5].amount == 25000, "reset after 20 s outside: " .. tostring(h[5] and h[5].amount))
    -- six ticks in a row: the sixth is 100 percent (nobody survives 15 s at any healing)
    for _ = 1, 5 do a.hp = a.maxhp; W.tick(3) end
    h = hits_of(a, "dominion")
    check(h[#h].amount == 100000 or a.hp <= 0, "100 percent by the sixth tick")
end)

test("venril: the raid's section expires while hunting the one behind: he follows with a new warning", function()
    local W = venril_world()
    local a = new_client(W, 1, "Ann", -400)   -- B
    W.t = W.R.started_at + ENTER("B") - 1; W.tick(21)
    check(W.R.director.venril.mode == "hunt" and W.R.director.venril.section == 2, "hunting B")
    W.t = W.R.started_at + ENTER("C") + 1
    a.x = -200
    W.tick(1)
    check(W.R.director.venril.mode == "warn" and W.R.director.venril.section == 3, "C is due too: warned")
end)

test("venril: stragglers behind the raid within one section of him are hunted first; farther ones are not", function()
    -- (build 11: at the winch, his vantage in D, the raid in D, a straggler in C: C holds none of the winch's work)
    local W = venril_world({ n = 6 })
    W.R.stage = "winch"
    for i = 1, 4 do new_client(W, i, "M" .. i, -100) end   -- D
    local s = new_client(W, 9, "Slow", -250)               -- C
    -- (live 12-16) a straggler is prey only once his section is due: before it, never warned
    W.tick(VC.straggler_seconds + 2)
    check(W.R.director.venril.mode == "watch", "C not yet due: the straggler is not prey")
    s.x = -100; W.tick(1)                                  -- (back with the raid: the count starts again)
    W.t = W.R.director.venril.due[3]
    s.x = -250
    W.tick(VC.straggler_seconds)
    check(W.R.director.venril.mode == "watch", "not before straggler_seconds")
    W.tick(1)
    check(W.R.director.venril.mode == "warn" and W.R.director.venril.section == 3, "C warned for the straggler")
    -- (build 11) at the towers a member in B (where the towers' herald posts are) is at the stage's work: not prey
    -- while the towers are within their budget
    W = venril_world({ n = 6 })
    W.R.stage = "towers"
    for i = 1, 4 do new_client(W, i, "M" .. i, -250) end   -- C
    new_client(W, 9, "AtPost", -436)                       -- B: herald post
    W.tick(VC.straggler_seconds + 2)
    check(W.R.director.venril.mode == "watch", "towers work in B: not hunted on pace")
    W = venril_world({ n = 6 })
    W.R.stage = "towers"
    for i = 1, 4 do new_client(W, i, "M" .. i, -250) end
    new_client(W, 9, "Slower", -700)                       -- A: two sections from his vantage in C
    W.tick(VC.straggler_seconds + 2)
    check(W.R.director.venril.mode == "watch", "too far from him")
end)

test("sections: every stage's work spot, rally pad and approach lie in its own working sections, never behind them", function()
    -- (live 12-16: the pad after the towers was Vor's yard in C, behind the winch's D. Dominion and the hunt's count
    -- use the one test, director.section_of on x: a spot in a working section of the stage is never in the section
    -- behind it)
    local order = { "captains", "lock", "towers", "winch", "gate", "exit" }
    local done = { start = true }
    for _, st in ipairs(order) do
        local secs = director.stage_sections(cfg, st)
        local lo = 99
        for k in pairs(secs) do lo = math.min(lo, k) end
        local pad
        for _, r in ipairs(cfg.rally) do if done[r.after] then pad = r.spot end end
        local function ok(what, spot)
            local sx = director.section_of(cfg, spot[1])
            check(sx >= lo, st .. ": " .. what .. " at x " .. spot[1] .. " is in section " .. sx .. ", behind the stage's " .. lo)
        end
        ok("work spot", cfg.visit.work[st])
        ok("rally pad", pad)
        if cfg.adds.approach[st] then ok("approach", cfg.adds.approach[st]) end
        done[st] = true
    end
end)

test("venril: taunts at 50 and 80 percent of the section's time; alarm 100 brings him alarm_hurry sooner", function()
    local W = venril_world()
    new_client(W, 1, "Ann", -700)
    W.t = W.R.started_at + math.floor(ENTER("A") / 2) - 1; W.tick(1)
    check(not W.said_has("losing patience") and W.said_has("Venril Sathir: " .. VC.taunts[1]), "50 percent taunt")
    W.t = W.R.started_at + math.ceil(ENTER("A") * 0.8); W.tick(1)
    check(W.said_has(VC.taunts[2]), "80 percent taunt")
    local before = W.R.director.venril.due[2]
    W.R.alarm, W.R.alarm_fired = 75, { [25] = true, [50] = true, [75] = true }
    W.exo.add_alarm(25, "t")
    check(W.R.director.venril.due[2] == before - VC.alarm_hurry, "hurried")
end)

test("venril: rally pad in his section is skipped (next ahead); none ahead = nil", function()
    local W = venril_world()
    check(director.rally_index(W.exo, W.R, 2) == 2, "watching: the plain pad")
    W.R.director.venril.mode, W.R.director.venril.section = "hunt", 2
    check(director.rally_index(W.exo, W.R, 2) == 3, "B hunted: the towers pad")
    W.R.director.venril.section = 4
    check(director.rally_index(W.exo, W.R, 4) == nil, "D hunted, last pad: none")
    -- (live 12-16: the towers pad moved from Vor's yard in C to the pikes in D)
    check(director.rally_index(W.exo, W.R, 3) == nil, "the towers pad is in D too: none while D is hunted")
    W.R.director.venril.section = 3
    check(director.rally_index(W.exo, W.R, 3) == 3, "the towers pad while C is hunted")
end)

test("herald escape: reinforcement wave 1 per 6 living (1..6) x dial at the stage's approach", function()
    for _, k in ipairs({ { 3, 1 }, { 13, 2 }, { 40, 6 } }) do
        local W = new_world()
        for i = 1, k[1] do new_client(W, i, "M" .. i, -250) end
        director.on_stage(W.exo, W.R, "towers")
        W.tick(cfg.herald.seconds + 1)
        local n = 0
        for _, sp in ipairs(W.spawns) do if sp.tag == "reinforce" then n = n + 1; check(sp.spot == cfg.adds.approach.towers, "the towers' approach") end end
        check(n == k[2], k[1] .. " living: " .. n .. " patrols")
        check(W.R.flags.heralds_escaped == 1, "counted")
    end
end)

-- ---------------------------------------------------------------------------- reload
-- Round-trips R through a plain copy (minus mobs), rebuilds the module and the world's npcs
local function copy(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = copy(v) end
    return o
end

test("reload: herald re-run, thresholds kept, Venril respawned where he hunts, specials restart", function()
    local W = new_world()
    local c = new_client(W, 1, "Ann", -100)   -- D
    W.exo.add_alarm(25, "t")   -- patrol
    W.R.director.venril = { mode = "hunt", section = 2, floor = 2, tick_at = W.t + 999, waves = { [2] = true },
                            taunted = {}, due = { W.t + 900, W.t + 900, W.t + 900, W.t + 900 } }
    new_client(W, 2, "Bea", -400)   -- B: keeps him hunting there
    W.tick(1)
    engage(W, "orra", c)
    W.tick(10)
    check(W.count("patrol") == 1 and venril(W).x == cfg.sections[2].pad[1] and #hits_of(c, "spell") == 1, "setup")
    director.on_stage(W.exo, W.R, "towers")   -- runner one starts
    local old_herald = W.R.director.heralds[1].id
    W.tick(8)

    local saved = copy(W.R); saved.mobs = {}
    for _, n in pairs(W.npcs) do n.dead = true end   -- core depops leftovers
    package.loaded["exodus_director"] = nil
    W.director = require("exodus_director")
    W.R = saved
    local heralds_before = W.count("herald")
    W.director.on_stage(W.exo, W.R, "towers")
    local h = W.R.director.heralds[1]
    check(h.id ~= old_herald and not h.outcome and h.started == W.t, "herald re-run with a fresh clock")
    check(W.count("herald") == heralds_before + 1 and W.R.alarm == 25, "no alarm for the reload")
    check(W.count("patrol") == 1, "patrol not respawned")
    local m = venril(W)
    check(m and not m.dead and m.x == cfg.sections[2].pad[1] and W.count("venril") == 2, "Venril respawned at B")
    W.tick(1)
    check(next(W.R.director.specials) == nil, "old specials dropped")
    local hits_before = #hits_of(c, "spell")
    engage(W, "orra", c)
    W.tick(1)
    local t0 = W.t
    W.tick(5)
    check(#hits_of(c, "spell") == hits_before, "no hit before 6 s of the new engagement")
    W.tick(1)
    check(#hits_of(c, "spell") == hits_before + 1 and W.t == t0 + 6, "orra's schedule restarted on engagement")
    W.director.on_stage(W.exo, W.R, "towers")
    check(W.count("herald") == heralds_before + 1, "a live herald is not re-run")
    W.tick(20)
    check(W.R.alarm == 50 and W.R.director.heralds[1].outcome == "escaped", "the re-run herald can still escape")
    director = W.director
end)

-- ---------------------------------------------------------------------------- the live (vague) wording
-- Lines tell what happens, never what to do: no percent, no seconds, no section letters, no "stand", "move",
-- "kill", "stun", "leave", "keep away", "interrupt"; marked members carry their mark's icon for its duration.
local INSTRUCT = { "percent", "seconds", "section ", "stand ", "move", "kill", "stun", "leave", "keep away", "interrupt",
                   "get away", "share", "paces" }
local function vague_ok(lines, what)
    for _, l in ipairs(lines) do
        local low = l:lower()
        for _, w in ipairs(INSTRUCT) do check(not low:find(w, 1, true), what .. ": instructive word '" .. w .. "' in: " .. l) end
    end
end
local function all_lines(W)
    local out = {}
    for _, l in ipairs(W.said) do out[#out + 1] = l end
    for _, list in pairs(W.msgs) do for _, l in ipairs(list) do out[#out + 1] = l end end
    return out
end
local function vague(fn) return function() cfg.text.hints = "vague"; local ok, err = pcall(fn); cfg.text.hints = "explicit"; if not ok then error(err, 0) end end end

test("vague: the brand tells, never instructs; the branded member carries the brand's icon until it ends", vague(function()
    local W, cs, vor = brand_world(6)
    W.tick(9)
    check(W.said_has("vor sears M2 with the turncoat's brand"), "the brand, as Vor's act: " .. tostring(W.said[#W.said]))
    check(count_msgs(W, "M2", "You are seared with the turncoat's brand.") == 1, "the victim is told, plainly")
    check(cs[2].buffs[cfg.marks.charm], "the brand's icon on M2")
    W.tick(1 + cfg.specials.charm.seconds + 1)
    check(not cs[2].buffs[cfg.marks.charm], "the icon fades with the brand")
    vague_ok(all_lines(W), "brand")
end))

test("vague: judgment is Thane levelling his blade; the marked member's icon; no instruction", vague(function()
    local W, m, others, thane = judgment_world(1)
    W.tick(10)
    check(W.said_has("thane levels his blade at Marked."), "Thane's act")
    check(m.buffs[cfg.marks.judgment], "judgment's icon on the marked member")
    check(W.pmarquee.Marked == nil, "no personal marquee")
    W.tick(5)
    check(not m.buffs[cfg.marks.judgment], "the icon fades once it has landed")
    vague_ok(all_lines(W), "judgment")
end))

test("vague: Venril stirs and descends with no section or seconds; Dominion tightens with no percent", vague(function()
    local W = venril_world({ n = 6 })
    local a = new_client(W, 1, "Ann", -200, 1e9)
    W.t = W.R.started_at + ENTER("C") - 1; W.tick(1)
    check(W.marquees[#W.marquees] == "Venril Sathir stirs.", "stirs: " .. tostring(W.marquees[#W.marquees]))
    W.tick(20)
    check(W.said_has("Venril Sathir descends%.") , "descends")
    for _ = 1, 3 do a.hp = a.maxhp; W.tick(3) end
    check(count_msgs(W, "Ann", "Venril's Dominion tightens.") >= 1, "Dominion tightens, plainly")
    local lines = director.status_lines(W.exo, W.R)
    check(lines[1] == "Venril Sathir is hunting.", "status: " .. tostring(lines[1]))
    vague_ok(all_lines(W), "Venril")
    vague_ok(lines, "status")
end))

test("vague: Iven's quarry and a hound's prey carry their icons while the mechanic lasts", vague(function()
    local W = new_world()
    local a = new_client(W, 1, "Ann", 10, 1e9)
    local b = new_client(W, 2, "Bob", 12, 1e9)
    local iven = engage(W, "iven", a)
    W.tick(1)
    local marked = (a.buffs[cfg.marks.hunters_mark] and a) or (b.buffs[cfg.marks.hunters_mark] and b)
    check(marked, "the quarry carries the icon")
    check(W.said_has("iven marks " .. marked.name .. " as his quarry."), "Iven's act")
    W.kill(iven)
    W.tick(1)
    check(not marked.buffs[cfg.marks.hunters_mark], "the icon fades when he falls")
    vague_ok(all_lines(W), "mark")
end))

test("explicit restores the instructive wording (GM testing)", function()
    cfg.text.hints = "explicit"
    local W, cs = brand_world(6)
    W.tick(9)
    check(W.said_has("M2 bears Vor's brand! In 2 seconds"), "explicit wording")
    -- (two or more names: the plural verb)
    local n = 2 * cfg.specials.charm.per_members + 1
    W = brand_world(n)
    W.tick(9)
    check(W.said_has(" bear Vor's brand! In 2 seconds") and not W.said_has(" bears Vor's brand!"), "plural for " .. n .. ": bear")
end)

test("heroic: Venril comes earlier for big raids only (heroic_earlier per 12 above 18)", function()
    local D = require("exodus_director")
    local vc = cfg.venril
    check(D.heroic_earlier(cfg, 6) == vc.heroic_earlier_pct, "6: the base")
    check(D.heroic_earlier(cfg, 18) == vc.heroic_earlier_pct, "18: the base")
    check(math.abs(D.heroic_earlier(cfg, 30) - (vc.heroic_earlier_pct + vc.heroic_earlier_per12_pct)) < 1e-9, "30: +1 step")
    check(math.abs(D.heroic_earlier(cfg, 36) - (vc.heroic_earlier_pct + 1.5 * vc.heroic_earlier_per12_pct)) < 1e-9, "36: +1.5 steps")
end)

print(string.format("%d tests, %d failed", count, fails))
return fails == 0
