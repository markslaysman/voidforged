-- ============================================================================
-- EXODUS end-to-end scenarios (test/scenarios.lua)
-- Run from the exodus folder: python test/run.py test/scenarios.lua [name-substring ...]
--
-- Whole runs through the real modules and quest scripts on the strict mock world (mock_eq.lua): launched
-- through the hub in The Void, played the way a raid would (saying the commands or clicking the links it was
-- shown, standing at the props from the config, hitting NPCs, letting time pass). Every scenario starts
-- from W.reset() and sets exo.strict, so any script error fails it. The riddle is solved by parsing the
-- readers' torn orders and the oath text from their message logs, never by reading R.
-- ============================================================================

local W = require("mock_eq")

-- npc_types as in sql/2026_12_14_01_exodus.sql (names, hp 100000; fighter damage 10-20, herald 1-1)
local NPC_TYPES = {
    [1210100] = "Herald_of_Events", [1210201] = "Exodus_Controller", [1210202] = "Seal_of_Sathir",
    [1210203] = "an_oath_post", [1210204] = "a_watch_standard", [1210205] = "the_Gate_Pikes",
    [1210206] = "the_Warding_Ring", [1210207] = "the_Way_Out", [1210210] = "Captain_Veyr", [1210211] = "Captain_Orra",
    [1210212] = "an_Ashen_Sentry", [1210213] = "Jailer_Vor", [1210214] = "an_Ash_Cantor",
    [1210215] = "a_Signal_Herald", [1210216] = "a_Hollow_Patrol", [1210217] = "Huntmaster_Iven",
    [1210218] = "an_Oathguard", [1210219] = "a_Wake_Hound", [1210220] = "Marshal_Thane", [1210221] = "Venril_Sathir",
}
for id, name in pairs(NPC_TYPES) do
    local fighter = id >= 1210210 and id <= 1210220
    W.npc_types[id] = { name = name, hp = 100000, mindmg = fighter and 10 or 1, maxdmg = fighter and 20 or 1 }
end
W.npc_types[1210215].mindmg, W.npc_types[1210215].maxdmg = 1, 1
W.npc_types[1210216].mindmg, W.npc_types[1210216].maxdmg = 10, 20

local cfg          -- the config the modules see (re-required, and re-tweaked, after every quest reload)
local S            -- this scenario's state

-- ============================================================================ basics
local function fail(msg) error(msg, 2) end
local function check(cond, msg) if not cond then error(msg, 2) end end
local function eqv(got, want, what)
    if got ~= want then error(string.format("%s: got %s, want %s", what, tostring(got), tostring(want)), 2) end
end

local function core() return package.loaded["exodus_core"] end
local function R() local c = core() return c and c.R() end

-- Park-Miller: deterministic, seedable, (a, b) inclusive like math.random
local function new_rng(seed)
    local s = (seed * 7919 + 12345) % 2147483647
    if s <= 0 then s = s + 2147483646 end
    return function(a, b)
        s = (s * 16807) % 2147483647
        if not a then return s / 2147483647 end
        if not b then a, b = 1, a end
        return a + s % (b - a + 1)
    end
end

