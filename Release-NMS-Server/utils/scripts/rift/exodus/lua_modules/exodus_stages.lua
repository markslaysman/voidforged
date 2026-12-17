-- ============================================================================
-- EXODUS STAGES (exodus_stages.lua)
-- Deploy to: lua_modules/exodus_stages.lua
--
-- The run's objectives in order: captains -> lock -> towers -> winch -> gate -> exit.
-- Stateless: every function takes the core table `exo` and the run state `R`. Working state lives in
-- R.riddle, R.towers, R.winch, R.gate and R.exit as plain data (R is saved and reloaded), so nothing here
-- keeps an engine object across ticks. Timed actions (tower channels, winch segments) are timestamps
-- checked by the controller's 1 s tick.
--
-- Player commands (stages.on_say): exo answer <post> <gesture> <nonce> | exo hint | exo guide [confirm] |
-- exo channel west|east | exo bell <n> | exo pikes / exo draw (exo winch) | exo ring / exo break (exo lever) |
-- exo confirm | exo leave
-- Build 8 names: the winch prop is the_Gate_Pikes (twelve pikes bar the gate chain, worked loose one at a time:
-- the 12 segments), the lever is the_Warding_Ring (Venril's ward on the last pike: broken at the far end of the
-- bridge while another member draws the last pike: the old lever + confirm). Internal keys (stage "winch", kinds
-- "winch"/"lever", R.winch, log events winch_*/lever*) are unchanged; exo winch / exo lever still work, unlisted.
-- ============================================================================

local riddle = require("exodus_riddle")
local text = require("exodus_text")

local stages = {}

local C_INFO, C_BAD = 15, 13
local ROMAN = { "I", "II", "III" }
local GESTURES = { "bow", "kneel", "salute" }
local SIDES = { "west", "east" }
local OTHER = { west = "east", east = "west" }
local MOVE_LIMIT = 5       -- units an operator may drift before a channel or segment breaks
local PROMPT_EVERY = 15    -- seconds between proximity prompts for the same prop and character