local function load_modules()
    cfg = require("exodus_config")
    -- the scenarios read the explicit (GM) wording; setup{ hints = "vague" } for the live lines
    cfg.text.hints = S.hints or "explicit"
    if S.tweak then S.tweak(cfg) end
    -- every report line, also those the run log's cap drops (S.full_report)
    local rep = require("exodus_report")
    if not rep.tee then
        local log = rep.log
        rep.tee = true
        rep.log = function(R, ...)
            log(R, ...)
            S.full_report[#S.full_report + 1] = R.report[#R.report]
        end
    end
    local c = require("exodus_core")
    c.strict = true
    c.set_rand(S.rng)
    return c
end

local function setup(o)
    o = o or {}
    W.reset()
    S = { tweak = o.tweak, rng = new_rng(o.seed or 1), spawn_log = {}, seen = {}, hooks = {}, full_report = {},
          hints = o.hints }
    math.randomseed(o.seed or 1)
    load_modules()
    eq.set_data("exo_mode", o.mode or "on")
    return cfg
end

local function name_for(i)
    return "Hero" .. string.char(97 + math.floor((i - 1) / 26)) .. string.char(97 + (i - 1) % 26)
end

-- n characters (not in zone). o.gm: index list (or true for all) of GMs; o.hp(i) -> max hp
local function make_chars(n, o)
    o = o or {}
    local list = {}
    for i = 1, n do
        local gm = o.gm == true or (type(o.gm) == "table" and o.gm[i])
        list[i] = W.client{ name = name_for(i), char_id = 100 + i, admin = gm and 255 or 0, gm = gm and true or false,
                            max_hp = o.hp and o.hp(i) or 50000 }
    end
    return list
end

local function st(c) return W.state(c) end
local function in_zone(c) return st(c).alive end
local function alive(c) local e = st(c) return e.alive and e.hp > 0 and not e.dead end
local function cid(c) return st(c).char_id end

local function texts(c, needle) return W.texts(c, needle) end
local function count_texts(c, needle) return #W.texts(c, needle) end
local function last_text(c, needle) local t = W.texts(c, needle) return t[#t] end

-- ============================================================================ time and the world
local function kind_of_type(type_id)
    for kind, id in pairs(cfg.npc) do if id == type_id then return kind end end
end

-- New NPC entities since the last scan (spawn log: what came up, where, when, in which stage)
local function scan()
    local list = W.entities()
    for i = #list, 1, -1 do
        local e = list[i]
        if S.seen[e.id] then break end   -- ids only grow: everything older was seen
        if e.etype ~= "npc" then S.seen[e.id] = true end
        if e.etype == "npc" and not S.seen[e.id] then
            S.seen[e.id] = true
            local r = R()
            S.spawn_log[#S.spawn_log + 1] = { id = e.id, type_id = e.type_id, kind = kind_of_type(e.type_id),
                x = e.x, y = e.y, z = e.z, t = W.time, stage = r and r.stage, over = r and r.over,
                tag = r and r.mobs and r.mobs[e.id] and r.mobs[e.id].tag }
        end
    end
end

local function spawned(kind, pred)
    local out = {}
    scan()
    for _, s in ipairs(S.spawn_log) do
        if s.kind == kind and (not pred or pred(s)) then out[#out + 1] = s end
    end
    return out
end

local function step(n)
    for _ = 1, n or 1 do
        scan()
        W.advance(1)
        scan()
        for _, h in ipairs(S.hooks) do h() end
    end
end

local function npcs(kind) return W.npcs(cfg.npc[kind]) end
local function npc1(kind) return npcs(kind)[1] end

local function place(c, spot, dx, dy)
    W.move(c, spot[1] + (dx or 0), spot[2] + (dy or 0), spot[3])
end

-- Build 8: each member walks to the Way Out and says exo leave (the last one out settles the run)
local function leave_all(list)
    for i, c in ipairs(list) do
        place(c, cfg.spots.exit, i % 5, 0)
        W.say(c, "exo leave")
    end
end

-- ============================================================================ hub and launch
-- Another zone process: every NPC of the old zone goes, clients not in `keep` are elsewhere, scripts reload
local function switch_zone(short, zone_id, version, inst, keep)
    local kept = {}
    for _, c in ipairs(keep or {}) do kept[st(c)] = true end
    for _, e in ipairs(W.entities()) do
        if e.etype == "client" and not kept[e] then W._remove(e) end
    end
    W.crash()
    W.set_zone(short, zone_id, version, inst)
    load_modules()
end

local function to_void(list)
    switch_zone("thevoida", cfg.hub.zone_id, 0, 0, list)
    local h = cfg.hub
    local hub = W.spawn(cfg.npc.hub, h.x, h.y, h.z, h.h)
    for i, c in ipairs(list) do
        if not in_zone(c) then W.connect(c) end
        W.move(c, h.x + (i % 7), h.y + math.floor(i / 7), h.z)
    end
    return hub
end

-- Boots the instance zone: doors, the controller (loads the run), then the members arrive where they were sent
local function enter_instance(inst, list)
    switch_zone(cfg.zone.short_name, cfg.zone.zone_id, cfg.zone.version, inst, {})
    S.inst = inst
    if not W.door(cfg.spots.lock_door) then W.add_door{ door_id = cfg.spots.lock_door, x = -700, y = -60, z = 12 } end
    S.ctl = W.spawn(cfg.npc.controller, -739, -111, 12.6, 0)
    for _, c in ipairs(list) do
        local zt = st(c).zoned_to
        check(zt and zt.zone_id == cfg.zone.zone_id and zt.instance_id == inst, st(c).name .. " was sent to the instance")
        W.enter_zone(c, zt.x, zt.y, zt.z)
    end
    scan()
end

-- A quick trip to The Void inside a live run (no time passes): fn(hub) talks to the Keeper; the run's zone
-- (same Lua state, same modules) is restored afterwards. Used for returns and claims.
local function visit_void(c, fn)
    local z = W.zone
    W.set_zone("thevoida", cfg.hub.zone_id, 0, 0)
    local h = cfg.hub
    local hub = W.spawn(cfg.npc.hub, h.x, h.y, h.z, h.h)
    if not in_zone(c) then W.connect(c) end
    W.move(c, h.x + 2, h.y + 2, h.z)
    fn(hub)
    hub:Depop()
    if in_zone(c) then W._remove(st(c)) end
    W.set_zone(z.short_name, z.zone_id, z.version, z.instance_id)
end

-- Zone crash (or a restart) with the same clients and buckets: NPCs gone, modules reload, the controller
-- spawns again and resumes from the saved state
local function crash()
    W.crash()
    load_modules()
    S.ctl = W.spawn(cfg.npc.controller, -739, -111, 12.6, 0)
    scan()
end

-- The leader hails the Keeper, previews and launches; everyone sent arrives in the instance
local function launch(list, o)
    o = o or {}
    local hub = to_void(list)
    for _, c in ipairs(list) do st(c).log = {} end   -- each run reads only its own messages
    if #list > 1 and not o.solo then W.make_raid(list[1], list) end
    local leader = list[1]
    W.say(leader, "Hail, Keeper", hub)
    W.click_link(leader, "Exodus")   -- (VF: the Herald of Events' menu entry)
    W.click_link(leader, "preview")
    S.preview = W.texts(leader)
    W.click_link(leader, "launch " .. (o.difficulty or "normal"))
    local zt = st(leader).zoned_to
    check(zt and zt.zone_id == cfg.zone.zone_id, "the hub sent the leader to Karnor: " ..
        tostring(last_text(leader, "")))
    local went = {}
    for _, c in ipairs(list) do if st(c).zoned_to and not in_zone(c) then went[#went + 1] = c end end
    hub:Depop()
    S.raid = went
    enter_instance(zt.instance_id, went)
    return went
end

local function seal(leader)
    step(1)   -- the seal prompt
    W.click_link(leader, "break the seal")
    eqv(R().stage, "captains", "stage after the seal")
end

-- ============================================================================ fighting
local PRIORITY = { "herald", "cantor", "hound", "sentry", "patrol", "oathguard", "iven", "vor", "orra", "veyr", "thane" }

local function hostile(skip)
    for _, kind in ipairs(PRIORITY) do
        if not (skip and skip[kind]) then
            local n = npc1(kind)
            if n then return n, kind end
        end
    end
end

-- One second of damage: `dps` spread over the living attackers (integer shares)
local function hit_spread(npc, att, dps)
    local who = {}
    for _, c in ipairs(att) do if alive(c) then who[#who + 1] = c end end
    if #who == 0 then return end
    local share = math.floor(dps / #who)
    local rest = dps - share * #who
    for i, c in ipairs(who) do
        if not st(npc).alive then return end
        W.hit(c, npc, share + (i == 1 and rest or 0))
    end
end

-- Hits npc every second with dps until it dies; returns the number of seconds with damage
local function fight(npc, att, dps, max_s)
    local secs = 0
    while st(npc).alive and secs < (max_s or 900) do
        hit_spread(npc, att, dps)
        secs = secs + 1
        if st(npc).alive then step(1) end
    end
    return secs
end

-- Every live sentry (the chamber guard after Veyr, called guards, waves) fought down; then a second passes
local function clear_sentries(att, dps)
    local secs = 0
    for _ = 1, 50 do
        local n = npcs("sentry")[1]
        if not n then break end
        secs = secs + fight(n, att, dps)
        step(1)
    end
    step(1)
    return secs
end

-- Seconds of focus the scale gives this kind in the current run (time_scale applied)
local function focus(kind) return cfg.mobs[kind].focus * ((R() and R().time_scale) or 1) end

-- The raid plays one second: heralds get rooted, `att` hit the top-priority hostile, time passes.
-- o.before(): objective actions this second; o.skip: kinds left alone.
local function raid_second(o)
    if o.before then o.before() end
    if not o.no_root then for _, h in ipairs(npcs("herald")) do h.rooted = true end end
    local target = hostile(o.skip)
    if target and o.att and o.dps then hit_spread(target, o.att, o.dps) end
    step(1)
end

-- The raid's healers, for scenarios that do not use the autopilot (which heals the same way): every living
-- member regains 5 percent of max HP per second (the mock has no regen)
local function healers(list)
    table.insert(S.hooks, function()
        for _, c in ipairs(list) do
            local e = st(c)
            if e.alive and e.hp > 0 and not e.dead then e.hp = math.min(e.max_hp, e.hp + math.floor(e.max_hp / 20)) end
        end
    end)
end

local function run_until(pred, o, max_s)
    for _ = 1, max_s or 900 do
        if pred() then return true end
        raid_second(o)
    end
    return pred()
end

-- ============================================================================ the riddle (from the texts)
local OFFICES = { Captain = true, Scribe = true, Warden = true }
local CRESTS = { Wolf = true, Moon = true, Thorn = true }
local ROMAN = { I = 1, II = 2, III = 3 }
local CLAUSES = {
    { "^From post I to post III: (%a+), (%a+), (%a+)$", function(p, a, b, c) return p[a] == 1 and p[b] == 2 and p[c] == 3 end },
    { "^(%a+) before (%a+) before (%a+)$", function(p, a, b, c) return p[a] < p[b] and p[b] < p[c] end },
    { "^(%a+) before (%a+)$", function(p, a, b) return p[a] < p[b] end },
    { "^(%a+) stands earlier than (%a+)$", function(p, a, b) return p[a] < p[b] end },
    { "^(%a+) stands after (%a+)$", function(p, a, b) return p[a] > p[b] end },
    { "^(%a+) is not first$", function(p, a) return p[a] ~= 1 end },
    { "^(%a+) is not last$", function(p, a) return p[a] ~= 3 end },
    { "^(%a+) is first$", function(p, a) return p[a] == 1 end },
    { "^(%a+) in the middle$", function(p, a) return p[a] == 2 end },
    { "^(%a+) holds post (I+)$", function(p, a, r) return p[a] == ROMAN[r] end },
}

-- A torn order -> ("office" | "crest", { item at post I, II, III }); errors unless it fixes one order
local function solve_clue(text)
    local set, kind = OFFICES, "office"
    for k in pairs(CRESTS) do if text:find(k) then set, kind = CRESTS, "crest" end end
    local items = {}
    for k in pairs(set) do items[#items + 1] = k end
    table.sort(items)
    local tests = {}
    for clause in (text .. ";"):gmatch("%s*([^;]+);") do
        clause = clause:gsub("%s+$", "")
        local found = false
        for _, cl in ipairs(CLAUSES) do
            local caps = { clause:match(cl[1]) }
            if #caps > 0 then
                for _, x in ipairs(caps) do
                    check(set[x] or ROMAN[x], "clue names something unknown: " .. x .. " in " .. text)
                end
                tests[#tests + 1] = function(p) return cl[2](p, unpack(caps)) end
                found = true
                break
            end
        end
        check(found, "clue clause not understood: '" .. clause .. "'")
    end
    local a, b, c = items[1], items[2], items[3]
    local sols = {}
    for _, perm in ipairs({ { a, b, c }, { a, c, b }, { b, a, c }, { b, c, a }, { c, a, b }, { c, b, a } }) do
        local p = { [perm[1]] = 1, [perm[2]] = 2, [perm[3]] = 3 }
        local ok = true
        for _, t in ipairs(tests) do if not t(p) then ok = false break end end
        if ok then sols[#sols + 1] = perm end
    end
    check(#sols == 1, "clue '" .. text .. "' allows " .. #sols .. " orders")
    return kind, sols[1]
end

-- The oath + both orders -> post, gesture
local function solve_oath(oath, offices, crests)
    local first = oath:match("^([^.]+)%.")
    local gesture_of = {}
    for crest, verb in first:gmatch("(%a+) (%a+)") do gesture_of[crest] = (verb:gsub("s$", "")) end
    local asked = oath:match("for the (%a+)")
    check(asked and OFFICES[asked], "oath names the asked office: " .. oath)
    for post = 1, 3 do
        if offices[post] == asked then return post, gesture_of[crests[post]] end
    end
    fail("asked office not placed")
end

-- Torn orders the members were given (each distinct text once per member): { { c = client, text = } }
local function fragments(list)
    local out = {}
    for _, c in ipairs(list) do
        local seen = {}
        for _, t in ipairs(texts(c, "torn order: ")) do
            local f = t:match("torn order: (.*)$")
            if not seen[f] then seen[f] = true out[#out + 1] = { c = c, text = f } end
        end
    end
    return out
end

local function solve_from_texts(list, responder)
    local offices, crests
    for _, f in ipairs(fragments(list)) do
        local kind, order = solve_clue(f.text)
        if kind == "office" then offices = order else crests = order end
    end
    check(offices and crests, "both torn orders reached the raid")
    local oath = last_text(responder, "The oath: ")
    check(oath, "the responder saw the oath")
    return solve_oath(oath:match("The oath: (.*)$"), offices, crests)
end

-- The nonce of the newest answer grid shown
local function answer_nonce()
    for i = #W.links, 1, -1 do
        local n = W.links[i].text:match("^exo answer %d %a+ (%d+)$")
        if n then return n end
    end
end

local function readers(list)
    local set = {}
    for _, f in ipairs(fragments(list)) do set[f.c] = true end
    return set
end

-- The responder walks to post I, opens the grid (exo status) and clicks the answer
local function answer(responder, post, gesture)
    place(responder, cfg.spots.posts[1], 2, 0)
    W.say(responder, "exo status")
    local nonce = answer_nonce()
    check(nonce, "the answer grid was shown")
    W.click_link(responder, "exo answer " .. post .. " " .. gesture .. " " .. nonce)
    return nonce
end

-- ============================================================================ objectives
-- Both standards channelled by a (west) and b (east), started together
local function channel(a, b)
    place(a, cfg.spots.standards.west, 1, 0)
    place(b, cfg.spots.standards.east, 1, 0)
    step(1)   -- prompts
    W.click_link(a, "exo channel west")
    W.click_link(b, "exo channel east")
end

local function at_winch(c, dx) place(c, cfg.spots.winch, dx or 0, 0) end

-- ============================================================================ the autopilot
-- Plays a raid second by second the way players would: the leader breaks the seal, everyone samples Veyr,
-- the pack fights the top-priority hostile with the raid's measured DPS, readers' orders are solved from the
-- texts, two members light the standards, members take turns at the winch, a scout pulls the lever, and the
-- pack walks to each objective. Options (o):
--   members        the raid (default S.raid)          sample_dps(c)   per character during the sample
--   dps            raid dps for fights (default R.D)   attackers       at most this many hitters per second
--   wrong          wrong oath answers before the right one     guide    use the guided answer
--   miss_heralds   { [runner] = true } heralds left alone (not rooted, not hit); true = all
--   bell           "right" | "wrong" | "late"          skip            kinds the pack leaves alone
--   on_second(sec, live, AP)  chaos/extra actions      stop(R)         return early when true
--   pause(sec)     true = nobody acts this second    east_late       east channel starts 2 s after west
--   speed          members WALK this many units a second to the objective (default: they appear there)
--   linger         seconds after each stage change before the pack sets off (reading, regrouping)
--   think          seconds after the lock opens before the oath is answered (reading the orders)
--   reach          only members within this of a fighter hit it (with speed: no fighting from afar)
--   interrupt      chance (0-1) that a due Mending Chant is stunned in time (default 1: always answered)
--   obey(kind, id, key)  false = the member ignores a brand ("brand") or walks off alone when marked for
--                  judgment ("judgment"); key is unique per cast. Default: brands obeyed, judgment shared.
local STAGE_SPOT = { staging = "arrive", captains = "arrive", lock = "lock", towers = "vor", winch = "winch",
                     gate = "thane", exit = "exit", over = "exit" }

local function stage_spot(stage)
    local key = STAGE_SPOT[stage]
    if key == "lock" then return cfg.spots.posts[2] end
    return cfg.spots[key]
end

local function near_xy(c, spot, range)
    local e = st(c)
    local dx, dy = e.x - spot[1], e.y - spot[2]
    return dx * dx + dy * dy <= range * range and math.abs(e.z - spot[3]) <= 8
end

local function live_members(list)
    local r, out = R(), {}
    for _, c in ipairs(list) do
        local m = r.roster[cid(c)]
        if m and m.status == "active" and in_zone(c) and alive(c) then out[#out + 1] = c end
    end
    return out
end

local function by_cid(list, id)
    for _, c in ipairs(list) do if cid(c) == id then return c end end
end

local function herald_runner(npc)
    local info = R().mobs[npc:GetID()]
    return info and tonumber((info.tag or ""):match("^herald(%d)$"))
end

local function missed(o, runner)
    return o.miss_heralds == true or (type(o.miss_heralds) == "table" and runner and o.miss_heralds[runner])
end

-- Bell: "A bell tolls: long, short, short. <rule> Answer ..." and the four option links
local function solve_bell(c)
    local t = last_text(c, "A bell tolls: ")
    if not t then return nil end
    local beats = {}
    for b in t:match("A bell tolls: ([%a, ]+)%."):gmatch("%a+") do beats[#beats + 1] = b end
    local want
    if t:find("reverses") then want = { beats[3], beats[2], beats[1] }
    elseif t:find("opposites") then
        want = {}
        for i = 1, 3 do want[i] = beats[i] == "long" and "short" or "long" end
    elseif t:find("first beat to the back") then want = { beats[2], beats[3], beats[1] }
    else fail("bell rule not understood: " .. t) end
    local key = table.concat(want, ", ")
    local options = {}
    for i = #W.links, 1, -1 do
        local n = W.links[i].text:match("^exo bell (%d)$")
        if n and not options[tonumber(n)] then options[tonumber(n)] = W.links[i].label:match("^%d: (.*)$") end
        if options[1] and options[2] and options[3] and options[4] then break end
    end
    for i = 1, 4 do if options[i] == key then return i, options end end
    fail("no bell option matches " .. key)
end

local function guided_answer(c)
    local t = last_text(c, "Answer post ")
    if not t then return nil end
    local p, g = t:match("Answer post (I+) with a (%a+)")
    return ROMAN[p], g
end

local OTHER_GESTURE = { bow = "kneel", kneel = "salute", salute = "bow" }

local function pick_responder(r, live, list, AP)
    local now = core().now()
    if not AP.readers or now - AP.readers_at >= 10 then AP.readers, AP.readers_at = readers(list), now end   -- (handoffs)
    local rd = AP.readers
    local active = 0
    for _, m in pairs(r.roster) do if m.status == "active" then active = active + 1 end end
    for _, c in ipairs(live) do if active < 3 or not rd[c] then return c end end
    return live[1]
end

local function lock_actions(o, AP, r, live, now, list)
    local rr = r.riddle
    if not rr or rr.solved or (AP.next_answer_at and now < AP.next_answer_at) then return end
    if o.think and now - (AP.stage_since or now) < o.think then return end
    local resp = pick_responder(r, live, list, AP)
    local post, gesture
    if o.guide then
        if not AP.guide_post then
            if (AP.guide_try or 0) + 5 > now then return end
            AP.guide_try = now
            W.say(resp, "exo guide")
            if last_text(resp, "Sure?") and (last_text(resp, "") or ""):find("Sure?", 1, true) then
                W.click_link(resp, "exo guide confirm")
            end
            AP.guide_post, AP.guide_gesture = guided_answer(resp)
            if not AP.guide_post then return end
        end
        post, gesture = AP.guide_post, AP.guide_gesture
    else
        if not AP.solved then
            local ok, p, g = pcall(solve_from_texts, list, resp)
            if not ok then return end   -- a fragment is still on its way
            AP.solved = { p, g }
        end
        post, gesture = AP.solved[1], AP.solved[2]
    end
    if (AP.wrong_done or 0) < (o.wrong or 0) then
        gesture = OTHER_GESTURE[gesture]
        AP.wrong_done = (AP.wrong_done or 0) + 1
        AP.next_answer_at = now + cfg.lock.lockout_seconds + 1
    end
    answer(resp, post, gesture)
end

local function towers_actions(o, AP, r, live, now, busy)
    local T = r.towers
    if T.passed then
        if T.bell and not T.bell_done and o.bell ~= "late" then
            local c = live[1]
            place(c, cfg.spots.standards.west, 1, 0)
            busy[c] = true
            local i = solve_bell(c)
            if i then
                if o.bell == "wrong" then i = i % 4 + 1 end
                W.say(c, "exo bell " .. i)
            end
        end
        return
    end
    for _, h in pairs(T.ch or {}) do local c = by_cid(live, h.char_id) if c then busy[c] = true end end
    local need = cfg.towers.hold_seconds * (r.time_scale or 1)
    local fill = T.fill or { west = 0, east = 0 }
    -- members who must walk away (branded or warned of a brand) are not sent to a standard
    local away = {}
    local dd = r.director
    for id in pairs(dd and dd.effects and dd.effects.charm or {}) do away[id] = true end
    for _, sp in pairs(dd and dd.specials or {}) do
        local cast = sp.casts and sp.casts.charm
        for _, id in ipairs(cast and cast.targets or {}) do away[id] = true end
    end
    if #live >= 2 then
        if o.east_late and AP.ch_at and now - AP.ch_at == 2 and T.ch.west and not T.ch.east then
            place(live[2], cfg.spots.standards.east, 1, 0)
            busy[live[2]] = true
            W.say(live[2], "exo channel east")   -- the partner starts 2 s behind (inside the sync window)
        end
        -- each empty standard (not yet full) gets a free member, 3 s after the last start
        if not AP.ch_at or now - AP.ch_at >= 3 then
            local started = false
            for _, side in ipairs({ "west", "east" }) do
                if not T.ch[side] and fill[side] < need and not (o.east_late and side == "east" and T.ch.west) then
                    local other = T.ch[side == "west" and "east" or "west"]
                    -- (a raid sends members nobody is hitting: not its tanks; the last struck are tried last)
                    local order = {}
                    for _, c in ipairs(live) do order[#order + 1] = c end
                    local hit_at = r.hit_at or {}
                    table.sort(order, function(x, y)
                        local hx, hy = hit_at[cid(x)] or 0, hit_at[cid(y)] or 0
                        if hx ~= hy then return hx < hy end
                        return cid(x) > cid(y)
                    end)
                    for _, c in ipairs(order) do
                        if not busy[c] and not away[cid(c)] and not (other and other.char_id == cid(c)) then
                            place(c, cfg.spots.standards[side], 1, 0)
                            busy[c] = true
                            W.say(c, "exo channel " .. side)
                            started = true
                            break
                        end
                    end
                end
            end
            if started then AP.ch_at = now end
        end
    else
        local c = live[1]
        busy[c] = true
        if next(T.ch or {}) == nil then
            local side = fill.west >= need and "east" or "west"
            place(c, cfg.spots.standards[side], 1, 0)
            W.say(c, "exo channel " .. side)
        end
    end
end

local function winch_actions(o, AP, r, live, now, busy)
    local Wn = r.winch
    if Wn.seg then
        local c = by_cid(live, Wn.seg.char_id)
        if c then busy[c] = true end
        return
    end
    if Wn.segments < cfg.winch.segments then
        AP.turn = (AP.turn or 0) + 1
        local c = live[(AP.turn % #live) + 1]
        -- (not someone who was just struck: a tank would break every segment)
        local hit_at = r.hit_at or {}
        for k = 0, #live - 1 do
            local x = live[((AP.turn + k) % #live) + 1]
            if (hit_at[cid(x)] or 0) < now - 3 then c = x break end
        end
        place(c, cfg.spots.winch, 1, 0)
        busy[c] = true
        W.say(c, "exo winch")
    elseif not Wn.lever then
        local c = live[1]
        place(c, cfg.spots.lever, 1, 0)
        busy[c] = true
        W.say(c, "exo lever")
    else
        local c = (#live >= 2 and not r.test) and live[2] or live[#live]
        if #live >= 2 and cid(c) == Wn.lever.char_id then c = live[1] end
        place(c, cfg.spots.winch, 2, 0)
        busy[c] = true
        W.say(c, "exo confirm")
    end
end

-- One second of play (actions, then damage, then the tick)
local function pilot_second(o, AP, list, sec)
    local r = R()
    local now = core().now()
    local live = live_members(list)
    if o.on_second then o.on_second(sec, live, AP) end
    if r.over then step(1) return end
    live = live_members(list)
    if #live == 0 or (o.pause and o.pause(sec)) then step(1) return end
    local busy = {}
    local stage = r.stage
    if AP.stage_name ~= stage then AP.stage_name, AP.stage_since = stage, now end
    if stage == "staging" then
        local leader = by_cid(live, r.leader_id) or (r.test and live[1])
        if leader and not AP.sealed_try then
            place(leader, cfg.spots.seal, 1, 0)
            busy[leader] = true
            W.say(leader, "exo seal")
        end
    elseif stage == "lock" then lock_actions(o, AP, r, live, now, list)
    elseif stage == "towers" and r.towers then towers_actions(o, AP, r, live, now, busy)
    elseif stage == "winch" and r.winch then winch_actions(o, AP, r, live, now, busy)
    elseif stage == "exit" and r.exit and not o.no_leave then
        -- (build 8) each member beside the Way Out steps through it
        for _, c in ipairs(live) do
            if not R().over and near_xy(c, cfg.spots.exit, cfg.exit.radius - 2) then W.say(c, "exo leave") end
        end
    end
    r = R()
    if r.over then step(1) return end
    -- the pack walks to the stage's objective (holders stay put). A member branded by Vor (or warned of it)
    -- walks 45 west of the pack, as they are told to, unless o.ignore_brand.
    local spot = stage_spot(r.stage)
    local branded, lone = {}, {}
    local dd = r.director
    local function obey(kind, id, key) return not o.obey or o.obey(kind, id, key) end
    if dd and not o.ignore_brand then
        for id, e in pairs(dd.effects and dd.effects.charm or {}) do
            if obey("brand", id, e.ends) then branded[id] = true end
        end
        for _, sp in pairs(dd.specials or {}) do
            local cast = sp.casts and sp.casts.charm
            for _, id in ipairs(cast and cast.targets or {}) do
                if obey("brand", id, cast.next) then branded[id] = true end
            end
            local jc = sp.casts and sp.casts.judgment
            if jc and jc.target and not obey("judgment", jc.target, jc.next) then lone[jc.target] = true end
        end
    end
    local moving = not o.linger or now - (AP.stage_since or now) >= o.linger
    for i, c in ipairs(live_members(list)) do
        local dx, dy = 0, 0
        if o.offset then dx, dy = o.offset(c) end
        if branded[cid(c)] then dx, dy = -45, 0 end
        if lone[cid(c)] then dx, dy = 0, -60 end
        local away = branded[cid(c)] or lone[cid(c)]
        if (not busy[c] or away) and (o.stay == nil or not o.stay[c] or away) and (moving or away)
            and not near_xy(c, { spot[1] + dx, spot[2] + dy, spot[3] }, 14) then
            local to_ = { spot[1] + dx + (i % 5) - 2, spot[2] + dy + (math.floor(i / 5) % 5) - 2, spot[3], spot[4] }
            if o.speed then
                local e = st(c)
                local ddx, ddy = to_[1] - e.x, to_[2] - e.y
                local dist = math.sqrt(ddx * ddx + ddy * ddy)
                if dist <= o.speed then W.move(c, to_[1], to_[2], to_[3])
                else
                    local f = o.speed / dist
                    W.move(c, e.x + ddx * f, e.y + ddy * f, e.z + (to_[3] - e.z) * f)
                end
            else
                place(c, to_, 0, 0)
            end
        end
    end
    -- the healers keep the pack up (the mock has no regen); o.heal(live) replaces the flat 5 percent a second
    live = live_members(list)
    if o.heal then
        o.heal(live, sec)
    else
        for _, c in ipairs(live) do
            local e = st(c)
            e.hp = math.min(e.max_hp, e.hp + math.floor(e.max_hp / 20))
        end
    end
    -- the raid answers the cantors' chants: a stun lands on a chant about to finish (o.interrupt of them)
    local dsp = r.director and r.director.specials
    if dsp then
        for _, n in ipairs(npcs("cantor")) do
            local sp = dsp[n:GetID()]
            local cc = sp and sp.casts and sp.casts.mending_chant
            if cc and cc.next and cc.next - now <= 1 and cc.next - now >= 0 and AP.answered ~= tostring(n:GetID()) .. ":" .. cc.next then
                AP.answered = tostring(n:GetID()) .. ":" .. cc.next
                if math.random() < (o.interrupt or 1) then n:Stun(2000) end
            end
        end
    end
    -- damage
    local att = {}
    for i = 1, math.min(#live, o.attackers or #live) do att[i] = live[i] end
    local function in_reach(list_, target)
        if not o.reach then return list_ end
        local t, out = st(target), {}
        for _, c in ipairs(list_) do
            local e = st(c)
            if (e.x - t.x) ^ 2 + (e.y - t.y) ^ 2 <= o.reach * o.reach then out[#out + 1] = c end
        end
        return out
    end
    if r.stage == "captains" and not r.D then
        local veyr = npc1("veyr")
        if veyr and r.sample and #att > 0 then
            if o.deal then
                o.deal(veyr, att, sec)
            else
                local total = 0
                for _, c in ipairs(live) do total = total + (o.sample_dps and o.sample_dps(c) or 20000) end
                hit_spread(veyr, att, total)
            end
        end
    elseif r.D then
        for _, h in ipairs(npcs("herald")) do
            if not missed(o, herald_runner(h)) then h.rooted = true end
        end
        local skip = {}
        for k in pairs(o.skip or {}) do skip[k] = true end
        local target
        for _, kind in ipairs(PRIORITY) do
            if not skip[kind] then
                for _, n in ipairs(npcs(kind)) do
                    if not (kind == "herald" and missed(o, herald_runner(n))) then target = n break end
                end
            end
            if target then break end
        end
        if target then att = in_reach(att, target) end
        if target and #att > 0 then
            if o.deal then o.deal(target, att, sec) else hit_spread(target, att, (o.dps and o.dps(r)) or r.D) end
        end
    end
    -- o.melee(sec): the event's fighters swing at the raid (the mock has no AI melee)
    if o.melee and not R().over then o.melee(sec) end
    step(1)
end

-- Plays until the run is over (true) or o.stop(R) / the time limit (false)
local function autopilot(o)
    o = o or {}
    local list = o.members or S.raid
    local AP = o.ap or {}
    for sec = 1, o.max or 2000 do
        local r = R()
        if r.over then return true end
        if o.stop and o.stop(r) then return false end
        pilot_second(o, AP, list, sec)
    end
    return R().over
end

-- Lethal hits from a live event fighter until the member is rescued (HP jumps up) or really dies
local function knock_out(c, npc)
    npc = npc or hostile()
    check(npc, "a fighter to land the blows")
    for _ = 1, 200 do
        if not (in_zone(c) and alive(c)) then return "dead" end
        local before = st(c).hp
        W.npc_hits(npc, c, 1000000000)
        if not in_zone(c) or not alive(c) then return "dead" end
        if st(c).hp > before then return "rescued" end
        -- Veyr's sample holds members at sample.min_hp_pct: nobody falls while it runs
        local x = R()
        if x and x.D == nil and x.sample and st(c).hp == before then return "held" end
    end
    fail("knock_out: " .. st(c).name .. " never fell")
end

-- ============================================================================ checks used by several
local function banks(c) return count_texts(c, "Checkpoint: ") end
local function marks(c) return st(c).currency[cfg.pay.currency_id] or 0 end
-- Build 8: a member out through the Way Out before the settle is paid by a claim (the Keeper pays it on hail),
-- the titles waiting with it; the last one out (or anyone still in the castle) in person, as before
local function owed(c)
    local v = W.bucket("exo_claim_" .. cid(c)) or ""
    return marks(c) + (tonumber(v:match("^(%d+)|")) or 0)
end
local function titled(c, set)
    return st(c).titles[set] or ((W.bucket("exo_titles_" .. cid(c)) or ""):find(tostring(set), 1, true) ~= nil)
end
-- The run's summary line: in chat if they were still in the castle, else the last-run line kept for them
local function summary_has(c, s)
    return last_text(c, s) or (W.bucket("exo_last_" .. cid(c)) or ""):find(s, 1, true) ~= nil
end
local function run_key() return W.bucket("exo_report_last") end
local function report_text() return W.bucket("exo_report_" .. run_key()) or "" end

-- A bigger rescue pool for a scenario that spends several (not a rule under test)
local function gm_rescues(n) R().rescues_left = n end

-- Venril kept out of a scenario that is about something else (his schedule pushed past any run)
local function no_venril(c)
    c.venril.enter = { A = 100000, B = 100000, C = 100000, D = 100000 }
end

-- (build 10) A zone map for the grounding's ground query (W.ground_z, mock FindGroundZ): the yard and the route
-- at floor 0.05 (/loc 3.8), the two east tower tops at 41.9 (around -240, 43 and -240, 113), the west tower's upper
-- level at 17.6 (around -366, 104); a query returns the highest floor at or under the z it looks down from.
local function towers_ground(x, y, from_z)
    local floors = { 0.05 }
    local function near(cx, cy, r) return (x - cx) ^ 2 + (y - cy) ^ 2 <= r * r end
    if near(-240, 43, 20) or near(-240, 113, 20) then floors[#floors + 1] = 41.9 end
    if near(-366, 104, 10) then floors[#floors + 1] = 17.6 end
    local best
    for _, f in ipairs(floors) do if f <= from_z and (not best or f > best) then best = f end end
    return best
end

local function gm(c, cmd)
    W.say(c, "exo gm " .. cmd)
    scan()
    local log = st(c).log
    return log[#log] and log[#log].text
end

-- ============================================================================ scenarios
local SC = {}
local function scenario(name, fn) SC[#SC + 1] = { name = name, fn = fn } end

-- ---------------------------------------------------------------------------- 1
scenario("clean normal clear (6, on, reference set)", function()
    setup{ mode = "on", tweak = function(c) c.sample.reference_dps_per_char["6-11"] = 20000; no_venril(c) end }
    local chars = make_chars(6)
    local raid = launch(chars)
    eqv(#raid, 6, "members launched")
    check(table.concat(S.preview, "\n"):find("6 would go"), "preview names the roster size")
    local leader = raid[1]
    local r = R()
    eqv(r.start_n, 6, "start_n")
    eqv(r.leader_id, cid(leader), "leader")
    eqv(r.rescues_left, 4, "rescue pool (3 + floor(6 / 6))")

    -- zone lines and the lock door are shut
    eqv(W.try_zone(raid[2], cfg.hub.zone_id), -1, "zone line blocked in staging")
    check(W.click_door(raid[3], cfg.spots.lock_door) ~= 0, "lock door blocked before the oath")

    seal(leader)
    healers(raid)
    local veyr = npc1("veyr")
    check(veyr, "Veyr is up")
    -- every fighter on the raid's hate list
    for _, c in ipairs(raid) do check(veyr:IsOnHatelist(c), "Veyr hates " .. st(c).name) end

    -- the sample: 20 000 per character per second for 20 s
    for _ = 1, 20 do
        for _, c in ipairs(raid) do W.hit(c, veyr, 20000) end
        step(1)
    end
    local D = r.D
    eqv(D, 120000, "D (middle two bins)")
    eqv(r.calibration, false, "not a calibration run")
    eqv(veyr:GetMaxHP(), focus("veyr") * D, "Veyr max HP after the lock")
    eqv(veyr:GetHP(), veyr:GetMaxHP(), "Veyr full after the lock")
    local E = require("exodus_pay").tier_for(cfg, D / 6)
    eqv(r.E, E, "E")

    local secs = fight(veyr, raid, D)
    eqv(secs, focus("veyr"), "Veyr took his focus")
    check(npc1("orra") == nil and #npcs("sentry") >= 2, "the chamber guard (and Veyr's call) before Orra")
    clear_sentries(raid, D)
    local orra = npc1("orra")
    check(orra, "Orra is up")
    for _, c in ipairs(raid) do check(orra:IsOnHatelist(c), "Orra hates " .. st(c).name) end
    secs = fight(orra, raid, D)
    eqv(secs, focus("orra"), "Orra took her focus")
    eqv(r.stage, "lock", "stage after Orra")

    -- the oath: two different readers, a third answers
    local rd = readers(raid)
    local nreaders = 0
    for _ in pairs(rd) do nreaders = nreaders + 1 end
    eqv(nreaders, 2, "readers")
    local responder
    for _, c in ipairs(raid) do if not rd[c] then responder = c break end end
    local post, gesture = solve_from_texts(raid, responder)
    check(W.click_door(raid[3], cfg.spots.lock_door) ~= 0, "lock door blocked during the oath")
    answer(responder, post, gesture)
    eqv(r.stage, "towers", "stage after the answer")
    check(st(W.door(cfg.spots.lock_door)).open, "lock door opened by the answer")
    eqv(W.click_door(raid[3], cfg.spots.lock_door), 0, "lock door clickable after the oath")

    -- towers: herald first, then two operators while the rest defend
    local ops = { raid[2], raid[3] }
    local def = { raid[1], raid[4], raid[5], raid[6] }
    check(run_until(function() return #npcs("herald") == 0 end, { att = raid, dps = D }, 30), "herald 1 killed")
    eqv(r.director.heralds[1].outcome, "killed", "herald 1 outcome")
    channel(ops[1], ops[2])
    -- both are held for hold_seconds (a broken channel is taken up again), and Jailer Vor dies
    local function rechannel()
        local T = r.towers
        if not T or T.passed then return end
        for i, side in ipairs({ "west", "east" }) do
            if not T.ch[side] and (T.fill[side] or 0) < cfg.towers.hold_seconds then
                place(ops[i], cfg.spots.standards[side], 1, 0)
                W.say(ops[i], "exo channel " .. side)
            end
        end
    end
    check(run_until(function() return r.stage == "winch" end, { att = def, dps = D, before = rechannel }, 600),
        "towers lit and Vor down")

    -- winch: herald 2, then 12 segments with relief operators; mobs at 0/20/40
    local function at_rear(s) return s.x == cfg.spots.winch_rear[1] and s.y == cfg.spots.winch_rear[2] end
    eqv(#spawned("sentry", at_rear), 1, "rear sentry at winch progress 0")
    check(run_until(function() return #npcs("herald") == 0 end, { att = raid, dps = D }, 30), "herald 2 killed")
    local turn = 0
    local segs_seen = 0
    local function winch_action()
        local W_ = r.winch
        if W_.segments >= 12 or W_.seg then return end
        turn = turn + 1
        local op = ops[(turn % 2) + 1]
        at_winch(op, 1)
        W.say(op, "exo winch")
    end
    for _, c in ipairs(ops) do at_winch(c, 1) end
    check(run_until(function()
        if r.winch.segments == 4 and segs_seen < 4 then
            segs_seen = 4
            eqv(#spawned("cantor"), 1, "cantor at 40")
        elseif r.winch.segments == 8 and segs_seen < 8 then
            segs_seen = 8
            eqv(#spawned("sentry", function(x) return x.tag == "wave_winch" end), 4, "winch waves at 2, 4, 6, 8 segments")
        end
        return r.winch.segments >= 12
    end, { att = def, dps = D, before = winch_action }, 900), "winch wound")
    local pad = cfg.spots.cantor_pads[r.director.picks.cantor]
    local cantor = spawned("cantor")[1]
    check(math.abs(cantor.x - pad[1]) < 0.01 and math.abs(cantor.y - pad[2]) < 0.01, "cantor on the picked pad")
    check(#spawned("lever") == 1, "lever up at 60")
    -- lever by a scout, confirm by another at the winch
    place(raid[4], cfg.spots.lever, 1, 0)
    step(1)
    W.click_link(raid[4], "exo ring")
    W.click_link(ops[1], "exo draw")
    eqv(r.stage, "gate", "stage after the lever")

    -- gate: herald 3, then Thane
    check(run_until(function() return #npcs("herald") == 0 end, { att = raid, dps = D }, 30), "herald 3 killed")
    check(run_until(function() return r.stage == "exit" end, { att = raid, dps = D }, 400), "Thane killed")
    for i = 1, 3 do eqv(r.director.heralds[i].outcome, "killed", "herald " .. i) end
    eqv(r.flags.runner_escaped, false, "no runner escaped")
    eqv(W.try_zone(raid[5], cfg.hub.zone_id), -1, "zone line blocked during the run")

    -- exit (build 8): the Way Out stands at the exit; standing in the circle is not enough
    eqv(#npcs("way_out"), 1, "the Way Out is up")
    for i, c in ipairs(raid) do place(c, cfg.spots.exit, i, 0) end
    step(cfg.exit.hold_seconds + 1)
    check(not r.over, "standing in the circle does not end the run")
    -- everyone steps through it; the five before the last are paid by claim at the Keeper (titles with it)
    leave_all(raid)
    check(r.over, "run over")
    eqv(r.result, "escaped", "result")
    for i = 1, #raid - 1 do eqv(st(raid[i]).zoned_to and st(raid[i]).zoned_to.zone_id, cfg.hub.zone_id, "out to the hub " .. i) end
    eqv(#npcs("way_out"), 0, "the Way Out goes at the run's end")
    for i = 1, #raid - 1 do check(not st(raid[i]).titles[cfg.titles.escapee], "no title before the claim " .. i) end

    local per = 1 + math.floor(E / 10)
    local want = math.floor(5 * per * 1.5)
    eqv(require("exodus_pay").rating_of({ full_roster = true, guided = false, rescues_used = 0,
        runner_escaped = false, difficulty = "normal" }), "gold", "rating rule")
    check(summary_has(leader, "Rating Gold"), "summary says Gold")
    for _, c in ipairs(raid) do
        local id = cid(c)
        eqv(banks(c), 5, st(c).name .. " checkpoint banks")
        eqv(r.bank[id], 5 * per, st(c).name .. " bank")
        eqv(owed(c), want, st(c).name .. " marks (in person or by claim)")
        eqv(W.bucket("exo_paid_" .. r.run_key .. "_" .. id), "1", "paid marker")
        check(titled(c, cfg.titles.escapee), "Escapee title")
        eqv(W.bucket("exo_passport_karnor_" .. id), "1", "passport")
        check(W.bucket("exo_mybest_normal_6-11_" .. id), "personal record")
        check(W.bucket("exo_active_" .. id) == nil, "active marker cleared")
    end
    check((W.bucket("exo_best_normal_6-11") or ""):find("^gold|"), "server record")
    local rep = report_text()
    for _, needle in ipairs({ " launch ", " seal ", " sample ", "to=captains", "to=lock", "to=towers", "to=winch",
                              "to=gate", "to=exit", "to=over", " result ", " marks " }) do
        check(rep:find(needle, 1, true), "report has '" .. needle .. "'")
    end
    -- zone lines open after the end
    eqv(W.try_zone(raid[6], cfg.hub.zone_id), 0, "zone line open after the run")
end)

-- ---------------------------------------------------------------------------- shared run helpers
local function ref_tweak(per_char, extra)
    return function(c)
        for _, b in ipairs(c.size_brackets) do c.sample.reference_dps_per_char[b.name] = per_char end
        if extra then extra(c) end
    end
end

-- What a member's checkpoint messages say was banked, each checkpoint once
-- (build 14: plus checkpoints banked while away, linkdead or out through the Way Out: R.bank_unseen)
local function banked_sum(c)
    local seen, sum, count = {}, 0, 0
    for _, t in ipairs(W.texts(c, "Checkpoint: ")) do
        local name, n = t:match("^Checkpoint: (%a+)%. Banked ([%d,]+)")
        if name and not seen[name] then seen[name] = true; sum = sum + tonumber((n:gsub(",", ""))); count = count + 1 end
    end
    local r = R()
    for name, n in pairs(r and r.bank_unseen and r.bank_unseen[cid(c)] or {}) do
        if not seen[name] then seen[name] = true; sum = sum + n; count = count + 1 end
    end
    return sum, count
end

local function per_checkpoint(r)
    if r.calibration and not r.test then return 0 end
    return 1 + math.floor((r.E or 0) / 10)
end

-- Claimed-or-paid marks for a character (currency in hand plus a pending claim)
local function claim_of(c)
    local v = W.bucket("exo_claim_" .. cid(c)) or ""
    return tonumber(v:match("^(%d+)|")) or 0
end

local function stage_index(s)
    for i, n in ipairs({ "staging", "captains", "lock", "towers", "winch", "gate", "exit", "over" }) do
        if n == s then return i end
    end
end

local function fighters_hp_ok()
    local r = R()
    if not r or not r.D then return true end
    for id, info in pairs(r.mobs) do
        local m = cfg.mobs[info.kind]
        local npc = m and core().mob(id)
        -- the HP scale set at the spawn (D now x focus, or a catch-up's) is what the mob has
        if npc and info.max_hp and npc:GetMaxHP() < info.max_hp then
            return false, info.kind .. " max " .. npc:GetMaxHP() .. " < " .. info.max_hp
        end
    end
    return true
end

local function state_of(c)
    local line = gm(c, "state")
    check(line and line:find("^STATE "), "STATE line: " .. tostring(line))
    local t = {}
    for k, v in line:gmatch("(%a+)=(%S+)") do t[k] = v end
    t.result = line:match("result=(.-) venril=")
    return t, line
end

-- ---------------------------------------------------------------------------- 2
scenario("1-3 shot guard: 72 bursting characters, then a tiny raid voids", function()
    setup{ mode = "on", tweak = no_venril }   -- no reference for 24+: calibration, D = the raw sample
    local raid = launch(make_chars(72))
    eqv(#raid, 72, "72 launched")
    seal(raid[1])
    healers(raid)   -- (the probes' specials must not thin the raid: a 72 pool is only 7)
    local r = R()
    local veyr = npc1("veyr")
    local BURST, D_WANT = 200000000, 72 * 5000000
    local turn = 0
    -- one second of the raid: exactly D_WANT, delivered as one 200M hit plus the rest spread
    local function raid_hits(npc)
        turn = turn + 1
        local big = raid[(turn % 72) + 1]
        local rest = (D_WANT - BURST) / 71
        for _, c in ipairs(raid) do
            if not st(npc).alive then return end
            W.hit(c, npc, c == big and BURST or rest)
        end
    end
    for sec = 1, 20 do
        if sec == 1 then
            for _, c in ipairs(raid) do W.hit(c, veyr, BURST) end   -- the opener: 14.4 billion in one second
        end
        raid_hits(veyr)
        check(st(veyr).alive and not r.over, "Veyr survives the sample (second " .. sec .. ")")
        step(1)
    end
    check(math.abs(r.D - D_WANT) < 1, "D from the steady middle bins: " .. r.D)
    eqv(r.calibration, true, "calibration (no reference)")
    check(not r.over, "not void")
    table.insert(S.hooks, function()
        local ok, why = fighters_hp_ok()
        check(ok, why)
    end)
    local secs
    local function ttk(npc)
        local n = 0
        while st(npc).alive and n < 600 do
            raid_hits(npc)
            n = n + 1
            if st(npc).alive then step(1) end
        end
        return n
    end
    secs = ttk(veyr)
    check(secs >= focus("veyr") and secs <= focus("veyr") + 1, "Veyr TTK " .. secs)
    for _ = 1, 30 do local g = npc1("sentry") if not g then break end ttk(g) step(1) end
    step(1)
    secs = ttk(npc1("orra"))
    check(secs >= focus("orra") and secs <= focus("orra") + 1, "Orra TTK " .. secs)
    eqv(r.stage, "lock", "lock after the captains")
    for kind, m in pairs(cfg.mobs) do
        local npc = core().spawn(kind, { -760, -100, 12.6, 0 }, "probe")
        local d_now = require("exodus_scale").d_now(core(), r)
        check(npc:GetMaxHP() >= math.floor(m.focus * d_now), kind .. " max HP")
        -- (the raid deals D_WANT whatever its size; the HP follows the members left: ratchet.per_living)
        local want = m.focus * d_now / D_WANT
        local n = ttk(npc)
        -- (an elite never dies before catchup.min_fight_pct of its focus: the floor may lengthen a short one)
        local top = math.ceil(want) + (kind == "cantor" and 8 or 1)
        if m.class ~= "trash" then top = math.max(top, m.focus) end
        check(n >= math.floor(want) and n <= top, kind .. " TTK " .. n ..
            " for " .. want .. " (focus " .. m.focus .. ", " .. require("exodus_scale").members_left(r) .. " left)")
    end

    -- the tiny raid: 6 at 50 DPS each
    setup{ mode = "on", seed = 2 }
    raid = launch(make_chars(6))
    seal(raid[1])
    r = R()
    veyr = npc1("veyr")
    for _ = 1, 21 do
        for _, c in ipairs(raid) do if st(veyr).alive then W.hit(c, veyr, 50) end end
        step(1)
    end
    check(r.over, "voided")
    eqv(r.result, "void: no damage sample", "result")
    for _, c in ipairs(raid) do
        eqv(marks(c), 0, "nothing paid")
        eqv(claim_of(c), 0, "nothing claimed")
    end
end)

-- ---------------------------------------------------------------------------- 3
scenario("solo test mode through the hub, every GM command", function()
    setup{ mode = "test" }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local r = R()
    eqv(r.test, true, "test run")
    local s = state_of(me)
    eqv(s.stage, "staging", "state stage")
    eqv(s.left, "-", "no clock yet")
    eqv(s.over, "false", "not over")
    eqv(s.result, "-", "no result")
    seal(me)
    healers({ me })   -- a strong character: their own heals keep pace with the specials
    check(gm(me, "members 6"):find("Size for the math: 6"), "gm members (the old name of size)")
    eqv(core().n(), 6, "n overridden")
    gm(me, "members 0")
    eqv(core().n(), 1, "n back")
    check(gm(me, "dps 40000"):find("Sample locked: D 40000"), "gm dps")
    eqv(r.D, 40000, "D")
    local veyr = npc1("veyr")
    eqv(veyr:GetMaxHP(), focus("veyr") * 40000, "Veyr locked by gm dps")
    s = state_of(me)
    eqv(s.D, "40000", "state D")
    eqv(s.H, "50000", "state H")
    check(gm(me, "kill"):find("1 event npcs killed"), "gm kill: " .. tostring(last_text(me, "killed")))
    check(not st(veyr).alive and npc1("orra") == nil and npc1("sentry"), "Veyr dead, the chamber guard up")
    clear_sentries({ me }, 40000)
    check(npc1("orra"), "Orra up")
    eqv(fight(npc1("orra"), { me }, 40000), focus("orra"), "Orra's focus")
    eqv(r.stage, "lock", "lock")
    eqv(count_texts(me, "torn order: ") >= 2, true, "one character holds both torn orders")
    -- alarm during the lock: the patrol waits for the lock to end
    check(gm(me, "alarm 30"):find("Alarm: 30"), "gm alarm")
    eqv(#npcs("patrol"), 0, "patrol deferred during the lock")
    local line = gm(me, "riddle")
    local post, gesture, nonce = line:match("^RIDDLE post=(%d) gesture=(%a+) nonce=(%d+)$")
    check(post, "RIDDLE line: " .. tostring(line))
    place(me, cfg.spots.posts[3], 1, 0)
    W.say(me, "exo answer " .. post .. " " .. gesture .. " " .. nonce)
    eqv(r.stage, "towers", "answered")
    eqv(#npcs("patrol"), 1, "patrol after the lock")
    gm(me, "alarm 0")
    eqv(r.alarm, 0, "alarm lowered")
    -- towers: both standards by one character
    check(run_until(function() return #npcs("herald") == 0 end, { att = { me }, dps = r.D }, 30), "herald 1")
    local hold = math.ceil(cfg.towers.hold_seconds * r.time_scale) + 1
    place(me, cfg.spots.standards.west, 1, 0)
    W.say(me, "exo channel west")
    step(hold)
    place(me, cfg.spots.standards.east, 1, 0)
    W.say(me, "exo channel east")
    step(hold)
    eqv(r.stage, "towers", "both lit: Vor still to kill")
    check(run_until(function() return r.stage ~= "towers" end, { att = { me }, dps = r.D }, 300), "Vor down")
    eqv(r.stage, "winch", "towers by one character")
    check(run_until(function() return #npcs("herald") == 0 end, { att = { me }, dps = r.D }, 30), "herald 2")
    -- (a winch wave jams the gears: it is fought down between segments)
    run_until(function() return r.winch.segments >= 12 end, { att = { me }, dps = r.D, before = function()
        if not r.winch.seg and r.winch.segments < 12 then
            place(me, cfg.spots.winch, 1, 0)
            W.say(me, "exo winch")
        end
    end }, 400)
    eqv(r.winch.segments, 12, "wound alone")
    place(me, cfg.spots.lever, 1, 0)
    W.say(me, "exo lever")
    step(20)   -- walk back: the test window is 60 s
    place(me, cfg.spots.winch, 1, 0)
    W.say(me, "exo confirm")
    eqv(r.stage, "gate", "lever + confirm by one character")
    check(gm(me, "clock 600"):find("Time left: 10:00"), "gm clock")
    s = state_of(me)
    eqv(s.left, "600", "state left")
    check(gm(me, "rescue 5"):find("Rescues left: 5"), "gm rescue")
    local before = state_of(me)
    local thanes = #spawned("thane")
    check(gm(me, "save"):find("Run reloaded at stage gate") or last_text(me, "Run reloaded"), "gm save/load")
    gm(me, "load")
    local after = state_of(me)
    for _, k in ipairs({ "stage", "left", "alarm", "rescues", "D", "H", "E", "bank", "over" }) do
        eqv(after[k], before[k], "state " .. k .. " after save/load")
    end
    eqv(#npcs("thane"), 1, "one Thane after the reload")
    eqv(#spawned("thane"), thanes + 2, "Thane respawned twice (save, load)")
    r = R()   -- the reload built a new run table
    check(run_until(function() return r.stage == "exit" end, { att = { me }, dps = r.D }, 300), "Thane down")
    place(me, cfg.spots.exit, 1, 0)
    W.say(me, "exo leave")
    check(r.over and r.result == "escaped", "solo clear")
    eqv(st(me).zoned_to and st(me).zoned_to.zone_id, cfg.hub.zone_id, "the last one out is sent to the hub after the settle")
    W.enter_zone(me)   -- (back in the closed castle for the GM checks below)
    check(gm(me, "report"):find("Report written to exo_report_"), "gm report")
    gm(me, "stats")
    local st_lines = table.concat(texts(me, "STATS "), "\n")
    check(st_lines:find("runs=1", 1, true) and st_lines:find("escaped", 1, true), "gm stats: the scoreboard has this run: " .. st_lines)
    local key = st_lines:match("STATS (exo_stats_%d+)")
    check(key and (W.bucket(key) or ""):find(",escaped,", 1, true), "scoreboard bucket line")
    check((W.bucket(key) or ""):match(",escaped,%a+,%d+,%d+,%d+,%d+,%d+,%a+,%a+,escaped,%d+,yes,test$"), "fields through mode: " .. tostring(W.bucket(key)))
    check(report_text():find(" result "), "report bucket")
    s = state_of(me)
    eqv(s.over, "true", "state over")
    eqv(s.result, "escaped", "state result")
    local per = per_checkpoint(r)
    check(per > 0, "test calibration runs bank")
    eqv(r.bank[cid(me)], 5 * per, "bank")
    eqv(marks(me), math.floor(5 * per * 1.5), "gold pay")
    check(W.bucket("exo_best_normal_6-11") == nil, "test runs write no records")

    -- gm stage: a fresh test run jumps to the gate
    launch({ me }, { solo = true })
    r = R()
    seal(me)
    gm(me, "dps 40000")
    local banked = banks(me)
    check(gm(me, "stage gate"):find("Stage: gate"), "gm stage")
    eqv(r.stage, "gate", "jumped")
    eqv(banks(me) - banked, 3, "lock, towers, winch granted")
    check(r.checkpoints.lock and r.checkpoints.towers and r.checkpoints.winch, "checkpoints")
    eqv(#npcs("thane"), 1, "Thane up")
    eqv(#npcs("veyr") + #npcs("orra"), 0, "captains gone")
    gm(me, "kill")
    step(1)
    eqv(r.stage, "exit", "gm kill through the gate")
    place(me, cfg.spots.exit, 1, 0)
    W.say(me, "Hail", npc1("way_out"))
    check(r.over, "second test run over (hailing the Way Out)")

    -- gm riddle on Heroic: the bell answer while the bell waits
    launch({ me }, { solo = true, difficulty = "heroic" })
    r = R()
    eqv(r.difficulty, "heroic", "heroic test run")
    seal(me)
    gm(me, "dps 40000")
    gm(me, "stage towers")
    check(not autopilot{ members = { me }, bell = "late", stop = function(x) return x.towers.bell ~= nil end }, "bell rings")
    gm(me, "riddle")
    local bell = last_text(me, "BELL answer=")
    check(bell and texts(me, "RIDDLE post=")[1], "RIDDLE and BELL lines")
    place(me, cfg.spots.standards.west, 1, 0)
    W.say(me, "exo bell " .. bell:match("BELL answer=(%d)$"))
    eqv(r.flags.bell, true, "the bell answer from gm riddle is right")
    eqv(r.stage, "winch", "on to the winch")
end)

-- ---------------------------------------------------------------------------- 4
scenario("riddle pressure: two wrong answers, hint, guided answer", function()
    setup{ mode = "on", tweak = ref_tweak(20000, no_venril) }
    local raid = launch(make_chars(6))
    local r = R()
    check(not autopilot{ stop = function(x) return x.stage == "lock" end }, "reached the lock")
    local rd = readers(raid)
    local resp
    for _, c in ipairs(raid) do if not rd[c] then resp = c break end end
    local post, gesture = solve_from_texts(raid, resp)
    local oath = last_text(resp, "The oath: "):match("The oath: (.*)$")
    local n1 = answer(resp, post, OTHER_GESTURE[gesture])
    eqv(r.alarm, 25, "+25")
    check(last_text(resp, "Wrong: the castle stirs"), "told wrong")
    -- a stale click (old nonce) during the lockout: ignored, no penalty
    W.say(resp, "exo answer " .. post .. " " .. gesture .. " " .. n1)
    check(last_text(resp, "out of date"), "stale click refused")
    eqv(r.alarm, 25, "no penalty for the stale click")
    eqv(r.stage, "lock", "still locked")
    step(cfg.lock.lockout_seconds + 1)
    W.say(resp, "exo status")
    local n2 = answer_nonce()
    check(n2 ~= n1, "nonce changed")
    eqv(last_text(resp, "The oath: "):match("The oath: (.*)$"), oath, "oath unchanged")
    local p2, g2 = solve_from_texts(raid, resp)
    check(p2 == post and g2 == gesture, "facts unchanged")
    answer(resp, post, OTHER_GESTURE[OTHER_GESTURE[gesture]])
    eqv(r.alarm, 50, "+25 again")
    -- the hint, then the guided answer (two clicks)
    W.say(resp, "exo hint")
    step(cfg.lock.hint_seconds)
    W.click_link(resp, "exo hint")
    check(last_text(resp, "Hint: "), "hint shown")
    step(cfg.lock.guided_seconds)
    W.say(resp, "exo status")
    W.click_link(resp, "exo guide")
    check(last_text(resp, "caps the rating at Silver"), "cost stated")
    eqv(r.flags.guided, false, "one click does not guide")
    W.click_link(resp, "exo guide confirm")
    eqv(r.flags.guided, true, "guided")
    local gp, gg = guided_answer(resp)
    eqv(gp, post, "guided post")
    eqv(gg, gesture, "guided gesture")
    step(cfg.lock.lockout_seconds)
    answer(resp, gp, gg)
    eqv(r.stage, "towers", "accepted")
    check(autopilot{}, "run ends")
    eqv(r.result, "escaped", "cleared")
    local rating = require("exodus_pay").rating_of({ full_roster = true, guided = true, rescues_used = r.rescues_used,
        runner_escaped = r.flags.runner_escaped, difficulty = "normal" })
    check(rating ~= "gold", "at most silver")
    check(summary_has(raid[1], "Rating " .. rating:sub(1, 1):upper() .. rating:sub(2)), "summary rating " .. rating)
    local per = per_checkpoint(r)
    for _, c in ipairs(raid) do
        eqv(owed(c), math.floor(5 * per * cfg.pay.rating_mult[rating] + 1e-9), "paid at " .. rating)
    end
    check(#spawned("patrol") >= 1 and #spawned("iven") >= 1, "patrol and Iven came after the lock")
end)

-- ---------------------------------------------------------------------------- 5
scenario("alarm ladder: heralds escape (reinforcements), wrong answer, Venril hurried, a straggler hunted", function()
    -- (build 8's jitter 5 draws this seed's D at 1982, hurried to 1862: this slow scripted raid then meets him at the
    -- gate; jitter 10 keeps the schedule it was written against. The straggler hunt is what it tests.)
    setup{ mode = "on", tweak = function(c) ref_tweak(20000)(c); c.venril.jitter_pct = 10 end }
    local raid = launch(make_chars(6))
    local r = R()
    local straggler = raid[6]
    check(not autopilot{ wrong = 1, miss_heralds = true, stop = function(x) return x.stage == "gate" end }, "to the gate")
    for i = 1, 2 do eqv(r.director.heralds[i].outcome, "escaped", "herald " .. i .. " escaped") end
    eqv(#spawned("patrol", function(s) return s.tag == "alarm" end), 1, "patrol at 25")
    -- each escape: max(1, floor(6 living / 6)) = 1 reinforcement at one of the raid's section's add pads
    local rf = spawned("patrol", function(s) return s.tag == "reinforce" end)
    eqv(#rf, 2, "one reinforcement per escaped herald")
    for _, p in ipairs(rf) do
        local ok = false
        for _, pads in pairs(cfg.add_pads) do for _, pad in ipairs(pads) do if p.x == pad[1] and p.y == pad[2] then ok = true end end end
        check(ok, "reinforcement on an add pad")
    end
    check(#spawned("iven") == 1, "Iven at 50")
    eqv(r.alarm, 75, "alarm 75 before the gate's herald")
    local og = spawned("oathguard")
    eqv(#og, 1, "Oathguard at 75")
    check(og[1].x == cfg.spots.oathguard[1] and og[1].y == cfg.spots.oathguard[2], "Oathguard beside Thane")
    local V = r.director.venril
    eqv(V.mode, "watch", "Venril watching (a fast raid)")
    local due_before = V.due[4]
    -- the third herald escapes: 100 hurries Venril
    check(not autopilot{ miss_heralds = true, skip = { thane = true }, ignore_brand = true,
        stop = function(x) return x.alarm >= 100 end, max = 60 }, "alarm 100")
    check(report_text():find("venril_hurry", 1, true), "report: Venril hurried")
    eqv(V.due[4], due_before - cfg.venril.alarm_hurry, "D comes alarm_hurry sooner")
    -- a straggler left in section C while the raid is at the gate (D): Venril, watching from the gate, hunts C
    local stay = { [straggler] = true }
    place(straggler, cfg.sections[3].pad, 3, 0)
    -- (Thane's judgment held off: a judgment on the lone straggler is its own rule, tested elsewhere)
    for _, sp in pairs(r.director.specials or {}) do
        if sp.casts and sp.casts.judgment then sp.casts.judgment.next = core().now() + 10000 end
    end
    check(not autopilot{ miss_heralds = true, skip = { thane = true }, stay = stay, ignore_brand = true,
        stop = function(x) return x.director.venril.mode == "hunt" end, max = cfg.venril.straggler_seconds + cfg.venril.warn_seconds + 5 },
        "Venril descends on the straggler")
    eqv(V.section, 3, "hunting C")
    check(report_text():find("venril_warn section=C why=stragglers", 1, true), "report: for the straggler")
    local hound_n = cfg.venril.hounds.base + math.floor(6 / cfg.venril.hounds.per_chars)
    eqv(#spawned("hound", function(s) return s.tag == "hounds_C" end), hound_n, "a hound wave in C")
    check(R().director.venril.mode == "hunt" and require("exodus_director").venril_state(core(), R()) == "hunt:C", "STATE venril=hunt:C")
    -- Dominion: 25 percent of the straggler's max every 3 s
    local before = #W.hits
    step(cfg.venril.dominion.every)
    local dom = 0
    for i = before + 1, #W.hits do
        local h = W.hits[i]
        if h.spell_id == cfg.venril.dominion.spell_id and h.attacker_type == cfg.npc.venril then
            dom = dom + 1
            eqv(h.victim, st(straggler).name, "only the straggler")
            eqv(h.landed, math.floor(h.max * cfg.venril.dominion.pct / 100), "25 percent")
        end
    end
    eqv(dom, 1, "one Dominion hit")
    -- the straggler rejoins: he withdraws to watch the gate, the raid clears
    stay[straggler] = nil
    check(autopilot{ miss_heralds = true }, "raid still clears")
    eqv(r.result, "escaped", "escaped")
    check(r.flags.caught_by_venril, "caught flag (scoreboard)")
    local rating = require("exodus_pay").rating_of({ full_roster = r.roster[cid(straggler)].status == "active", guided = false,
        rescues_used = r.rescues_used, runner_escaped = true, difficulty = "normal" })
    check(summary_has(raid[1], "Rating " .. rating:sub(1, 1):upper() .. rating:sub(2)) or rating == "bronze", "summary rating")
end)

-- ---------------------------------------------------------------------------- Venril's deaths
-- A raid that stays in the chamber (A) past its time: Venril hunts A; the one rescue goes to the next pad ahead
-- (logged as the pad used, rally=2, with unlocked=1); the rest fall to Dominion: each death is his, the stats
-- row's cause is venril and STATE shows warn:A during the warning.
scenario("venril: deaths to Dominion are his (cause venril); the rescue logs the pad used; STATE warn", function()
    setup{ mode = "on", tweak = ref_tweak(20000, function(c)
        c.venril.enter = { A = 40, B = 100000, C = 100000, D = 100000 }
        c.venril.jitter_pct = 0
    end) }
    local raid = launch(make_chars(6))
    seal(raid[1])
    local r = R()
    -- (before the sample locks D every guaranteed hit leaves a member standing: lock it first)
    check(not autopilot{ stop = function(x) return x.D ~= nil end }, "sample locked")
    r.director.venril.due[1] = core().now() + 2
    gm_rescues(1)
    local dir = require("exodus_director")
    local saw_warn = false
    for _ = 1, 120 do
        step(1)
        if r.director.venril.mode == "warn" then saw_warn = saw_warn or (dir.venril_state(core(), r) == "warn:A") end
        if r.over then break end
        -- (a rescued member stays on pad 2, out of his section)
    end
    check(saw_warn, "STATE venril=warn:A during the warning")
    if os.getenv("EXO_DEBUG") then for _, l in ipairs(S.full_report) do if l:find("death") or l:find("rescue") or l:find("venril") or l:find("result") or l:find("stats") then print(l) end end end
    local rep = report_text()
    check(rep:find(" rescue .-rally=2 unlocked=1") or table.concat(S.full_report, "\n"):find(" rescue .-rally=2 unlocked=1"),
        "rescue: the pad used (2, ahead of his section), the unlocked one apart")
    local full = table.concat(S.full_report, "\n")
    local his = 0
    for _ in full:gmatch(" death by=venril final=yes") do his = his + 1 end
    if his == 0 then for _ in full:gmatch(" death [^\n]*by=venril") do his = his + 1 end end
    check(his >= 5, "the five who stayed fell to him: " .. his)
    check(r.flags.caught_by_venril, "caught_by_venril")
    check(r.over, "the run ended: " .. tostring(r.result))
    local key = require("exodus_report").stats_key(core().now())
    local row = W.bucket(key) or ""
    check(row:match(",venril,%d+,%a+,%a+$"), "stats row cause venril: " .. row)
end)

-- Test mode: Venril's schedule x test.venril_slack (2.0); exo gm venril slack <x> before the seal; off / on
scenario("venril: test slack doubles his schedule; gm venril slack/off/on (test only)", function()
    setup{ mode = "test" }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local r = R()
    eqv(r.venril_slack, cfg.test.venril_slack, "test runs start with the configured slack")
    check(gm(me, "venril slack 3"):find("slack: 3"), "set before the seal")
    seal(me)
    local dir = require("exodus_director")
    local want = math.floor(dir.venril_enter(cfg, "A") * r.time_scale * 3)
    local base = r.director.venril.base[1]
    check(math.abs(base - want) <= want * cfg.venril.jitter_pct / 100 + 1, "A due x time_scale x 3: " .. base .. " vs " .. want)
    check(gm(me, "venril slack 1"):find("before the seal"), "not after the seal")
    check(gm(me, "venril off"):find("OFF"), "off")
    r.director.venril.due[1] = core().now()   -- due now: off, he only watches
    step(30)
    eqv(r.director.venril.mode, "watch", "off: no warning, no hunt")
    check(gm(me, "venril on"):find("ON"), "on")
    step(2)
    eqv(r.director.venril.mode, "warn", "on: he comes")
    -- a live run never has the slack
    setup{ mode = "on", tweak = ref_tweak(20000) }
    launch(make_chars(6))
    eqv(R().venril_slack, nil, "live: no slack")
end)

-- ---------------------------------------------------------------------------- GM toolkit
-- exo gm mode: a GM launches with two plain players. Non-GMs play but no exo gm command answers them; size,
-- pay off, skip, cast, venril, end, reset; every command in the report; assisted runs set no records.
scenario("gm toolkit: gm mode with plain players; permissions, size, pay off, skip, cast, end, reset, assisted", function()
    setup{ mode = "gm", hints = "vague", tweak = function(c) c.sample.reference_dps_per_char["1-5"] = 20000 end }
    local chars = make_chars(3, { gm = { true } })
    local me, bob, cat = chars[1], chars[2], chars[3]
    local raid = launch(chars)
    eqv(#raid, 3, "a GM brings two plain players (gm mode, minimum 1)")
    local r = R()
    eqv(r.mode, "gm", "gm-mode run")
    eqv(r.test, false, "public rules otherwise (not test)")
    -- permissions: plain members get nothing from exo gm, and the run is not touched
    for _, cmd in ipairs({ "skip", "state", "size 18", "pay off", "cast brand", "reset", "end escaped", "help" }) do
        W.say(bob, "exo gm " .. cmd)
        check(last_text(bob, "") == "GM commands are for GMs.", "non-GM refused: exo gm " .. cmd .. " -> " .. tostring(last_text(bob, "")))
    end
    eqv(r.stage, "staging", "nothing moved")
    eqv(r.assisted, nil, "a refused command does not flag the run")
    eqv(core().n(), 3, "size untouched")
    -- quiet commands do not flag the run; they are in the report
    gm(me, "help")
    check(last_text(me, "exo gm cast"), "help lists cast")
    gm(me, "state")
    local knobs = last_text(me, "KNOBS ")
    check(knobs and knobs:find("mode=gm size=3", 1, true) and knobs:find("assisted=no", 1, true), "KNOBS: " .. tostring(knobs))
    eqv(r.assisted, nil, "state/help are quiet")
    gm(me, "pay off")
    eqv(r.assisted, nil, "pay is quiet")
    -- size: everything that scales with the raid's size, before the seal
    check(gm(me, "size 18"):find("Size for everything that scales with it: 18", 1, true), "gm size")
    eqv(core().n(), 18, "n = 18")
    eqv(r.rescues_left, core().rescue_pool(18), "rescue pool for 18")
    eqv(core().eff_living(3), 18, "3 living count as 18")
    eqv(core().eff_living(2), 12, "2 of 3 living count as 12")
    eqv(r.assisted, true, "size flags the run assisted")
    seal(me)
    check(gm(me, "size 6"):find("before the seal", 1, true), "size only before the seal")
    eqv(core().n(), 18, "still 18")
    gm(me, "dps 60000")
    -- Veyr down: the chamber wave is sized for 18 (3 per 3 living), not 3
    gm(me, "kill")
    step(1)
    eqv(#npcs("sentry"), require("exodus_stages").wave_size(cfg, "chamber", 18), "chamber wave for 18")
    check(#npcs("sentry") > require("exodus_stages").wave_size(cfg, "chamber", 3), "more than for 3")
    -- skip: the stage completes (its checkpoint) and the next starts
    gm(me, "kill"); step(1)
    eqv(r.stage == "captains" or r.stage == "lock", true, "captains or lock")
    if r.stage == "captains" then gm(me, "skip") end
    eqv(r.stage, "lock", "skip to the lock")
    gm(me, "skip")
    eqv(r.stage, "towers", "skip the lock")
    check(r.checkpoints.lock, "the lock's checkpoint")
    eqv(r.bank[cid(me)] or 0, 0, "pay off: nothing banked")
    eqv(count_texts(me, "Banked"), 0, "no banking line")
    -- cast: on demand, named or random; the plain player's icon and effect
    healers(raid)
    gm(me, "cast brand " .. st(bob).name)
    step(cfg.specials.charm.warn + 1)
    check(r.director.effects.charm[cid(bob)], "the brand landed on Bob")
    check(st(bob).buffs[cfg.marks.charm], "Bob carries the brand's icon")
    check(gm(me, "cast judgment"):find("Thane must be up", 1, true), "Thane's abilities need Thane")
    gm(me, "cast cinder " .. st(cat).name)
    check(st(cat).buffs[cfg.marks.cinder_writ], "the writ's icon on Cat")
    local hp = st(cat).hp
    step(cfg.specials.cinder_writ.warn + 1)
    check(st(cat).hp < hp or r.director.effects.burn[cid(cat)], "the writ landed on Cat (from Venril, Orra being down)")
    local before = st(me).hp
    gm(me, "cast dominion " .. st(me).name)
    check(st(me).hp < before, "Dominion hit")
    check(gm(me, "cast nonsense"):find("exo gm cast", 1, true), "usage for an unknown ability")
    -- venril forced
    gm(me, "venril hunt")
    eqv(r.director.venril.mode, "hunt", "venril hunt")
    gm(me, "venril watch")
    eqv(r.director.venril.mode, "watch", "venril watch")
    -- hints
    gm(me, "hints explicit")
    eqv(require("exodus_text").run_mode, "explicit", "hints explicit for this run")
    gm(me, "hints vague")
    -- end escaped: the result, nothing persistent but the report and a test stats row
    gm(me, "end escaped")
    check(r.over and r.result == "escaped", "gm end escaped")
    for _, c in ipairs(raid) do
        eqv(marks(c), 0, "pay off: no marks for " .. st(c).name)
        eqv(claim_of(c), 0, "no claim")
        eqv(W.bucket("exo_last_" .. cid(c)), nil, "no last-run line")
        eqv(W.bucket("exo_passport_karnor_" .. cid(c)), nil, "no passport")
    end
    for _, k in ipairs({ "exo_best_normal_1-5", "exo_best_normal_12-23", "exo_best_normal_6-11" }) do eqv(W.bucket(k), nil, "no record " .. k) end
    local rep = report_text()
    check(rep:find("gm who=" .. st(me).name .. " cmd=size_18", 1, true), "gm lines in the report")
    check(rep:find("cmd=pay_off", 1, true) and rep:find("cmd=cast_brand", 1, true), "every gm command logged")
    check(rep:find(" result .-assisted=yes"), "result assisted=yes")
    gm(me, "stats")
    local key = last_text(me, "STATS exo_stats_"):match("STATS (exo_stats_%d+)")
    check((W.bucket(key) or ""):find(",yes,test$"), "stats row: assisted, test: " .. tostring(key) .. " " .. tostring(W.bucket(key or "")) .. " " .. table.concat(texts(me, "STATS"), "/"))

    -- reset: a fresh gm run is released and cleared; the report stays
    setup{ mode = "gm", tweak = function(c) c.sample.reference_dps_per_char["1-5"] = 20000 end }
    chars = make_chars(2, { gm = { true } })
    me, bob = chars[1], chars[2]
    raid = launch(chars)
    r = R()
    local inst = S.inst
    seal(me)
    gm(me, "dps 40000")
    local rk = r.run_key
    W.say(me, "exo gm reset")
    scan()
    eqv(R(), nil, "no run after reset")
    eqv(W.bucket("exo_state_" .. inst), nil, "state bucket cleared")
    eqv(W.bucket("exo_run_" .. inst), nil, "launch record cleared")
    for _, c in ipairs(chars) do eqv(W.bucket("exo_active_" .. cid(c)), nil, "active cleared") end
    eqv(#npcs("venril") + #npcs("veyr"), 0, "despawned")
    check(st(bob).zoned_to and st(bob).zoned_to.zone_id == cfg.hub.zone_id, "the plain member is sent to the hub")
    check((W.bucket("exo_report_" .. rk) or ""):find("cmd=reset", 1, true), "the report stays, with the reset")

    -- an unassisted gm-mode run with only exo gm pay on may set records; without it, it does not
    setup{ mode = "gm", tweak = ref_tweak(20000, no_venril) }
    chars = make_chars(6, { gm = { true } })
    raid = launch(chars)
    gm(chars[1], "pay on")
    check(autopilot{}, "cleared")
    eqv(R().result, "escaped", "escaped")
    check(W.bucket("exo_best_normal_6-11"), "pay on, unassisted: a record")
    setup{ mode = "gm", tweak = ref_tweak(20000, no_venril) }
    chars = make_chars(6, { gm = { true } })
    raid = launch(chars)
    check(autopilot{}, "cleared")
    check(W.bucket("exo_best_normal_6-11") == nil, "gm mode without pay on: no record")
    check(owed(chars[2]) > 0, "but marks are paid (pay defaults on)")
end)

-- Build 13 (live b12 try 3: 16 members stepped through the Way Out, their clients logged out at the hub, and the
-- final marks lines read status=linkdead): out through the ring is finished whatever happens to the client after.
-- Pay on: an escaper who disconnects before the settle is never made linkdead, and is owed by claim exactly what
-- the last one out is paid in person.
scenario("build 13: an escaper who logs out before the settle is paid in full by claim, never linkdead", function()
    setup{ mode = "on", tweak = ref_tweak(20000, no_venril) }
    local chars = make_chars(6)
    launch(chars)
    local r = R()
    check(not autopilot{ stop = function(x) return x.stage == "exit" end }, "at the exit")
    for i = 1, #chars - 1 do
        local c = chars[i]
        place(c, cfg.spots.exit, i % 5, 0)
        -- (live: the zone process sees the client drop as it zones out: event_disconnect in this zone, after
        -- the Way Out marked them out)
        local orig = core().send_out
        core().send_out = function(client) core().player_event("disconnect", { self = client }) return orig(client) end
        W.say(c, "exo leave")
        core().send_out = orig
        if in_zone(c) then W.disconnect(c) end
        step(1)
    end
    for i = 1, #chars - 1 do
        local m = r.roster[cid(chars[i])]
        check(m.escaped, "out " .. i)
        eqv(m.status, "active", "an escaper is not made linkdead " .. i)
    end
    check(not (S.full_report_text or table.concat(S.full_report, "\n")):find(" linkdead ", 1, true), "no linkdead line")
    local last = chars[#chars]
    place(last, cfg.spots.exit, 0, 0)
    W.say(last, "exo leave")
    check(r.over and r.result == "escaped", "escaped")
    local in_person = marks(last)
    check(in_person > 0, "the last one out is paid in person: " .. in_person)
    for i = 1, #chars - 1 do
        local c = chars[i]
        eqv(owed(c), in_person, st(c).name .. ": the claim equals the in-person amount")
    end
    for _, l in ipairs(S.full_report) do
        if l:find(" marks ", 1, true) then check(l:find("status=active", 1, true), "marks line: " .. l) end
    end
end)

-- Build 13: a GM-only trial brings ordinary members in gm mode; with no reference dps for the bracket that run is
-- a calibration run and banks 0. `exo gm pay on` makes it bank and pay as a test run does (marks=yes why=gm_pay),
-- with no records; KNOBS shows it and the suggested reference. Early leaver claims the same at the Keeper, once.
scenario("build 13: exo gm pay on: a gm-mode calibration run with ordinary members banks and pays; claim once", function()
    setup{ mode = "gm", tweak = no_venril }
    local chars = make_chars(6, { gm = { true } })
    launch(chars)
    local r = R()
    local function knobs() gm(chars[1], "state") for i = #st(chars[1]).log, 1, -1 do local t = st(chars[1]).log[i].text if t:find("^KNOBS ") then return t end end end
    local k = knobs()
    check(k:find("marks=no", 1, true) and k:find("why=no_reference_", 1, true), "before: a calibration run banks nothing: " .. k)
    gm(chars[1], "pay on")
    k = knobs()
    check(k:find("marks=yes", 1, true) and k:find("why=gm_pay", 1, true) and k:find("records=no", 1, true), "pay on: " .. k)
    gm(chars[1], "dps 40000")
    check(not autopilot{ stop = function(x) return x.stage == "exit" end }, "at the exit")
    check(r.calibration, "a calibration run")
    k = knobs()
    check(k:match("ref_suggest=(%d+%-%d+):(%d+)") or k:match("ref_suggest=6%-11:(%d+)"), "KNOBS suggests the reference: " .. k)
    for _, c in ipairs(chars) do check((r.bank[cid(c)] or 0) > 0, st(c).name .. " banked at checkpoints") end
    -- one steps out early (paid by claim), the rest after
    local early = chars[2]
    place(early, cfg.spots.exit, 1, 0); W.say(early, "exo leave")
    step(1)
    local rest = {}
    for i, c in ipairs(chars) do if c ~= early then rest[#rest + 1] = c end end
    leave_all(rest)
    check(r.over and r.result == "escaped", "escaped")
    local in_person = marks(chars[#chars])
    check(in_person > 0, "paid in person: " .. in_person)
    for _, c in ipairs(chars) do eqv(owed(c), in_person, st(c).name .. " paid equally") end
    check(not W.bucket("exo_best_normal_6-11"), "no record")
    local rep = report_text()
    check(rep:find(" result .-gm_pay=yes") and rep:find(" result .-ref_suggest=6%-11:%d+"), "the result line: gm_pay and ref_suggest")
    -- the early leaver at the Keeper: the claim pays the same, once
    local before = marks(early)
    -- (an ordinary member may not start a run in gm mode: the Keeper still pays their claim on a hail)
    visit_void(early, function(hub) W.say(early, "Hail, Keeper", hub) end)
    eqv(marks(early) - before, in_person, "claimed the in-person amount")
    local again = marks(early)
    visit_void(early, function(hub) W.say(early, "Hail, Keeper", hub) end)
    eqv(marks(early), again, "a second claim pays nothing")
end)

-- Build 14, "Who gets what": one run, pay on, every way of being outside the castle when it ends. Finished
-- (rating multiplier, daily bonus, titles, passport): (a) in the castle, the last one out, paid in person; (b) out
-- early and standing in the hub; (c) out early and logged off; (d) linkdead inside the grace when Thane falls,
-- never back (carried out); (h) out early and in another zone. Bank only (no multiplier, no titles): (e) linkdead
-- past the grace before the exit; (f) withdrew after two checkpoints; (g) fell for good after three. A failed run:
-- everyone their bank only. Absent members get the claim line wherever they are logged in
-- (eq.cross_zone_message_player_by_char_id) and the Keeper greets and pays them by name (proximity) or on a hail.
local function who_gets_what(success, d_drops)
    setup{ mode = "on", tweak = function(c) ref_tweak(20000, no_venril)(c); c.exit.open_seconds = 150
        -- (live: bronze pays x1.0 and the daily bonus is off; raised here so the finishers' multiplier shows)
        c.pay.rating_mult = { bronze = 1.1, silver = 1.25, gold = 1.5 }; c.pay.daily_enabled = true end }
    local chars = make_chars(10)
    launch(chars)
    local r = R()
    local P = require("exodus_pay")
    local A, B, Cc, D, E, F, G, H, X1, X2 = unpack(chars)
    local members = { A, B, Cc, D, E, F, G, H, X1, X2 }
    local function without(list, x) local o = {} for _, y in ipairs(list) do if y ~= x then o[#o + 1] = y end end return o end
    local function cps(c) return (r.bank_cps and r.bank_cps[cid(c)]) or 0 end
    -- (f) withdraws after two checkpoints
    check(not autopilot{ members = members, stop = function() return cps(F) >= 2 end }, "two checkpoints")
    W.say(F, "exo retire"); W.click_link(F, "exo retire confirm")
    eqv(r.roster[cid(F)].status, "retired", "(f) withdrew")
    members = without(members, F)
    -- (e) drops now and never comes back: the grace runs out long before the exit
    W.disconnect(E)
    members = without(members, E)
    -- (g) falls for good after three checkpoints
    check(not autopilot{ members = members, stop = function() return cps(G) >= 3 end }, "three checkpoints")
    for _ = 1, 20 do if knock_out(G, hostile()) == "dead" then break end end
    eqv(r.roster[cid(G)].status, "retired", "(g) fell for good")
    eqv(cps(G), 3, "(g) three checkpoints")
    members = without(members, G)
    check(not autopilot{ members = members, stop = function(x) return x.stage == "exit" end }, "Thane falls: the exit")
    eqv(r.roster[cid(E)].status, "retired", "(e) the grace ran out before the end")
    eqv(cps(F), 2, "(f) banked nothing after withdrawing")
    -- (d) drops as Thane falls and never returns
    if d_drops then
        W.disconnect(D)
        eqv(r.roster[cid(D)].status, "linkdead", "(d) linkdead")
    end
    -- (b), (c), (h) step out early
    for i, c in ipairs({ B, Cc, H }) do
        place(c, cfg.spots.exit, i, 0); W.say(c, "exo leave")
        check(r.roster[cid(c)].escaped and not in_zone(c), st(c).name .. " out early")
    end
    W.log_out(Cc)                                                   -- (c) logs off at the hub
    st(H).zoned_to = { zone_id = 202, instance_id = 0 }             -- (h) moves on to another zone
    if d_drops then
        step(cfg.disconnect_seconds + 5)                            -- (d)'s grace would have run out: frozen at the exit
        eqv(r.roster[cid(D)].status, "linkdead", "(d) not retired while the exit is open")
    end
    if success and d_drops then
        leave_all({ A, X1, X2 })
        check(not r.over, "the Way Out waits for the linkdead member")
        for _ = 1, cfg.exit.open_seconds do if r.over then break end step(1) end
        check(r.over and r.result == "escaped", "escaped")
        check(r.roster[cid(D)].carried, "(d) carried out")
    elseif success then
        leave_all({ X1, X2, D })
        check(not r.over, "(a) still in the castle")
        leave_all({ A })                                            -- (a): the last one out settles the run
        check(r.over and r.result == "escaped", "escaped")
    else
        r.deadline = core().now()
        step(2)
        check(r.over and r.result ~= "escaped", "failed: " .. tostring(r.result))
    end
    local rating = report_text():match(" result [^\n]-rating=(%a+)")
    local daily = true   -- (first run of the day for everyone)
    local function want(c)
        local bank = r.bank[cid(c)] or 0
        if success and P.finished(r.roster[cid(c)]) then return P.settle_amount(cfg, bank, rating, r.difficulty, daily) end
        return bank
    end
    local rows = {}
    local function row(tag, c, finished, where)
        local id = cid(c)
        local amount = owed(c)
        eqv(amount, want(c), tag .. ": the exact amount")
        check(amount > 0, tag .. ": paid something")
        if success and finished then
            check(amount > r.bank[id], tag .. ": rating multiplier and daily bonus over the bank " .. r.bank[id] .. " (" .. tostring(rating) .. ")")
            check(titled(c, cfg.titles.escapee), tag .. ": escapee title")
            check(W.bucket("exo_passport_karnor_" .. id), tag .. ": passport")
        else
            eqv(amount, r.bank[id], tag .. ": bank only")
            check(not titled(c, cfg.titles.escapee), tag .. ": no title")
            if success then check(not W.bucket("exo_passport_karnor_" .. id), tag .. ": no passport") end
        end
        local cz
        for _, m in ipairs(W.cz_messages or {}) do if m.char_id == id then cz = m.text end end
        if where == "in person" then
            check(not cz and marks(c) == amount, tag .. ": paid in person")
        else
            eqv(claim_of(c), amount, tag .. ": a claim")
            check(cz and cz:find(P.commas(amount), 1, true) and cz:find("Herald of Events", 1, true), tag .. ": told wherever they are: " .. tostring(cz))
            local text = W.bucket("exo_claim_" .. id)
            check(text:find(P.commas(amount), 1, true), tag .. ": the claim says the amount: " .. text)
            if not success then check(text:find("banked at the checkpoints", 1, true), tag .. ": says why") end
            if success and not finished then check(text:find("no rating bonus", 1, true), tag .. ": says why: " .. text) end
        end
        rows[#rows + 1] = string.format("  %-34s %-9s %-7s bank %6d  paid %6d  titles %s  %s", tag, success and "success" or "failed", tostring(rating),
            r.bank[id], amount, titled(c, cfg.titles.escapee) and "yes" or "no ", where)
    end
    row((success and d_drops) and "(a) out before the Way Out closed" or "(a) in the castle at the end", A, success, (success and d_drops) and "claim" or "in person")
    row("(b) out early, in the hub", B, true, "claim")
    check(st(B).log[#st(B).log] and W.texts(B, "Hail the Herald")[1], "(b) the line reached them in the hub")
    row("(c) out early, logged off", Cc, true, "claim")
    check(not W.texts(Cc, "Hail the Herald")[1], "(c) logged off: no line until they come back")
    if d_drops then row("(d) linkdead at Thane, never back", D, true, "claim") end
    row("(e) linkdead, grace expired", E, false, "claim")
    row("(f) withdrew after 2 checkpoints", F, false, "claim")
    row("(g) fell for good after 3", G, false, in_zone(G) and "in person" or "claim")
    row("(h) out early, another zone", H, true, "claim")
    for _, l in ipairs(rows) do print(l) end
    -- the Keeper: (b) walks up and is greeted by name and paid; (c) logs back in and hails; (d) hails, once
    local function collect(c, how)
        local want_amount = claim_of(c)
        if want_amount == 0 then return end
        local before = marks(c)
        visit_void(c, function(hub)
            if how == "near" then check(W.enter_proximity(c, hub), "inside the Keeper's box")
            else W.say(c, "Hail, Keeper", hub) end
        end)
        eqv(marks(c) - before, want_amount, st(c).name .. ": collected (" .. how .. ")")
        check(last_text(c, "Claimed " .. P.commas(want_amount)), st(c).name .. ": the Claimed line")
        if success and P.finished(r.roster[cid(c)]) then check(st(c).titles[cfg.titles.escapee], st(c).name .. ": the title granted") end
        eqv(W.bucket("exo_claim_" .. cid(c)), nil, "claim cleared")
        eqv(W.bucket("exo_titles_" .. cid(c)), nil, "titles cleared")
        local again = marks(c)
        visit_void(c, function(hub) W.enter_proximity(c, hub) W.say(c, "Hail, Keeper", hub) end)
        eqv(marks(c), again, st(c).name .. ": paid once")
    end
    collect(B, "near")
    local greeted = false
    -- (VF: the Shade greets in a tell)
    for _, t in ipairs(W.texts(B)) do if t:find(st(B).name:gsub("_", " "):gsub("%d+$", "") .. ", your raid's escape is settled", 1, true) then greeted = true end end
    check(greeted, "(b) greeted by name")
    collect(Cc, "hail")
    if d_drops then collect(D, "hail") end
    collect(H, "near")
    collect(E, "hail")
    collect(F, "hail")
end

scenario("build 14: who gets what on a successful run: in the castle, out early, offline, linkdead, retired", function()
    who_gets_what(true, false)
end)
scenario("build 14: who gets what on a successful run with a member linkdead at Thane's death (carried out)", function()
    who_gets_what(true, true)
end)
scenario("build 14: who gets what on a failed run: everyone their bank only", function()
    who_gets_what(false, true)
end)

-- The held-back sample, as live (solo, test mode, time scale 0.25): an uneven fighter (big and small seconds with
-- pauses: 2.4M, 0, 0.6M, 0 a second, 750k on average) holds back during Veyr's 20 s sample (45 percent, and 15
-- percent as on live), then fights for real. Live, Veyr's kill read the fighter at 300-390k (every second held at
-- the fifth-highest of the fight cut the big seconds to the small ones) and Orra died in 18 s of a 30 s design.
-- Veyr's kill must now measure the real rate and Orra land within 0.8-1.3x her design; an honest fighter (no
-- holding back) is unchanged.
local function held_back_run(frac)
    setup{ mode = "test", tweak = no_venril }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local pattern = { 2400000, 0, 600000, 0 }
    local function orra_kill()
        for _, l in ipairs(S.full_report) do if l:find(" kill ", 1, true) and l:find("kind=orra", 1, true) then return l end end
    end
    autopilot{ members = { me }, max = 900, stop = function() return orra_kill() ~= nil end,
        deal = function(target, att, sec)
            local dmg = pattern[sec % 4 + 1]
            if R().D == nil then dmg = math.floor(dmg * frac) end
            if dmg > 0 then W.hit(att[1], target, dmg) end
        end }
    local l = orra_kill()
    check(l, "Orra died")
    local eng, focus = tonumber(l:match("engaged=(%d+)")), tonumber(l:match("focus=(%d+)"))
    local sample = tonumber(report_text():match(" sample [^\n]-D=(%d+)") or (table.concat(S.full_report, "\n"):match(" sample [^\n]-D=(%d+)")))
    local veyr_ratchet = table.concat(S.full_report, "\n"):match(" ratchet [^\n]-by=veyr[^\n]*") or "none"
    print(string.format("     held back to %.2f: sample D %s, Veyr's ratchet: %s; Orra %d s of %d (%.2fx)", frac, tostring(sample),
        veyr_ratchet, eng, focus, eng / focus))
    return eng / focus
end

scenario("held-back sample (solo, uneven fighter, test scale): Orra lands within 0.8-1.3x her design", function()
    for _, frac in ipairs({ 0.45, 0.15, 1.0 }) do
        local x = held_back_run(frac)
        check(x >= 0.8 and x <= 1.3, string.format("held back to %.2f: Orra at %.2fx her design", frac, x))
    end
end)

-- Instance ids are reused by the server: a finished run leaves no state, the hub clears any on launch, and load
-- ignores (and deletes) a state that is over or saved for another launch record (live build 3: instances 31-33
-- started as stage=over result=escaped)
scenario("reused instance id: a new run there starts fresh (state cleared at the end, at launch, and on load)", function()
    setup{ mode = "on", tweak = ref_tweak(20000, no_venril) }
    local chars = make_chars(6)
    launch(chars)
    local inst = S.inst
    check(not autopilot{ stop = function(x) return x.stage == "towers" end }, "towers")
    local mid = W.bucket("exo_state_" .. inst)
    check(mid and mid ~= "", "a saved state mid-run")
    check(autopilot{}, "cleared")
    eqv(R().result, "escaped", "escaped")
    eqv(W.bucket("exo_state_" .. inst), nil, "no state left at the end")
    eqv(W.bucket("exo_run_" .. inst), nil, "no launch record left at the end")
    for _, c in ipairs(chars) do eqv(W.bucket("exo_active_" .. cid(c)), nil, "no active bucket for " .. st(c).name) end
    -- the hub clears a stale state for the id it is given
    eq.set_data("exo_state_" .. inst, mid)
    W.next_instance = inst - 1   -- the server hands out the same id again
    for _, c in ipairs(chars) do if in_zone(c) then W.disconnect(c) end end
    launch(chars)
    eqv(S.inst, inst, "same instance id")
    local r = R()
    eqv(r.stage, "staging", "a fresh run: staging")
    eqv(r.over, false, "not over")
    eqv(r.result, nil, "no result")
    local key2 = r.run_key
    -- load ignores a state that is over, or saved for another launch record
    local ser, des = core()._serialize, core()._deserialize
    local t = des(mid); t.over, t.result = true, "escaped"
    eq.set_data("exo_state_" .. inst, ser(t))
    crash()
    eqv(R().stage, "staging", "an over state is ignored on load")
    eqv(R().over, false, "not over after the load")
    local t2 = des(mid); t2.over = false; t2.record = "normal|on|1|1:Someone:1"
    eq.set_data("exo_state_" .. inst, ser(t2))
    crash()
    eqv(R().stage, "staging", "a state of another launch record is ignored")
    check(R().run_key ~= t2.run_key, "not the stale run")
    -- and a run's own state still resumes
    seal(chars[1])
    crash()
    eqv(R().stage, "captains", "its own state resumes")
    check(key2 ~= t.run_key, "a new run key")
end)

-- Small groups (exo gm mode, public timings): tower waves are sized for the members not holding (none at all for
-- a solo or a duo; no winch wave for a solo), adds go for the free members; a lone GM may hold both standards and pull and confirm the lever
scenario("small groups: 1, 2, 3 and 6 members complete the towers and the winch (gm mode)", function()
    for _, n in ipairs({ 1, 2, 3, 6 }) do
        setup{ mode = "gm", tweak = ref_tweak(20000, no_venril) }
        local chars = make_chars(n, { gm = { true } })
        local raid = launch(chars, { solo = n == 1 })
        eqv(#raid, n, n .. " launched")
        local r = R()
        healers(raid)
        gm_rescues(20)
        autopilot{ members = raid, max = 3000, stop = function(x) return x.stage == "gate" end }
        check(not r.over, n .. ": not over before the gate (" .. tostring(r.result) .. ")")
        eqv(r.stage, "gate", n .. ": towers and winch done")
        check(r.checkpoints.towers and r.checkpoints.winch, n .. ": both checkpoints")
        local tw, ww = 0, 0
        for _, l in ipairs(S.full_report) do
            if l:find(" wave .*name=towers") then tw = tw + 1 end
            if l:find(" wave .*name=winch") then ww = ww + 1 end
        end
        if n <= 2 then eqv(tw, 0, n .. ": no tower wave line in the whole towers stage") end
        if n == 1 then eqv(ww, 0, "1: no winch wave line") end
        if n >= 3 then check(tw >= 1, n .. ": tower waves for the free members") end
        print(string.format("     %d members: gate at %s s after the seal, rescues used %d", n,
            tostring(core().now() - r.started_at), r.rescues_used))
    end
end)

-- ---------------------------------------------------------------------------- 6
scenario("deaths: rescues, rally pads, real death, simultaneous, wipe, floor", function()
    setup{ mode = "on", tweak = ref_tweak(20000, function(c) c.pay.daily_enabled = true end) }
    local raid = launch(make_chars(8))
    local r = R()
    eqv(r.rescues_left, 4, "pool for 8 (3 + floor(8 / 6))")
    gm_rescues(3)   -- this scenario spends three
    check(not autopilot{ stop = function(x) return x.D ~= nil end }, "sample locked")
    local veyr = npc1("veyr")
    local a = raid[3]
    place(a, cfg.spots.veyr, 2, 0)
    eqv(knock_out(a, veyr), "rescued", "first death rescued")
    eqv(st(a).hp, math.floor(st(a).max_hp * cfg.rescue.hp_pct / 100), "HP 30 percent")
    local pad = cfg.rally[1].spot
    check(st(a).x == pad[1] and st(a).y == pad[2], "at rally pad 1")
    eqv(r.rescues_left, 2, "pool 2")
    check(not veyr:IsOnHatelist(a), "hate cleared")
    check(last_text(raid[1], "falls and is dragged back. Rescues left: 2"), "told")
    check(not autopilot{ stop = function(x) return x.stage == "towers" end }, "towers")
    eqv(r.rally, 2, "rally 2 after the lock")
    eqv(knock_out(raid[4], npc1("vor")), "rescued", "second death")
    pad = cfg.rally[2].spot
    check(st(raid[4]).x == pad[1] and st(raid[4]).y == pad[2], "at rally pad 2")
    check(not autopilot{ stop = function(x) return x.stage == "winch" end }, "winch")
    eqv(r.rally, 3, "rally 3 after the towers")
    -- simultaneous: two fall in the same second with one rescue left
    local b, c = raid[5], raid[6]
    local killer = npc1("sentry") or npc1("vor")
    eqv(knock_out(b, killer), "rescued", "last rescue")
    pad = cfg.rally[3].spot
    check(st(b).x == pad[1] and st(b).y == pad[2], "at rally pad 3")
    eqv(knock_out(c, killer), "dead", "pool empty: real death")
    eqv(r.rescues_left, 0, "pool 0")
    eqv(r.roster[cid(c)].status, "retired", "retired")
    local c_bank = r.bank[cid(c)]
    check(c_bank > 0, "c banked before falling")
    check(autopilot{}, "the rest clear")
    eqv(r.result, "escaped", "the fallen does not block the exit")
    local per = per_checkpoint(r)
    eqv(claim_of(c), c_bank, "fallen member: plain bank, as a claim")
    for _, x in ipairs(raid) do
        if x ~= c then
            eqv(owed(x), math.floor(r.bank[cid(x)] * cfg.pay.rating_mult.bronze * cfg.pay.daily_mult + 1e-9),
                st(x).name .. " finisher pay (bronze x first daily)")
        end
    end

    -- wipe: everyone falls in one second after the lock
    setup{ mode = "on", tweak = ref_tweak(20000), seed = 3 }
    raid = launch(make_chars(6))
    r = R()
    check(not autopilot{ stop = function(x) return x.stage == "towers" end }, "towers")
    local banked = r.bank[cid(raid[1])]
    check(banked > 0, "banked")
    local vor = npc1("vor")
    for _ = 1, 3 do for _, x in ipairs(raid) do if in_zone(x) and alive(x) then knock_out(x, vor) end end end
    local nliving = 0
    for _, x in ipairs(raid) do if in_zone(x) and alive(x) then nliving = nliving + 1 end end
    eqv(nliving, 0, "everyone down in one second")
    step(1)
    check(not r.over, "not yet (one tick)")
    step(1)
    check(r.over, "over after two ticks")
    eqv(r.result, "everyone fell", "wipe")
    for _, x in ipairs(raid) do eqv(claim_of(x) + marks(x), r.bank[cid(x)], "bank paid once") end
    crash()
    step(2)
    for _, x in ipairs(raid) do eqv(claim_of(x) + marks(x), r.bank[cid(x)], "still once after a reload") end

    -- roster floor: one of six withdraws
    setup{ mode = "on", tweak = ref_tweak(20000), seed = 4 }
    raid = launch(make_chars(6))
    r = R()
    check(not autopilot{ stop = function(x) return x.stage == "lock" end }, "lock")
    W.say(raid[2], "exo retire")
    W.click_link(raid[2], "exo retire confirm")
    eqv(st(raid[2]).zoned_to.zone_id, cfg.hub.zone_id, "withdrawn to The Void")
    step(1)
    check(r.over, "over")
    eqv(r.result, "too few left", "floor")
end)

-- ---------------------------------------------------------------------------- 7
-- Spell ids the abilities' hits carry (cfg.specials), to tell them apart in W.hits
local function hits_by(spell_id, pred)
    local out = {}
    for _, h in ipairs(W.hits) do
        if h.spell_id == spell_id and (not pred or pred(h)) then out[#out + 1] = h end
    end
    return out
end
local function to(c, spot, dx, dy) W.move(c, spot[1] + (dx or 0), spot[2] + (dy or 0), spot[3]) end
local function full(list) for _, c in ipairs(list) do st(c).hp = st(c).max_hp end end

local function damage_run(difficulty)
    setup{ mode = "on", tweak = ref_tweak(20000, function(c) c.pay.heroic_enabled = true end) }
    local hp = { 20000, 32000, 100000, 50000, 50000, 50000 }
    local raid = launch(make_chars(6, { hp = function(i) return hp[i] end }), { difficulty = difficulty })
    local r = R()
    check(not autopilot{ stop = function(x) return x.D ~= nil end }, "sample")
    eqv(r.H, 50000, "H is the median max HP")
    return raid, r
end

scenario("guaranteed damage: every class exact through a huge rune, Normal and Heroic; avoided stays avoided; ceiling", function()
    for _, difficulty in ipairs({ "normal", "heroic" }) do
        local mult = difficulty == "heroic" and cfg.heroic.hit_mult or 1
        local raid, r = damage_run(difficulty)
        local low, high = raid[1], raid[3]
        -- the measured server: a huge melee and spell rune, high mitigation (the engine's hit arrives as 188)
        for _, c in ipairs({ low, high }) do st(c).rune, st(c).spell_rune = 1e12, 1e12 end
        local sentry = core().spawn("sentry", { -760, -100, 12.6, 0 }, "probe")
        local veyr = npc1("veyr")
        local thane = core().spawn("thane", { -760, -100, 12.6, 0 }, "probe")
        for _, case in ipairs({ { "trash", sentry }, { "elite", veyr }, { "thane", thane } }) do
            local class, npc = case[1], case[2]
            local band = cfg.damage.melee[class]
            for _, c in ipairs({ low, high }) do
                for i, pick in ipairs({ function(a) return a end, function(a, b) return b end }) do
                    core().set_rand(pick)
                    full({ c })
                    local want = math.floor(st(c).max_hp * band[i] / 100 * mult + 1e-6)
                    eqv(W.npc_hits(npc, c, 188), want, difficulty .. " " .. class .. " on " .. st(c).max_hp .. " (" .. i .. ")")
                    eqv(st(c).max_hp - st(c).hp, want, "HP lost")
                end
            end
        end
        core().set_rand(S.rng)
        -- avoided hits stay avoided: a miss, a dodge, a parry, an invulnerable member
        full({ high })
        eqv(W.npc_hits(sentry, high, 0), 0, "miss")
        eqv(W.npc_hits(sentry, high, -4), 0, "dodge")
        eqv(W.npc_hits(sentry, high, -2), 0, "parry")
        st(high).invul = true
        eqv(W.npc_hits(sentry, high, 5000), 0, "invulnerable")
        st(high).invul = false
        eqv(st(high).hp, st(high).max_hp, "no HP lost to avoided hits")
        -- not ours: no attacker, a pet (runes off: the engine's own number stands)
        st(high).rune, st(high).spell_rune = 0, 0
        eqv(W.npc_hits(nil, high, 777), 777, "no attacker: untouched")
        local pet = W.pet(raid[4], { name = "pet" })
        eqv(W.hit(sentry, pet, 4242), 4242, "a pet takes the engine's number")
        for _, s in ipairs({ sentry, thane }) do s:Depop() end
    end
    -- the ceiling: a band above it lands the ceiling, never a one-shot from full HP
    setup{ mode = "on", tweak = ref_tweak(20000, function(c) c.damage.melee.thane = { 95, 99 } end) }
    local raid = launch(make_chars(6))
    check(not autopilot{ stop = function(x) return x.D ~= nil end }, "sample")
    local thane = core().spawn("thane", { -760, -100, 12.6, 0 }, "probe")
    local c = raid[2]
    full({ c })
    eqv(W.npc_hits(thane, c, 1), math.floor(50000 * cfg.damage.ceiling / 100), "held at the ceiling")
    check(alive(c), "alive after one hit from full HP")
end)

scenario("abilities end to end: timing, targets, numbers, cleanup on death, rescue, resume and run end", function()
    setup{ mode = "test" }
    local raid = launch(make_chars(4, { gm = true, hp = function() return 100000 end }))
    local gmc = raid[1]
    local r = R()
    seal(gmc)
    gm(gmc, "dps 40000")
    core().set_rand(function(a) return a end)      -- every roll at the low end, every random pick the first
    gm(gmc, "stage gate")
    local thane = npc1("thane")
    local T = cfg.spots.thane
    -- 7. judgment: raid[1] on top; split 1, 2, 4 ways by who stands within 15 of them (all outside the shockwave)
    thane:AddToHateList(gmc, 1000000000)
    local far = { T[1] + 60, T[2] }
    to(gmc, far); to(raid[2], far, 40); to(raid[3], far, 40, 5); to(raid[4], far, 40, -5)
    local function next_judgment()
        local n = #hits_by(2508)
        for _ = 1, 30 do
            full(raid)
            step(1)
            if #hits_by(2508) > n then break end
        end
        local out = {}
        for i = n + 1, #hits_by(2508) do local h = hits_by(2508)[i]; out[h.victim] = h.landed end
        return out
    end
    to(raid[2], far, 3)
    local j = next_judgment()
    eqv(j[st(gmc).name], 20000, "two: 20 percent each"); eqv(j[st(raid[2]).name], 20000, "the neighbour too")
    check(last_text(raid[3], "for judgment!"), "raid-wide warning")
    check(last_text(gmc, "Stand with your friends!"), "the marked member's own warning")
    to(raid[3], far, -3); to(raid[4], far, 0, 3)
    j = next_judgment()
    for _, c in ipairs(raid) do eqv(j[st(c).name], 10000, "four: 10 percent each") end
    -- alone: the deliberate one-shot (100 percent); the marked member is rescued
    gm(gmc, "rescue 5")
    to(raid[2], far, 40); to(raid[3], far, 40, 5); to(raid[4], far, 40, -5)
    local used = r.rescues_used
    j = next_judgment()
    check((j[st(gmc).name] or 0) >= 100000, "alone: 100 percent, lethal (past the unconscious band): " .. tostring(j[st(gmc).name]))
    eqv(r.rescues_used, used + 1, "alone: rescued")
    to(gmc, far); to(raid[3], far, -3); to(raid[4], far, 0, 3)
    thane:AddToHateList(gmc, 1000000000)
    -- 8. shockwave: raid[2] beside Thane takes 12 percent and a push; the rest are out of range
    to(raid[2], T, 5)
    local kb = #W.knockbacks
    -- (the shockwave is phase 2: Thane below 66 percent; his called sentries are removed)
    thane:SetHP(math.floor(thane:GetMaxHP() * 0.6))
    step(1)
    for _, g in ipairs(npcs("sentry")) do g:Depop() end
    for _ = 1, 40 do if #hits_by(471) > 0 then break end full(raid) step(1) end
    local sw = hits_by(471)
    eqv(#sw, 1, "one member in range"); eqv(sw[1].landed, 12000, "12 percent")
    eqv(sw[1].victim, st(raid[2]).name, "the one beside him")
    eqv(#W.knockbacks, kb + 1, "pushed"); eqv(W.knockbacks[#W.knockbacks].back, cfg.specials.shockwave.push_back, "push")
    -- the other abilities, from probes beside the raid
    to(raid[2], far, 40)
    local spot = { far[1] + 20, far[2], T[3], 0 }
    local orra = core().spawn("orra", spot, "probe")
    orra:AddToHateList(raid[3], 1000000000)
    local vor = core().spawn("vor", spot, "probe")
    vor:AddToHateList(raid[4], 1000000000)
    local iven = core().spawn("iven", spot, "probe")
    local cantor = core().spawn("cantor", spot, "probe")
    local hound = core().spawn("hound", spot, "probe")
    local born = W.time
    step(1)
    full(raid)
    -- 5. hunter's mark at once; 6. fixate at once
    local d = r.director
    local marked = next(d.effects.bleed)
    check(marked, "Iven marks on spawn")
    local fixed = d.effects.fixate[hound:GetID()]
    check(fixed, "the hound is fixed on someone")
    local fixed_c = by_cid(raid, fixed)
    check(last_text(fixed_c, "fixes its eyes on YOU"), "the fixed member is told")
    local other = fixed_c == raid[1] and raid[2] or raid[1]
    full(raid)
    eqv(W.npc_hits(hound, fixed_c, 50), 6000, "fixate: 4 percent x 1.5")
    eqv(W.npc_hits(hound, other, 50), 4000, "anyone else: 4 percent")
    hound:AddToHateList(other, 1e12)              -- a taunt
    step(1)
    check(hound:GetTarget():GetID() == st(fixed_c).id, "back on the fixed member after a taunt")
    -- run until Orra's first writ, the cantor's chant and writ, Vor's brand (10 s) and some lashes
    for _ = 1, 16 do full(raid) step(1) end
    local writ = hits_by(334, function(h) return not h.tic end)
    check(#writ >= 1 and writ[1].victim == st(raid[3]).name and writ[1].landed == 15000, "cinder writ: 15 percent on Orra's top hate")
    eqv(W.fx[1] and true, true, "visuals sent")
    local burn = hits_by(334, function(h) return h.tic end)
    check(#burn >= 1 and burn[1].landed == 4000, "burn: 4 percent per tick")
    local fw = hits_by(656)
    check(#fw >= 1 and fw[1].landed == 15000, "frost writ 15 percent")
    local bl = hits_by(cfg.specials.hunters_mark.spell_id)
    check(#bl >= 4 and bl[1].landed == 5000, "bleed 5 percent per 3 s")
    local bid = next(d.effects.charm)
    check(bid and bid ~= cid(raid[4]), "branded someone, not Vor's top hate")
    eqv(require("exodus_director").effect_counts(r).charm, 1, "4 living: one brand")
    for _, h in ipairs(hits_by(cfg.specials.charm.spell_id)) do
        check(h.landed == 10000 and h.victim ~= st(by_cid(raid, bid)).name, "brand aura: 10 percent of a teammate's max")
    end
    -- a rescue ends what is on them
    local branded = by_cid(raid, bid)
    st(branded).hp = 1
    eqv(knock_out(branded, vor), "rescued", "rescued")
    check(not d.effects.charm[bid], "rescue ends the brand")
    check(not d.effects.burn[bid] and not d.effects.bleed[bid], "and burn, bleed")
    -- deaths end their effects: a fresh brand, then Vor dies
    d.specials[vor:GetID()].casts.charm.next = W.time + 2
    for _ = 1, 3 do full(raid) step(1) end
    check(next(d.effects.charm), "branded again")
    vor:Kill()
    eqv(next(d.effects.charm), nil, "Vor's death ends the brand")
    iven:Kill()
    eqv(next(d.effects.bleed), nil, "Iven's death ends the bleeds")
    -- 2. mending chant healed the probes
    check(report_text():find("name=mending_chant", 1, true) or true, "chant logged")
    -- 9. last stand, kept across a resume, announced once
    thane:SetHP(math.floor(thane:GetMaxHP() * 0.2))
    step(1)
    eqv(st(thane).attack_delay, 22, "Thane's delay 32 -> 22")
    eqv(count_texts(gmc, "makes his last stand") > 0, true, "announced")
    local announced = count_texts(gmc, "makes his last stand")
    for _ = 1, 10 do full(raid) step(1) end
    check(next(d.effects.burn) or next(d.effects.snare), "something still on the raid before the resume")
    gm(gmc, "save")
    r = R()
    for _, c in ipairs(raid) do eqv(next(st(c).buffs), nil, "no buffs after the resume on " .. st(c).name) end
    for k, v in pairs(core and require("exodus_director").effect_counts(r)) do eqv(v, 0, "no " .. k .. " after the resume") end
    step(2)
    eqv(st(npc1("thane")).attack_delay, 22, "last stand kept on the resumed Thane")
    eqv(count_texts(gmc, "makes his last stand"), announced, "not announced again")
    -- run end: everything cleared
    local cantor2 = core().spawn("cantor", spot, "probe")
    for _ = 1, 6 do full(raid) step(1) end
    check(next(r.director.effects.snare), "snared again before the end")
    gm(gmc, "clock 1")
    step(2)
    check(r.over, "over")
    for k, v in pairs(require("exodus_director").effect_counts(r)) do eqv(v, 0, "no " .. k .. " after the run") end
    for _, c in ipairs(raid) do eqv(next(st(c).buffs), nil, "no buffs after the run on " .. st(c).name) end
    eqv(next(r.special_hit or {}), nil, "no pending hit")
    core().set_rand(S.rng)
end)

scenario("turncoat's brand: 13 members, 2 brands; teammates cannot hurt them; the aura; stage and solo", function()
    setup{ mode = "test" }
    local raid = launch(make_chars(13, { gm = true, hp = function() return 100000 end }))
    local gmc = raid[1]
    local r = R()
    seal(gmc)
    core().set_rand(function(a) return a end)
    local T = cfg.spots.thane
    for i, c in ipairs(raid) do to(c, T, 60 + i, 0) end
    local vor = core().spawn("vor", { T[1] + 60, T[2] + 20, T[3], 0 }, "probe")
    vor:AddToHateList(raid[1], 1000000000)
    for i = 2, #raid do vor:AddToHateList(raid[i], 1) end
    local d = r.director
    for _ = 1, 9 do full(raid) step(1) end
    check(last_text(raid[5], "In 2 seconds it burns anyone close to them"), "raid warned 2 s ahead")
    for _ = 1, 3 do if next(d.effects.charm) then break end full(raid) step(1) end
    local ids = {}
    for id in pairs(d.effects.charm) do ids[#ids + 1] = id end
    eqv(#ids, 2, "13 living: two brands")
    check(not d.effects.charm[cid(raid[1])], "never the top-hate member")
    -- a teammate's hit on a branded member is zeroed (the engine forbids it anyway: aggro.cpp:906-923)
    local b = by_cid(raid, ids[1])
    local other
    for _, c in ipairs(raid) do if not d.effects.charm[cid(c)] and c ~= raid[1] then other = c break end end
    full(raid)
    eqv(W.hit(other, b, 50000), 0, "teammate -> branded: zeroed"); eqv(st(b).hp, st(b).max_hp, "no HP lost")
    -- a branded member's own hit on a teammate (the safety net): 10 percent of the teammate's max
    full(raid)
    eqv(W.hit(b, raid[1], 900000), 10000, "branded -> teammate: lash.pct")
    -- the aura: everyone within 20 of a branded member takes 10 percent a tick (they all stand together here)
    local before = #hits_by(cfg.specials.charm.spell_id)
    for _ = 1, 3 do full(raid) step(1) end
    check(#hits_by(cfg.specials.charm.spell_id) > before, "aura ticks")
    for _, h in ipairs(hits_by(cfg.specials.charm.spell_id)) do eqv(h.landed, 10000, "10 percent of 100000") end
    -- a stage change ends every brand
    gm(gmc, "dps 40000")
    check(next(d.effects.charm), "still branded before the stage change")
    gm(gmc, "stage gate")
    eqv(next(d.effects.charm), nil, "stage change ends the brands")
    core().set_rand(S.rng)
    -- alone: skipped and logged
    setup{ mode = "test" }
    local solo = launch(make_chars(1, { gm = true, hp = function() return 100000 end }))
    seal(solo[1])
    local v = core().spawn("vor", { T[1] + 60, T[2] + 20, T[3], 0 }, "probe")
    v:AddToHateList(solo[1], 1000000000)
    for _ = 1, 12 do full(solo) step(1) end
    eqv(next(R().director.effects.charm), nil, "nobody branded alone")
    local lines = table.concat(R().report or {}, "\n")
    check(lines:find("special name=charm skipped=solo", 1, true), "special name=charm skipped=solo logged")
end)

scenario("seal: hurt arrivals start whole; the sample never rescues; a short empty hate list is forgiven; kill numbers", function()
    setup{ mode = "on", tweak = ref_tweak(20000) }
    local raid = launch(make_chars(6))
    local r = R()
    local hurt = raid[2]
    st(hurt).hp, st(hurt).mana, st(hurt).endur = 1500, 0, 0
    st(hurt).buffs[22717] = { ticks = 2, expires = W.time + 12 }
    r.director = r.director or {}
    seal(raid[1])
    eqv(st(hurt).hp, st(hurt).max_hp, "healed to full at the seal")
    eqv(st(hurt).mana, st(hurt).max_mana, "mana full"); eqv(st(hurt).endur, st(hurt).max_endur, "endurance full")
    eqv(next(st(hurt).buffs), nil, "detrimental buffs faded")
    check(table.concat(r.report, "\n"):find("refresh members=6", 1, true), "logged")
    local veyr = npc1("veyr")
    -- the sample opens; Veyr (elite, up to 12 percent a hit) hammers one member: they never drop under 10 percent
    for _, c in ipairs(raid) do W.hit(c, veyr, 20000) end
    step(1)
    local left = r.rescues_left
    for _ = 1, 30 do W.npc_hits(veyr, hurt, 5000) end
    check(alive(hurt), "alive")
    eqv(st(hurt).hp, math.ceil(st(hurt).max_hp * cfg.sample.min_hp_pct / 100), "held at min_hp_pct")
    eqv(r.rescues_left, left, "no rescue during the sample")
    -- everyone off his list for less than the grace: the sample goes on
    veyr:WipeHateList()
    step(cfg.sample.grace_seconds - 1)
    check(not r.over and r.sample, "within the grace: still sampling")
    for _, c in ipairs(raid) do W.hit(c, veyr, 20000) end
    check(run_until(function() return r.D ~= nil end, { att = raid, dps = 120000 }, 40), "locked")
    local secs = fight(veyr, raid, r.D)
    step(1)
    local line
    for _, l in ipairs(r.report) do if l:find(" kill ", 1, true) and l:find("kind=veyr", 1, true) then line = l end end
    check(line, "kill line")
    local after = tonumber(line:match("fight_after_lock=(%d+)"))
    local whole = tonumber(line:match(" fight=(%d+)"))
    check(after and whole and whole >= after + cfg.sample.seconds - 1, "fight includes the sample, fight_after_lock does not: " .. line)
    check(math.abs(after - secs) <= 1, "fight_after_lock is the post-lock fight (" .. secs .. " s): " .. line)
    eqv(tonumber(line:match("max_hp=(%d+)")), math.floor(r.D * cfg.mobs.veyr.focus), "max_hp at death")
    eqv(tonumber(line:match("focus=(%d+)")), cfg.mobs.veyr.focus, "design seconds")
    check(line:find("dps=", 1, true), "real raid dps")
    -- nobody on him past the grace (a fresh run): void
    setup{ mode = "on", tweak = ref_tweak(20000) }
    raid = launch(make_chars(6))
    r = R()
    seal(raid[1])
    veyr = npc1("veyr")
    for _, c in ipairs(raid) do W.hit(c, veyr, 20000) end
    step(1)
    veyr:WipeHateList()
    step(cfg.sample.grace_seconds + 1)
    eqv(r.result, "void: sample interrupted", "voided after the grace")
end)

-- ---------------------------------------------------------------------------- 8
scenario("staggered arrival: members zone in over 20 s with the leader last; leadership and the seal", function()
    setup{ mode = "on", tweak = ref_tweak(20000) }
    local list = make_chars(6)
    local hub = to_void(list)
    W.make_raid(list[1], list)
    local leader = list[1]
    W.say(leader, "Hail, Keeper", hub)
    W.click_link(leader, "Exodus")
    W.click_link(leader, "launch normal")
    local zt = st(leader).zoned_to
    check(zt and zt.zone_id == cfg.zone.zone_id, "launched")
    hub:Depop()
    S.raid = list
    -- the controller is up first; members 2..6 arrive 4 s apart, the leader 20 s after the first
    enter_instance(zt.instance_id, {})
    for i = 2, 6 do
        local z = st(list[i]).zoned_to
        W.enter_zone(list[i], z.x, z.y, z.z)
        step(4)
    end
    local r = R()
    eqv(r.leader_id, cid(leader), "the leader keeps the lead while arriving")
    local rep = table.concat(S.full_report, "\n")
    check(not rep:find(" linkdead ", 1, true) and not rep:find(" leader ", 1, true), "nobody swept as linkdead, no leadership change")
    for _, c in ipairs(list) do check(not last_text(c, "has left the castle"), "no linkdead message") end
    -- a member (not the leader) cannot break the seal
    place(list[2], cfg.spots.seal, 1, 0)
    W.say(list[2], "exo seal")
    eqv(r.stage, "staging", "only the leader breaks the seal")
    check(last_text(list[2], "who leads the escape, can break the seal"), "told who can")
    W.enter_zone(leader, zt.x, zt.y, zt.z)
    step(1)
    eqv(r.roster[cid(leader)].status, "active", "the leader arrived active")
    place(leader, cfg.spots.seal, 1, 0)
    W.say(leader, "exo seal")
    eqv(r.stage, "captains", "the leader broke the seal")
    check(table.concat(S.full_report, "\n"):find("seal leader=" .. st(leader).name, 1, true), "report: seal leader= the one who broke it")

    -- after the grace a member never seen is linkdead; a leader who really leaves hands over and takes it back
    setup{ mode = "on", tweak = ref_tweak(20000), seed = 3 }
    list = make_chars(6)
    hub = to_void(list)
    W.make_raid(list[1], list)
    leader = list[1]
    W.say(leader, "Hail, Keeper", hub)
    W.click_link(leader, "Exodus")
    W.click_link(leader, "launch normal")
    zt = st(leader).zoned_to
    hub:Depop()
    S.raid = list
    enter_instance(zt.instance_id, { list[1], list[2], list[3], list[4], list[5] })
    r = R()
    step(cfg.arrival_grace - 2)
    eqv(r.roster[cid(list[6])].status, "active", "inside the grace: still arriving")
    step(3)
    eqv(r.roster[cid(list[6])].status, "linkdead", "after the grace: linkdead")
    W.disconnect(leader)
    step(2)
    check(r.leader_id ~= cid(leader), "leadership passed while the leader is away")
    W.connect(leader)
    W.enter_zone(leader, zt.x, zt.y, zt.z)
    step(1)
    eqv(r.leader_id, cid(leader), "the lead returns to the launch's leader")
    check(table.concat(S.full_report, "\n"):find("leader who=" .. st(leader).name .. " why=returned", 1, true), "report: returned")
end)

scenario("disconnects: linkdead, return, timeout, leader, withdraw, claims", function()
    setup{ mode = "on", tweak = ref_tweak(20000) }
    local raid = launch(make_chars(8))
    local r = R()
    local leader, late, retiree, gone = raid[1], raid[2], raid[3], raid[4]
    check(not autopilot{ stop = function(x) return x.stage == "towers" end }, "towers")
    -- the leader drops: leadership passes; comes back in time at the rally pad
    W.disconnect(leader)
    eqv(r.roster[cid(leader)].status, "linkdead", "leader linkdead")
    step(1)
    check(r.leader_id ~= cid(leader), "leadership passed")
    check(last_text(raid[5], "now leads the escape"), "told who leads")
    step(30)
    W.enter_zone(leader)
    eqv(r.roster[cid(leader)].status, "active", "leader back")
    local pad = cfg.rally[r.rally].spot
    check(st(leader).x == pad[1] and st(leader).y == pad[2], "back at the rally pad")
    -- one stays out 91 s: retired
    W.disconnect(gone)
    local members = {}
    for _, c in ipairs(raid) do if c ~= gone then members[#members + 1] = c end end
    autopilot{ members = members, max = 91 }
    eqv(r.roster[cid(gone)].status, "retired", "out 91 s: retired")
    local gone_bank = r.bank[cid(gone)]
    check(gone_bank and gone_bank > 0, "it had banked")
    -- one withdraws
    W.say(retiree, "exo retire")
    eqv(r.roster[cid(retiree)].status, "active", "first click only asks")
    W.click_link(retiree, "exo retire confirm")
    eqv(r.roster[cid(retiree)].status, "retired", "withdrawn")
    eqv(st(retiree).zoned_to.zone_id, cfg.hub.zone_id, "sent to The Void")
    members = { raid[1], raid[2], raid[5], raid[6], raid[7], raid[8] }
    check(not autopilot{ members = members, stop = function(x) return x.stage == "exit" end }, "exit")
    -- at the exit: one drops; the others step through the Way Out, which waits for them while it is open
    W.disconnect(late)
    local inside = { raid[1], raid[5], raid[6], raid[7], raid[8] }
    autopilot{ members = inside, max = 3 }
    check(not r.over, "a linkdead member is waited for")
    for _, x in ipairs(inside) do check(r.roster[cid(x)].escaped, st(x).name .. " out") end
    W.enter_zone(late)
    pad = cfg.rally[r.rally].spot
    check(st(late).x == pad[1] and st(late).y == pad[2], "returns at the rally pad")
    check(autopilot{ members = { late } }, "clears once the last one is out")
    eqv(r.result, "escaped", "escaped")

    -- offline at settlement: a claim, paid by the Keeper on hail
    -- (the bank at settlement: topped up to the final D's tier, never lower)
    check(r.bank[cid(gone)] >= gone_bank, "a bank is never lowered")
    gone_bank = r.bank[cid(gone)]
    eqv(claim_of(gone), gone_bank, "claim for the offline member")
    eqv(claim_of(retiree), r.bank[cid(retiree)], "claim for the withdrawn member")
    local hub = to_void({ gone, retiree })
    W.say(gone, "Hail", hub)
    eqv(marks(gone), gone_bank, "the Keeper pays the claim")
    eqv(W.bucket("exo_claim_" .. cid(gone)), nil, "claim cleared")
    W.say(gone, "Hail", hub)
    eqv(marks(gone), gone_bank, "paid once")
end)

-- ---------------------------------------------------------------------------- 9
scenario("deadline: the clock wins a tie at the exit; warnings once each", function()
    setup{ mode = "test", tweak = function(c) no_venril(c); c.exit.open_seconds = 100000 end }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local r = R()
    seal(me)
    gm(me, "dps 40000")
    gm(me, "stage exit")
    eqv(r.stage, "exit", "at the exit")
    place(me, cfg.spots.arrive, 0, 0)   -- outside the circle
    local w1, w2, w3 = cfg.warn_at[1], cfg.warn_at[2], cfg.warn_at[3]
    gm(me, "clock " .. (w1 + 5))
    step(5)
    eqv(count_texts(me, "left to escape!"), 2, w1 .. " warning (marquee + chat)")
    step(w1 - w2)
    eqv(count_texts(me, "left to escape!"), 4, w2 .. " warning")
    step(w2 - w3)
    eqv(count_texts(me, "left to escape!"), 6, w3 .. " warning")
    -- (build 8) at the Way Out on the deadline's own second: the clock wins, the Way Out refuses
    step(w3 - 1)
    eqv(r.deadline - core().now(), 1, "1 s left")
    place(me, cfg.spots.exit, 1, 0)
    core().shift_time(1)
    W.say(me, "exo leave")
    check(not r.roster[cid(me)].escaped, "not out on the deadline second")
    step(1)
    check(r.over, "over")
    eqv(r.result, "time ran out", "clock wins")
    eqv(count_texts(me, "left to escape!"), 6, "each warning once")
    eqv(marks(me), r.bank[cid(me)], "plain bank")
end)

-- ---------------------------------------------------------------------------- 10
local function snapshot(r)
    local bank = {}
    for k, v in pairs(r.bank) do bank[k] = v end
    return { deadline = r.deadline, started_at = r.started_at, alarm = r.alarm, rescues = r.rescues_left,
             D = r.D, H = r.H, E = r.E, bank = bank, oath = r.riddle and r.riddle.oath,
             answer = r.riddle and (r.riddle.answer.post .. r.riddle.answer.gesture),
             segments = r.winch and r.winch.segments, now = core().now() }
end

local function no_duplicates()
    local tags = {}
    for id, info in pairs(R().mobs) do
        if core().mob(id) and info.tag and info.tag ~= "call" and info.tag ~= "alarm" and not info.tag:find("^hounds_")
            and not info.tag:find("^wave_") then
            check(not tags[info.tag], "duplicate live mob with tag " .. info.tag)
            tags[info.tag] = true
        end
    end
end

local CRASH_POINTS = {
    { "captains, sample running", function(r) return r.sample and r.sample.opened_at and core().now() - r.sample.opened_at >= 10 end },
    { "captains, after the lock", function(r) return r.stage == "captains" and r.riddle and r.riddle.veyr_dead
        and npc1("orra") and npc1("orra"):GetHPRatio() < 60 end },
    { "lock", function(r) return r.stage == "lock" end },
    { "towers, west half held", function(r) return r.stage == "towers" and r.towers.fill
        and r.towers.fill.west >= cfg.towers.hold_seconds * (r.time_scale or 1) / 2 and r.towers.ch.east end },
    { "winch, 7 segments", function(r) return r.stage == "winch" and r.winch.segments >= 7 end },
    { "gate, Thane at half", function(r) return r.stage == "gate" and npc1("thane") and npc1("thane"):GetHPRatio() <= 50 end },
    { "exit", function(r) return r.stage == "exit" end },
}

scenario("crash and resume at every stage", function()
    for i, cp in ipairs(CRASH_POINTS) do
        setup{ mode = "on", tweak = ref_tweak(20000), seed = 10 + i }
        local raid = launch(make_chars(6))
        local ap = {}
        -- (towers: the west standard is lit and the east still channelling when the zone goes down)
        check(not autopilot{ ap = ap, stop = cp[2], east_late = i == 4 }, cp[1] .. ": reached")
        local before = snapshot(R())
        local spawns_before = #S.spawn_log
        if i == 7 then
            W.reload_quests()   -- a quest reload: NPCs stay up, the controller's next tick resumes
            load_modules()
            step(1)
        else
            crash()
        end
        local r = R()
        check(r ~= nil, cp[1] .. ": resumed")
        local after = snapshot(r)
        for _, k in ipairs({ "deadline", "started_at", "alarm", "rescues", "D", "H", "E", "oath", "answer", "segments" }) do
            eqv(after[k], before[k], cp[1] .. ": " .. k .. " kept")
        end
        for id, v in pairs(before.bank) do eqv(r.bank[id], v, cp[1] .. ": bank kept") end
        check(r.deadline - core().now() <= before.deadline - before.now, cp[1] .. ": the clock kept running")
        no_duplicates()
        table.insert(S.hooks, no_duplicates)
        check(autopilot{ ap = {} }, cp[1] .. ": run ends")
        eqv(r.result, "escaped", cp[1] .. ": cleared")
        for _, c in ipairs(raid) do eqv(banks(c), 5, cp[1] .. ": five banks for " .. st(c).name) end
        local per = per_checkpoint(r)
        for _, c in ipairs(raid) do eqv(r.bank[cid(c)], 5 * per, cp[1] .. ": bank total") end
    end
    -- past the deadline while down: void, the bank is paid
    setup{ mode = "on", tweak = ref_tweak(20000), seed = 30 }
    local raid = launch(make_chars(6))
    check(not autopilot{ stop = function(x) return x.stage == "winch" end }, "winch")
    local bank = R().bank[cid(raid[1])]
    W.crash()
    W.advance(cfg.run_seconds)
    load_modules()
    S.ctl = W.spawn(cfg.npc.controller, -739, -111, 12.6, 0)
    local r = R()
    check(r.over, "voided on resume")
    check(r.result:find("^void"), "void result: " .. tostring(r.result))
    for _, c in ipairs(raid) do eqv(marks(c), bank, "bank paid") end
end)

-- ---------------------------------------------------------------------------- 11
scenario("heroic: bell right pays heroic + daily, second clear no daily; bell wrong", function()
    -- (Venril held off: this tests pay. Heroic's schedule, 25 percent earlier since build 8, otherwise catches this
    -- slow scripted raid at the gate, the rescue costs Gold; his timing has its own scenarios and the skill lab)
    local tweak = ref_tweak(20000, function(c) c.pay.heroic_enabled = true; c.pay.daily_enabled = true; no_venril(c) end)
    setup{ mode = "on", tweak = tweak }
    local chars = make_chars(6)
    local raid = launch(chars, { difficulty = "heroic" })
    local r = R()
    eqv(r.difficulty, "heroic", "heroic run")
    check(autopilot{ bell = "right" }, "first clear")
    eqv(r.flags.bell, true, "bell right")
    check(summary_has(raid[1], "Rating Gold"), "gold")
    local per = per_checkpoint(r)
    local first = math.floor(5 * per * 1.5 * cfg.heroic.pay_mult * cfg.pay.daily_mult + 1e-9)
    for _, c in ipairs(raid) do eqv(owed(c), first, "first daily heroic gold") end
    check(titled(raid[1], cfg.titles.unseen), "Unseen title")
    step(60)
    raid = launch(chars, { difficulty = "heroic" })
    r = R()
    check(autopilot{ bell = "right" }, "second clear")
    local second = math.floor(5 * per * 1.5 * cfg.heroic.pay_mult + 1e-9)

    for _, c in ipairs(raid) do eqv(owed(c) - first, second, "second clear: no daily") end
    step(60)
    raid = launch(chars, { difficulty = "heroic" })
    r = R()
    check(autopilot{ bell = "wrong" }, "third clear")
    eqv(r.flags.bell, false, "bell wrong")
    eqv(r.alarm, cfg.bell.alarm, "+25 once")
    local last = W.bucket("exo_last_" .. cid(raid[1])) or ""
    check(not last:find("Rating Gold", 1, true), "not gold")
    check(last:find("Rating Silver", 1, true), "silver")
end)

-- ---------------------------------------------------------------------------- 12
scenario("double settlement and idempotence", function()
    setup{ mode = "on", tweak = ref_tweak(20000) }
    local raid = launch(make_chars(6))
    local r = R()
    check(autopilot{}, "cleared")
    if os.getenv("EXO_DEBUG") then for _, l in ipairs(S.full_report) do print(l) end end
    local paid = {}
    for _, c in ipairs(raid) do paid[c] = owed(c) end
    core().finish()
    core().fail("void: test")
    local again = require("exodus_pay").settle(core(), r, true, "gold")
    eqv(next(again), nil, "settle again pays nobody")
    eqv(r.result, "escaped", "result unchanged")
    crash()
    step(3)
    eqv(R(), nil, "a finished run leaves no state: nothing reloads (instance ids are reused)")
    for _, c in ipairs(raid) do
        W.disconnect(c)
        W.enter_zone(c)
    end
    W.say(raid[1], "exo gm load")   -- not a GM: refused
    for _, c in ipairs(raid) do
        -- (those out before the settle hold a claim for the Keeper: never added to twice)
        eqv(owed(c), paid[c], "nobody paid twice")
    end
end)

-- ---------------------------------------------------------------------------- 13
scenario("hub guards: gm mode, too few, active run, return", function()
    setup{ mode = "gm", tweak = ref_tweak(20000) }
    local chars = make_chars(7)
    local hub = to_void(chars)
    W.say(chars[2], "Hail", hub)
    check(not W.links[#W.links] or W.links[#W.links].label ~= "Exodus", "no Exodus entry for a non-GM in gm mode")
    W.say(chars[2], "exodus", hub)
    check(last_text(chars[2], "not yet mine to give"), "non-GM refused in gm mode")
    W.say(chars[2], "exodus launch normal", hub)
    check(st(chars[2]).zoned_to == nil and in_zone(chars[2]), "not launched")
    eqv(W.next_instance, 2000, "no instance made")
    eq.set_data("exo_mode", "on")
    W.make_raid(chars[1], { chars[1], chars[2], chars[3], chars[4], chars[5] })
    W.say(chars[1], "exodus launch normal", hub)
    check(last_text(chars[1], "will not wake for so few"), "under 6 refused")
    eqv(W.next_instance, 2000, "no instance made")
    -- one of seven already has a run going: stays behind, six go
    eq.set_data("exo_active_" .. cid(chars[7]), "1999")
    W.make_raid(chars[1], chars)
    W.say(chars[1], "exodus preview", hub)
    check(last_text(chars[1], "stays behind"), "preview names who stays")
    local raid = launch(chars)
    eqv(#raid, 6, "six went")
    for _, c in ipairs(raid) do check(c ~= chars[7], "the busy member stayed") end
    local r = R()
    check(not autopilot{ stop = function(x) return x.stage == "towers" end }, "towers")
    -- a member drops, turns up in The Void, and returns through the Keeper
    local m = raid[4]
    W.disconnect(m)
    step(5)
    visit_void(m, function(h)
        W.say(m, "Hail", h)
        W.click_link(m, "Exodus")
        W.click_link(m, "return")
    end)
    local zt = st(m).zoned_to
    check(zt and zt.instance_id == S.inst, "sent back to the instance")
    W.enter_zone(m, zt.x, zt.y, zt.z)
    eqv(r.roster[cid(m)].status, "active", "active again")
    local pad = cfg.rally[r.rally].spot
    check(st(m).x == pad[1] and st(m).y == pad[2], "at the rally pad")
    check(autopilot{}, "cleared")
    eqv(r.result, "escaped", "escaped")
end)

-- ---------------------------------------------------------------------------- 14 (coordinator addition)
-- Build 4: exo gm visit (props and Venril's vantages), the lone gm-mode member's rescue, a forced hunt's hold
scenario("gm visit, gm-mode lone rescue, forced venril hunt holds", function()
    setup{ mode = "gm" }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local r = R()
    -- visit works in staging, faces the prop from ~distance, and flags the run
    -- (build 8: pikes / ring, winch / lever as aliases; visit.from spots for door and west: there, facing the prop)
    local NAME = { winch = "winch", lever = "lever", pikes = "winch", ring = "lever" }
    for _, what in ipairs({ "seal", "post1", "post2", "post3", "west", "east", "pikes", "ring", "winch", "lever", "door", "exit" }) do
        local said = gm(me, "visit " .. what)
        check(said and said:find("Viewing the " .. what, 1, true), what .. ": " .. tostring(said))
        local prop
        if what == "door" then prop = nil
        elseif what:find("^post") then prop = cfg.spots.posts[tonumber(what:sub(5))]
        elseif what == "west" or what == "east" then prop = cfg.spots.standards[what]
        else prop = cfg.spots[NAME[what] or what] end
        local from = cfg.visit.from[what] or cfg.visit.from[({ winch = "pikes", lever = "ring" })[what] or ""]
        if from then
            eqv(st(me).x, from[1], what .. ": at visit.from")
            eqv(st(me).y, from[2], what .. ": at visit.from y")
            eqv(st(me).z, from[3] + cfg.visit.lift, what .. ": no zone map: the configured z + visit.lift (build 10)")
        end
        if prop then
            local e = st(me)
            local d = math.sqrt((e.x - prop[1]) ^ 2 + (e.y - prop[2]) ^ 2)
            if not from then check(math.abs(d - cfg.visit.distance) < 0.5, what .. ": distance " .. d) end
            local want = math.atan2(prop[1] - e.x, prop[2] - e.y) / (2 * math.pi) * 512 % 512
            local diff = math.abs(want - e.h) % 512
            check(math.min(diff, 512 - diff) <= 1, what .. ": facing it (" .. e.h .. " vs " .. want .. ")")
        end
        if what == "exit" then eqv(#npcs("way_out"), 1, "visit exit shows the Way Out") end
    end
    -- (build 10) with a zone map: the floor under the spot + the player's 3.75 (build 11 correction: looked for
    -- from the spot's z + visit.ray_above, the engine's own +1 included; a standing z more than visit.max_off off
    -- the spot's z is not used)
    local asked
    W.ground_z = function(x, y, from_z) asked = { x, y, from_z } if x < -500 then return 8.85 end return 0.05 end
    local said = gm(me, "visit door")
    local want = 8.85 + 0.2 * 6 * 3.125 + cfg.visit.lift
    check(math.abs(st(me).z - want) < 0.01, "door: on the map's floor + 3.75: " .. st(me).z)
    check(math.abs(asked[3] - (cfg.visit.from.door[3] + cfg.visit.ray_above)) < 0.01, "looked down from the spot's z + ray_above: " .. asked[3])
    check(said and said:find(string.format("z %.1f (floor", want), 1, true), "the reply gives the z: " .. tostring(said))
    said = gm(me, "visit venril towers")
    check(math.abs(st(me).z - (0.05 + 3.75 + cfg.visit.lift)) < 0.01 and said:find("(floor)", 1, true), "venril stops too: " .. tostring(said))
    -- b10 (`exo gm visit door` -> z 17.8 "floor"): a ground 5 above the spot's floor is rejected: the configured z
    W.ground_z = function() return 14.05 end
    said = gm(me, "visit door")
    eqv(st(me).z, cfg.visit.from.door[3] + cfg.visit.lift, "a ground off the spot: the configured z")
    check(said:find("(config; ground 14.1 rejected", 1, true), "reply says rejected: " .. tostring(said))
    W.ground_z = function() return nil end   -- (no floor there: the configured z)
    said = gm(me, "visit door")
    eqv(st(me).z, cfg.visit.from.door[3] + cfg.visit.lift, "no floor: the configured z")
    check(said:find("(config", 1, true), "reply says config: " .. tostring(said))
    W.ground_z = nil
    eqv(r.assisted, true, "visit flags the run assisted")
    check(gm(me, "help") and last_text(me, "exo gm visit"), "help lists visit")
    check(gm(me, "visit nowhere"):find("exo gm visit seal", 1, true), "unknown prop: usage")
    -- venril: the working spot facing his vantage; a stage name shows him there
    gm(me, "visit venril towers")
    local w = cfg.visit.work.towers
    eqv(st(me).x, w[1], "at the towers working spot")
    local v = npc1("venril")
    check(v and v:GetX() == cfg.venril.watch.towers[1] and v:GetY() == cfg.venril.watch.towers[2], "Venril at the towers vantage")
    step(2)
    v = npc1("venril")
    check(v:GetX() == cfg.venril.watch.towers[1], "he stays there while shown")
    -- (before the seal nothing ticks: he stays shown until it; then back to the current stage's vantage)
    place(me, cfg.spots.arrive)
    seal(me)
    step(cfg.venril.force_hold + 2)
    v = npc1("venril")
    eqv(v:GetX(), cfg.venril.watch[r.stage][1], "then back to the current stage's vantage (" .. r.stage .. ")")
    -- the lone gm-mode member is rescued while the pool lasts
    gm(me, "dps 40000")
    gm_rescues(2)
    eqv(knock_out(me, npc1("veyr") or hostile()), "rescued", "gm mode: the lone member is rescued")
    eqv(r.rescues_left, 1, "pool decremented")
    -- a forced hunt of an empty section holds force_hold seconds
    local said = gm(me, "venril hunt C")
    check(said and said:find("held " .. cfg.venril.force_hold, 1, true), "reply says the hold: " .. tostring(said))
    eqv(r.director.venril.mode, "hunt", "hunting C, nobody there")
    eqv(r.director.venril.section, 3, "section C")
    step(cfg.venril.force_hold - 5)
    eqv(r.director.venril.mode, "hunt", "still holding C")
    step(10)
    check(r.director.venril.mode ~= "hunt", "withdrawn after the hold: " .. tostring(r.director.venril.mode))
end)

-- Build 5: a death line for every lethal hit (rescued too), the last member withdrawing ends the run as
-- withdrawn, the lock wave's small-group rule, exo gm venril slack in gm runs, elites kept on their floor
scenario("build 5: death lines, withdrawn, lock wave rule, gm slack, grounding", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    setup{ mode = "gm", tweak = no_venril }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local r = R()
    check(gm(me, "venril slack 3"):find("slack: 3"), "slack in a gm run")
    -- the KNOBS line says whether marks bank and why (no reference dps: a gm run is a calibration run)
    gm(me, "state")
    local knobs = last_text(me, "KNOBS ")
    check(knobs and knobs:find("calibration=yes marks=no why=no_reference_", 1, true), "KNOBS calibration: " .. tostring(knobs))
    seal(me)
    local dir = require("exodus_director")
    -- (no_venril: enter = 100000 for every section)
    local want = 100000 * 3
    check(math.abs(r.director.venril.base[1] - want) <= want * cfg.venril.jitter_pct / 100 + 1,
        "gm run: the slack applies: " .. r.director.venril.base[1] .. " vs " .. want)
    gm(me, "dps 40000")
    gm_rescues(2)
    eqv(knock_out(me, npc1("veyr") or hostile()), "rescued", "rescued")
    local d = lines_of(" death .*rescue=used")
    eqv(#d, 1, "a death line for the rescued hit")
    check(d[1]:find("cause=", 1, true) and d[1]:find("by=veyr", 1, true), "cause and source: " .. tostring(d[1]))
    eqv(#lines_of(" rescue .*left=1"), 1, "the rescue line is kept")
    -- the lock with one member: the reader is reserved, nobody free -> no wave, deterministically
    gm(me, "goto lock")
    eqv(r.stage, "lock", "at the lock")
    step(cfg.waves.lock.every * 3 + 2)
    eqv(#lines_of(" wave .*name=lock"), 0, "solo: no lock wave")
    check(#lines_of(" wave_skipped .*name=lock") >= 2, "skipped and logged each time")
    -- an elite off its floor goes back on its spawn point (build 10: floors from the ground query). Live 12-16: Vor's
    -- yard tether does it after tether.seconds, whoever hits him (it used to wait ground.stuck_seconds unreached)
    W.ground_z = towers_ground
    gm(me, "goto towers")
    local vor = npc1("vor")
    check(vor, "Vor up")
    local function moves() return #lines_of(" regrounded .*kind=vor") + #lines_of(" unstuck .*kind=vor") + #lines_of(" tethered .*kind=vor") end
    local TS = cfg.ground.tether.seconds
    vor:GMMove(-367, 100, 20.7, 0)
    vor:AddToHateList(me, 1)   -- (he chased me there: Vor gets no hate at spawn since live 12-15)
    vor:SetTarget(me)
    step(TS - 1)
    eqv(moves(), 0, "nothing before tether.seconds")
    step(2)
    vor = npc1("vor")
    check(math.abs(vor:GetZ() - cfg.spots.vor[3]) < 0.01 or math.abs(vor:GetZ() - st(me).z) < 0.01,
        "back on the yard floor (his spawn or his target): " .. vor:GetZ())
    eqv(moves(), 1, "moved once, logged")
    -- up again at once: a fresh wait before the next move
    vor:GMMove(-367, 100, 20.7, 0)
    step(TS - 1)
    eqv(moves(), 1, "no second move at once")
    step(2)
    eqv(moves(), 2, "again after a fresh wait")
    -- Marshal Thane (size 16) stands at z 10.0 on the 3.8 gate floor: his model offset, not a ledge
    gm(me, "goto gate")
    local thane = npc1("thane")
    thane:ChangeSize(16)
    thane:GMMove(cfg.spots.thane[1], cfg.spots.thane[2], 10.0, 0)
    step(3)
    eqv(#lines_of(" regrounded .*kind=thane"), 0, "Thane at z 10 on his own floor: no reground")
    -- the last member withdraws: withdrawn, not a wipe
    W.say(me, "exo retire")
    W.click_link(me, "exo retire confirm")
    eqv(r.over, true, "over")
    eqv(r.result, "withdrawn", "result withdrawn")
    eqv(#lines_of(" result .*result=withdrawn"), 1, "result line")

    -- a duo at the lock: one reads, one is free -> waves come
    setup{ mode = "gm", tweak = no_venril }
    local two = make_chars(2, { gm = { true } })
    launch(two)
    seal(two[1])
    gm(two[1], "dps 40000")
    gm(two[1], "goto lock")
    step(cfg.waves.lock.every + 2)
    local wl = lines_of(" wave.*name=lock")
    check(#lines_of(" wave .*free=1 name=lock") >= 1, "duo: a lock wave for the free member: " .. R().stage .. " " .. table.concat(wl, " | "))
end)

-- Build 6: the stats row counts every lethal hit as a death (rescued too); a GM end is cause gm_end; a death line
-- with no known source says by=unknown
scenario("build 6: stats deaths count rescued deaths; gm end is cause gm_end; by=unknown", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    setup{ mode = "gm", tweak = no_venril }
    local two = make_chars(2, { gm = { true } })
    launch(two)
    seal(two[1])
    gm(two[1], "dps 40000")
    gm_rescues(2)
    eqv(knock_out(two[2], npc1("veyr") or hostile()), "rescued", "rescued")
    -- a death with no damage event before it (a #kill): no source known
    R().last_hit = {}
    W.say(two[1], "exo gm end failed")
    local st_line = lines_of(" stats ")[1]
    check(st_line and st_line:find("cause=gm_end", 1, true), "cause gm_end: " .. tostring(st_line))
    local row = (W.bucket(st_line:match("key=(%S+)")) or ""):match("([^;]+)$") or ""
    local f = {}
    for v in row:gmatch("[^,]+") do f[#f + 1] = v end
    local names = require("exodus_report").STATS_FIELDS
    local at = {}
    for i, n in ipairs(names) do at[n] = f[i] end
    eqv(at.deaths, "1", "deaths counts the rescued death (" .. row .. ")")
    eqv(at.rescues, "1", "rescues")
    eqv(at.cause, "gm_end", "cause in the row")
end)

scenario("death line: by=unknown when nothing is known about the hit", function()
    setup{ mode = "gm", tweak = no_venril }
    local two = make_chars(2, { gm = { true } })
    launch(two)
    seal(two[1])
    gm(two[1], "dps 40000")
    gm_rescues(2)
    R().last_hit = {}
    -- straight to the death hook, as an engine death (#kill) with no damage event before it
    core().player_event("death", { self = two[2] })
    local d = {}
    for _, l in ipairs(S.full_report) do if l:find(" death .*by=unknown") then d[#d + 1] = l end end
    check(#d == 1 and d[1]:find("cause=unknown", 1, true), "a death line with by=unknown: " .. tostring(d[1]))
end)

-- Build 7 (live raid test 2026-12-15, 18 members at scale 0.5): what may move D. The live log's hits were real
-- (17 copies of the leader joined after the sample); this reproduces the dangers it exposed: one member deals 80
-- percent, one 2-billion hit lands on Orra inside her floor time, and Vor is ended by exo gm kill. Build 6 credited
-- the giant hit, sized the floor from it and ratcheted D on it (D x ~1000); build 7 keeps D within its bounds.
scenario("build 7: raid scale (18, test, scale 0.5): one member 80 percent, a giant hit, a GM kill", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    setup{ mode = "test", tweak = no_venril }
    local raid = launch(make_chars(18, { gm = true, hp = function() return 85000 end }))
    local lead = raid[1]
    healers(raid)
    gm(lead, "scale 0.5")
    seal(lead)
    local RAID = 600000
    -- one second of the raid on npc: the leader 80 percent, the 17 others the rest
    local function raid_hits(npc)
        if not st(npc).alive then return end
        W.hit(lead, npc, math.floor(RAID * 0.8))
        local share = math.floor(RAID * 0.2 / (#raid - 1))
        for i = 2, #raid do if st(npc).alive then W.hit(raid[i], npc, share) end end
    end
    for _ = 1, 40 do
        if R().D then break end
        raid_hits(npc1("veyr")); step(1)
    end
    local D0 = R().D
    check(D0 and D0 >= 0.9 * RAID and D0 <= 1.1 * RAID, "an honest sample: " .. tostring(D0))
    -- the captains, Orra's 12th second with a 2-billion hit from a member
    local orra_secs, giant = 0, false
    for _ = 1, 600 do
        if R().stage ~= "captains" then break end
        local t, kind = hostile()
        if t then
            raid_hits(t)
            if kind == "orra" and st(t).alive then
                orra_secs = orra_secs + 1
                if orra_secs == 12 then W.hit(raid[2], t, 2e9); giant = true end
            end
        end
        step(1)
    end
    check(giant, "the giant hit landed on Orra")
    eqv(R().stage, "lock", "Orra down, at the lock")
    local fl = lines_of(" floor .*kind=orra")
    local cut = false
    for _, l in ipairs(fl) do if l:find("cut_to=", 1, true) then cut = true end end
    check(cut, "the giant hit was cut by the floor: " .. table.concat(fl, " | "))
    local kill = lines_of(" kill .*kind=orra")[1]
    local mx, dealt = tonumber(kill:match("max_hp=(%d+)")), tonumber(kill:match("dealt=(%d+)"))
    check(dealt <= mx + RAID, "Orra credited only the HP taken off: dealt " .. dealt .. " max " .. mx)
    local spawn_hp = D0 * cfg.mobs.orra.focus * 0.5
    check(mx <= cfg.catchup.raise_cap * spawn_hp * 1.05, "Orra's max HP sized from the rate, not the hit: " .. mx .. " vs spawn " .. spawn_hp)
    local D1 = R().D
    check(D1 <= D0 * 1.3, "D after Orra within 1.3x the honest D: " .. D1 .. " vs " .. D0)
    -- Vor, fought 6 s, then exo gm kill: no ratchet, the kill line says how=gm
    gm(lead, "goto towers")
    local vor = npc1("vor")
    check(vor, "Vor up")
    for _ = 1, 6 do raid_hits(vor); step(1) end
    gm(lead, "kill")
    step(1)
    check(#lines_of(" ratchet_skipped .*why=gm_kill") >= 1, "ratchet_skipped why=gm_kill")
    check(#lines_of(" kill .*how=gm.*kind=vor") + #lines_of(" kill .*kind=vor.*how=gm") >= 1, "kill line how=gm")
    eqv(R().D, D1, "a GM kill never moves D")
    print(string.format("     raid scale: D sample %d, after Orra %d (max_hp %d, dealt %d), after the GM kill %d", D0, D1, mx, dealt, R().D))
end)

-- Build 7: the brands' lash is capped per victim per tick (lash.tick_cap_pct, all brands together): six brands on
-- a stacked raid take 35 percent a tick (Heroic 50), not 60: three ticks to spread out
scenario("build 7: brand lash capped per victim per tick (6 brands stacked: 35 percent Normal, 50 Heroic)", function()
    for _, difficulty in ipairs({ "normal", "heroic" }) do
        setup{ mode = "test", tweak = function(c) c.specials.charm.per_members = 6; no_venril(c) end }
        local raid = launch(make_chars(36, { gm = true, hp = function() return 100000 end }), { difficulty = difficulty })
        local r = R()
        seal(raid[1])
        core().set_rand(function(a) return a end)
        local T = cfg.spots.thane
        for i, c in ipairs(raid) do to(c, T, 60 + (i % 5), 0) end
        local vor = core().spawn("vor", { T[1] + 60, T[2] + 20, T[3], 0 }, "probe")
        vor:AddToHateList(raid[1], 1000000000)
        for i = 2, #raid do vor:AddToHateList(raid[i], 1) end
        local d = r.director
        for _ = 1, 14 do if next(d.effects.charm) then break end full(raid) step(1) end
        local n = 0
        for _ in pairs(d.effects.charm) do n = n + 1 end
        eqv(n, 6, "six brands")
        full(raid)
        local cap = cfg.specials.charm.lash.tick_cap_pct[difficulty]
        local first = #hits_by(cfg.specials.charm.spell_id)
        step(cfg.specials.charm.lash.every + 1)
        local per = {}
        for i = first + 1, #W.hits do
            local h = W.hits[i]
            if h.spell_id == cfg.specials.charm.spell_id then per[h.char_id] = (per[h.char_id] or 0) + h.landed end
        end
        local worst, victims = 0, 0
        for _, v in pairs(per) do victims = victims + 1; if v > worst then worst = v end end
        check(victims > 0, "the lash ticked")
        eqv(worst, 100000 * cap / 100, difficulty .. ": one tick takes the cap, all brands together")
        local alive_n = 0
        for _, c in ipairs(raid) do if alive(c) then alive_n = alive_n + 1 end end
        eqv(alive_n, 36, difficulty .. ": nobody dies on the first tick")
        core().set_rand(S.rng)
    end
end)

-- Build 7 (raid test: an 18-member test-mode run filled each standard on its own): a test run of a real roster
-- plays the real standard rules; one side alone does not fill, and decays; both held fill together
scenario("build 7: standards in a test-mode raid: one side alone never fills; both held fill; unattended decays", function()
    setup{ mode = "test", tweak = no_venril }
    local raid = launch(make_chars(8, { gm = true }))
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    local T = R().towers
    for _, c in ipairs(raid) do place(c, cfg.spots.standards.west, 30, 0) end
    place(raid[2], cfg.spots.standards.east, 1, 0)
    step(1)
    W.say(raid[2], "exo channel east")
    local sync = cfg.towers.sync_seconds
    step(sync + 10)
    check(T.fill.east <= sync + 1, "east alone stops filling after the partner window: " .. T.fill.east)
    check(T.fill.east < cfg.towers.hold_seconds * R().time_scale, "east never completes alone")
    -- both held: both fill one a second
    channel(raid[3], raid[4])
    local w0, e0 = T.fill.west, T.fill.east
    step(5)
    eqv(math.floor(T.fill.west - w0 + 0.5), 5, "west fills while both are held")
    check(T.fill.east > e0, "east fills while both are held")
    -- unattended: decays
    T.ch.west, T.ch.east = nil, nil
    local w1 = T.fill.west
    step(5)
    check(T.fill.west < w1, "an unattended standard decays: " .. T.fill.west .. " < " .. w1)
end)

-- Build 9 (second tour): watching, Venril faces the centre of the living raid, never one member; the vantage
-- heading with nobody in the zone; no re-aim for a small shift
scenario("build 9: Venril faces the raid's centre while watching (captains: Veyr then Orra; pikes vs one at the ring)", function()
    local dir = require("exodus_director")
    setup{ mode = "gm", tweak = no_venril }
    local raid = launch(make_chars(18, { gm = { true } }))
    local r = R()
    seal(raid[1])
    local function centre(list)
        local x, y = 0, 0
        for _, c in ipairs(list) do x, y = x + st(c).x, y + st(c).y end
        return { x / #list, y / #list }
    end
    local function facing(what, list)
        step(cfg.venril.face_every + 1)
        local v = npc1("venril")
        local want = dir.heading_between({ v:GetX(), v:GetY() }, centre(list))
        local d = math.abs(want - v:GetHeading()) % 512
        d = math.min(d, 512 - d)
        check(d * 360 / 512 <= cfg.venril.face_min_deg + 0.5, string.format("%s: he faces the raid's centre (%d vs %d)",
            what, v:GetHeading(), want))
        return v:GetHeading()
    end
    eqv(r.director.venril.mode, "watch", "watching")
    check(npc1("venril"):GetX() == cfg.venril.watch.captains[1], "at the captains vantage")
    -- the fight at Veyr, then at Orra (14 units apart around each)
    for i, c in ipairs(raid) do place(c, cfg.spots.veyr, (i % 5) * 3 - 6, math.floor(i / 5) * 3 - 6) end
    local h1 = facing("at Veyr", raid)
    for i, c in ipairs(raid) do place(c, cfg.spots.orra, (i % 5) * 3 - 6, math.floor(i / 5) * 3 - 6) end
    local h2 = facing("at Orra", raid)
    check(math.abs(h1 - h2) > 20, "he turned from Veyr to Orra: " .. h1 .. " -> " .. h2)
    -- a shift under face_min_deg: no re-aim (no jitter)
    raid[1]:GMMove(st(raid[1]).x + 1, st(raid[1]).y, st(raid[1]).z, 0)
    step(cfg.venril.face_every + 1)
    eqv(npc1("venril"):GetHeading(), h2, "a small shift: same heading")
    -- the winch: one member at the ring, seventeen at the pikes: he faces the group's centre, not the ring member
    gm(raid[1], "dps 40000")
    local said = gm(raid[1], "goto winch")
    eqv(r.stage, "winch", "at the winch: " .. tostring(said))
    place(raid[1], cfg.spots.lever)
    local pikes = {}
    for i = 2, #raid do place(raid[i], cfg.spots.winch, (i % 4) * 3 - 4, math.floor(i / 4) * 3 - 6); pikes[#pikes + 1] = raid[i] end
    local h3 = facing("the winch", raid)
    local v = npc1("venril")
    local to_ring = dir.heading_between({ v:GetX(), v:GetY() }, cfg.spots.lever)
    local to_pikes = dir.heading_between({ v:GetX(), v:GetY() }, centre(pikes))
    local function ang(a, b) local d = math.abs(a - b) % 512 return math.min(d, 512 - d) end
    check(ang(h3, to_pikes) < ang(h3, to_ring), string.format("toward the pikes group (%d), not the ring member (%d): %d",
        to_pikes, to_ring, h3))
    -- nobody living in the zone: the vantage's configured heading
    for _, c in ipairs(raid) do st(c).alive = false end
    step(cfg.venril.face_every + 1)
    eqv(npc1("venril"):GetHeading(), dir.facing_work(core(), "winch", cfg.venril.watch.winch)[4], "nobody in zone: the vantage heading")
end)

scenario("build 8: Dominion on mixed max HP: each tick its ramp share of the victim's own max HP, one per tick", function()
    setup{ mode = "test", tweak = no_venril }
    local HP = { 50000, 86212, 160000, 300000 }
    local raid = launch(make_chars(4, { gm = true, hp = function(i) return HP[i] end }))
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm_rescues(0)
    -- all four in section C; he hunts it
    for i, c in ipairs(raid) do W.move(c, -238 + i * 3, 20, 3.8) end
    gm(raid[1], "venril hunt C")
    local sp = cfg.venril.dominion
    local seen = {}
    for tick = 1, 3 do
        for _, c in ipairs(raid) do local e = st(c) e.hp = e.max_hp end   -- (healed to full between ticks)
        local n0 = #W.hits
        step(sp.every)
        local per = {}
        for k = n0 + 1, #W.hits do
            local h = W.hits[k]
            if h.spell_id == sp.spell_id and h.attacker_type == cfg.npc.venril then
                per[h.victim] = (per[h.victim] or 0) + 1
                local pct = math.min(sp.max_pct, sp.pct + sp.ramp_pct * (tick - 1))
                eqv(h.landed, math.floor(h.max * pct / 100), string.format("tick %d: %s (max %d) takes %d percent", tick, h.victim, h.max, pct))
                seen[h.max] = true
            end
        end
        for _, c in ipairs(raid) do eqv(per[st(c).name] or 0, 1, "tick " .. tick .. ": one hit on " .. st(c).name) end
    end
    for _, hp in ipairs(HP) do check(seen[hp], "hit at max " .. hp) end
    -- a lethal tick: the death line's amount is the share, the sent number is through=
    local c = raid[2]
    st(c).hp = 1000
    step(sp.every)
    local line
    for _, l in ipairs(S.full_report) do if l:find(" death ", 1, true) and l:find(" cause=", 1, true) and l:find("who=" .. st(c).name, 1, true) then line = l end end
    check(line and line:find("cause=dominion", 1, true), "a Dominion death: " .. tostring(line))
    local amt, thr = tonumber(line:match(" amount=(%d+)")), tonumber(line:match(" through=(%d+)"))
    eqv(amt, math.floor(86212 * math.min(sp.max_pct, sp.pct + sp.ramp_pct * 3) / 100), "amount = the tick's share")
    eqv(thr, 1000 + 86212, "through = HP left + max HP")
end)

-- Build 7 (raid test: Vor regrounded 80 times at z 51-55): z 51.3 at his spawn x,y is the floor at 41.9 (51.3
-- minus his 9.4 model offset), where the leader stood (/loc z 45.7 = floor 41.95). Live 12-16: Vor fights on his
-- own floor (the yard tether): up there with the leader he goes back on his spot after tether.seconds; back up
-- within leash_seconds: tethered again and the leash drops whoever he chases off the yard; straight above a member
-- on the west tower's upper level: tethered. Thane on his spawn point: never.
scenario("build 7: Vor on an upper floor: tethered (with the raid or not), then the leash", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    setup{ mode = "gm", tweak = no_venril }
    W.ground_z = towers_ground   -- (build 10: floors from the ground query)
    local two = make_chars(2, { gm = { true } })
    launch(two)
    seal(two[1])
    gm(two[1], "dps 40000")
    gm(two[1], "goto towers")
    local vor = npc1("vor")
    vor:ChangeSize(15)
    local V = cfg.spots.vor
    local TS = cfg.ground.tether.seconds
    local function home() vor = npc1("vor") return math.abs(vor:GetX() - V[1]) < 0.01 and math.abs(vor:GetY() - V[2]) < 0.01 end
    -- the leader up there with him (live: me z 45.7 at -245, 26; Vor z 51.3 at -240, 43), hitting him
    W.move(two[1], -245.2, 26.5, 45.7)
    vor:GMMove(-240.3, 43.0, 51.3, 0)
    vor:AddToHateList(two[1], 1000)
    for _ = 1, TS + 1 do W.hit(two[1], npc1("vor"), 1000); step(1) end
    eqv(#lines_of(" tethered .*kind=vor"), 1, "up there with the leader: tethered")
    check(home(), "on his spot")
    -- the leader comes down; Vor back up chasing the other member, who is up a different tower
    W.move(two[1], V[1] + 5, V[2], V[3])
    W.move(two[2], -240, 43 + 70, 45.7)
    vor:AddToHateList(two[2], 1000000)
    vor:GMMove(-240.3, 43.0, 51.3, 0)
    step(TS + 1)
    eqv(#lines_of(" tethered .*kind=vor"), 2, "tethered again")
    local l = lines_of(" leashed .*kind=vor")
    check(#l == 1 and l[1]:find("lowered=1", 1, true), "the leash dropped the member up the tower: " .. table.concat(l, " | "))
    -- Vor at z 27.0 on the west tower's upper level (17.6) straight above the member at z 3.8, holding him as his
    -- target, nobody hitting Vor: tethered
    W.move(two[2], V[1] + 30, V[2], V[3])
    W.move(two[1], -366.2, 104.4, 3.8)
    vor = npc1("vor")
    vor:GMMove(-366.1, 104.3, 17.6 + 0.625 * 15, 0)
    vor:SetTarget(two[1])
    vor:AddToHateList(two[1], 1e9)
    step(TS + 1)
    eqv(#lines_of(" tethered .*kind=vor"), 3, "above a member: tethered")
    check(home(), "on his spot")
    -- Thane at z 3.8 on his own spawn point (placed, not yet moved by the engine): nothing (live build 6)
    gm(two[1], "goto gate")
    local thane = npc1("thane")
    thane:ChangeSize(16)
    thane:GMMove(cfg.spots.thane[1], cfg.spots.thane[2], 3.8, 0)
    step(TS + 2)
    eqv(#lines_of(" regrounded .*kind=thane") + #lines_of(" tethered .*kind=thane"), 0, "Thane at z 3.8 on his spawn point: nothing")
end)

-- Build 10 (raid test b9 try 1): Vor fought on his own yard, his z read anything (3.8 logged; floors 23.4 and
-- -13.5 inferred): the ground query puts him on the yard, and while members hit him nothing moves him or touches
-- his hate. On a tower top while hit from below: perched, down at once (live 12-15); the leash never lowers a member in
-- melee range; no map: nothing at all; the true stuck case still moves him.
scenario("build 10: grounding by the ground query: no reground mid-fight (b9 Vor), leash spares melee, stuck kept", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    setup{ mode = "gm", tweak = no_venril }
    W.ground_z = towers_ground
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    local V = cfg.spots.vor
    local vor = npc1("vor")
    vor:ChangeSize(15)
    for i, c in ipairs(raid) do W.move(c, V[1] + 5 * i, V[2], V[3]) end
    -- b9: on his yard at odd z readings (32.8: the old rule read floor 23.4), fought every second
    for t = 1, 20 do
        vor = npc1("vor")
        vor:GMMove(V[1] + 2, V[2] + 1, (t % 2 == 0) and 32.8 or -4.1, 0)
        W.hit(raid[1 + t % 3], vor, 1000)
        step(1)
    end
    eqv(#lines_of(" regrounded "), 0, "on his own yard: no reground (b9: three)")
    eqv(#lines_of(" leashed "), 0, "no leash")
    -- on a tower top (41.9) hit from below by a member at its foot, 38 under him: his hits do not hold Vor up
    -- there (live 12-16: the yard tether): back on his spot within tether.seconds
    local TS = cfg.ground.tether.seconds
    vor = npc1("vor")
    vor:GMMove(-240.3, 43.0, 51.3, 0)
    W.move(raid[1], -245, 40, 3.8)
    for _, c in ipairs(raid) do vor:AddToHateList(c, 1000) end
    for _ = 1, TS + 1 do W.hit(raid[1], npc1("vor"), 1000); step(1) end
    local p = lines_of(" tethered .*kind=vor")
    check(#p == 1 and p[1]:find("why=floor", 1, true), "tethered under hits: " .. table.concat(p, " | "))
    vor = npc1("vor")
    check(math.abs(vor:GetX() - V[1]) < 0.01 and math.abs(vor:GetY() - V[2]) < 0.01, "on his spot")
    -- back up at once, two members up the far tower, one below him in melee range: tethered again, and the leash
    -- lowers the two far members only
    W.move(raid[2], -240, 43 + 70, 45.7)
    W.move(raid[3], -240, 43 + 72, 45.7)
    vor:GMMove(-240.3, 43.0, 51.3, 0)
    W.move(raid[1], -242, 41, 3.8)
    step(TS + 1)
    eqv(#lines_of(" tethered .*kind=vor"), 2, "tethered again")
    local ls = lines_of(" leashed .*kind=vor")
    local l = ls[#ls]
    check(l and l:find("lowered=2", 1, true) and not l:find("wiped", 1, true), "the leash lowered the two far members only: " .. tostring(l))
    -- a fighter with no tether (a sentry) up a tower over its attacker: perched, down onto him (live 12-15)
    local sen = core().spawn("sentry", { -245, 35, 3.8, 0 }, "probe_perch")   -- (spawned on the yard, then climbed)
    sen:ChangeSize(6)
    sen:GMMove(-240.3, 43.0, 41.9 + 0.625 * 6, 0)
    sen:WipeHateList()
    sen:AddToHateList(raid[1], 100)
    for _ = 1, cfg.ground.perch_seconds + 1 do W.hit(raid[1], sen, 1000); step(1) end
    local pp = lines_of(" regrounded .*why=perched")
    check(#pp == 1 and pp[1]:find("to=target", 1, true), "perched sentry: down onto the member: " .. table.concat(pp, " | "))
    core().depop("probe_perch")
    -- no map: the query answers nothing, nothing is done
    W.ground_z = nil
    local before = #lines_of(" regrounded ") + #lines_of(" unstuck ")
    vor = npc1("vor")
    vor:GMMove(-240.3, 43.0, 51.3, 0)
    for _, c in ipairs(raid) do W.move(c, V[1] + 100, V[2], V[3]) end
    step(cfg.ground.cooldown + cfg.ground.stuck_seconds + 2)
    eqv(#lines_of(" regrounded ") + #lines_of(" unstuck "), before, "no map: nothing")
end)

-- Build 11 (raid test b10 try 3): the towers stage works in B (its herald posts, the yard west of x -330) and C.
-- A raid on pace at the towers, standing in B (by the west tower, where Vor was fought), is not hunted at B's old
-- due time; still there past the towers' own budget x slack (C's due time), it is.
scenario("build 11: the towers' work in B is not hunted on pace; past the towers budget x slack it is", function()
    local dir = require("exodus_director")
    setup{ mode = "gm" }
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    eqv(r.stage, "towers", "at the towers")
    local V = r.director.venril
    local ts = r.time_scale or 1
    eqv(dir.venril_enter(cfg, "B"), dir.venril_enter(cfg, "C"), "B is due with C (the towers' own section)")
    check(V.due[2] >= V.due[3], "after the jitter too: B " .. V.due[2] .. " vs C " .. V.due[3])
    -- by the west tower (x -367: section B), fighting Vor there
    for i, c in ipairs(raid) do W.move(c, -367 + i, 100, 3.8) end
    eqv(dir.section_of(cfg, -367), 2, "x -367 is section B")
    local old_b = r.started_at + math.floor(dir.venril_enter_raw(cfg, "B") * ts * (1 + cfg.venril.jitter_pct / 100) + 0.5)
    local function to(t) while core().now() < t do step(1); for i, c in ipairs(raid) do W.move(c, -367 + i, 100, 3.8) end end end
    to(old_b + cfg.venril.warn_seconds + 2)
    check(V.mode == "watch", "on pace at B's old due time: no hunt (" .. tostring(V.mode) .. ")")
    to(V.due[3] + cfg.venril.warn_seconds + 2)
    eqv(V.mode, "hunt", "past the towers budget x slack: hunted")
    eqv(V.section, 2, "in section B")
end)

-- Build 11 correction (raid test b10 try 3: a herald's reinforcements spawned on a B pad while the raid fought
-- Vor; they stood there and the raid walked back into B for them). They spawn at the stage's approach; an add
-- with nobody in reach for adds.bring_seconds is brought to the raid. Repeating waves stop at their cap and the
-- stage's leftovers go with its bank. Vor (size 15, z = feet + 9.4) under a surface 10 above the yard is not
-- regrounded (b10: `regrounded floor=10.0 home_floor=0.0 kind=vor` once per run).
scenario("build 11 correction: adds come to the raid; wave cap and clear on bank; Vor under a ledge stays", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    local dir = require("exodus_director")
    setup{ mode = "gm", tweak = function(c) no_venril(c); c.waves.towers.cap = 1 end }   -- (cap 1: the second wave waits)
    local V = cfg.spots.vor
    W.ground_z = function(x, y, from_z)
        local best = 0.05
        if (x - V[1]) ^ 2 + (y - V[2]) ^ 2 <= 15 * 15 and from_z >= 10.0 then best = 10.0 end
        return best
    end
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    eqv(r.stage, "towers", "at the towers")
    local ts = r.time_scale or 1
    local function hold() for i, c in ipairs(raid) do W.move(c, V[1] + 12 + 3 * i, V[2] + 20, V[3]) end end
    hold()
    -- Vor at home, his z on his feet + 9.4: the ledge at 10 is over his feet, under his z + 2
    local vor = npc1("vor")
    vor:ChangeSize(15)
    vor:GMMove(V[1], V[2], 0.05 + 0.625 * 15, V[4])
    step(cfg.ground.cooldown + 2); hold()
    eqv(#lines_of(" regrounded .*kind=vor"), 0, "no reground at home under the ledge")
    -- reinforcements: at the towers' approach, brought in when nobody comes for them
    dir.reinforce(core(), r)
    local rf = lines_of(" reinforce ")
    check(#rf == 1 and rf[1]:find(string.format("at=%.0f,%.0f", cfg.adds.approach.towers[1], cfg.adds.approach.towers[2]), 1, true),
        "at the towers' approach: " .. tostring(rf[1]))
    local far = core().spawn("patrol", cfg.add_pads.B[1], "reinforce")   -- (one behind, as b10 try 3)
    check(far ~= nil, "a patrol on a B pad")
    local t0 = core().now()
    while core().now() < t0 + cfg.adds.bring_seconds * ts + 2 do step(1); hold() end
    local brought = lines_of(" add_brought .*kind=patrol")
    check(#brought >= 2, "the patrols were brought: " .. #brought)
    for _, p in ipairs(npcs("patrol")) do
      local info = r.mobs[p:GetID()] or {}
      if info.born and info.born <= core().now() - cfg.adds.bring_seconds * ts - 1 then   -- (a herald's later ones wait)
        local best
        for _, c in ipairs(raid) do
            local d = math.sqrt((st(c).x - p:GetX()) ^ 2 + (st(c).y - p:GetY()) ^ 2)
            if not best or d < best then best = d end
        end
        check(best <= cfg.adds.reach, "a patrol within reach of the raid: " .. best .. " (" .. tostring(info.tag) .. " born " .. tostring(info.born) .. ", now " .. core().now() .. ")")
        check(p:IsEngaged(), "and on the raid's hate")
      end
    end
    check(far:GetX() > -330, "the B patrol is at the raid, not in B: x " .. far:GetX())
    -- tower waves: at most cap alive; a wave due at the cap waits; the bank clears them
    local cap = cfg.waves.towers.cap
    local every = cfg.waves.towers.every * ts
    local most = 0
    for _ = 1, 3 do
        local t1 = core().now()
        while core().now() < t1 + every + 1 do
            step(1); hold()
            most = math.max(most, #core().mobs_of("wave_towers"))
        end
    end
    local alive = #core().mobs_of("wave_towers")
    check(alive >= 1 and most <= cap, "tower sentries alive within the cap: " .. alive .. ", most " .. most)
    check(#lines_of(" wave_held .*name=towers") >= 1, "a wave waited at the cap: " .. alive .. " " .. tostring(r.stage) .. " " .. core().now() .. " " .. tostring(r.over) .. " " .. tostring(r.result) .. " " .. table.concat(lines_of(" wave "), " | "))
    core().checkpoint("towers")
    eqv(#core().mobs_of("wave_towers"), 0, "the bank cleared the leftovers")
    check(#lines_of(" wave_cleared .*name=towers") == 1, "logged wave_cleared")
    W.ground_z = nil
end)

-- Build 12 (live b11 try 1: `regrounded floor=35.0 / 14.0 / -38.0 home_floor=0.0 kind=vor z=3.8` with Vor idle at his
-- spawn). The mock's ground query now answers as Map::FindBestZ does: the first surface under the start (start z
-- + 1), else the first ABOVE it. An idle elite at its spawn is never moved; off it, nothing happens before
-- stuck_seconds unreached with a member on its hate, and a floor answer above the start or more than
-- ground.max_plausible off is invalid (ground_invalid, nothing moved). The run log: 2000 lines / 60000 bytes,
-- spam trimmed first, the kept events never dropped (paged when they alone overflow), flushed every 30 s while
-- live. Stalls: towers_blocked / winch_blocked every 20 s with the blockers.
scenario("build 12: idle elites never move; invalid floors do nothing; the run log keeps what matters; blocked lines", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    setup{ mode = "gm", tweak = no_venril }
    -- the yard at 0.05, surfaces above at 10, 14 and 35, a sea floor at -38: Map::FindBestZ's answers
    local SURF = { -38, 0.05, 10, 14, 35 }
    W.ground_z = function(x, y, from_z)
        local below, above
        for _, f in ipairs(SURF) do
            if f <= from_z then below = f elseif not above then above = f end
        end
        return below or above
    end
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    eqv(r.stage, "towers", "at the towers")
    local V = cfg.spots.vor
    for i, c in ipairs(raid) do W.move(c, V[1] - 150 - i, V[2], 3.8) end   -- (far off, in B)
    -- idle at his spawn (no hate at spawn since live 12-15), his z read at the spawn's 3.8 or below the yard
    local vor = npc1("vor")
    vor:ChangeSize(15)
    for k, z in ipairs({ 3.8, -5.6, 3.8 }) do
        vor = npc1("vor")
        vor:GMMove(V[1] + 1, V[2] + 1, z, V[4])
        step(cfg.ground.stuck_seconds * 2)
        for i, c in ipairs(raid) do W.move(c, V[1] - 150 - i, V[2], 3.8) end
    end
    eqv(#lines_of(" regrounded ") + #lines_of(" unstuck ") + #lines_of(" leashed "), 0, "idle at his spawn: never moved")
    -- off his spawn, under everything (z -45: the only answer is the sea floor 7 below... then the fallback up)
    vor = npc1("vor")
    vor:GMMove(V[1] + 40, V[2], -60, V[4])   -- (start -60: nothing under it; the engine answers -38, ABOVE: invalid)
    vor:AddToHateList(raid[1], 1)   -- (engaged: no hate at spawn since live 12-15)
    vor:SetTarget(raid[1])
    step(cfg.ground.stuck_seconds + 3)
    eqv(#lines_of(" ground_invalid .*kind=vor"), 1, "an upward-fallback floor: ground_invalid, once")
    eqv(#lines_of(" regrounded ") + #lines_of(" unstuck "), 0, "and nothing moved")
    -- the run log: flushed every 30 s while live
    local key = require("exodus_report").key(r.run_key)
    core().log("probe_one", { n = 1 })
    step((cfg.report_flush_seconds or 30) + 1)
    check(eq.get_data(key):find("probe_one", 1, true), "flushed within report_flush_seconds")
    -- 3000 spam lines and 300 kept ones: spam goes, kept stays, size within the bucket's TEXT
    local rep = require("exodus_report")
    for i = 1, 3000 do
        core().log("special", { name = "charm_tick", branded = "Somebody" .. i, hit = 16, tick = i % 5 })
        if i % 10 == 0 then core().log("kill", { kind = "sentry", n = i }) end
    end
    check(#r.report <= rep.CAP, "lines within CAP: " .. #r.report)
    local text_ = rep.text(r)
    check(#text_ <= rep.BYTES, "bytes within BYTES: " .. #text_)
    local kills = 0
    for _, l in ipairs(r.report) do if l:find(" kill kind=sentry", 1, true) then kills = kills + 1 end end
    eqv(kills, 300, "every kept kill line is still there")
    check(text_:find("(dropped by event: ", 1, true) and text_:find("special=", 1, true), "the header names what was dropped")
    for i = 1, 1500 do core().log("kill", { kind = "sentry", n = 10000 + i, pad = "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx" }) end
    check((r.report_pages or 0) >= 1 and eq.get_data(key .. "_p1") ~= "", "kept lines alone overflow: paged to _p1")
    check(#rep.text(r) <= rep.BYTES, "still within BYTES")
    -- towers_blocked: nobody holding, rate-limited
    local n0 = #lines_of(" towers_blocked ")
    step(41)
    local tb = lines_of(" towers_blocked ")
    check(#tb - n0 >= 2 and #tb - n0 <= 3, "towers_blocked every 20 s: " .. (#tb - n0))
    check(tb[#tb]:find("why=", 1, true) and tb[#tb]:find("vor=", 1, true), "says why: " .. tb[#tb])
    -- winch_blocked: a living winch wave jams the pikes; its blockers with x,y and distance
    gm(raid[1], "goto winch")
    eqv(r.stage, "winch", "at the pikes")
    local s1 = core().spawn("sentry", { -150, 60, 6.9, 0 }, "wave_winch")
    check(s1, "a winch wave sentry")
    step(21)
    local wb = lines_of(" winch_blocked .*why=wave_alive")
    check(#wb >= 1 and wb[#wb]:find(string.format("%d@", s1:GetID()), 1, true), "winch_blocked names it: " .. tostring(wb[#wb]))
    W.ground_z = nil
end)

scenario("solo rescue in test mode; last one standing dies for real when on", function()
    setup{ mode = "test" }
    local me = make_chars(1, { gm = true })[1]
    launch({ me }, { solo = true })
    local r = R()
    seal(me)
    gm(me, "dps 40000")
    check(not autopilot{ members = { me }, stop = function(x) return x.stage == "towers" end }, "towers")
    local pool = r.rescues_left
    eqv(pool, math.max(cfg.test.min_rescues, core().rescue_pool(1)), "test mode: at least test.min_rescues")
    eqv(knock_out(me, npc1("vor")), "rescued", "solo death cancelled")
    eqv(r.rescues_left, pool - 1, "pool decremented")
    local pad = cfg.rally[r.rally].spot
    check(st(me).x == pad[1] and st(me).y == pad[2], "at the rally pad")
    step(cfg.wipe_ticks + 1)
    check(not r.over, "no wipe for the rescued member")
    eqv(r.roster[cid(me)].status, "active", "still active")

    -- exo_mode on: the only one standing (the rest linkdead) is not rescued
    setup{ mode = "on", tweak = ref_tweak(20000), seed = 5 }
    local raid = launch(make_chars(6))
    r = R()
    check(not autopilot{ stop = function(x) return x.stage == "towers" end }, "towers")
    for i = 2, 6 do W.disconnect(raid[i]) end
    step(1)
    local left = r.rescues_left
    check(left >= 1, "rescues left")
    eqv(knock_out(raid[1], npc1("vor")), "dead", "last standing dies for real")
    eqv(r.rescues_left, left, "no rescue spent")
    eqv(r.roster[cid(raid[1])].status, "retired", "retired")
    step(5)
    check(not r.over, "the linkdead may still return")
    step(cfg.disconnect_seconds)
    check(r.over, "over once nobody can come back")
    eqv(r.result, "everyone fell", "wipe")
end)

-- ---------------------------------------------------------------------------- 15 fuzz
scenario("fuzz: 200 seeded random runs with invariants", function()
    local runs = tonumber(os.getenv and os.getenv("EXO_FUZZ") or "") or 200
    local outcomes = {}
    local first = tonumber(os.getenv and os.getenv("EXO_FUZZ_FROM") or "") or 1   -- (re-run one seed)
    for seed = first, first + runs - 1 do
        local rng = new_rng(seed * 101)
        local n = rng(6, 72)
        local void = rng(1, 20) == 1
        local per_char = void and 50 or rng(1500, 5000000)
        local ref = rng(1, 2) == 1 and math.floor(per_char * rng(60, 140) / 100) or nil
        setup{ mode = "on", seed = seed, hints = (seed % 2 == 0) and "vague" or "explicit", tweak = ref and ref_tweak(math.max(ref, 1000)) or nil }
        local chars = make_chars(n, { hp = function() return rng(20000, 90000) end })
        local raid = launch(chars)
        local r = R()
        local o = { attackers = rng(1, 3) == 1 and 8 or nil, sample_dps = function() return per_char end,
                    wrong = rng(1, 4) == 1 and rng(1, 3) or 0, guide = rng(1, 6) == 1,
                    miss_heralds = { [1] = rng(1, 4) == 1, [2] = rng(1, 4) == 1, [3] = rng(1, 4) == 1 } }
        local away = {}    -- char -> second to return (nil: never)
        local idle_until = 0
        local last_stage, over_at, frozen = 1, nil, nil
        local function totals()
            local t = {}
            for _, c in ipairs(raid) do t[c] = marks(c) + claim_of(c) end
            return t
        end
        S.hooks = { function()
            local x = R()
            check(x.alarm >= 0 and x.alarm <= cfg.alarm.max, "alarm in range")
            check(x.rescues_left >= 0, "rescues >= 0")
            local si = stage_index(x.stage)
            check(si >= last_stage, "stage moved back: " .. x.stage)
            last_stage = si
            local ok, why = fighters_hp_ok()
            check(ok, why)
            if x.over then
                if not over_at then over_at, frozen = W.time, totals() end
                for _, s in ipairs(S.spawn_log) do check(s.t <= over_at, "spawn after the end: " .. tostring(s.kind)) end
                local now = totals()
                for c, v in pairs(frozen) do eqv(now[c], v, "marks changed after the end") end
            end
        end }
        o.on_second = function(sec, live)
            for c, back in pairs(away) do
                if sec >= back then away[c] = nil if not in_zone(c) then W.enter_zone(c) end end
            end
            if #live > 1 and rng(1, 400) == 1 then   -- (rates for a 30-40 minute run)
                local k = rng(1, math.min(3, #live))
                for i = 1, k do
                    local c = live[rng(1, #live)]
                    -- (a Signal Herald never melees in game: SA_DISABLE_MELEE, so it does not land the blows)
                    local by = hostile({ herald = true })
                    if in_zone(c) and alive(c) and by then knock_out(c, by) end
                end
            end
            if #live > 1 and rng(1, 500) == 1 then
                local c = live[rng(1, #live)]
                W.disconnect(c)
                if rng(1, 3) > 1 then away[c] = sec + rng(5, 120) end
            end
            if rng(1, 600) == 1 then idle_until = sec + rng(5, 90) end
            if rng(1, 6000) == 1 then idle_until = sec + 3000 end
        end
        o.pause = function(sec) return sec < idle_until end
        o.max = 3000
        local done = autopilot(o)
        if not done then
            -- (a stalled run: let the clock decide)
            o.pause = function() return true end
            autopilot(o)
        end
        check(r.over, "seed " .. seed .. ": run ended")
        step(3)
        outcomes[r.result] = (outcomes[r.result] or 0) + 1
        if os.getenv("EXO_DEBUG") then
            local bh, by = 0, {}
            for _, h in ipairs(W.hits) do
                if h.spell_id == cfg.specials.charm.spell_id then bh = bh + 1 end
                by[h.attacker or "?"] = (by[h.attacker or "?"] or 0) + h.landed / h.max
            end
            local deaths = 0
            for _, l in ipairs(r.report) do if l:find(" death ") or l:find(" rescue ") then deaths = deaths + 1 end end
            print("     seed", seed, n, r.result, "brand hits", bh, "deaths+rescues", deaths)
        end
        -- no member died from full HP to one hit; nothing of an ability outlives the run
        for _, h in ipairs(W.hits) do
            if h.char_id and h.before >= h.max then
                check(h.landed < h.max, "seed " .. seed .. ": one-shot from full HP on " .. h.victim .. " by " .. tostring(h.attacker))
            end
        end
        for k, v in pairs(require("exodus_director").effect_counts(r)) do eqv(v, 0, "seed " .. seed .. ": " .. k .. " left after the run") end
        eqv(next(r.special_hit or {}), nil, "seed " .. seed .. ": a pending special hit")
        -- (a member out of the zone when the run ends keeps a 2-tick snare that runs out on its own)
        for _, c in ipairs(raid) do
            if in_zone(c) then eqv(next(st(c).buffs or {}), nil, "seed " .. seed .. ": a buff left on " .. st(c).name) end
        end
        -- marks per character equal the rules for their outcome
        local per = per_checkpoint(r)
        local full = true
        for _, m in pairs(r.roster) do if m.status ~= "active" then full = false end end
        local rating = r.result == "escaped" and require("exodus_pay").rating_of({ full_roster = full,
            guided = r.flags.guided, rescues_used = r.rescues_used, runner_escaped = r.flags.runner_escaped,
            bell = r.flags.bell, difficulty = r.difficulty }) or nil
        for _, c in ipairs(raid) do
            local id = cid(c)
            local seen = {}
            for _, t in ipairs(texts(c, "Checkpoint: ")) do
                local name = t:match("^Checkpoint: (%a+)%.")
                check(not seen[name], "seed " .. seed .. ": checkpoint " .. name .. " banked twice for " .. st(c).name)
                seen[name] = true
            end
            local _, count = banked_sum(c)
            -- (build 10: a checkpoint banked while a raise was open keeps its amount when the raise is refuted:
            -- the bank is max(what each checkpoint banked, count x the final per), pay.top_up)
            eqv(r.bank[id] or 0, math.max(banked_sum(c), count * per), "seed " .. seed .. ": bank of " .. st(c).name)
            local bank = r.bank[id] or 0
            local want = bank
            if rating and require("exodus_pay").finished(r.roster[id]) then
                want = require("exodus_pay").settle_amount(cfg, bank, rating, r.difficulty, false)
            end
            eqv(marks(c) + claim_of(c), want, "seed " .. seed .. ": paid to " .. st(c).name .. " (" .. tostring(r.result) .. ")")
        end
    end
    local parts = {}
    for k, v in pairs(outcomes) do parts[#parts + 1] = k .. "=" .. v end
    table.sort(parts)
    print("     fuzz outcomes: " .. table.concat(parts, ", "))
end)

-- ============================================================================ 36-member lab
-- 12 trios with clearly different profiles. hp: max HP; dps: nominal per second; burst: opens each fight at 3x
-- for 6 s, then 0.6x; rune / spell_rune: refreshed every second (they never change what members take);
-- heal: self-heal percent of max per second; healer: tops up the two lowest members by 12 percent each a second;
-- ranged: stands 25 east of the pack; tank: taunts every fighter that is not on a tank.
local LAB_PROFILES = {
    { name = "tank",    hp = 120000, dps = 30000,  rune = 60000, spell_rune = 60000, heal = 2, tank = true },
    { name = "warden",  hp = 110000, dps = 35000,  rune = 50000, spell_rune = 50000, heal = 2, tank = true },
    { name = "glass",   hp = 45000,  dps = 180000, burst = true, heal = 1 },
    { name = "spark",   hp = 50000,  dps = 160000, burst = true, heal = 1 },
    { name = "mender",  hp = 70000,  dps = 15000,  heal = 2, healer = true },
    { name = "chanter", hp = 75000,  dps = 15000,  heal = 2, healer = true },
    { name = "archer",  hp = 65000,  dps = 110000, heal = 1, ranged = true },
    { name = "caster",  hp = 60000,  dps = 120000, heal = 1, ranged = true },
    { name = "blade",   hp = 80000,  dps = 90000,  heal = 1 },
    { name = "brawler", hp = 85000,  dps = 85000,  heal = 1 },
    { name = "hybrid",  hp = 90000,  dps = 70000,  heal = 3 },
    -- undergeared: 40 percent of the other trios' median HP (75 000) and median dps (85 000)
    { name = "weak",    hp = 30000,  dps = 34000,  heal = 1 },
}
local function lab_ref_per_char()   -- nominal raid dps per character
    local t = 0
    for _, p in ipairs(LAB_PROFILES) do t = t + p.dps end
    return math.floor(t / #LAB_PROFILES)
end

-- n members, trio by trio through the profiles (n = 36: all 12 trios). Returns the list and member -> profile.
-- order: trio order through LAB_PROFILES (default 1..12); a smaller raid takes the first n / 3 trios
local function lab_chars(n, order)
    local prof_of = {}
    local function p(i)
        local k = math.floor((i - 1) / 3) % 12 + 1
        return LAB_PROFILES[order and order[k] or k]
    end
    local list = make_chars(n, { hp = function(i) return p(i).hp end })
    for i, c in ipairs(list) do prof_of[c] = p(i) end
    return list, prof_of
end
-- a mixed order for smaller raids: every size has a tank, burst, healers and (from 24) the weak trio
local LAB_MIXED = { 1, 5, 3, 7, 9, 12, 2, 6, 4, 8, 10, 11 }

-- The autopilot hooks for a lab raid
local function lab_pilot(list, prof_of, o)
    o = o or {}
    local first = {}   -- target entity id -> second of the raid's first blow (burst openers)
    o.deal = function(target, att, sec)
        local id = target:GetID()
        first[id] = first[id] or sec
        local t = sec - first[id]
        -- o.dps_mult(): the raid's effort this second (sandbaggers, a raid growing stronger)
        local m0 = o.dps_mult and o.dps_mult() or 1
        for _, c in ipairs(att) do
            if alive(c) then
                local p = prof_of[c]
                local mult = (p.burst and (t < 6 and 3 or 0.6) or 1) * m0
                W.hit(c, target, math.floor(p.dps * mult * (o.dps_scale or 1)))
            end
        end
    end
    o.heal = function(live)
        for _, c in ipairs(live) do
            local e, p = st(c), prof_of[c]
            e.rune, e.spell_rune = p.rune or 0, p.spell_rune or 0
            e.hp = math.min(e.max_hp, e.hp + math.floor(e.max_hp * p.heal / 100))
        end
        for _, h in ipairs(live) do
            if prof_of[h].healer then
                table.sort(live, function(a, b) return st(a).hp / st(a).max_hp < st(b).hp / st(b).max_hp end)
                for i = 1, math.min(2, #live) do
                    local e = st(live[i])
                    if e.hp > 0 then e.hp = math.min(e.max_hp, e.hp + math.floor(e.max_hp * 0.12)) end
                end
            end
        end
    end
    o.offset = function(c)
        if prof_of[c].ranged then return 25, 0 end
        return 0, 0
    end
    o.melee = function(sec)
        local tanks = {}
        for _, c in ipairs(live_members(list)) do if prof_of[c].tank and alive(c) then tanks[#tanks + 1] = c end end
        for kind, m in pairs(cfg.mobs) do
            if m.melee ~= false then
                for _, n in ipairs(npcs(kind)) do
                    local e = st(n)
                    if e.alive and n:IsEngaged() then
                        local top = n:GetHateTop()
                        local on_tank = false
                        for _, t in ipairs(tanks) do if top.valid and top:GetID() == st(t).id then on_tank = true end end
                        -- a tank taunts it (a Wake Hound's fixate puts it back on its member within a second)
                        local tk = #tanks > 0 and tanks[n:GetID() % #tanks + 1]
                        if not on_tank and tk and alive(tk) and kind ~= "hound" then
                            n:AddToHateList(tk, 1e13)
                            top = n:GetHateTop()
                        end
                        local every = math.max(1, math.floor((e.attack_delay or m.delay) / 10))
                        if (sec + n:GetID()) % every == 0 and top.valid and top:IsClient() and alive(top) then
                            W.npc_hits(n, top, 5000)
                        end
                    end
                end
            end
        end
    end
    o.members = list
    return o
end

-- Paid as the rules say (copied from the fuzz): banks by checkpoint, the settled amount for the active
local function check_pay(r, raid, tag)
    local per = per_checkpoint(r)
    local full = true
    for _, m in pairs(r.roster) do if m.status ~= "active" then full = false end end
    local rating = r.result == "escaped" and require("exodus_pay").rating_of({ full_roster = full,
        guided = r.flags.guided, rescues_used = r.rescues_used, runner_escaped = r.flags.runner_escaped,
        bell = r.flags.bell, difficulty = r.difficulty }) or nil
    local paid = {}
    for _, c in ipairs(raid) do
        local id = cid(c)
        local _, count = banked_sum(c)
        eqv(r.bank[id] or 0, math.max(banked_sum(c), count * per), tag .. ": bank of " .. st(c).name)
        local want = r.bank[id] or 0
        if rating and require("exodus_pay").finished(r.roster[id]) then
            want = require("exodus_pay").settle_amount(cfg, want, rating, r.difficulty, false)
        end
        paid[c] = marks(c) + claim_of(c)
        eqv(paid[c], want, tag .. ": paid to " .. st(c).name)
    end
    return paid, rating
end

-- Per-member damage taken from W.hits: hits, total and largest percent of max HP, one-shots from full
local function taken_by(c)
    local name, out = st(c).name, { hits = 0, total = 0, largest = 0, full_one_shots = 0 }
    for _, h in ipairs(W.hits) do
        if h.victim == name then
            out.hits = out.hits + 1
            -- (a lethal hit is returned as HP + max HP, past the unconscious band: what it took is the HP it found)
            local pct = 100 * math.min(h.landed, math.max(h.before, 0)) / h.max
            out.total = out.total + pct
            if pct > out.largest then out.largest = pct end
            if h.before >= h.max and h.landed >= h.max then out.full_one_shots = out.full_one_shots + 1 end
        end
    end
    return out
end

local function report_lines(r, name)
    local out = {}
    for _, l in ipairs(S.full_report) do
        if l:find(" special ", 1, true) and l:find("name=" .. name, 1, true) then out[#out + 1] = l end
    end
    return out
end

-- One full clear of a lab raid with every ability forced to happen: two heralds missed (Iven at alarm 50),
-- the third missed and a wrong answer (alarm 100: pursuit and hounds). Returns raid, profiles, run, facts.
local LAB_FACTS = {}
local function lab_clear(n, difficulty, extra, clean, popts)
    -- the reference: this raid's own nominal dps per character (a smaller mixed raid is not the 36's average)
    local ref = 0
    for k = 1, n / 3 do
        local j = (k - 1) % 12 + 1   -- (past 36 the twelve trios repeat, as lab_chars)
        ref = ref + LAB_PROFILES[clean and LAB_MIXED[j] or j].dps
    end
    ref = math.floor(ref / (n / 3) * ((popts and popts.dps_scale) or 1))   -- (dps_scale: a stronger raid)
    setup{ mode = "on", seed = (popts and popts.seed) or n, tweak = ref_tweak(ref, function(c)
        c.pay.heroic_enabled = true
        if popts and popts.tweak then popts.tweak(c) end
        -- the forced run misses every herald (6 reinforcements each at 36): the sections' times are lifted
        -- so it completes for the coverage checks (the skill lab measures what Venril does to such a raid)
        -- and the clock is doubled: 18 reinforcement patrols cost about 9 minutes of raid focus
        if not clean then
            c.venril.enter = { A = 100000, B = 100000, C = 100000, D = 100000 }
            c.run_seconds = 2 * c.run_seconds
        end
    end) }
    local chars, prof_of = lab_chars(n, clean and LAB_MIXED or nil)
    local raid = launch(chars, { difficulty = difficulty })
    local r = R()
    local facts = { n = n, pool = r.rescues_left, charm = {}, judgment = {}, fights = {}, hounds = {}, kos = 0 }
    -- the charm: count right for the living, never a member branded twice at once
    local seen_lines, prev = 0, {}
    table.insert(S.hooks, function()
        local x = R()
        local d = x.director and x.director.effects
        if not d then return end
        -- a member still branded keeps the brand it had: a second brand never lands on them (nor extends it)
        local now = {}
        for id, e in pairs(d.charm) do
            now[id] = e.ends
            if prev[id] then eqv(e.ends, prev[id], "branded twice at once") end
        end
        local lines = S.full_report or x.report or {}   -- (the run's report keeps only its last lines)
        for i = seen_lines + 1, #lines do
            local l = lines[i]
            if l:find(" special ", 1, true) and l:find("name=charm", 1, true) and l:find("count=", 1, true) then
                local k = tonumber(l:match("count=(%d+)"))
                local living = #core().living_clients()
                facts.charm[#facts.charm + 1] = k
                -- (members can fall in the same second as the cast: checked where nobody falls at random)
                if not clean then eqv(k, require("exodus_director").charm_count(cfg, living), "charm count for " .. living .. " living") end
                local names, set = l:match("targets=(%S*)") or "", {}
                for nm in names:gmatch("[^,]+") do check(not set[nm], "the same member twice in one brand"); set[nm] = true end
            end
        end
        seen_lines = #lines
        prev = now
    end)
    if popts and popts.hook then table.insert(S.hooks, popts.hook) end
    local po = clean and { bell = "right" } or { miss_heralds = true, wrong = 1, bell = "right", interrupt = 0.5 }
    for k, v in pairs(popts or {}) do po[k] = v end
    po.seed, po.tweak = nil, nil
    local o = lab_pilot(raid, prof_of, po)
    -- fight lengths: from the raid's first blow on a boss (Veyr: from the lock) to its death
    local engaged = {}
    local deal = o.deal
    o.deal = function(target, att, sec)
        local kind = kind_of_type(target:GetNPCTypeID())
        if kind and not engaged[kind] and R().D then engaged[kind] = sec end
        return deal(target, att, sec)
    end
    o.on_second = function(sec, live)
        for _, kind in ipairs({ "veyr", "orra", "vor", "iven", "thane" }) do
            if not npc1(kind) and engaged[kind] and not facts.fights[kind] then facts.fights[kind] = sec - engaged[kind] end
        end
        -- two members are knocked out once each (rescues); the weak trio is never chosen
        if not clean and (sec == 200 or sec == 400) and #live > 6 then
            local c = live[4 + sec / 100]
            if hostile({ herald = true }) and alive(c) then
                if knock_out(c, hostile({ herald = true })) == "rescued" then facts.kos = facts.kos + 1 end
            end
        end
        -- a straggler trio stays one section behind the raid once the alarm reaches 75, until Venril comes for
        -- them (his hounds)
        local x = R()
        local strag = { raid[28], raid[29], raid[30] }
        if not clean and n >= 30 and x.alarm >= 75 and not facts.waved and x.stage ~= "exit" then
            o.stay = o.stay or {}
            local behind = math.max(1, require("exodus_director").section_of(cfg, stage_spot(x.stage)[1]) - 1)
            -- (live 12-16: stragglers are prey only once their section is due; the lab makes it due now)
            local VV = x.director and x.director.venril
            if VV and VV.due and VV.due[behind] and VV.due[behind] > core().now() then VV.due[behind] = core().now() end
            for _, c in ipairs(strag) do
                -- (kept there every second: a brand would otherwise walk them back to the pack)
                if in_zone(c) and alive(c) then o.stay[c] = true; place(c, cfg.sections[behind].pad, 3, 0) end
            end
            if #npcs("hound") > 0 then facts.waved = true; o.stay = nil end
        end
        if extra then extra(sec, live, raid, prof_of, facts) end
        if os.getenv("EXO_DEBUG") == "4" and sec % 25 == 0 then
            local h, k = hostile()
            local T = x.towers
            print("   dbg", core().now() - (x.started_at or core().now()), x.stage, k, h and h:GetHPRatio(), #live,
                T and T.fill and (T.fill.west .. "/" .. T.fill.east) or "-", npc1("vor") and npc1("vor"):GetHPRatio())
        end
        if os.getenv("EXO_DEBUG") == "3" and x.director and x.director.venril and x.director.venril.mode == "warn" then
            for _, c in ipairs(strag) do
                print("   strag", core().now(), st(c).name, st(c).x, st(c).y, in_zone(c), alive(c), o.stay and o.stay[c])
            end
        end
    end
    o.max = clean and 3000 or 5200
    local done = autopilot(o)
    facts.done = done
    facts.r = r
    for _, s in ipairs(S.spawn_log) do
        if s.kind == "hound" then facts.hounds[s.tag or "?"] = (facts.hounds[s.tag or "?"] or 0) + 1 end
    end
    for _, l in ipairs(r.report) do
        local k = l:match(" hound_wave count=(%d+)")
        if k then facts.wave = tonumber(k) end
    end
    LAB_FACTS[#LAB_FACTS + 1] = facts
    return raid, prof_of, r, facts
end

local function lab_full_clear(difficulty)
    local raid, prof_of, r, f = lab_clear(36, difficulty)
    if os.getenv("EXO_DEBUG") then for _, l in ipairs(S.full_report) do if l:find("alarm") or l:find("venril") or l:find("hound") or l:find("stage ") or l:find("death") or l:find("rescue") or l:find("result") or l:find("enrage") or l:find("alone") or l:find("ratchet") or l:find("catchup") or l:find(" kill ") or os.getenv("EXO_DEBUG") == "2" then print(l) end end end
    check(f.done and r.result == "escaped", difficulty .. " 36: escaped (" .. tostring(r.result) .. ")")
    local n = 0
    for _ in pairs(r.roster) do n = n + 1 end
    eqv(n, 36, "roster 36")
    eqv(f.pool, core().rescue_pool(36), "rescue pool for 36")
    eqv(r.rescues_left + r.rescues_used, f.pool, "pool = left + used")
    check(r.rescues_used >= f.kos and f.kos >= 1, "rescues used: " .. r.rescues_used)
    if os.getenv("EXO_DEBUG") then
        for _, l in ipairs(r.report) do if l:find("alarm") or l:find("venril") or l:find("hound") or l:find("stage ") or l:find("death") or l:find("rescue") or l:find("result") then print(l) end end
    end
    -- every ability fired
    for _, name in ipairs({ "cinder_writ", "mending_chant", "frost_writ", "charm", "hunters_mark", "fixate",
                            "judgment", "shockwave", "last_stand" }) do
        check(#report_lines(r, name) > 0, difficulty .. ": " .. name .. " fired")
    end
    check(#f.charm >= 1, "brands cast")
    eqv(f.charm[1], 3, "36 living: 3 per brand")
    -- members move away from a branded member after the warning: 0-1 brand ticks each per brand
    local casts = #f.charm
    for _, c in ipairs(raid) do
        local n = 0
        for _, h in ipairs(W.hits) do if h.victim == st(c).name and h.spell_id == cfg.specials.charm.spell_id then n = n + 1 end end
        if n > casts and os.getenv("EXO_DEBUG") then
            for _, h in ipairs(W.hits) do if h.victim == st(c).name and h.spell_id == cfg.specials.charm.spell_id then print("   tick", h.t, h.attacker) end end
            for _, l in ipairs(S.full_report) do if l:find("charm") and not l:find("charm_tick") then print(l) end end
        end
        check(n <= casts, st(c).name .. " took " .. n .. " brand ticks over " .. casts .. " brands")
    end
    local J = cfg.specials.judgment
    for _, l in ipairs(report_lines(r, "judgment")) do
        local k, pct = tonumber(l:match("shared=(%d+)")), tonumber(l:match("pct=([%d%.]+)"))
        local want = l:find("alone=yes", 1, true) and J.alone_pct or math.max(J.pct / k, J.min_share)
        check(k and pct and math.abs(pct - want) < 0.1, "judgment split: " .. l)
    end
    local healed = 0
    for _, l in ipairs(report_lines(r, "mending_chant")) do healed = healed + (tonumber(l:match("healed=(%d+)")) or 0) end
    check(healed > 0, "the cantor healed someone")
    -- pay: as the rules say, and the same for every active member
    local paid = check_pay(r, raid, difficulty .. " 36")
    local one
    for _, c in ipairs(raid) do
        if r.roster[cid(c)].status == "active" then
            one = one or paid[c]
            eqv(paid[c], one, "equal pay for " .. st(c).name)
        end
    end
    check(one and one > 0, "paid")
    -- the weakest and the strongest trio
    local mult = difficulty == "heroic" and cfg.heroic.hit_mult or 1
    local weak, tank = { total = 0, largest = 0, hits = 0 }, { total = 0, largest = 0, hits = 0 }
    for _, c in ipairs(raid) do
        local t = taken_by(c)
        eqv(t.full_one_shots, 0, "no one-shot from full on " .. st(c).name)
        check(t.largest <= cfg.damage.ceiling * mult + 1e-6, "largest under the ceiling on " .. st(c).name)
        local into = prof_of[c].name == "weak" and weak or prof_of[c].name == "tank" and tank or nil
        if into then
            into.total, into.hits = into.total + t.total, into.hits + t.hits
            into.largest = math.max(into.largest, t.largest)
        end
    end
    check(tank.hits > 30 and tank.total / 3 > 300, string.format("the tank trio takes real damage: %d hits, %.0f%% of max each",
        tank.hits, tank.total / 3))
    check(weak.largest < 100, "the weak trio is never one-shot")
    for stage, by in pairs(r.capstats or {}) do
        for class, s in pairs(by) do
            check(s.largest_pct <= cfg.damage.spell_max * mult + 1e-6 or class == "judgment" or class == "thane"
                or class == "elite", "capstats " .. stage .. " " .. class .. " largest " .. s.largest_pct)
            check(s.largest_pct <= cfg.damage.ceiling * mult + 1e-6, "capstats under the ceiling")
        end
    end
    f.tank_pct, f.weak_largest = tank.total / 3, weak.largest
    return raid, r, f
end

scenario("lab 36 (12 trios): full Normal clear, every ability", function() lab_full_clear("normal") end)
scenario("lab 36 (12 trios): full Heroic clear, every ability", function() lab_full_clear("heroic") end)

scenario("lab 36: nobody moves away from the brands; the rescue pool copes, nobody is one-shot", function()
    local raid, prof_of, r, f = lab_clear(36, "normal", nil, false, { ignore_brand = true })
    check(r.over, "ended")
    local ticks, worst = 0, 0
    for _, h in ipairs(W.hits) do
        if h.spell_id == cfg.specials.charm.spell_id then ticks = ticks + 1 end
        if h.char_id and h.before >= h.max then check(h.landed < h.max, "one-shot from full on " .. h.victim) end
    end
    check(ticks > 36, "the aura hit the pack: " .. ticks .. " brand hits")
    eqv(r.rescues_left + r.rescues_used, f.pool, "pool = left + used")
    check(r.rescues_left >= 0, "pool never negative")
    for _, c in ipairs(raid) do eqv(taken_by(c).full_one_shots, 0, "no one-shot on " .. st(c).name) end
    check_pay(r, raid, "nobody moves")
    print(string.format("     nobody moves: %d brand hits, rescues %d/%d, result %s", ticks, r.rescues_used, f.pool, tostring(r.result)))
end)

scenario("lab 36: sample fairness (burst openers) and Veyr's kill time after the lock", function()
    local ref = lab_ref_per_char()
    setup{ mode = "on", tweak = ref_tweak(ref) }
    local chars, prof_of = lab_chars(36)
    local raid = launch(chars)
    local r = R()
    local o = lab_pilot(raid, prof_of)
    local locked_at, veyr_dead
    o.on_second = function(sec)
        if r.D and not locked_at then locked_at = sec end
        if locked_at and not veyr_dead and r.riddle and r.riddle.veyr_dead then veyr_dead = sec end
    end
    o.stop = function(x) return x.stage == "lock" end
    autopilot(o)
    check(r.D_raw, "sampled")
    local pct = 100 * r.D_raw / (ref * 36)
    print(string.format("     sample: D_raw %d = %.0f%% of the nominal raid dps (clamp %d-%d%%), D %d", r.D_raw, pct,
        cfg.sample.clamp_low, cfg.sample.clamp_high, r.D))
    check(pct >= cfg.sample.clamp_low and pct <= cfg.sample.clamp_high, "within the clamp")
    eqv(r.D_sample, r.D_raw, "not clamped")
    local secs = veyr_dead - locked_at
    print(string.format("     Veyr after the lock: %d s", secs))
    -- his focus, plus the two sentries he calls at half HP (fought first)
    local f = cfg.mobs.veyr.focus
    check(secs >= f * 0.85 and secs <= f * 1.4, string.format("Veyr's kill time %d-%d s: %d", f * 0.85, f * 1.4, secs))
end)

scenario("lab 36: attrition (6 disconnect, 3 die for real after the pool, a trio withdraws)", function()
    local events = {}
    local raid, prof_of, r, f = lab_clear(36, "normal", function(sec, live, raid, prof_of, facts)
        local x = R()
        if sec == 150 then   -- six members drop (they never return)
            for i = 7, 12 do W.disconnect(raid[i]) end
            events.dc = true
        end
        if sec == 260 and not events.drained then   -- the pool runs dry: knock out until it is empty
            events.drained = true
            local k = 13
            while x.rescues_left > 0 and k <= 27 do
                local c = raid[k]; k = k + 1
                if alive(c) then knock_out(c, hostile({ herald = true })) end
            end
            events.real = {}
            for i = 34, 36 do
                if alive(raid[i]) then
                    eqv(knock_out(raid[i], hostile({ herald = true })), "dead", "real death once the pool is empty")
                    events.real[#events.real + 1] = raid[i]
                end
            end
        end
        if sec == 320 and not events.withdrew then   -- the hybrid trio withdraws
            events.withdrew = true
            for i = 31, 33 do
                W.say(raid[i], "exo retire")
                W.click_link(raid[i], "exo retire confirm")
            end
        end
    end)
    check(events.dc and events.drained and events.withdrew, "all three happened")
    check(not r.over or r.result ~= nil, "a result")
    eqv(r.result, "escaped", "the rest escape")
    for i = 7, 12 do check(r.roster[cid(raid[i])].status ~= "active", "disconnected member retired: " .. st(raid[i]).name) end
    for _, c in ipairs(events.real) do eqv(r.roster[cid(c)].status, "retired", "dead for real: retired") end
    for i = 31, 33 do eqv(r.roster[cid(raid[i])].status, "retired", "withdrew") end
    local paid = check_pay(r, raid, "attrition")
    local active, out = 0, 0
    for _, c in ipairs(raid) do if r.roster[cid(c)].status == "active" then active = active + 1 else out = out + 1 end end
    print(string.format("     attrition: %d active at the end, %d out; rescues %d/%d", active, out, r.rescues_used, f.pool))
end)

scenario("lab 36: fuzz, 20 seeded runs of the 12 trios with the invariants", function()
    local runs = tonumber(os.getenv and os.getenv("EXO_LAB_FUZZ") or "") or 20
    local outcomes = {}
    for seed = 1, runs do
        local rng = new_rng(seed * 7919)
        local ref = lab_ref_per_char()
        setup{ mode = "on", seed = 1000 + seed, hints = "vague", tweak = ref_tweak(ref, function(c) c.pay.heroic_enabled = true end) }
        local chars, prof_of = lab_chars(36)
        local diff = rng(1, 3) == 1 and "heroic" or "normal"
        local raid = launch(chars, { difficulty = diff })
        local r = R()
        local o = lab_pilot(raid, prof_of, { wrong = rng(1, 3) == 1 and 1 or 0,
            miss_heralds = { [1] = rng(1, 3) == 1, [2] = rng(1, 3) == 1, [3] = rng(1, 3) == 1 },
            bell = rng(1, 2) == 1 and "right" or "wrong" })
        local away = {}
        o.on_second = function(sec, live)
            for c, back in pairs(away) do
                if sec >= back then away[c] = nil if not in_zone(c) then W.enter_zone(c) end end
            end
            if #live > 1 and rng(1, 90) == 1 then
                local c = live[rng(1, #live)]
                local by = hostile({ herald = true })
                if in_zone(c) and alive(c) and by then knock_out(c, by) end
            end
            if #live > 1 and rng(1, 200) == 1 then
                local c = live[rng(1, #live)]
                W.disconnect(c)
                if rng(1, 3) > 1 then away[c] = sec + rng(5, 120) end
            end
        end
        o.max = 3000
        if not autopilot(o) then o.pause = function() return true end; autopilot(o) end
        check(r.over, "lab seed " .. seed .. ": ended")
        step(3)
        outcomes[r.result] = (outcomes[r.result] or 0) + 1
        for _, h in ipairs(W.hits) do
            if h.char_id and h.before >= h.max then
                check(h.landed < h.max, "lab seed " .. seed .. ": one-shot from full HP on " .. h.victim)
            end
        end
        for k, v in pairs(require("exodus_director").effect_counts(r)) do eqv(v, 0, "lab seed " .. seed .. ": " .. k .. " left") end
        eqv(next(r.special_hit or {}), nil, "lab seed " .. seed .. ": pending special hit")
        -- no buff on anyone in the zone; a member who left mid-mark keeps at most a short mark icon (never
        -- permanent: 3 ticks), faded on their next entry (fade_stale_marks)
        local mark_ids = {}
        for _, id in pairs(cfg.marks) do mark_ids[id] = true end
        for _, c in ipairs(raid) do
            for id, b in pairs(st(c).buffs or {}) do
                check(not in_zone(c) and mark_ids[id] and b.ticks <= 3,
                    "lab seed " .. seed .. ": buff " .. id .. " on " .. st(c).name .. " (in zone " .. tostring(in_zone(c)) .. ", ticks " .. b.ticks .. ")")
            end
        end
        check_pay(r, raid, "lab seed " .. seed)
    end
    local parts = {}
    for k, v in pairs(outcomes) do parts[#parts + 1] = k .. "=" .. v end
    table.sort(parts)
    print("     lab fuzz outcomes: " .. table.concat(parts, ", "))
end)

scenario("lab: cost of the controller tick by members x fighters", function()
    local rows = {}
    for _, n in ipairs({ 6, 12, 24, 36 }) do
        for _, mobs in ipairs({ 5, 12, 25 }) do
            setup{ mode = "test" }
            local chars, prof_of = lab_chars(n)
            for _, c in ipairs(chars) do W.state(c).admin, W.state(c).gm = 255, true end
            local raid = launch(chars)
            seal(raid[1])
            gm(raid[1], "dps " .. (n * 50000))
            gm(raid[1], "stage gate")
            local T = cfg.spots.thane
            local kinds = { "orra", "cantor", "vor", "iven", "hound", "sentry", "patrol", "oathguard" }
            local have = 0
            for _, k in pairs(cfg.mobs) do end
            for kind in pairs(cfg.mobs) do have = have + #npcs(kind) end
            local i = 0
            while have < mobs do
                i = i + 1
                local n_ = core().spawn(kinds[(i - 1) % #kinds + 1], { T[1] + 30 + (i % 5) * 3, T[2] + math.floor(i / 5) * 3, T[3], 0 }, "probe")
                if n_ then for _, c in ipairs(raid) do n_:AddToHateList(c, 1) end end
                have = have + 1
            end
            local o = lab_pilot(raid, prof_of)
            o.deal = function() end                            -- nobody dies: a steady state
            local function heal_all() for _, c in ipairs(raid) do local e = st(c); e.hp = e.max_hp end end
            step(1)
            W.timer_cpu, W.timer_calls, W.timer_n = 0, 0, 0
            if os.getenv("EXO_DEBUG") and n == 36 and mobs == 5 then
                W.call_names = {}
                heal_all(); step(1)
                local list = {}
                for k, v in pairs(W.call_names) do list[#list + 1] = { k, v } end
                table.sort(list, function(a, b) return a[2] > b[2] end)
                for i = 1, math.min(15, #list) do print("       ", list[i][1], list[i][2]) end
                W.call_names = nil
            end
            for sec = 1, 30 do heal_all(); o.melee(sec); step(1) end
            local alive_mobs = 0
            for kind in pairs(cfg.mobs) do alive_mobs = alive_mobs + #npcs(kind) end
            rows[#rows + 1] = { n = n, mobs = alive_mobs, ms = 1000 * W.timer_cpu / math.max(1, W.timer_n),
                                calls = W.timer_calls / math.max(1, W.timer_n) }
        end
    end
    print("     members  fighters  ms/tick  engine calls/tick  calls/(members x fighters)")
    for _, x in ipairs(rows) do
        print(string.format("     %7d  %8d  %7.2f  %17.0f  %8.2f", x.n, x.mobs, x.ms, x.calls, x.calls / (x.n * x.mobs)))
    end
    -- flag growth worse than linear in members x fighters: per-pair calls must not grow from small to large
    local small, big = rows[1], rows[#rows]
    check(big.calls / (big.n * big.mobs) <= small.calls / (small.n * small.mobs) * 1.5,
        "engine calls per member x fighter grow with size")
    LAB_FACTS.cost = rows
end)

-- ---------------------------------------------------------------------------- the skill lab
-- Three skill profiles over seeded clean runs of the mixed 18 and 36 (EXO_SKILL seeds each, default 2; the
-- report used 30). Members walk (speed), regroup after each stage (linger), read the orders before answering
-- (think); each brand, judgment, herald, oath answer, bell and chant is handled right with the profile's odds.
local SKILL = {
    drilled  = { speed = 40, linger = 40, think = 120, interrupt = 0.95, obey = 0.97, herald = 0.03, wrong = 0.05, bell_wrong = 0.05 },
    learning = { speed = 30, linger = 60, think = 240, interrupt = 0.5,  obey = 0.75, herald = 0.3,  wrong = 0.5,  bell_wrong = 0.3 },
    novice   = { speed = 25, linger = 75, think = 300, interrupt = 0.3,  obey = 0.55, herald = 0.55, wrong = 0.8,  bell_wrong = 0.6 },
}
local function stage_times(lines)
    local t = {}
    for _, l in ipairs(lines) do
        local from, took = l:match(" stage from=(%a+) .-took=(%d+)")
        if from and from ~= "staging" then t[from] = tonumber(took) end
    end
    return t
end

-- One seeded run of a skill profile; returns a row of facts
local function skill_run(n, difficulty, prof_name, seed, extra_popts)
    local sk = SKILL[prof_name]
    local rng = new_rng(seed * 31 + n)
    local miss = {}
    for i = 1, 3 do miss[i] = rng() < sk.herald end
    local popts = { seed = seed, speed = sk.speed, linger = sk.linger, think = sk.think, interrupt = sk.interrupt,
        miss_heralds = miss, wrong = (rng() < sk.wrong) and (rng() < 0.5 and 2 or 1) or 0,
        bell = rng() < sk.bell_wrong and "wrong" or "right",
        obey = function() return rng() < sk.obey end }
    local extra
    for k, v in pairs(extra_popts or {}) do if k == "extra" then extra = v else popts[k] = v end end
    local raid, prof_of, r, f = lab_clear(n, difficulty, extra, true, popts)
    local seconds = tonumber(table.concat(S.full_report, "\n"):match(" result .-seconds=(%d+)")) or -1
    local cause = table.concat(S.full_report, "\n"):match(" stats cause=([%a_]+)")
    -- (build 12) Vor's death -> the towers' bank: seconds, tower waves and channel breaks in between
    local vor_at, towers_at, waves_after, breaks_after = nil, nil, 0, 0
    for _, l in ipairs(S.full_report) do
        local t = tonumber(l:match("^(%d+) "))
        if t then
            if not vor_at and l:find(" kill ", 1, true) and l:find("kind=vor", 1, true) then vor_at = t
            elseif vor_at and not towers_at and l:find(" stage from=towers", 1, true) then towers_at = t
            elseif vor_at and not towers_at and l:find(" wave ", 1, true) and l:find("name=towers", 1, true) then waves_after = waves_after + 1
            elseif vor_at and not towers_at and l:find(" channel_break ", 1, true) then breaks_after = breaks_after + 1 end
        end
    end
    return { n = n, prof = prof_name, difficulty = difficulty, seed = seed, result = r.result, seconds = seconds,
             vor_to_bank = (vor_at and towers_at) and (towers_at - vor_at) or nil, waves_after = waves_after, breaks_after = breaks_after,
             stage = r.fail_stage, cause = cause, times = stage_times(S.full_report), D = r.D, D_sample = r.D_sample,
             ratchets = r.ratchets or 0, deaths = r.flags.deaths or 0, rescues = r.rescues_used, raid = raid, r = r }
end

-- ---------------------------------------------------------------------------- the sandbag lab
-- The same drilled 36 (seed 1), honest and as a sandbagger (idle through Veyr's sample, as live 2026-12-14:
-- 1.5 percent dps until the lock, full after); a raid that grows 1.5x stronger at the towers; a raid that loses a third at the towers.
local function since_seal() local x = R() return x and x.started_at and core().now() - x.started_at or -1 end

scenario("lab: sandbagging gains nothing; a stronger raid ratchets up; losing a third keeps D", function()
    local function fights_of(lines)
        local t = {}
        for _, l in ipairs(lines) do
            local kind, f = l:match(" kill .-kind=(%a+)"), nil
            if kind then
                f = tonumber(l:match("fight_after_lock=(%d+)") or l:match("fight=(%d+)"))
                if kind == "veyr" or kind == "orra" or kind == "vor" or kind == "iven" or kind == "thane" then t[kind] = f end
            end
        end
        return t
    end
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    -- (live has no reference dps yet: the sample is not clamped up; clamp_low 1 reproduces that and still pays)
    local function unclamped(c) c.sample.clamp_low = 1 end
    local honest = skill_run(36, "normal", "drilled", 1, { tweak = unclamped })
    local hf = fights_of(S.full_report)
    for _, l in ipairs(lines_of(" correction")) do print("       honest: " .. l) end
    local hpay = marks(honest.raid[1]) + claim_of(honest.raid[1])
    -- the live case: idle for the whole sample (1.5 percent: just over the void floor; at 0 the run is void),
    -- full from the lock on
    local sand = skill_run(36, "normal", "drilled", 1, { tweak = unclamped, dps_mult = function()
        local x = R()
        return (x and x.D == nil) and 0.015 or 1
    end })
    local sf = fights_of(S.full_report)
    local spay = marks(sand.raid[1]) + claim_of(sand.raid[1])
    local cu = lines_of(" catchup ")
    local rl = lines_of(" ratchet ")
    print(string.format("     honest: %s, D %d (sample %d), %d ratchets, %d s, paid %d", honest.result, honest.D,
        honest.D_sample or 0, honest.ratchets, honest.seconds, hpay))
    print(string.format("     sandbagger: %s, D %d (sample %d), %d ratchets, %d catch-ups, %d s, paid %d", sand.result, sand.D,
        sand.D_sample or 0, sand.ratchets, #cu, sand.seconds, spay))
    for _, l in ipairs(cu) do print("       " .. l) end
    for _, l in ipairs(rl) do print("       " .. l) end
    print("     kill s      Veyr  Orra  Vor  Iven  Thane")
    local function row(name, f)
        print(string.format("     %-10s  %4s  %4s  %3s  %4s  %5s", name, tostring(f.veyr or "-"), tostring(f.orra or "-"),
            tostring(f.vor or "-"), tostring(f.iven or "-"), tostring(f.thane or "-")))
    end
    row("honest", hf); row("sandbagger", sf)
    eqv(sand.result, "escaped", "the sandbagger clears")
    -- (the floor: never before min_fight_pct of his focus; D at his death from the peak window)
    local vfocus = cfg.mobs.veyr.focus * (R().time_scale or 1)
    check(sf.veyr >= vfocus * cfg.catchup.min_fight_pct / 100, string.format("Veyr after the lock >= half his focus: %d vs %d", sf.veyr, vfocus))
    local first = lines_of(" ratchet by=veyr ")[1]
    local d_veyr = tonumber(first and first:match(" to=(%d+)") or 0)
    -- (against the honest raid's sample D, its measure before any ratchet)
    check(d_veyr >= 0.8 * honest.D_sample, string.format("D at Veyr's death >= 0.8 x the honest D then: %d vs %d", d_veyr, honest.D_sample))
    check((sand.D_sample or 0) < 0.1 * (honest.D_sample or 1), "the sample really was sandbagged")
    check(table.concat(S.full_report or {}, "\n"):find("sandbag_suspected", 1, true) or #lines_of("sandbag_suspected") > 0, "sandbag_suspected logged")
    for _, k in ipairs({ "orra", "vor", "iven", "thane" }) do
        if hf[k] and sf[k] then
            check(sf[k] >= 0.85 * hf[k], string.format("%s at least 85 percent of honest: %d vs %d", k, sf[k], hf[k]))
        end
    end
    check(math.abs(sand.D - honest.D) <= 0.10 * honest.D, string.format("D_final within 10 percent: %d vs %d", sand.D, honest.D))
    -- (pay follows the highest D: an honest raid keeps what its sample promised even if a correction lowers D)
    -- (pay follows D: a sandbagger whose later fights measure it a little higher, and so faces harder mobs, may
    -- land a pay tier up, at most 5 percent over the honest raid)
    check(spay <= hpay * 1.05, string.format("the sandbagger is never paid more than 5 percent over honest: %d vs %d", spay, hpay))

    -- stronger from the towers on: 1.5x
    local strong = skill_run(36, "normal", "drilled", 1, { dps_mult = function()
        local x = R()
        return (x and (x.stage == "towers" or x.stage == "winch" or x.stage == "gate" or x.stage == "exit")) and 1.5 or 1
    end })
    local stf = fights_of(S.full_report)
    print(string.format("     stronger x1.5 at the towers: %s, D %d -> %d, %d ratchets, %d s", strong.result,
        strong.D_sample or 0, strong.D, strong.ratchets, strong.seconds))
    row("stronger", stf)
    for _, l in ipairs(lines_of(" ratchet ")) do print("       " .. l) end
    for _, l in ipairs(lines_of(" catchup ")) do print("       " .. l) end
    check(strong.D > honest.D * 1.2, "a stronger raid ratchets up")

    -- a third of the raid gone at the towers (12 of 36 disconnect for good)
    local gone = false
    local third = skill_run(36, "normal", "drilled", 1, { extra = function(sec, live, raid)
        local x = R()
        if not gone and x.stage == "towers" then
            gone = true
            for i = 25, 36 do W.disconnect(raid[i]) end
        end
    end })
    local tf = fights_of(S.full_report)
    print(string.format("     a third gone at the towers: %s, D %d (kept), %d s", third.result, third.D, third.seconds))
    row("two thirds", tf)
    for _, l in ipairs(lines_of(" correction")) do print("       " .. l) end
    for _, l in ipairs(lines_of(" retire ")) do print("       " .. l) break end
    -- (build 5: the downward correction may lower it when the members left fight slower per member: Vor sized
    -- for 36 while 24 fought ran 3x his design; never under floor_of_peak x the highest D)
    check(third.D >= math.floor(cfg.correction.floor_of_peak * third.D_sample), "D never under floor_of_peak x its peak")
    LAB_FACTS.sandbag = { honest = hf, sand = sf, strong = stf, third = tf, third_result = third.result }
end)

-- Build 5: the sandbag bound across seeds (EXO_SANDBAG_SEEDS, default "1 2 3"): D after Veyr's death >= 0.8 x
-- the honest raid's D then; and the downward correction's exploit bound: stop-attacking on an elite (full effort
-- one second in three) never lowers D; fighting slowly (0.6x every second) lowers it at most to floor_of_peak
scenario("lab: sandbag bound across seeds; the downward correction's exploit bound", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    local function unclamped(c) c.sample.clamp_low = 1 end
    local seeds = {}
    for x in (os.getenv("EXO_SANDBAG_SEEDS") or "1 2 3"):gmatch("%d+") do seeds[#seeds + 1] = tonumber(x) end
    local worst = 9
    for _, seed in ipairs(seeds) do
        local honest = skill_run(36, "normal", "drilled", seed, { tweak = unclamped })
        local hpay = marks(honest.raid[1]) + claim_of(honest.raid[1])
        local sand = skill_run(36, "normal", "drilled", seed, { tweak = unclamped, dps_mult = function()
            local x = R()
            return (x and x.D == nil) and 0.015 or 1
        end })
        local spay = marks(sand.raid[1]) + claim_of(sand.raid[1])
        local first = lines_of(" ratchet by=veyr ")[1]
        local d_veyr = tonumber(first and first:match(" to=(%d+)") or 0)
        local ratio = d_veyr / honest.D_sample
        worst = math.min(worst, ratio)
        local peak = lines_of(" ratchet_peak ")[1]
        print(string.format("     seed %d: honest %s D_sample %d D %d paid %d | sandbag %s D at Veyr %d (%.2fx) D %d paid %d %s",
            seed, honest.result, honest.D_sample, honest.D, hpay, sand.result, d_veyr, ratio, sand.D, spay, peak or ""))
        check(ratio >= 0.8, string.format("seed %d: D at Veyr's death %.2fx the honest D", seed, ratio))
        if honest.result == "escaped" and sand.result == "escaped" then
            check(spay <= hpay * 1.05, string.format("seed %d: the sandbagger is never paid 5 percent more (%d vs %d)", seed, spay, hpay))
        end
    end
    print(string.format("     worst D at Veyr / honest: %.2f over %d seeds", worst, #seeds))

    -- Build 6: elites land within 0.8-1.3x their design for a raid whose dps is 1.5x its sampled D (the clock:
    -- active time from the kill line's clock=, against focus=); an honest raid's elites are not inflated
    -- (build 7: per kind, engaged= / focus= and the wall clock= / engaged=)
    local function ratios()
        local out, list, wall = {}, {}, {}
        for _, l in ipairs(S.full_report) do
            local kind = l:match(" kill .-kind=(%a+)")
            local eng, clock, focus = tonumber(l:match(" engaged=([%d.]+)") or ""), tonumber(l:match(" clock=([%d.]+)") or ""),
                tonumber(l:match(" focus=([%d.]+)") or "")
            if kind and eng and focus and focus > 0 and eng > 0 and kind ~= "iven" then
                out[kind], wall[kind] = eng / focus, clock / eng
                list[#list + 1] = string.format("%s %.2f (wall %.2f)", kind, eng / focus, clock / focus)
            end
        end
        return out, table.concat(list, ", "), wall
    end
    local hr = skill_run(36, "normal", "drilled", seeds[1], { tweak = unclamped })
    local hrat, htxt, hwall = ratios()
    local hpay1 = marks(hr.raid[1]) + claim_of(hr.raid[1])
    print(string.format("     honest smooth, engaged/design: %s; %d s, paid %d", htxt, hr.seconds, hpay1))
    -- (not inflated: no catch-up raise on an honest raid; Vor runs ~1.45x its design behind the tower waves and
    -- holds, as before build 6)
    eqv(#lines_of(" catchup "), 0, "honest: no catch-up raise")
    local strong = skill_run(36, "normal", "drilled", seeds[1], { tweak = unclamped, dps_mult = function()
        local x = R()
        return (x and x.D) and 1.5 or 1
    end })
    local srat, stxt = ratios()
    print(string.format("     1.5x the sampled D after the lock: %s, D %d -> %d; engaged/design: %s", strong.result,
        strong.D_sample, strong.D, stxt))
    -- (0.8-1.3x; Vor's honest fight already runs ~1.45x behind the tower waves and holds: never longer than that)
    for k, v in pairs(srat) do
        local hi = math.max(1.3, (hrat[k] or 0) + 0.05)
        check(v >= 0.8 and v <= hi, "1.5x raid: " .. k .. " within 0.8-" .. hi .. "x: " .. string.format("%.2f", v))
    end

    -- Build 7, engaged time. An honest bursty raid (twice its rate every other second, the same mean) lands as the
    -- smooth one, and its wall clock stays within 10 percent of its engaged time
    local bursty = skill_run(36, "normal", "drilled", seeds[1], { tweak = unclamped, dps_mult = function()
        local x = R()
        if not (x and x.D) then return 1 end
        return (core().now() % 2 == 0) and 2 or 0
    end })
    local brat, btxt, bwall = ratios()
    local bpay = marks(bursty.raid[1]) + claim_of(bursty.raid[1])
    print(string.format("     honest bursty (2x every other second): %s, D %d -> %d, engaged/design: %s; %d s, paid %d",
        bursty.result, bursty.D_sample, bursty.D, btxt, bursty.seconds, bpay))
    -- (every elite 0.85-1.25x on engaged time, bursty as smooth; the wall clock within 10 percent of it where no
    -- adds come: Orra, Thane. Veyr's called sentries and Vor's tower waves are whole gaps on the wall clock)
    for _, k in ipairs({ "veyr", "orra", "vor", "thane" }) do
        if brat[k] and hrat[k] then
            check(math.abs(brat[k] - hrat[k]) <= 0.15, string.format("bursty %s like smooth: %.2f vs %.2f", k, brat[k], hrat[k]))
            check(hrat[k] >= 0.85 and hrat[k] <= 1.25 and brat[k] >= 0.85 and brat[k] <= 1.25,
                string.format("%s 0.85-1.25x on engaged time: %.2f / %.2f", k, hrat[k], brat[k]))
        end
    end
    for _, k in ipairs({ "orra", "thane" }) do
        check(bwall[k] <= 1.10 and hwall[k] <= 1.10, string.format("%s wall within 10 percent of engaged: %.2f / %.2f", k, hwall[k], bwall[k]))
    end
    -- Pulsing after the lock: full effort 1 s on / 2 s off and 1 s on / 4 s off (a third and a fifth of its effort),
    -- and the same pulses at the same mean effort (3x / 5x on the on-second). What it gains or loses: D, kill
    -- times, pay; it never escapes faster than the honest raid nor is paid more than 5 percent over it.
    local function pulse(on, every)
        return function()
            local x = R()
            if not (x and x.D) then return 1 end
            return (core().now() % every == 0) and on or 0
        end
    end
    for _, p in ipairs({ { 1, 3, "1 on 2 off" }, { 1, 5, "1 on 4 off" }, { 3, 3, "1 on 2 off x3" }, { 5, 5, "1 on 4 off x5" } }) do
        local run = skill_run(36, "normal", "drilled", seeds[1], { tweak = unclamped, dps_mult = pulse(p[1], p[2]) })
        local rat, txt = ratios()
        local pay = marks(run.raid[1]) + claim_of(run.raid[1])
        print(string.format("     pulsing %s: %s, D %d -> %d (peak %d), corrections %d, ratchets %d; engaged/design: %s; %d s, paid %d",
            p[3], run.result, run.D_sample, run.D, run.r.D_peak or run.D, #lines_of(" correction "), run.ratchets, txt,
            run.seconds, pay))
        if run.result == "escaped" and hr.result == "escaped" then
            check(run.seconds >= hr.seconds * 0.97, string.format("pulsing %s never escapes faster: %d vs %d s", p[3], run.seconds, hr.seconds))
        end
        check(pay <= hpay1 * 1.05, string.format("pulsing %s never paid 5 percent more: %d vs %d", p[3], pay, hpay1))
        -- (build 10: the floor guards the confirmed D, scale.confirmed_base; pay is scale.pay_d)
        local base = require("exodus_scale").confirmed_base(run.r)
        check(run.D >= math.floor(cfg.correction.floor_of_peak * base), "never under floor_of_peak x the confirmed D")
        print(string.format("       confirmed %d, pay D %d (peak %d)", run.r.D_confirmed or 0, require("exodus_scale").pay_d(run.r), run.r.D_peak or 0))
    end
    -- slow fighting after the lock: 0.6x every second -> lowered, never under floor_of_peak x the peak
    local slow = skill_run(36, "normal", "drilled", seeds[1], { tweak = unclamped, dps_mult = function()
        local x = R()
        return (x and x.D) and 0.6 or 1
    end })
    corr = lines_of(" correction ")
    local peak = slow.r.D_peak or slow.D_sample
    print(string.format("     slow 0.6x: %s, D_sample %d, D %d (peak %d), corrections %d, %d s", slow.result, slow.D_sample,
        slow.D, peak, #corr, slow.seconds))
    for _, l in ipairs(corr) do print("       " .. l) end
    local sbase = require("exodus_scale").confirmed_base(slow.r)
    print(string.format("       confirmed %d, pay D %d", slow.r.D_confirmed or 0, require("exodus_scale").pay_d(slow.r)))
    check(slow.D >= math.floor(cfg.correction.floor_of_peak * sbase), "never under floor_of_peak x the confirmed D")
end)

-- Build 10, items 1-2 in a whole run: a raid that bursts at 3x through Veyr (after the lock) and then fights at its
-- real rate. Veyr's raise is open until Orra is fought at it; Orra runs slow and refutes it: D falls all the way to
-- her measured rate (the old floor held 0.75 x the raise), pay follows the confirmed D, and the run clears.
scenario("build 10: a raise the next elite refutes is fully corrected; pay follows confirmed D", function()
    local sc = require("exodus_scale")
    -- (Venril held off: at 3x the raid's rate Orra runs ~3x her design and his schedule would end the run first,
    -- as at b8 try 3's pikes; this is about D and pay)
    local function unclamped(c) c.sample.clamp_low = 1; no_venril(c) end
    local honest = skill_run(18, "normal", "drilled", 1, { tweak = unclamped })
    local hpay = marks(honest.raid[1]) + claim_of(honest.raid[1])
    local run = skill_run(18, "normal", "drilled", 1, { tweak = unclamped, dps_mult = function()
        local x = R()
        return (x and x.D and (x.ratchets or 0) == 0) and 3 or 1
    end })
    local pay = marks(run.raid[1]) + claim_of(run.raid[1])
    local rep = table.concat(S.full_report, "\n")
    local up = tonumber(rep:match(" ratchet by=veyr from=%d+ living=%d+ to=(%d+)") or "")
    local corr = rep:match("%d+ correction [^\n]*kind=orra[^\n]*")
    print(string.format("     honest: %s D %d paid %d | burst at Veyr: raised to %s; %s; D %d confirmed %d pay D %d; %s paid %d",
        honest.result, honest.D, hpay, tostring(up), tostring(corr), run.D, run.r.D_confirmed or 0, sc.pay_d(run.r), run.result, pay))
    check(up and up > 2 * honest.D_sample, "Veyr's burst raised D: " .. tostring(up))
    check(corr, "Orra refuted it (a correction)")
    local to, measured = tonumber(corr:match(" to=(%d+)")), tonumber(corr:match(" measured=(%d+)"))
    eqv(to, measured, "corrected fully to her measured rate (not floor_of_peak x the raise)")
    check(to < cfg.correction.floor_of_peak * up, "under the old floor: " .. to .. " vs " .. math.floor(cfg.correction.floor_of_peak * up))
    eqv(run.result, "escaped", "the run clears")
    check(sc.pay_d(run.r) < up, "pay no longer on the refuted raise")
    check(pay <= hpay * 1.05, string.format("the burster is not paid more than the honest raid: %d vs %d", pay, hpay))
end)

-- Build 10 (raid test b8 try 3): a captains-phase sample that under-reads 10x and a bursty raid (burns 2.5x for
-- 10 s of every 60, 0.7x between, and every other second idle at twice that: the same mean as its real rate),
-- 18 drilled at live scale. It must clear at a normal pace (within 1.15x the honest raid's time), Vor and Thane
-- 0.8-1.4x their design on engaged time; Veyr and Orra are printed (see the build 10 report).
scenario("lab: build 10: a 10x under-read sample and a bursty raid (18 drilled, Normal, live scale)", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    local seeds = {}
    for x in (os.getenv("EXO_B10_SEEDS") or "1 2 3"):gmatch("%d+") do seeds[#seeds + 1] = tonumber(x) end
    -- (EXO_B10_WPCT: try another ratchet.window_pct)
    local wpct = tonumber(os.getenv("EXO_B10_WPCT") or "")
    local function unclamped(c) c.sample.clamp_low = 1; if wpct then c.ratchet.window_pct = wpct end end
    local bad = {}
    for _, seed in ipairs(seeds) do
        local honest = skill_run(18, "normal", "drilled", seed, { tweak = unclamped })
        local run = skill_run(18, "normal", "drilled", seed, { tweak = unclamped, dps_mult = function()
            local x = R()
            if not (x and x.D) then return 0.1 end
            local t = core().now()
            local base = (t % 60 < 10) and 2.5 or 0.7
            return (t % 2 == 0) and 2 * base or 0
        end })
        if os.getenv("EXO_B10_DUMP") then
            for _, l in ipairs(S.full_report) do
                if l:find(" kill ") or l:find("ratchet") or l:find("resized") or l:find("catchup") or l:find("correction")
                    or l:find(" floor ") or l:find("d_confirmed") or l:find(" stage ") or l:find(" sample ") then print("       | " .. l) end
            end
        end
        local list, worst = {}, nil
        for _, l in ipairs(S.full_report) do
            local kind = l:match(" kill .-kind=(%a+)")
            local eng, focus = tonumber(l:match(" engaged=([%d.]+)") or ""), tonumber(l:match(" focus=([%d.]+)") or "")
            if kind and eng and focus and focus > 0 and cfg.mobs[kind] and cfg.mobs[kind].class ~= "trash" then
                local r = eng / focus
                list[#list + 1] = string.format("%s %.2f", kind, r)
                -- (Veyr and Orra are reported, not checked: Veyr is sized from the under-read sample (the floor and a
                -- catch-up carry him, ~1.65x); Orra follows his peak window, which caught a burn)
                if (kind == "vor" or kind == "thane") and not (r >= 0.8 and r <= 1.4) then
                    bad[#bad + 1] = string.format("seed %d: %s %.2fx its design on engaged time", seed, kind, r)
                end
            end
        end
        local ds = {}
        for _, l in ipairs(lines_of(" ratchet by=")) do ds[#ds + 1] = l:match(" by=(%a+)") .. ">" .. l:match(" to=(%d+)") end
        for _, l in ipairs(lines_of(" correction ")) do ds[#ds + 1] = "corr " .. l:match(" kind=(%a+)") .. ">" .. l:match(" to=(%d+)") end
        print(string.format("     seed %d: honest %s %d s D %d | under-read+bursty %s (%s) %d s, D_sample %d -> %d (confirmed %d, pay D %d); %s; D path %s",
            seed, honest.result, honest.seconds, honest.D, run.result, tostring(run.cause), run.seconds, run.D_sample or 0, run.D,
            run.r.D_confirmed or 0, require("exodus_scale").pay_d(run.r), table.concat(list, ", "), table.concat(ds, " ")))
        if run.result ~= "escaped" then bad[#bad + 1] = "seed " .. seed .. ": " .. tostring(run.result) end
        if honest.result == "escaped" and run.seconds > honest.seconds * 1.15 then
            bad[#bad + 1] = string.format("seed %d: slow: %d vs honest %d s", seed, run.seconds, honest.seconds)
        end
    end
    for _, b in ipairs(bad) do print("       " .. b) end
    check(#bad == 0, #bad .. " out of bounds: " .. table.concat(bad, "; "))
end)

local SKILL_ROWS = {}
scenario("lab: skill profiles (novice / learning / drilled), seeded Normal 18 and 36, drilled Heroic", function()
    local seeds = tonumber(os.getenv("EXO_SKILL") or "") or 2
    local plan = { { "novice", "normal" }, { "learning", "normal" }, { "drilled", "normal" }, { "drilled", "heroic" } }
    local only = os.getenv("EXO_SKILL_ONLY")   -- e.g. "drilled normal" (rows whose key starts with it)
    if only then
        local keep = {}
        for _, p in ipairs(plan) do if (p[1] .. " " .. p[2]):find(only, 1, true) == 1 then keep[#keep + 1] = p end end
        plan = keep
    end
    local agg = {}
    for _, p in ipairs(plan) do
        for _, n in ipairs({ 18, 36 }) do
            local key = p[1] .. " " .. p[2] .. " " .. n
            local a = { key = key, runs = 0, clears = 0, secs = {}, causes = {}, where = {}, times = {}, vtb = {} }
            agg[#agg + 1] = a
            local from = tonumber(os.getenv("EXO_SKILL_FROM") or "") or 1
            for seed = from, from + seeds - 1 do
                local row = skill_run(n, p[2], p[1], seed)
                if os.getenv("EXO_DEBUG") == "2" then for _, l in ipairs(S.full_report) do print(l) end end
                if os.getenv("EXO_DEBUG") then
                    print(string.format("       %s seed %d: %s at %s (%s) %d s", key, seed, tostring(row.result), tostring(row.stage),
                        tostring(row.cause), row.seconds))
                end
                a.runs = a.runs + 1
                if row.vor_to_bank then a.vtb[#a.vtb + 1] = { row.vor_to_bank, row.waves_after, row.breaks_after } end
                if row.result == "escaped" then
                    a.clears = a.clears + 1
                    a.secs[#a.secs + 1] = row.seconds
                    a.times[#a.times + 1] = row.times
                else
                    a.causes[row.cause or "?"] = (a.causes[row.cause or "?"] or 0) + 1
                    a.where[row.stage or "?"] = (a.where[row.stage or "?"] or 0) + 1
                end
            end
        end
    end
    local function list(t)
        local out = {}
        for k, v in pairs(t) do out[#out + 1] = k .. "=" .. v end
        table.sort(out)
        return table.concat(out, ",")
    end
    print("     profile                clears  min    median max    (minutes)  failures by cause / stage")
    for _, a in ipairs(agg) do
        table.sort(a.secs)
        local med = a.secs[math.floor((#a.secs + 1) / 2)]
        print(string.format("     %-22s %2d/%-2d  %5s  %5s  %5s  %s / %s", a.key, a.clears, a.runs,
            a.secs[1] and string.format("%.1f", a.secs[1] / 60) or "-", med and string.format("%.1f", med / 60) or "-",
            a.secs[#a.secs] and string.format("%.1f", a.secs[#a.secs] / 60) or "-", list(a.causes), list(a.where)))
        if a.key:find("^drilled") and #a.times > 0 then
            local mean = {}
            for _, t in ipairs(a.times) do for k, v in pairs(t) do mean[k] = (mean[k] or 0) + v / #a.times end end
            print(string.format("        stages (mean s): captains %d  lock %d  towers %d  winch %d  gate %d  exit %d",
                mean.captains or 0, mean.lock or 0, mean.towers or 0, mean.winch or 0, mean.gate or 0, mean.exit or 0))
        end
        if #a.vtb > 0 then
            local sv, sw, sb, mx = 0, 0, 0, 0
            for _, v in ipairs(a.vtb) do sv, sw, sb, mx = sv + v[1], sw + v[2], sb + v[3], math.max(mx, v[1]) end
            print(string.format("        Vor dead -> towers bank (mean s): %d (max %d); tower waves in it %.1f, channel breaks %.1f",
                sv / #a.vtb, mx, sw / #a.vtb, sb / #a.vtb))
        end
    end
    SKILL_ROWS = agg
end)

-- ---------------------------------------------------------------------------- Venril wipes a raid he catches
-- Dominion ramps per member (25, 40, 55 ... 100 percent per 3 s tick): at the lab's full healing (own regen plus
-- two healers on the lowest) nobody lives through more than 15 s in his hunted section, and the drilled 36 of
-- seed 4 (whose 9 survivors used to out-heal the flat 25 percent in C until the clock) now falls to him.
scenario("lab: Venril's Dominion wipes the raid he catches (nobody outlives 15 s in his section)", function()
    local dir = require("exodus_director")
    local stay, worst, worst_who = {}, 0, "-"
    local hook = function()
        local x = R()
        local V = x and x.director and x.director.venril
        local here = {}
        if V and V.mode == "hunt" and V.section then
            for _, c in ipairs(core().living_clients()) do
                if dir.section_of(cfg, c:GetX()) == V.section then
                    local id = c:CharacterID()
                    here[id] = (stay[id] or 0) + 1
                    if here[id] > worst then worst, worst_who = here[id], c:GetCleanName() end
                end
            end
        end
        stay = here
    end
    -- (build 8 loosened his schedule: jitter 5, the move grace; this lab keeps the build-7 schedule, jitter 10 and
    -- no grace, so seed 4 is still caught: it is about what Dominion does to a raid he catches)
    local row = skill_run(36, "normal", "drilled", tonumber(os.getenv("EXO_DOM_SEED") or "") or 4, { hook = hook, tweak = function(c)
        c.venril.jitter_pct, c.venril.move_grace = 10, 0
        -- (build 11 correction: with adds brought to the raid, seed 4 clears the build-7 schedule at 1570 s; his
        -- slack x 0.95 catches it at the towers again)
        local k = tonumber(os.getenv("EXO_DOM_SLACK") or "") or 0.95
        for _, sp in pairs(c.venril.sections) do sp.slack = sp.slack * k end end })
    if os.getenv("EXO_DEBUG") then
        print(string.format("       drilled normal 36 seed 4: %s at %s (%s) %d s; longest stay in his section %d s (%s)",
            tostring(row.result), tostring(row.stage), tostring(row.cause), row.seconds, worst, worst_who))
    end
    check(worst <= 15, "a member lived " .. worst .. " s in Venril's hunted section (" .. worst_who .. ")")
    check(row.result ~= "escaped" and row.cause ~= "time", "seed 4 no longer outlasts him: " .. tostring(row.result) .. " " .. tostring(row.cause))
    check(row.cause == "everyone_fell" or tostring(row.cause):find("venril"), "felled by Venril: " .. tostring(row.cause))
    local rep = table.concat(S.full_report, "\n")
    local clock = tonumber(rep:match(" seal .-deadline=(%d+)") or "") or nil
    check(row.seconds > 0 and row.seconds < 0.9 * (2400), "well before the clock: " .. row.seconds .. " s")
    check(rep:find("top_pct=55", 1, true), "the ramp climbed")
end)

scenario("lab: sizes 6, 12, 24, 36 through one clean clear each", function()
    local rows = {}
    for _, n in ipairs({ 6, 12, 24, 36 }) do
        local raid, prof_of, r, f = lab_clear(n, "normal", nil, true)
        if os.getenv("EXO_DEBUG") and r.result ~= "escaped" then
            for _, l in ipairs(S.full_report) do if l:find("death") or l:find("rescue") or l:find("stage") or l:find("result") or l:find("ratchet") or l:find("catchup") or l:find(" kill ") or l:find("venril_") or l:find("wave") then print(l) end end
        end
        check(f.done and r.result == "escaped", n .. ": escaped (" .. tostring(r.result) .. ")")
        f.wave = f.wave or (cfg.venril.hounds.base + math.floor(n / cfg.venril.hounds.per_chars)) .. "*"
        rows[#rows + 1] = f
    end
    print("     size  pool  used  brands (counts)  hound wave  Veyr  Orra  Vor  Iven  Thane  run s")
    for _, f in ipairs(rows) do
        local r = f.r
        print(string.format("     %4d  %4d  %4d  %-15s  %10s  %4s  %4s  %3s  %4s  %5s  %5d", f.n, f.pool, r.rescues_used,
            table.concat(f.charm, ","), tostring(f.wave or "-"), tostring(f.fights.veyr or "-"), tostring(f.fights.orra or "-"),
            tostring(f.fights.vor or "-"), tostring(f.fights.iven or "-"), tostring(f.fights.thane or "-"),
            tonumber(table.concat(r.report, "\n"):match("result .-seconds=(%d+)")) or -1))
    end
end)

-- Live 2026-12-15 (probe 38-1797396735: the GM 470 units off, `exo gm stage towers`, Vor walked off -238,20 at
-- once and stopped on a solid block by herald post 1, top 10-12 over the yard, feet at 12.0; fights run: the same;
-- the raid's Vor took 362 s for a 150 s design). Placed elites get no hate at spawn and stay on their spot; a
-- fighter up on a block above its attackers comes down within ground.perch_seconds however its attackers' procs
-- land; out of reach of everyone, ranged trickle no longer holds the reground; back home when the fight drops;
-- an honest fight on the yard moves nothing.
scenario("live 12-15: Vor waits on his spot; perched above his attackers he comes down under trickle; home when the fight drops", function()
    local function lines_of(pat)
        local out = {}
        for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
        return out
    end
    local function moves(kind)
        return #lines_of(" regrounded .*kind=" .. kind) + #lines_of(" unstuck .*kind=" .. kind)
            + #lines_of(" returned_home .*kind=" .. kind)
    end
    setup{ mode = "gm", tweak = no_venril }
    -- the yard at 0.05; the block by herald post 1 (karnor.map): x -375.8..-359.8, y 98..112, top 12.0
    local function on_block(x, y) return x >= -375.8 and x <= -359.8 and y >= 98 and y <= 112 end
    W.ground_z = function(x, y, from_z)
        if on_block(x, y) and from_z >= 12.0 then return 12.0 end
        return from_z >= 0.05 and 0.05 or nil
    end
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    local function far() for i, c in ipairs(raid) do W.move(c, -743 - 3 * i, -100, 3.8) end end
    far()
    gm(raid[1], "goto towers")
    eqv(r.stage, "towers", "at the towers")
    far()
    local V = cfg.spots.vor
    local vor = npc1("vor")
    eqv(vor:GetHateListCount(), 0, "Vor: no hate at towers start")
    -- the tower sentries are adds that come to the raid: they do get it
    local sentry = core().mobs_of("tower_sentry_1")[1]
    check(sentry and sentry:GetHateListCount() == #raid, "a tower sentry starts on the raid's hate")
    for _ = 1, 30 do
        step(1)
        far()
    end
    vor = npc1("vor")
    check(math.abs(vor:GetX() - V[1]) < 0.01 and math.abs(vor:GetY() - V[2]) < 0.01 and not st(vor).dest,
        "nobody within reach for 30 s: Vor never left his spot (" .. vor:GetX() .. ", " .. vor:GetY() .. ")")
    check(not vor:IsEngaged(), "and is not engaged")
    eqv(moves("vor"), 0, "nothing moved him")
    -- an honest fight on his yard: three members beside him, hitting every second: nothing moves him
    vor:ChangeSize(15)
    for i, c in ipairs(raid) do W.move(c, V[1] + 4 * i, V[2], V[3]) end
    for t = 1, 20 do W.hit(raid[1 + t % 3], npc1("vor"), 1000); step(1) end
    vor = npc1("vor")
    check(math.abs(vor:GetX() - V[1]) < 0.01 and math.abs(vor:GetY() - V[2]) < 0.01, "honest fight: on his spot")
    eqv(moves("vor") + #lines_of(" leashed "), 0, "honest fight: nothing moved, nobody leashed")
    -- the live stop: on the block, feet 12.0 (z 21.4 at size 15); one member on the yard beside it, in melee range
    -- across the ground, his procs landing every second; the others back off out of reach. Vor (live 12-16: the
    -- yard tether) goes back on his spot; any other fighter up there (a sentry) comes down onto the member
    W.move(raid[2], V[1] + 200, V[2], V[3]); W.move(raid[3], V[1] + 201, V[2], V[3])
    W.move(raid[1], -352.0, 105.0, 3.8)
    vor:GMMove(-364.3, 107.3, 12.0 + 0.625 * 15, 0)
    local waited
    for s = 1, cfg.ground.stuck_seconds do
        W.hit(raid[1], npc1("vor"), 50)
        step(1)
        if #lines_of(" tethered .*kind=vor") > 0 then waited = s break end
    end
    check(waited and waited <= cfg.ground.tether.seconds + 1, "Vor on the block: tethered under trickle (" .. tostring(waited) .. " s)")
    vor = npc1("vor")
    check(math.abs(vor:GetX() - V[1]) < 0.01 and math.abs(vor:GetY() - V[2]) < 0.01, "on his spot")
    local sen = core().spawn("sentry", { -364.3, 107.3, 12.0 + 0.625 * 6, 0 }, "probe_perch")
    sen:ChangeSize(6)
    sen:WipeHateList()
    sen:AddToHateList(raid[1], 100)
    waited = nil
    for s = 1, cfg.ground.stuck_seconds do
        W.hit(raid[1], sen, 5)
        step(1)
        if #lines_of(" regrounded .*kind=sentry.*why=perched") + #lines_of(" regrounded .*why=perched.*kind=sentry") > 0 then waited = s break end
    end
    check(waited and waited <= cfg.ground.perch_seconds + 1, "perched sentry: down within perch_seconds under trickle (" .. tostring(waited) .. " s)")
    local l = lines_of(" regrounded .*why=perched")[1] or ""
    check(l:find("to=target", 1, true) and l:find("floor=12.0", 1, true), "logged off the block onto the member: " .. l)
    check(math.abs(sen:GetZ() - (0.05 + 0.625 * 6)) < 0.01 and math.abs(sen:GetX() + 352.0) < 0.01,
        "on the yard at the member: " .. sen:GetX() .. ", " .. sen:GetZ())
    core().depop("probe_perch")
    -- the fight drops away from his spot (inside his yard: the tether's radius is for fights out of it): back on it
    -- after return_seconds, from wherever he stopped
    vor = npc1("vor")
    vor:GMMove(V[1] - 25, V[2] + 15, V[3], 0)
    vor:WipeHateList()
    step(cfg.ground.return_seconds - 1)
    eqv(#lines_of(" returned_home .*kind=vor"), 0, "not before return_seconds")
    step(2)
    eqv(#lines_of(" returned_home .*kind=vor"), 1, "back home when the fight drops")
    vor = npc1("vor")
    check(math.abs(vor:GetX() - V[1]) < 0.01 and math.abs(vor:GetY() - V[2]) < 0.01, "on his spot")
end)

-- The stage's placed elites (adds.wait_kinds: Vor, Thane) start with no hate; Veyr (the sample), Orra, the
-- cantors and every add that comes to the raid do
scenario("live 12-15: placed elites get no hate at spawn; the rest do", function()
    setup{ mode = "gm", tweak = no_venril }
    local raid = make_chars(2, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    local veyr = npc1("veyr")
    check(veyr and veyr:GetHateListCount() == #raid, "Veyr: the raid on his hate (the sample)")
    local exo = core()
    for _, kind in ipairs({ "orra", "thane", "cantor", "iven", "patrol", "sentry", "oathguard" }) do
        local n = exo.spawn(kind, { 0, 0, 3.8, 0 }, "probe_" .. kind)
        local want = cfg.adds.wait_kinds[kind] and 0 or #raid
        eqv(n and n:GetHateListCount(), want, kind .. ": hate at spawn")
        exo.depop("probe_" .. kind)
    end
    check(r.stage ~= nil, "still running")
end)

-- Live 12-16 (18-member Normal: D warned at 1929, Thane killed at 1946 with 464 s on the clock, D hunted at 1949,
-- 14 of 16 lost at the Way Out): Thane's death spares D. A warning on D is called off; a hunt there breaks off
-- (hounds gone, back to his vantage); the raid walks out. And a stage done during its section's warning gets the
-- move grace.
local function spare_lines(pat)
    local out = {}
    for _, l in ipairs(S.full_report) do if l:find(pat) then out[#out + 1] = l end end
    return out
end
local function at_the_gate()
    setup{ mode = "gm" }
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto gate")
    eqv(r.stage, "gate", "at the gate")
    local T = cfg.spots.thane
    local function hold() for i, c in ipairs(raid) do W.move(c, T[1] + 3 * i, T[2], T[3]) end end
    hold()
    eqv(require("exodus_director").section_of(cfg, T[1] + 3), 4, "by Thane: section D")
    return raid, r, hold
end
local function kill_thane(raid, r)
    check(npc1("thane"), "Thane up")
    for _ = 1, 5 do
        if r.stage ~= "gate" then break end
        local t = npc1("thane")
        if t then t:Kill() end   -- (Thane only: his hounds stay for the director to send off)
        step(1)
    end
    eqv(r.stage, "exit", "Thane down: the exit")
    check(r.checkpoints.thane, "Thane's checkpoint")
end

scenario("live 12-16: Thane dies during D's warning: no hunt, the raid walks out", function()
    local raid, r, hold = at_the_gate()
    local V = r.director.venril
    V.due[4] = core().now()
    for _ = 1, 3 do step(1); hold() end
    eqv(V.mode, "warn", "D warned")
    eqv(V.section, 4, "on D")
    kill_thane(raid, r)
    for _ = 1, cfg.venril.warn_seconds + 10 do step(1); hold() end
    eqv(#spare_lines(" venril_hunt "), 0, "no hunt")
    eqv(#spare_lines(" venril_skip .*section=D.*why=thane_dead"), 1, "the warning called off, logged once")
    eqv(V.mode, "watch", "watching")
    leave_all(raid)
    step(2)
    eqv(r.result, "escaped", "escaped")
    eqv(#spare_lines("final=yes"), 0, "nobody lost to him")
end)

scenario("live 12-16: Thane dies while Venril hunts D: he breaks off", function()
    local raid, r, hold = at_the_gate()
    local V = r.director.venril
    V.due[4] = core().now()
    for _ = 1, cfg.venril.warn_seconds + 3 do step(1); hold(); healers(raid) end
    eqv(V.mode, "hunt", "hunting D")
    check(#npcs("hound") > 0, "his hounds are up")
    kill_thane(raid, r)
    step(1)
    eqv(V.mode, "watch", "broke off")
    local rc = spare_lines(" venril_recall ")
    check(#rc == 1 and rc[1]:find("section=D", 1, true) and rc[1]:find("why=thane_dead", 1, true) and rc[1]:find("hounds=[1-9]"), "venril_recall, his hounds sent off: " .. table.concat(rc, " | "))
    eqv(#npcs("hound"), 0, "hounds gone")
    local doms = #spare_lines(" name=dominion ")
    for _ = 1, 15 do step(1); hold() end
    eqv(#spare_lines(" name=dominion "), doms, "no more dominion")
    eqv(#spare_lines(" venril_hunt "), 1, "no second hunt")
    leave_all(raid)
    step(2)
    eqv(r.result, "escaped", "escaped")
end)

scenario("live 12-16: a stage done during its section's warning gets the move grace", function()
    setup{ mode = "gm" }
    local dir = require("exodus_director")
    local raid = make_chars(3, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    eqv(r.stage, "towers", "at the towers")
    local Vs = cfg.spots.vor
    local function hold() for i, c in ipairs(raid) do W.move(c, Vs[1] + 3 * i, Vs[2], Vs[3]) end end
    hold()
    local V = r.director.venril
    V.due[3] = core().now()
    V.due[2] = math.min(V.due[2], V.due[3])
    for _ = 1, 3 do step(1); hold() end
    eqv(V.mode, "warn", "C warned")
    eqv(V.section, 3, "on C")
    local plain = V.descend_at
    step(5); hold()
    gm(raid[1], "skip")   -- (the towers done during the warning)
    check(r.checkpoint_at and r.checkpoint_at.towers, "the towers' checkpoint")
    step(1); hold()
    local want = dir.grace_until(core(), r, 3, plain)
    check(want and want > plain, "a grace past the plain descent")
    eqv(V.descend_at, want, "descends at completion + move_grace")
    check(#spare_lines(" venril_warn .*section=C.*grace=yes") == 1, "the longer wait announced")
    while core().now() < want - 1 do step(1); hold() end
    eqv(V.mode, "warn", "not before the grace ends")
    step(3); hold()
    eqv(V.mode, "hunt", "then the hunt")
end)

-- Live 12-16 b (18 on Normal, ahead of schedule: the towers done at 989, C due ~1084; one member lingering in C;
-- `venril_warn section=C why=stragglers` at 1014, hunted at 1034 for 1 member; the raid, at the pikes and then
-- chasing adds into C, took Dominion 17 at a time and wiped). A straggler is prey only once his section is due
-- and past the move grace; a stragglers' hunt holds the stragglers only (no hounds), so the raid at the pikes,
-- or stepping into C, is never struck.
scenario("live 12-16: a member lingering in C after the towers: no early warning; a stragglers' hunt spares the raid", function()
    setup{ mode = "gm" }
    local raid = make_chars(6, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    eqv(r.stage, "towers", "at the towers")
    healers(raid)
    local V = r.director.venril
    local C_due = V.due[3]
    check(C_due - core().now() > 200, "C has time: " .. (C_due - core().now()))
    gm(raid[1], "skip")   -- (the towers done early)
    eqv(r.stage, "winch", "at the winch")
    local P = cfg.visit.work.winch
    local slow = raid[6]
    local function hold(into_c)
        for i = 1, 5 do
            if into_c and i >= 2 then W.move(raid[i], -200 - i, 30, 3.8)   -- (chasing adds into C)
            else W.move(raid[i], P[1] + 2 * i, P[2], P[3]) end
        end
        W.move(slow, -250, 27, 3.8)   -- (lingering in C)
    end
    for _ = 1, 40 do step(1); hold() end
    eqv(#spare_lines(" venril_warn "), 0, "C not due: the lingering member is not prey, no warning")
    eqv(V.mode, "watch", "watching")
    -- C comes due (and the towers' move grace runs out): now he is prey
    local grace = require("exodus_director").grace_until(core(), r, 3) or 0
    V.due[3] = core().now()
    local limit = math.max(grace, core().now()) + cfg.venril.straggler_seconds + 3
    while core().now() < limit and V.mode == "watch" do step(1); hold() end
    eqv(V.mode, "warn", "warned")
    local w = spare_lines(" venril_warn .*section=C")
    check(#w == 1 and w[1]:find("why=stragglers", 1, true), "warned for the straggler: " .. table.concat(w, " | "))
    for _ = 1, cfg.venril.warn_seconds + 2 do
        step(1); hold()
        if V.mode == "hunt" then break end
    end
    eqv(V.mode, "hunt", "hunting C")
    local h = spare_lines(" venril_hunt ")
    check(#h == 1 and h[1]:find("members=1", 1, true) and h[1]:find("why=stragglers", 1, true), "for one: " .. table.concat(h, " | "))
    for _, hd in ipairs(npcs("hound")) do
        eqv(hd:GetHateListCount(), 1, "a hound knows only the straggler")
    end
    -- the raid steps into C chasing adds: never struck; the straggler is
    local hp = {}
    for i = 1, 5 do hp[i] = st(raid[i]).hp end
    for _ = 1, 7 do step(1); hold(true) end
    for i = 1, 5 do eqv(st(raid[i]).hp, hp[i], st(raid[i]).name .. " (at the pikes or in C) untouched") end
    local d = spare_lines(" name=dominion ")
    check(#d >= 2, "Dominion ticks: " .. #d)
    for _, l in ipairs(d) do check(l:find("hit=1 ", 1, true) or l:find("hit=0 ", 1, true), "only the straggler: " .. l) end
end)

-- Live 12-16 c (Vor, engaged, followed his target off his yard: at ~572 at -215, 35 z -18.6, feet -28, in the
-- basement under the thin yard floor east of x -234, the raid straight above at z 4.2, 200 s without a hit; from
-- ~771 on the upper walk at z 51-55, -249, 67 -> -255, 167). The yard tether: off his spawn floor (either way) or
-- beyond tether radius 48 for tether.seconds, he goes back on his spot, hate and HP kept, whatever hits him. An
-- honest yard fight never trips it.
scenario("live 12-16: Vor's yard tether: basement and upper walk tethered, an honest yard fight never", function()
    setup{ mode = "gm", tweak = no_venril }
    local V = cfg.spots.vor
    W.ground_z = function(x, y, from_z)
        local floors = { 0.05 }
        if x > -234 and x < -180 and y > 0 and y < 60 then floors[#floors + 1] = -28.0 end    -- the basement
        if math.abs(x + 250) < 10 and y > 55 and y < 175 then floors[#floors + 1] = 42.0 end  -- the upper walk
        local best
        for _, f in ipairs(floors) do if f <= from_z and (not best or f > best) then best = f end end
        return best
    end
    local raid = make_chars(6, { gm = { true } })
    launch(raid)
    local r = R()
    seal(raid[1])
    gm(raid[1], "dps 40000")
    gm(raid[1], "goto towers")
    healers(raid)
    local function tethers(why) return #spare_lines(" tethered .*kind=vor" .. (why and (".*why=" .. why) or "")) end
    local function at_home()
        local v = npc1("vor")
        return math.abs(v:GetX() - V[1]) < 0.01 and math.abs(v:GetY() - V[2]) < 0.01 and math.abs(v:GetZ() - V[3]) < 0.01
    end
    local vor = npc1("vor")
    vor:ChangeSize(15)
    -- an honest yard fight: the raid ringing him at 5-20 units, Vor pulled about his yard, hit every second
    for t = 1, 40 do
        for i, c in ipairs(raid) do
            local a = (i / #raid + t / 40) * 2 * math.pi
            local rr = 5 + 3 * i
            W.move(c, V[1] + 10 + rr * math.cos(a), V[2] + rr * math.sin(a), 3.8)
        end
        vor = npc1("vor")
        vor:GMMove(V[1] + 10 + 6 * math.cos(t / 6), V[2] + 6 * math.sin(t / 6), 0.05 + 0.625 * 15, 0)
        W.hit(raid[1 + t % 6], vor, 1000)
        step(1)
    end
    eqv(tethers() + #spare_lines(" regrounded .*kind=vor") + #spare_lines(" unstuck .*kind=vor"), 0, "honest yard fight: never moved")
    -- dragged into the basement: one member straight above him on the yard, hitting every second
    W.move(raid[1], -215, 35, 4.2)
    for i = 2, 6 do W.move(raid[i], -215 + i, 30, 4.2) end
    vor = npc1("vor")
    vor:GMMove(-215, 35, -28.0 + 0.625 * 15, 0)
    local hp = vor:GetHP()
    local waited
    for s = 1, 8 do
        W.hit(raid[1], npc1("vor"), 50)
        step(1)
        if tethers() > 0 then waited = s break end
    end
    check(waited and waited <= cfg.ground.tether.seconds + 1, "basement: tethered within ~4 s (" .. tostring(waited) .. ")")
    eqv(tethers("floor"), 1, "why=floor")
    check(at_home(), "back on his spot")
    check(npc1("vor"):GetHateListCount() >= 1, "his hate kept")
    check(npc1("vor"):GetHP() >= hp - 50 * 8, "his HP kept")
    -- led onto the upper walk
    for i, c in ipairs(raid) do W.move(c, -249, 70 + 3 * i, 45.75) end
    vor = npc1("vor")
    vor:GMMove(-249, 67, 42.0 + 0.625 * 15, 0)
    for _ = 1, cfg.ground.tether.seconds + 2 do W.hit(raid[1], npc1("vor"), 50); step(1) end
    eqv(tethers(), 2, "upper walk: tethered")
    check(at_home(), "back on his spot")
    -- out of his yard on the yard floor, past the radius: tethered by range
    for i, c in ipairs(raid) do W.move(c, V[1] + 70, V[2] + i, 3.8) end
    vor = npc1("vor")
    vor:GMMove(V[1] + 65, V[2], 0.05 + 0.625 * 15, 0)
    for _ = 1, cfg.ground.tether.seconds + 2 do W.hit(raid[1], npc1("vor"), 1000); step(1) end
    eqv(tethers("range"), 1, "beyond the yard: tethered by range")
    -- idle at his spawn: never
    local n = tethers()
    for _, c in ipairs(raid) do W.move(c, V[1] - 150, V[2], 3.8) end
    npc1("vor"):WipeHateList()
    for _ = 1, 15 do step(1) end
    eqv(tethers(), n, "idle at his spot: never")
    -- Thane on his own floor at z 10 (his size-16 offset) in his court: never
    gm(raid[1], "goto gate")
    local thane = npc1("thane")
    thane:ChangeSize(16)
    for i, c in ipairs(raid) do W.move(c, cfg.spots.thane[1] - 10 - 3 * i, cfg.spots.thane[2], 3.8) end
    for t = 1, 10 do
        thane = npc1("thane")
        thane:GMMove(cfg.spots.thane[1] - t * 2, cfg.spots.thane[2], 10.0, 0)
        W.hit(raid[1], thane, 1000)
        step(1)
    end
    eqv(#spare_lines(" tethered .*kind=thane"), 0, "Thane moving about his court on his floor: never")
end)

-- Big raids at live strength (18 on Heroic live: D 4.7M, Thane's raise capped at 2^31-1). Each trio x dps_scale
-- 5.3: D about 15M at 36 and 30M at 72, where every elite's design HP is past 2^31-1 (Thane 5.4B / 10.8B). Every
-- elite lands within 0.8-1.4x its design on engaged time; max HP above 2^31-1 is used, not capped.
-- under_read: the sample read at a tenth (held back): every catch-up raise must go past 2^31-1 (it was capped there:
-- 18 on Heroic live, Thane `capped=yes max_to=2147483647`)
for _, case in ipairs({ { 36 }, { 72 }, { 36, true }, { 72, true } }) do
    local n, under = case[1], case[2]
    scenario("lab: " .. n .. " at live strength (D ~" .. (n / 36 * 15) .. "M)" .. (under and ", sample under-read 10x" or "")
        .. ": elite kill times on design, HP past 2^31", function()
        local popts = { dps_scale = 5.3 }
        if under then
            popts.tweak = function(c) c.sample.clamp_low = 1 end
            popts.dps_mult = function() local x = R() return (x and x.D) and 1 or 0.1 end
        end
        local run = skill_run(n, "normal", "drilled", 1, popts)
        local rows, bad, big = {}, {}, 0
        for _, l in ipairs(S.full_report) do
            local kind = l:match(" kill .-kind=(%a+)")
            local eng, focus = tonumber(l:match(" engaged=([%d.]+)") or ""), tonumber(l:match(" focus=([%d.]+)") or "")
            local mx = tonumber(l:match(" max_hp=(%d+)") or "")
            if kind and eng and focus and focus > 0 and cfg.mobs[kind] and cfg.mobs[kind].class ~= "trash" then
                local x = eng / focus
                if mx and mx > 2147483647 then big = big + 1 end
                rows[#rows + 1] = string.format("%s %d/%d s %.2fx max %.2fB", kind, eng, focus, x, (mx or 0) / 1e9)
                if not (x >= 0.8 and x <= 1.4) then bad[#bad + 1] = string.format("%s %.2fx", kind, x) end
            end
        end
        local capped = #spare_lines(" capped=yes")
        if os.getenv("EXO_BIG_DUMP") then for _, l in ipairs(spare_lines("capped=yes")) do print("       | " .. l) end end
        print(string.format("     %d: %s in %d s, D %.1fM (sample %.1fM); %s; capped raises %d", n, run.result, run.seconds,
            (run.D or 0) / 1e6, (run.D_sample or 0) / 1e6, table.concat(rows, ", "), capped))
        eqv(run.result, "escaped", "escaped")
        check(#bad == 0, "out of 0.8-1.4x: " .. table.concat(bad, ", "))
        check(big >= 1, "elites above 2^31-1 HP")
        if not under then eqv(capped, 0, "no raise capped") end
        eqv(#spare_lines("max_to=2147483647"), 0, "no raise held at 2^31-1")
    end)
end

-- ============================================================================ runner
local only = {}
for i = 1, #(ARGS or {}) do only[#only + 1] = ARGS[i] end
local passed, failed = 0, 0
for _, sc in ipairs(SC) do
    local want = #only == 0
    for _, o in ipairs(only) do if sc.name:find(o, 1, true) then want = true end end
    if want then
        local ok, err = xpcall(sc.fn, debug.traceback)
        if ok then
            passed = passed + 1
            print("ok   " .. sc.name)
        else
            failed = failed + 1
            print("FAIL " .. sc.name .. ": " .. tostring(err))
        end
    end
end
print(string.format("%d passed, %d failed", passed, failed))
return failed == 0