-- ---------------------------------------------------------------------------- small helpers
local function words_of(msg)
    local out = {}
    for w in string.gmatch(string.lower(msg or ""), "%S+") do out[#out + 1] = w end
    return out
end

local function name_of(R, id)
    local m = R.roster and R.roster[id]
    return (m and m.name ~= "" and m.name) or ("#" .. tostring(id))
end

local function status_of(R, id)
    local m = R.roster and R.roster[id]
    return m and m.status
end

local function count_active(R)
    local n = 0
    for _, m in pairs(R.roster or {}) do if m.status == "active" then n = n + 1 end end
    return n
end

-- char id -> member entry ({ id, name, status, client })
local function member_map(exo)
    local out = {}
    for _, m in ipairs(exo.members()) do out[m.id] = m end
    return out
end

local function living_ids(exo)
    local out = {}
    for _, c in ipairs(exo.living_clients()) do out[c:CharacterID()] = c end
    return out
end

-- The caller must be an active, living roster member; returns their char id or nil plus the reason
local function actor(exo, R, client)
    local id = client:CharacterID()
    if status_of(R, id) ~= "active" then return nil, "Only active members of this escape can do that." end
    if not living_ids(exo)[id] then return nil, "You must be alive to do that." end
    return id
end

local function link(exo, text, label) return exo.link(text, label) end

-- The table holding the current stage's working state (for prompt bookkeeping)
local function stage_table(R)
    local s = R.stage
    if s == "captains" or s == "lock" then return R.riddle end
    if s == "towers" then return R.towers end
    if s == "winch" then return R.winch end
    if s == "gate" then return R.gate end
    if s == "exit" then return R.exit end
    return nil
end

-- Leave a stage: bank its checkpoint (once per name in core) and move on
local function advance(exo, checkpoint, next_stage)
    if checkpoint then exo.checkpoint(checkpoint) end
    exo.set_stage(next_stage)
end

-- ---------------------------------------------------------------------------- tracked spawns
-- A stage's mobs are remembered by tag ({ kind, spot }) with their deaths, so a re-enter after a reload
-- brings back exactly what was up and not killed.
local function spawn_tracked(exo, T, kind, spot, tag)
    T.spawned = T.spawned or {}
    T.killed = T.killed or {}
    if T.killed[tag] or #exo.mobs_of(tag) > 0 then return nil end
    T.spawned[tag] = { kind = kind, spot = { spot[1], spot[2], spot[3], spot[4] } }
    return exo.spawn(kind, spot, tag)
end

local function respawn_tracked(exo, T)
    for tag, s in pairs(T.spawned or {}) do spawn_tracked(exo, T, s.kind, s.spot, tag) end
end

-- Props are never "killed": ensure one is up
local function spawn_prop(exo, kind, spot, tag)
    if #exo.mobs_of(tag) > 0 then return nil end
    return exo.spawn(kind, spot, tag)
end

-- ---------------------------------------------------------------------------- sentry waves (cfg.waves)
local function time_scale(exo) return exo.time_scale and exo.time_scale() or 1 end

-- Pure: how many sentries and how much focus each, for a wave of cfg.waves[name] against `living` members
function stages.wave_size(cfg, name, living)
    local w = cfg.waves[name]
    local count = math.max(1, math.min(w.max, math.ceil(living / w.per_living)))
    return count, math.max(w.min_focus, w.focus_total / count)
end

-- Members holding a standard or turning the winch (char id set)
local function operators(R)
    local set = {}
    for _, h in pairs((R.towers and R.towers.ch) or {}) do if type(h) == "table" and h.char_id then set[h.char_id] = true end end
    if R.winch and R.winch.seg and R.winch.seg.char_id then set[R.winch.seg.char_id] = true end
    return set
end

stages.operators = operators

-- A fresh add goes for the nearest living member who is not holding a standard or turning the winch (initial
-- hate cfg.waves.lure_hate); with nobody else alive, the engine's own aggro decides
local function lure(exo, R, npc)
    if not npc then return end
    local ops, best, best_d = operators(R), nil, nil
    for _, c in ipairs(exo.living_clients()) do
        if not ops[c:CharacterID()] then
            local dx, dy = c:GetX() - npc:GetX(), c:GetY() - npc:GetY()
            local d = dx * dx + dy * dy
            if not best_d or d < best_d then best, best_d = c, d end
        end
    end
    if best then npc:AddToHateList(best, exo.cfg.waves.lure_hate or 1000) end
end
stages.lure = lure

-- Build 11 correction: a repeating wave's cap (cfg.waves[name].cap): how many more of its sentries may come
-- now (nil: no cap)
local function wave_room(exo, name)
    local cap = exo.cfg.waves[name] and exo.cfg.waves[name].cap
    if not cap then return nil end
    return math.max(0, cap - #exo.mobs_of("wave_" .. name))
end

-- A wave due now that must wait: its cap is alive (logged wave_held once per wait)
local function wave_held(exo, R, name)
    local room = wave_room(exo, name)
    R.wave_held = R.wave_held or {}
    if room == nil or room > 0 then R.wave_held[name] = nil return false end
    if not R.wave_held[name] then
        R.wave_held[name] = true
        exo.log("wave_held", { name = name, alive = #exo.mobs_of("wave_" .. name) })
    end
    return true
end
stages.wave_held = wave_held

-- One wave at one of the two add pads of the section holding `spot` (picked per wave), sized for the members
-- free to fight it: living (exo gm size: its living share) minus `reserved` (the standards' two holders, the
-- winch's turner). Returns the count made (0: nobody free while a hold runs, see the callers).
local function wave(exo, R, name, spot, reserved)
    local cfg = exo.cfg
    local idx = 1
    for i, sec in ipairs(cfg.sections) do if spot[1] >= sec.min_x then idx = i end end
    local pads = cfg.add_pads[cfg.sections[idx].name]
    local pad = pads[exo.rand(1, #pads)]
    local living = #exo.living_clients()
    if exo.eff_living then living = exo.eff_living(living) end   -- (exo gm size)
    local free = math.max(0, living - (reserved or 0))
    local count, focus = stages.wave_size(cfg, name, math.max(1, free))
    local room = wave_room(exo, name)
    if room then count = math.min(count, room) end   -- (the cap: a partial wave fills up to it)
    local made = 0
    for k = 1, count do
        local npc = exo.spawn("sentry", { pad[1] + (k - 1) % 3 * 3, pad[2] + math.floor((k - 1) / 3) * 3, pad[3], pad[4] },
            "wave_" .. name, focus)
        if npc then made = made + 1; lure(exo, R, npc) end
    end
    exo.log("wave", { name = name, count = made, focus = focus, free = free })
    return made
end
stages.wave = wave

-- Small-group rules: a test run, or a GM-mode run down to one living member, may hold both standards and pull
-- and confirm the lever alone (test values)
local function solo_ok(exo, R)
    return R.test or (R.mode == "gm" and #exo.living_clients() <= 1)
end

-- Members free to fight beside `reserved` operators: living (exo gm size: its living share) minus them
function stages.free_members(exo, R, reserved)
    local living = #exo.living_clients()
    if exo.eff_living then living = exo.eff_living(living) end
    return math.max(0, living - reserved)
end

-- Members the standards need: 2, or 1 when one member may hold both (solo rules)
local function holders_needed(exo, R)
    if solo_ok(exo, R) and exo.cfg.test.solo_channels and #exo.living_clients() <= 1 then return 1 end
    return 2
end

-- ---------------------------------------------------------------------------- operator holds
-- A hold (tower channel or winch segment) is { char_id, started_at, x, y }. Returns why it broke, or nil.
local function hold_break(R, hold, M, living)
    local id = hold.char_id
    local st = status_of(R, id)
    if st == "retired" then return "withdrew" end
    local m = M[id]
    if st ~= "active" or not m or not m.client then return "left" end
    if not living[id] then return "fell" end
    if R.hit_at and R.hit_at[id] and R.hit_at[id] >= hold.started_at then return "was struck" end
    local c = m.client
    local dx, dy = c:GetX() - hold.x, c:GetY() - hold.y
    if dx * dx + dy * dy > MOVE_LIMIT * MOVE_LIMIT then return "moved" end
    return nil
end

local function new_hold(client, id, now)
    return { char_id = id, started_at = now, x = client:GetX(), y = client:GetY() }
end

-- ============================================================================ captains + lock (R.riddle)
local function ensure_riddle(exo, R)
    if not R.riddle then R.riddle = riddle.generate(exo.rand) end
    local r = R.riddle
    r.readers = r.readers or {}
    r.haters = r.haters or {}
    r.guide_ask = r.guide_ask or {}
    return r
end

local function new_nonce(exo, old)
    local n = exo.rand(1000, 9999)
    if n == old then n = n + 1 end
    return n
end

local FRAGMENT_LABEL = { a = "first", b = "second" }
local function fragment_text(r, key) return (key == "a") and r.clue_a or r.clue_b end

local function send_fragment(exo, R, key, M)
    local r = R.riddle
    local id = r.readers[key]
    local m = id and (M or member_map(exo))[id]
    if m and m.client then
        exo.msg(m.client, C_INFO, "You hold the " .. FRAGMENT_LABEL[key] .. " torn order: " .. fragment_text(r, key))
    end
end

-- The living clients highest on an npc's hate list, most hate first (pets and dead members skipped)
local function top_haters(exo, npc)
    local living = living_ids(exo)
    local list = {}
    for e in npc:GetHateList().entries do
        local ent = e.ent
        if ent and ent.valid and ent:IsClient() then
            local id = ent:CastToClient():CharacterID()
            if living[id] then list[#list + 1] = { id = id, hate = e.hate } end
        end
    end
    table.sort(list, function(a, b) return a.hate > b.hate end)
    local ids = {}
    for i = 1, math.min(#list, 3) do ids[i] = list[i].id end
    return ids
end

-- First living id in `ranked` other than `exclude`; else any living member other than it; else anyone living
local function pick_reader(exo, ranked, exclude)
    local living = living_ids(exo)
    for _, id in ipairs(ranked or {}) do
        if living[id] and id ~= exclude then return id end
    end
    local fallback
    for _, c in ipairs(exo.living_clients()) do
        local id = c:CharacterID()
        if id ~= exclude then return id end
        fallback = id
    end
    return fallback
end

local function give_fragment(exo, R, key, ranked, exclude, captain)
    local r = R.riddle
    local id = pick_reader(exo, ranked, exclude)
    if not id then return end
    r.readers[key] = id
    exo.tell_all(C_INFO, name_of(R, id) .. " finds a torn order on " .. captain .. "'s body.")
    send_fragment(exo, R, key)
    exo.log("reader", { which = key, char = id })
end

-- A reader who is no longer active hands the fragment to another active member in zone
local function watch_readers(exo, R)
    local r = R.riddle
    for _, key in ipairs({ "a", "b" }) do
        local id = r.readers[key]
        if id and status_of(R, id) ~= "active" then
            local other = r.readers[(key == "a") and "b" or "a"]
            local pick
            for _, c in ipairs(exo.active_clients()) do
                local cid = c:CharacterID()
                if cid ~= other then pick = cid break end
                pick = pick or cid
            end
            if pick and pick ~= id then
                r.readers[key] = pick
                exo.tell_all(C_INFO, name_of(R, id) .. " is gone: the " .. FRAGMENT_LABEL[key] ..
                    " torn order passes to " .. name_of(R, pick) .. ".")
                send_fragment(exo, R, key)
                exo.log("reader", { which = key, char = pick, replaces = id })
            end
        end
    end
end

-- The responder: anyone active and alive; with 3+ active members, not a reader
local function responder_ok(R, id)
    if count_active(R) < 3 then return true end
    local rd = R.riddle.readers
    return rd.a ~= id and rd.b ~= id
end

local function near_post(exo, client)
    for _, spot in ipairs(exo.cfg.spots.posts) do
        if exo.near(client, spot) then return true end
    end
    return false
end

local function open_lock_door(exo, client)
    local door = eq.get_entity_list():FindDoor(exo.cfg.spots.lock_door)
    if door and door.valid then
        door:SetDisableTimer(true)   -- stays open
        door:ForceOpen(client, true)
    else
        exo.log("door_missing", { door = exo.cfg.spots.lock_door })
    end
end

local function spawn_orra(exo, R)
    R.riddle.orra_up = true
    exo.spawn("orra", exo.cfg.spots.orra, "orra")
    exo.tell_all(C_BAD, "Captain Orra steps over her fallen guard.")
end

local function enter_captains(exo, R)
    local r = ensure_riddle(exo, R)
    -- After a reload: bring back the captain still to be fought (Veyr only once measured; core spawns him at the seal);
    -- a chamber guard cut short by the reload is not brought back: Orra comes at once
    if R.D and not r.veyr_dead and #exo.mobs_of("veyr") == 0 then exo.spawn("veyr", exo.cfg.spots.veyr, "veyr") end
    if r.veyr_dead and not r.orra_dead and #exo.mobs_of("orra") == 0 then spawn_orra(exo, R) end
end

-- Between the captains: the chamber guard; Orra comes when it is down
local function tick_captains_wave(exo, R)
    local r = R.riddle
    if r.veyr_dead and not r.orra_up and #exo.mobs_of("wave_chamber") == 0 then spawn_orra(exo, R) end
end

local function enter_lock(exo, R, now)
    local cfg = exo.cfg
    local r = ensure_riddle(exo, R)
    -- A stage jump skips the captains: hand out the fragments to whoever is there
    if not r.readers.a then r.readers.a = pick_reader(exo, nil, nil) end
    if not r.readers.b then r.readers.b = pick_reader(exo, nil, r.readers.a) end
    r.open_at = r.open_at or now
    r.nonce = r.nonce or new_nonce(exo, nil)
    r.prompted = {}
    for i, spot in ipairs(cfg.spots.posts) do
        local npc = spawn_prop(exo, "post", spot, "post_" .. i)
        if npc then npc:TempName("Oath_Post_" .. ROMAN[i]) end
    end
    text.send(exo, "oath_wake", { oath = r.oath })
    text.send(exo, "oath_readers")
    local M = member_map(exo)
    send_fragment(exo, R, "a", M)
    send_fragment(exo, R, "b", M)
end

local function answer_grid(exo, r)
    local lines = {}
    for p = 1, 3 do
        local parts = { "Post " .. ROMAN[p] .. ":" }
        for _, g in ipairs(GESTURES) do
            parts[#parts + 1] = link(exo, "exo answer " .. p .. " " .. g .. " " .. r.nonce, g)
        end
        lines[#lines + 1] = table.concat(parts, " ")
    end
    return lines
end

local function say_answer(exo, R, client, w, now)
    local cfg = exo.cfg
    local r = R.riddle
    if R.stage ~= "lock" or not r or r.solved then
        exo.msg(client, C_BAD, "The oath posts are not listening now.")
        return
    end
    if tostring(r.nonce) ~= w[5] then
        exo.msg(client, C_BAD, "That answer link is out of date: use the one in exo status.")
        return
    end
    local id, why = actor(exo, R, client)
    if not id then exo.msg(client, C_BAD, why) return end
    if r.lockout_until and now < r.lockout_until then
        exo.msg(client, C_BAD, "The posts are silent: try again in " .. (r.lockout_until - now) .. " seconds.")
        return
    end
    if not responder_ok(R, id) then
        exo.msg(client, C_BAD, "A reader cannot answer: tell your fragment to another member.")
        return
    end
    if not near_post(exo, client) then
        exo.msg(client, C_BAD, "Too far: stand by an oath post to answer.")
        return
    end
    local post = tonumber(w[3])
    local gesture = w[4]
    if not post or post < 1 or post > 3 or not (gesture == "bow" or gesture == "kneel" or gesture == "salute") then
        exo.msg(client, C_BAD, "Answer with a post (1 to 3) and bow, kneel or salute.")
        return
    end
    local said = name_of(R, id) .. " answers post " .. ROMAN[post] .. " with a " .. gesture .. "."
    if not riddle.check(r, post, gesture) then
        r.nonce = new_nonce(exo, r.nonce)
        r.lockout_until = now + cfg.lock.lockout_seconds
        r.wrong = (r.wrong or 0) + 1
        exo.tell_all(C_BAD, said .. " Wrong: the castle stirs. The posts are silent for " ..
            cfg.lock.lockout_seconds .. " seconds.")
        exo.log("oath_wrong", { char = id, post = post, gesture = gesture })
        exo.add_alarm(cfg.lock.wrong_alarm, "wrong oath")
        return
    end
    r.solved = true
    exo.tell_all(C_INFO, said .. " Far down the passage east of the chamber, the lock on the tower door turns: the way to the towers is open.")
    exo.log("oath_right", { char = id, wrong = r.wrong or 0, guided = R.flags and R.flags.guided and 1 or 0 })
    open_lock_door(exo, client)
    advance(exo, "lock", "towers")
end

local function say_hint(exo, R, client, now)
    local r = R.riddle
    if R.stage ~= "lock" or not r or r.solved then exo.msg(client, C_BAD, "There is no oath to hint at now.") return end
    local wait = r.open_at + exo.cfg.lock.hint_seconds - now
    if wait > 0 then exo.msg(client, C_BAD, "The hint comes in " .. wait .. " seconds.") return end
    if not r.hint_shown then
        r.hint_shown = true
        exo.tell_all(C_INFO, "Hint: " .. r.hint)
        exo.log("hint", { char = client:CharacterID() })
    else
        exo.msg(client, C_INFO, "Hint: " .. r.hint)
    end
end

local function say_guide(exo, R, client, confirm, now)
    local r = R.riddle
    if R.stage ~= "lock" or not r or r.solved then exo.msg(client, C_BAD, "There is no oath to guide now.") return end
    local wait = r.open_at + exo.cfg.lock.guided_seconds - now
    if wait > 0 then exo.msg(client, C_BAD, "The guided answer comes in " .. wait .. " seconds.") return end
    local id = client:CharacterID()
    if R.flags.guided then exo.msg(client, C_INFO, "Guided: " .. r.guided) return end
    if not confirm then
        r.guide_ask[id] = now
        exo.msg(client, C_BAD, "The guided answer caps the rating at Silver. Sure? " ..
            link(exo, "exo guide confirm", "yes, guide us"))
        return
    end
    if not r.guide_ask[id] then
        exo.msg(client, C_BAD, "Click the guide link first: it caps the rating at Silver.")
        return
    end
    R.flags.guided = true
    exo.tell_all(C_INFO, name_of(R, id) .. " asks for guidance (rating capped at Silver). " .. r.guided)
    exo.log("guided", { char = id })
end

-- ============================================================================ towers (R.towers)
-- The partner window and whether one side may fill alone. Build 7: the test rules (one character holds both, a
-- 30 s partner window) are for a lone tester or a small GM test group only; a test-mode run of a real roster
-- (min_roster or more living) plays the real rules (live raid test, 18 in test mode: each standard filled on its
-- own, "east done" with no west channel at all)
local function tower_rules(exo, R)
    local cfg = exo.cfg
    if solo_ok(exo, R) then
        local living = #exo.living_clients()
        if living <= 1 then return cfg.test.tower_sync_seconds, cfg.test.solo_channels end
        if living < (cfg.min_roster or 6) then return cfg.test.tower_sync_seconds, false end
    end
    return cfg.towers.sync_seconds, false
end

local function hold_need(exo) return exo.cfg.towers.hold_seconds * time_scale(exo) end

local function bell_links(exo, b)
    local parts = {}
    for i, opt in ipairs(b.options) do
        parts[#parts + 1] = link(exo, "exo bell " .. i, i .. ": " .. table.concat(opt, ", "))
    end
    return table.concat(parts, " ")
end

local function announce_bell(exo, T)
    local b = T.bell
    text.send(exo, "bell_tolls", { beats = table.concat(b.beats, ", "), rule = b.rule_text, secs = exo.cfg.bell.seconds })
    exo.tell_all(C_INFO, bell_links(exo, b))
end

local function bell_result(exo, R, ok, why)
    local T = R.towers
    T.bell_done = true
    R.flags.bell = ok
    exo.log("bell", { ok = ok and 1 or 0, why = why })
    if ok then
        exo.tell_all(C_INFO, "The bell's answer rings true.")
    else
        exo.tell_all(C_BAD, "The bell answer " .. why .. ": the castle stirs.")
        exo.add_alarm(exo.cfg.bell.alarm, "bell")
    end
    advance(exo, "towers", "winch")
end

local function towers_passed(exo, R, now)
    local T = R.towers
    T.passed = true
    exo.tell_all(C_INFO, "Both standards blaze as one.")
    exo.log("towers_synced", {})
    if R.difficulty == "heroic" then
        T.bell = riddle.bell_generate(exo.rand)
        T.bell_at = now
        announce_bell(exo, T)
    else
        advance(exo, "towers", "winch")
    end
end

local function enter_towers(exo, R, now)
    local cfg = exo.cfg
    R.towers = R.towers or {}
    local T = R.towers
    -- channels in progress cannot survive a reload; the fills, a passed pair and its bell facts do
    T.ch, T.prompted, T.held_at = {}, {}, {}
    T.fill = T.fill or { west = 0, east = 0 }
    T.next_wave = now + cfg.waves.towers.every * time_scale(exo)
    spawn_tracked(exo, T, "sentry", cfg.spots.tower_sentries[1], "tower_sentry_1")
    spawn_tracked(exo, T, "sentry", cfg.spots.tower_sentries[2], "tower_sentry_2")
    spawn_tracked(exo, T, "vor", cfg.spots.vor, "vor")
    for _, side in ipairs(SIDES) do spawn_prop(exo, "standard", cfg.spots.standards[side], "standard_" .. side) end
    if T.bell and not T.bell_done then
        T.bell_at = now
        announce_bell(exo, T)
    elseif not T.passed then
        text.send(exo, "towers_enter", { secs = math.floor(hold_need(exo) + 0.5) })
    end
end

local function vor_down(exo, R)
    local T = R.towers
    if not exo.cfg.towers.need_vor then return true end
    return (T.killed and T.killed.vor) or (T.spawned and T.spawned.vor and #exo.mobs_of("vor") == 0) or false
end

local function pct(fill, need) return math.min(100, math.floor(100 * fill / math.max(need, 1e-9))) end

-- Build 12: stalls readable from the log alone. Each living npc of `tag` as "id@x,y/d" (d: distance to the
-- nearest living member), at most 8
local function blocker_list(exo, tag)
    local out, alive = {}, exo.living_clients()
    for _, npc in ipairs(exo.mobs_of(tag)) do
        if #out >= 8 then out[#out + 1] = "..." break end
        if not (npc.GetID and npc.GetX and npc.GetY) then out[#out + 1] = "?" else   -- (the unit tests' bare npcs)
        local best
        for _, c in ipairs(alive) do
            if not c.GetY then break end
            local dx, dy = c:GetX() - npc:GetX(), c:GetY() - npc:GetY()
            local d = math.sqrt(dx * dx + dy * dy)
            if not best or d < best then best = d end
        end
        out[#out + 1] = string.format("%d@%.0f,%.0f/%s", npc:GetID(), npc:GetX(), npc:GetY(), best and string.format("%.0f", best) or "-")
        end
    end
    return out
end
stages.blocker_list = blocker_list

-- One `<what>_blocked` line every cfg.blocked_log_seconds (20) while blocked (none when not)
local function log_blocked(exo, R, what, now, fields)
    R.blocked_at = R.blocked_at or {}
    if not fields then R.blocked_at[what] = nil return end
    local every = exo.cfg.blocked_log_seconds or 20
    if R.blocked_at[what] and now - R.blocked_at[what] < every then return end
    R.blocked_at[what] = now
    exo.log(what .. "_blocked", fields)
end

-- Why no pike segment runs now (nil: one runs, or the pikes are done)
local function winch_blocked(exo, R)
    local cfg, W = exo.cfg, R.winch
    if W.seg or W.segments >= cfg.winch.segments then return nil end
    local waves = exo.mobs_of("wave_winch")
    if cfg.waves.winch.jams and #waves > 0 then
        return { why = "wave_alive", n = #waves, blockers = table.concat(blocker_list(exo, "wave_winch"), ",") }
    end
    local near = 0
    for _, c in ipairs(exo.living_clients()) do if exo.near(c, cfg.spots.winch) then near = near + 1 end end
    return { why = near > 0 and "nobody_turning" or "nobody_at_pikes", at_pikes = near, segments = W.segments,
        adds = #exo.mobs_of("sentry") + #exo.mobs_of("patrol") + #exo.mobs_of("hound") }
end

-- Why the standards are not filling now (nil: both fill, or the stage is passed)
local function towers_blocked(exo, R, now)
    local cfg, T = exo.cfg, R.towers
    if T.passed then return nil end
    local need = hold_need(exo)
    local fill = T.fill or { west = 0, east = 0 }
    local done = fill.west >= need and fill.east >= need
    if done then
        if vor_down(exo, R) then return nil end
        return { why = "need_vor" }
    end
    if T.ch.west and T.ch.east then return nil end
    local held = (T.ch.west and "west" or "") .. (T.ch.east and "east" or "")
    local waves = exo.mobs_of("wave_towers")
    return { why = (held == "") and "no_holders" or "one_holder", held = held ~= "" and held or "none",
        west = math.floor(fill.west), east = math.floor(fill.east), need = math.floor(need), vor = vor_down(exo, R) and "dead" or "alive",
        n = #waves, blockers = #waves > 0 and table.concat(blocker_list(exo, "wave_towers"), ",") or nil,
        breaks = T.breaks or 0 }
end

local function tick_towers(exo, R, now)
    local cfg = exo.cfg
    local T = R.towers
    if T.passed then
        if T.bell and not T.bell_done and now - T.bell_at >= cfg.bell.seconds then bell_result(exo, R, false, "came too late") end
        return
    end
    if now >= (T.next_wave or now) and not wave_held(exo, R, "towers") then
        T.next_wave = now + cfg.waves.towers.every * time_scale(exo)
        -- sized for the members not needed at the standards (2; 1 under the solo rules); with none free no tower
        -- wave comes at all (a solo or a duo faces Vor and the heralds: a wave would break every hold)
        if stages.free_members(exo, R, holders_needed(exo, R)) > 0 then
            text.send(exo, "towers_wave")
            wave(exo, R, "towers", cfg.spots.vor, holders_needed(exo, R))
        end
    end
    local M, living = member_map(exo), living_ids(exo)
    local sync, solo = tower_rules(exo, R)
    local need = hold_need(exo)
    T.fill = T.fill or { west = 0, east = 0 }
    T.ch = T.ch or {}
    log_blocked(exo, R, "towers", now, towers_blocked(exo, R, now))
    T.held_at = T.held_at or {}
    for _, side in ipairs(SIDES) do
        local h = T.ch[side]
        if h then
            local why = hold_break(R, h, M, living)
            if why then
                T.ch[side] = nil
                T.breaks = (T.breaks or 0) + 1
                text.send(exo, "channel_break", { side = side, who = name_of(R, h.char_id), why = why, pct = pct(T.fill[side], need) })
                exo.log("channel_break", { side = side, char = h.char_id, why = why, fill = math.floor(T.fill[side]) })
            end
        end
    end
    for _, side in ipairs(SIDES) do
        local o = OTHER[side]
        if T.ch[side] then T.held_at[side] = now end
    end
    for _, side in ipairs(SIDES) do
        local o = OTHER[side]
        local h = T.ch[side]
        if h then
            local partner = solo or T.ch[o] or T.fill[o] >= need or (T.held_at[o] and now - T.held_at[o] <= sync)
            if partner and T.fill[side] < need then
                T.fill[side] = math.min(need, T.fill[side] + 1)
                if T.fill[side] >= need then
                    T.ch[side] = nil
                    text.send(exo, "standard_done", { side = side, who = name_of(R, h.char_id) })
                    exo.log("channel_done", { side = side, char = h.char_id })
                end
            end
        elseif T.fill[side] < need then
            T.fill[side] = math.max(0, T.fill[side] - cfg.towers.decay_per_second)
        end
    end
    if T.fill.west >= need and T.fill.east >= need then
        if vor_down(exo, R) then
            towers_passed(exo, R, now)
        elseif not T.told_vor then
            T.told_vor = true
            text.send(exo, "towers_need_vor")
        end
    end
end

-- Why this character cannot channel `side` now, or nil
local function channel_refusal(exo, R, id, side)
    local T = R.towers
    local _, solo = tower_rules(exo, R)
    if (T.fill and T.fill[side] or 0) >= hold_need(exo) then return "The " .. side .. " standard already blazes." end
    local h = T.ch[side]
    if h then return name_of(R, h.char_id) .. " is already channelling the " .. side .. " standard." end
    local o = OTHER[side]
    if not solo then
        local oh = T.ch[o]
        if oh and oh.char_id == id then return "Another member must hold the " .. side .. " standard." end
    end
    return nil
end

local function say_channel(exo, R, client, side, now)
    if R.stage ~= "towers" then exo.msg(client, C_BAD, "The standards are not part of this stage.") return end
    local T = R.towers
    if T.passed then exo.msg(client, C_BAD, "The standards already burn.") return end
    if side ~= "west" and side ~= "east" then exo.msg(client, C_BAD, "Say exo channel west or exo channel east.") return end
    local id, why = actor(exo, R, client)
    if not id then exo.msg(client, C_BAD, why) return end
    if not exo.near(client, exo.cfg.spots.standards[side]) then
        exo.msg(client, C_BAD, "Too far: stand by the " .. side .. " standard.")
        return
    end
    local refuse = channel_refusal(exo, R, id, side)
    if refuse then exo.msg(client, C_BAD, refuse) return end
    T.ch[side] = new_hold(client, id, now)
    text.send(exo, "channel_me", { side = side, pct = pct(T.fill and T.fill[side] or 0, hold_need(exo)) }, { to = client })
    text.send(exo, "channel_start", { who = name_of(R, id), side = side })
    exo.log("channel_start", { side = side, char = id })
end

local function say_bell(exo, R, client, n)
    local T = R.towers
    if R.stage ~= "towers" or not T or not T.bell or T.bell_done then
        exo.msg(client, C_BAD, "No bell is waiting for an answer.")
        return
    end
    local _, why = actor(exo, R, client)
    if why then exo.msg(client, C_BAD, why) return end
    local spots = exo.cfg.spots.standards
    if not (exo.near(client, spots.west) or exo.near(client, spots.east)) then
        exo.msg(client, C_BAD, "Too far: answer the bell by a standard.")
        return
    end
    n = tonumber(n)
    if not n or n < 1 or n > #T.bell.options then exo.msg(client, C_BAD, "Pick one of the bell's options.") return end
    if riddle.bell_check(T.bell, n) then bell_result(exo, R, true) else bell_result(exo, R, false, "is wrong") end
end

-- ============================================================================ winch (R.winch)
local function winch_progress(exo, W) return W.segments * exo.cfg.winch.segment_seconds end

local function lever_window(exo, R)
    if R.test then return exo.cfg.test.lever_confirm_seconds end
    return exo.cfg.winch.lever_confirm_seconds
end

-- Cantor k: the first on the run's picked pad, then alternating (a third stands 6 east of the first)
local function cantor_pad(exo, R, k)
    local picks = R.director and R.director.picks or {}
    local pads = exo.cfg.spots.cantor_pads
    local i = tonumber(picks.cantor_pad or picks.cantor) or 1
    k = k or 1
    if k % 2 == 0 then i = #pads + 1 - i end
    local p = pads[i] or pads[1]
    local dx = k > 2 and 6 or 0
    return { p[1] + dx, p[2], p[3], p[4] }
end

-- Pure: how many Ash Cantors, and at what second of winch progress, for a raid of n (cfg.winch.cantors)
function stages.cantors(cfg, n)
    local cc = cfg.winch.cantors
    local count = math.min(cc.max, 1 + math.floor(n / cc.per_chars))
    local at = math.max(cc.min_at, cc.at - cc.earlier_per_12 * math.floor(n / 12))
    return count, at
end

-- Mobs due by winch progress (each once), then the far sentry and the lever
local function winch_spawns(exo, R)
    local cfg = exo.cfg
    local W = R.winch
    local progress = winch_progress(exo, W)
    for at, kind in pairs(cfg.winch.spawn_at) do
        local tag = "winch_" .. at
        if progress >= at and not W.spawned[tag] then
            local spot = (kind == "cantor") and cantor_pad(exo, R) or cfg.spots.winch_rear
            local npc = spawn_tracked(exo, W, kind, spot, tag)
            if kind ~= "cantor" then lure(exo, R, npc) end
        end
    end
    local ww = cfg.waves.winch
    W.waves = W.waves or {}
    if W.segments > 0 and W.segments < cfg.winch.segments and W.segments % ww.every_segments == 0 and not W.waves[W.segments]
        and not wave_held(exo, R, "winch") then
        W.waves[W.segments] = true
        -- (nobody free beside the turner: no winch wave)
        if stages.free_members(exo, R, 1) > 0 then
            text.send(exo, "winch_wave")
            wave(exo, R, "winch", cfg.spots.winch, 1)
        end
    end
    local n_cantors, cantor_at = stages.cantors(cfg, exo.n())
    if progress >= cantor_at then
        for k = 1, n_cantors do
            local tag = "winch_cantor" .. k
            if not W.spawned[tag] then spawn_tracked(exo, W, "cantor", cantor_pad(exo, R, k), tag) end
        end
    end
    if progress >= cfg.winch.far_at then
        if not W.spawned.winch_far then
            spawn_tracked(exo, W, "sentry", cfg.spots.far_sentry, "winch_far")
            text.send(exo, "winch_wound")
        end
        spawn_prop(exo, "lever", cfg.spots.lever, "lever")
    end
end

local function enter_winch(exo, R)
    R.winch = R.winch or { segments = 0 }
    local W = R.winch
    W.spawned = W.spawned or {}
    W.seg, W.lever, W.prompted = nil, nil, {}
    spawn_prop(exo, "winch", exo.cfg.spots.winch, "winch")
    respawn_tracked(exo, W)
    winch_spawns(exo, R)
    if winch_progress(exo, W) < exo.cfg.winch.far_at then
        text.send(exo, "winch_enter", { n = W.segments, max = exo.cfg.winch.segments })
    end
end

local function tick_winch(exo, R, now)
    local cfg = exo.cfg
    local W = R.winch
    log_blocked(exo, R, "winch", now, winch_blocked(exo, R))
    local h = W.seg
    if h then
        local why = hold_break(R, h, member_map(exo), living_ids(exo))
        if why then
            W.seg = nil
            text.send(exo, "winch_slips", { who = name_of(R, h.char_id), why = why })
            exo.log("winch_break", { char = h.char_id, why = why })
        elseif now - h.started_at >= cfg.winch.segment_seconds * time_scale(exo) then
            W.seg = nil
            W.segments = W.segments + 1
            text.send(exo, "winch_turns", { n = W.segments, max = cfg.winch.segments })
            exo.log("winch_segment", { char = h.char_id, n = W.segments })
            winch_spawns(exo, R)
            if exo.save then exo.save() end   -- segments survive a reload
        end
    end
    if W.lever and now - W.lever.at > lever_window(exo, R) then
        W.lever = nil
        text.send(exo, "lever_back")
        exo.log("lever_miss", {})
    end
end

local function say_winch(exo, R, client, now)
    local cfg = exo.cfg
    if R.stage ~= "winch" then exo.msg(client, C_BAD, "The gate pikes are not part of this stage.") return end
    local W = R.winch
    local id, why = actor(exo, R, client)
    if not id then exo.msg(client, C_BAD, why) return end
    if W.segments >= cfg.winch.segments then exo.msg(client, C_BAD, "Only the warded pike is left.") return end
    if W.seg then exo.msg(client, C_BAD, name_of(R, W.seg.char_id) .. " is already working a pike loose.") return end
    if not exo.near(client, cfg.spots.winch) then exo.msg(client, C_BAD, "Too far: stand by the gate pikes.") return end
    -- a winch wave jams the gears until it is cleared (cfg.waves.winch.jams)
    if cfg.waves.winch.jams and #exo.mobs_of("wave_winch") > 0 then
        text.send(exo, "winch_jammed", nil, { to = client })
        return
    end
    W.seg = new_hold(client, id, now)
    text.send(exo, "winch_me", { secs = math.floor(cfg.winch.segment_seconds * time_scale(exo) + 0.5) }, { to = client })
    exo.tell_all(C_INFO, name_of(R, id) .. " works a pike loose.")
end

local function say_lever(exo, R, client, now)
    local cfg = exo.cfg
    if R.stage ~= "winch" then exo.msg(client, C_BAD, "The Warding Ring is not part of this stage.") return end
    local W = R.winch
    local id, why = actor(exo, R, client)
    if not id then exo.msg(client, C_BAD, why) return end
    if winch_progress(exo, W) < cfg.winch.far_at then exo.msg(client, C_BAD, "The ring will not break while the pikes hold.") return end
    if W.lever then exo.msg(client, C_BAD, "The ring is already broken.") return end
    if not exo.near(client, cfg.spots.lever) then exo.msg(client, C_BAD, "Too far: stand by the Warding Ring.") return end
    W.lever = { char_id = id, at = now }
    text.send(exo, "lever_pulled", { who = name_of(R, id), secs = lever_window(exo, R), link = link(exo, "exo draw", "draw the last pike") })
    exo.log("lever", { char = id })
end

local function say_confirm(exo, R, client, now)
    local cfg = exo.cfg
    if R.stage ~= "winch" then exo.msg(client, C_BAD, "There is nothing to draw now.") return end
    local W = R.winch
    local id, why = actor(exo, R, client)
    if not id then exo.msg(client, C_BAD, why) return end
    if not W.lever then exo.msg(client, C_BAD, "The last pike will not move: Venril's ward holds it.") return end
    if now - W.lever.at > lever_window(exo, R) then
        W.lever = nil
        exo.msg(client, C_BAD, "Too late: the ring has knit whole again.")
        return
    end
    if W.lever.char_id == id and not solo_ok(exo, R) then
        exo.msg(client, C_BAD, "You cannot be at the ring and the pikes at once.")
        return
    end
    if not exo.near(client, cfg.spots.winch) then exo.msg(client, C_BAD, "Too far: stand by the gate pikes.") return end
    exo.tell_all(C_INFO, name_of(R, id) .. " draws the last pike: the chain runs free and the gate opens toward Marshal Thane.")
    exo.log("winch_done", { lever = W.lever.char_id, confirm = id })
    W.lever = nil
    advance(exo, "winch", "gate")
end

-- ============================================================================ gate (R.gate) + exit (R.exit)
local function enter_gate(exo, R)
    local cfg = exo.cfg
    R.gate = R.gate or {}
    local G = R.gate
    G.prompted = {}
    respawn_tracked(exo, G)
    spawn_tracked(exo, G, "thane", cfg.spots.thane, "thane")
    -- The Oathguard comes now if the alarm already passed its threshold and the director has not sent one
    if (R.alarm or 0) >= cfg.alarm.guard_at and not G.guard and #exo.mobs_of("oathguard") == 0 then
        G.guard = true
        spawn_tracked(exo, G, "oathguard", cfg.spots.oathguard, "gate_oathguard")
    end
    text.send(exo, "thane_bars")
end

-- The exit (build 8): Thane's death opens the_Way_Out at spots.exit for exit.open_seconds (x time scale in test
-- runs; never past the deadline). An active, living member beside it hails it or says exo leave: escaped
-- (R.roster[id].escaped, status stays active), sent to the hub. The run settles once nobody active and alive is
-- left in the castle and nobody linkdead may still come back; or when it closes: those not out are left behind
-- (their escape ends: retired, banked marks kept), and with nobody out the run fails (time ran out).
-- cfg.exit.proximity_counts: the old hold also finishes the run (everyone active/linkdead alive in the circle).
local function exit_open_seconds(exo, R)
    local secs = math.floor((exo.cfg.exit.open_seconds or 60) * (R.test and time_scale(exo) or 1) + 0.5)
    return math.max(secs, 5)
end

local function enter_exit(exo, R)
    R.exit = R.exit or {}
    local X = R.exit
    X.held, X.named_at, X.prompted = 0, nil, {}
    local now = exo.now()
    if not X.closes_at then
        X.closes_at = now + exit_open_seconds(exo, R)
        if R.deadline and X.closes_at > R.deadline then X.closes_at = R.deadline end
    end
    X.out = X.out or {}
    spawn_prop(exo, "way_out", exo.cfg.spots.exit, "way_out")
    text.send(exo, "to_the_gate")
    text.send(exo, "way_open", { secs = math.max(0, X.closes_at - now) }, { npc = "The Way Out" })
end

local function exit_hold_need(exo, R)
    if R.test then return exo.cfg.test.exit_hold_seconds end
    return exo.cfg.exit.hold_seconds
end

-- Names of the members (active or linkdead, not yet out) not alive inside the exit circle, and how many must be there
local function exit_missing(exo, R)
    local cfg = exo.cfg
    local spot, ex = cfg.spots.exit, cfg.exit
    local living = living_ids(exo)
    local missing, need = {}, 0
    for _, m in ipairs(exo.members()) do
        local rm = R.roster[m.id]
        if (m.status == "active" or m.status == "linkdead") and not (rm and rm.escaped) then
            need = need + 1
            local ok = false
            local c = m.client
            if m.status == "active" and c and living[m.id] then
                local dx, dy = c:GetX() - spot[1], c:GetY() - spot[2]
                ok = dx * dx + dy * dy <= ex.radius * ex.radius and math.abs(c:GetZ() - spot[3]) <= ex.z
            end
            if not ok then missing[#missing + 1] = m.name end
        end
    end
    return missing, need
end

-- Members out through the Way Out
local function out_count(R)
    local n = 0
    for _, m in pairs(R.roster or {}) do if m.escaped then n = n + 1 end end
    return n
end
stages.out_count = out_count

-- Whether anyone may still take the Way Out: an active member alive in the castle, or a linkdead one
local function anyone_left(exo, R)
    local living = living_ids(exo)
    for id, m in pairs(R.roster or {}) do
        if not m.escaped then
            if m.status == "linkdead" then return true end
            if m.status == "active" and living[id] then return true end
        end
    end
    return false
end

-- Settle the exit: whoever is not out is left behind (unless the old hold finished it), then finish (or fail
-- when nobody is out)
local function settle_exit(exo, R, why)
    local X = R.exit
    if X.done then return end
    X.done = true
    local left = {}
    local walked = out_count(R)
    local carried = 0
    if why ~= "hold" then
        for id, m in pairs(R.roster or {}) do
            if not m.escaped and m.status == "linkdead" then
                -- (build 14) linkdead inside the return grace (the grace stops counting once the exit opens):
                -- carried out with the raid, finished (exit checkpoint, rating, titles; paid by claim)
                m.escaped, m.carried = exo.now(), true
                carried = carried + 1
                exo.log("carried_out", { who = m.name })
            elseif not m.escaped and m.status ~= "retired" then
                left[#left + 1] = m.name
                exo.leave_behind(id)
            end
        end
    end
    exo.log("exit_settled", { why = why, out = walked, left = #left, carried = carried })
    if #left > 0 then
        table.sort(left)
        text.send(exo, "way_left", { names = table.concat(left, ", ") })
    end
    if why ~= "hold" and walked == 0 then
        exo.fail("time ran out")
        return
    end
    exo.checkpoint("exit")
    exo.finish()
end
stages.settle_exit = settle_exit

-- exo leave / a hail of the Way Out
function stages.leave(exo, R, client, now)
    local cfg = exo.cfg
    if R.stage ~= "exit" or not R.exit or R.exit.done then exo.msg(client, C_BAD, "There is no way out yet.") return end
    local id, why = actor(exo, R, client)
    if not id then exo.msg(client, C_BAD, why) return end
    local m = R.roster[id]
    if m.escaped then return end
    if not exo.near(client, cfg.spots.exit, cfg.exit.radius) then exo.msg(client, C_BAD, "Too far: stand by the Way Out.") return end
    if R.deadline and now >= R.deadline then return end   -- (the clock wins)
    m.escaped = now
    R.exit.out = R.exit.out or {}
    R.exit.out[#R.exit.out + 1] = id
    exo.log("escaped", { who = m.name, n = out_count(R) })
    text.send(exo, "way_escaped", { who = m.name })
    -- (the last one out settles the run first, so they are paid and titled in person like before; then out)
    if not anyone_left(exo, R) then settle_exit(exo, R, "all_out") end
    exo.send_out(client)
end

local function tick_exit(exo, R, now)
    local X = R.exit
    if X.done then return end
    if R.deadline and now >= R.deadline then return end   -- on a tie the clock wins (core fails the run)
    if out_count(R) > 0 and not anyone_left(exo, R) then settle_exit(exo, R, "all_out") return end
    if X.closes_at and now >= X.closes_at then settle_exit(exo, R, "closed") return end
    if X.closes_at and not X.warned and X.closes_at - now <= 10 then
        X.warned = true
        text.send(exo, "way_closing", { secs = X.closes_at - now })
    end
    if not exo.cfg.exit.proximity_counts then return end
    local missing, need = exit_missing(exo, R)
    if need == 0 then return end
    if #missing > 0 then
        X.held = 0
        if not X.named_at or now - X.named_at >= 10 then
            X.named_at = now
            table.sort(missing)
            exo.tell_all(C_BAD, "Hold at the gate. Missing: " .. table.concat(missing, ", ") .. ".")
        end
        return
    end
    X.held = X.held + 1
    if X.held >= exit_hold_need(exo, R) then settle_exit(exo, R, "hold") end
end

-- ============================================================================ usable links (status + prompts)
-- Returns { { key, prop = bool, lines = {...} } } for what this character can use right now.
local function usable(exo, R, client, now)
    local cfg = exo.cfg
    local out = {}
    local id = client:CharacterID()
    -- (called for every member each second: one lookup, not a scan of the roster)
    local living = exo.living_client and exo.living_client(id) or (not exo.living_client and living_ids(exo)[id])
    if status_of(R, id) ~= "active" or not living then return out end
    local s = R.stage
    if s == "lock" and R.riddle and not R.riddle.solved then
        local r = R.riddle
        local locked = r.lockout_until and now < r.lockout_until
        if responder_ok(R, id) and not locked and near_post(exo, client) then
            out[#out + 1] = { key = "posts", prop = true, lines = answer_grid(exo, r) }
        end
        if now >= r.open_at + cfg.lock.hint_seconds then
            out[#out + 1] = { key = "hint", lines = { "Free hint: " .. link(exo, "exo hint", "hint") } }
        end
        if now >= r.open_at + cfg.lock.guided_seconds and not R.flags.guided then
            out[#out + 1] = { key = "guide", lines = { "Guided answer (caps the rating at Silver): " ..
                link(exo, "exo guide", "guide") } }
        end
    elseif s == "towers" and R.towers then
        local T = R.towers
        if not T.passed then
            for _, side in ipairs(SIDES) do
                if exo.near(client, cfg.spots.standards[side]) and not channel_refusal(exo, R, id, side) then
                    out[#out + 1] = { key = "standard_" .. side, prop = true,
                        lines = { link(exo, "exo channel " .. side, "channel the " .. side .. " standard") } }
                end
            end
        elseif T.bell and not T.bell_done then
            if exo.near(client, cfg.spots.standards.west) or exo.near(client, cfg.spots.standards.east) then
                out[#out + 1] = { key = "bell", prop = true, lines = { "Bell: " .. bell_links(exo, T.bell) } }
            end
        end
    elseif s == "exit" and R.exit and not R.exit.done then
        if exo.near(client, cfg.spots.exit, cfg.exit.radius) then
            out[#out + 1] = { key = "leave", prop = true, lines = { link(exo, "exo leave", "step through the Way Out") } }
        end
    elseif s == "winch" and R.winch then
        local W = R.winch
        local at_winch = exo.near(client, cfg.spots.winch)
        if at_winch and not W.seg and W.segments < cfg.winch.segments then
            out[#out + 1] = { key = "winch", prop = true, lines = { link(exo, "exo pikes", "work a pike loose") } }
        end
        if at_winch and W.lever and now - W.lever.at <= lever_window(exo, R) and (solo_ok(exo, R) or W.lever.char_id ~= id) then
            out[#out + 1] = { key = "confirm", prop = true, lines = { link(exo, "exo draw", "draw the last pike") } }
        end
        if not W.lever and winch_progress(exo, W) >= cfg.winch.far_at and exo.near(client, cfg.spots.lever) then
            out[#out + 1] = { key = "lever", prop = true, lines = { link(exo, "exo ring", "break the Warding Ring") } }
        end
    end
    return out
end

local function objective_lines(exo, R, client, now)
    local cfg = exo.cfg
    local s = R.stage
    local id = client:CharacterID()
    local lines = {}
    local r = R.riddle
    if s == "captains" then
        if r and r.veyr_dead then lines[1] = text.line(cfg, "obj_orra")
        else lines[1] = text.line(cfg, "obj_captains") end
    elseif s == "lock" then
        lines[1] = text.line(cfg, "obj_lock")
        lines[2] = "The oath: " .. r.oath
        if r.lockout_until and now < r.lockout_until then
            lines[#lines + 1] = "The posts are silent for " .. (r.lockout_until - now) .. " more seconds."
        end
        if R.flags.guided then lines[#lines + 1] = "Guided: " .. r.guided end
        if r.hint_shown then lines[#lines + 1] = "Hint: " .. r.hint end
    elseif s == "towers" then
        local T = R.towers or {}
        if T.bell and not T.bell_done then
            lines[1] = "Answer the bell by a standard: " .. table.concat(T.bell.beats, ", ") .. ". " .. T.bell.rule_text
        else
            local need = hold_need(exo)
            local f = T.fill or { west = 0, east = 0 }
            lines[1] = text.line(cfg, "obj_towers", { west = pct(f.west, need), east = pct(f.east, need),
                west_word = text.fill_word(f.west, need), east_word = text.fill_word(f.east, need),
                vor = cfg.towers.need_vor and " Bring down Jailer Vor too." or "" })
        end
    elseif s == "winch" then
        local W = R.winch or { segments = 0 }
        if W.segments < cfg.winch.segments then
            lines[1] = text.line(cfg, "obj_winch", { n = W.segments, max = cfg.winch.segments,
                secs = math.floor(cfg.winch.segment_seconds * time_scale(exo) + 0.5) })
        else
            lines[1] = text.line(cfg, "obj_lever", { secs = lever_window(exo, R) })
        end
    elseif s == "gate" then
        lines[1] = text.line(cfg, "obj_gate")
    elseif s == "exit" then
        local X = R.exit or {}
        if cfg.exit.proximity_counts then
            lines[1] = text.line(cfg, "obj_exit_hold", { secs = exit_hold_need(exo, R), held = X.held or 0 })
        else
            lines[1] = text.line(cfg, "obj_exit", { left = math.max(0, (X.closes_at or now) - now), out = out_count(R) })
        end
    end
    -- a reader keeps their fragment in view until the lock opens
    if r and r.readers and (s == "captains" or s == "lock") then
        for _, key in ipairs({ "a", "b" }) do
            if r.readers[key] == id then lines[#lines + 1] = "Your torn order: " .. fragment_text(r, key) end
        end
    end
    return lines
end

-- ============================================================================ public API
function stages.enter(exo, R, stage)
    local now = exo.now()
    if stage == "captains" then enter_captains(exo, R)
    elseif stage == "lock" then enter_lock(exo, R, now)
    elseif stage == "towers" then enter_towers(exo, R, now)
    elseif stage == "winch" then enter_winch(exo, R)
    elseif stage == "gate" then enter_gate(exo, R)
    elseif stage == "exit" then enter_exit(exo, R)
    end
end

function stages.tick(exo, R, now)
    local s = R.stage
    if s == "captains" then
        local r = ensure_riddle(exo, R)
        -- the hate list is wiped before death_complete: keep a fresh ranking while each captain is up
        for _, kind in ipairs({ "veyr", "orra" }) do
            local npc = exo.mobs_of(kind)[1]
            if npc then
                local ids = top_haters(exo, npc)
                if #ids > 0 then r.haters[kind] = ids end
            end
        end
        watch_readers(exo, R)
        tick_captains_wave(exo, R)
    elseif s == "lock" then
        local r = R.riddle
        if r and not r.solved then
            watch_readers(exo, R)
            -- the castle tries the door every waves.lock.every seconds until the oath is answered
            local every = exo.cfg.waves.lock.every * time_scale(exo)
            r.next_wave = r.next_wave or (now + every)
            -- small groups, like the towers and the winch: one member is the oath's reader (reserved); the wave
            -- comes only while someone else is free to fight it (a solo never gets one; a duo does)
            if now >= r.next_wave and not wave_held(exo, R, "lock") then
                r.next_wave = now + every
                if stages.free_members(exo, R, 1) > 0 then
                    exo.tell_all(C_BAD, "Sentries burst into the chamber!")
                    wave(exo, R, "lock", exo.cfg.spots.posts[2], 1)
                else
                    exo.log("wave_skipped", { name = "lock", free = 0 })
                end
            end
        end
    elseif s == "towers" and R.towers then tick_towers(exo, R, now)
    elseif s == "winch" and R.winch then tick_winch(exo, R, now)
    elseif s == "exit" and R.exit then tick_exit(exo, R, now)
    end
end

function stages.on_npc_death(exo, R, info, npc)
    if not info then return end
    -- remember deaths of tracked mobs so a reload does not bring them back
    for _, key in ipairs({ "towers", "winch", "gate" }) do
        local T = R[key]
        if T and T.spawned and T.spawned[info.tag] then
            T.killed = T.killed or {}
            T.killed[info.tag] = true
        end
    end
    local s = R.stage
    if s == "captains" and R.riddle then
        local r = R.riddle
        if info.kind == "veyr" and R.D and not r.veyr_dead then
            r.veyr_dead = true
            local ranked = npc and top_haters(exo, npc) or {}
            if #ranked == 0 then ranked = r.haters.veyr end
            give_fragment(exo, R, "a", ranked, nil, "Captain Veyr")
            exo.tell_all(C_BAD, "The chamber guard pours in to avenge the captain!")
            if wave(exo, R, "chamber", exo.cfg.spots.veyr) == 0 then spawn_orra(exo, R) end
        elseif info.kind == "orra" and not r.orra_dead then
            r.orra_dead = true
            local ranked = npc and top_haters(exo, npc) or {}
            if #ranked == 0 then ranked = r.haters.orra end
            give_fragment(exo, R, "b", ranked, r.readers.a, "Captain Orra")
            exo.set_stage("lock")
        end
    elseif s == "gate" and info.kind == "thane" then
        text.send(exo, "thane_falls")
        advance(exo, "thane", "exit")
    end
end

function stages.on_say(exo, R, client, msg)
    local w = words_of(msg)
    if w[1] ~= "exo" then return false end
    local cmd = w[2]
    local now = exo.now()
    if cmd == "answer" then say_answer(exo, R, client, w, now)
    elseif cmd == "hint" then say_hint(exo, R, client, now)
    elseif cmd == "guide" then say_guide(exo, R, client, w[3] == "confirm", now)
    elseif cmd == "channel" then say_channel(exo, R, client, w[3], now)
    elseif cmd == "bell" then say_bell(exo, R, client, w[3])
    elseif cmd == "pikes" or cmd == "pike" or cmd == "winch" then say_winch(exo, R, client, now)
    elseif cmd == "draw" then
        -- (draw: a pike loose; the last pike, once the ring is broken)
        if R.stage == "winch" and R.winch and R.winch.segments >= exo.cfg.winch.segments then say_confirm(exo, R, client, now)
        else say_winch(exo, R, client, now) end
    elseif cmd == "ring" or cmd == "break" or cmd == "lever" then say_lever(exo, R, client, now)
    elseif cmd == "confirm" then say_confirm(exo, R, client, now)
    elseif cmd == "leave" then stages.leave(exo, R, client, now)
    else return false end
    return true
end

function stages.status_lines(exo, R, client)
    local now = exo.now()
    local lines = objective_lines(exo, R, client, now)
    for _, u in ipairs(usable(exo, R, client, now)) do
        for _, l in ipairs(u.lines) do lines[#lines + 1] = l end
    end
    return lines
end

function stages.prompts(exo, R, now)
    local T = stage_table(R)
    if not T then return end
    T.prompted = T.prompted or {}
    for _, c in ipairs(exo.living_clients()) do
        local id = c:CharacterID()
        for _, u in ipairs(usable(exo, R, c, now)) do
            local key = id .. ":" .. u.key
            if u.prop and (not T.prompted[key] or now - T.prompted[key] >= PROMPT_EVERY) then
                T.prompted[key] = now
                for _, l in ipairs(u.lines) do exo.msg(c, C_INFO, l) end
            end
        end
    end
end

return stages
