-- ============================================================================
-- EXODUS (exodus_core.lua)
-- Deploy to: lua_modules/exodus_core.lua
--
-- Exodus: Escape from Karnor's Castle. Core owns the run state R (one per instance zone process), the 1 s
-- tick run by the controller (quests/karnor/v62/1210201.lua), the roster, messaging, persistence,
-- deaths/rescues, disconnects, finish/fail and the GM test commands. The thin quest scripts
-- (quests/karnor/v62/player.lua and quests/karnor/v62/<npc id>.lua) call the event entry points at the bottom.
-- The other modules (scale, pay, stages, director) are stateless: they receive this table as `exo` and read
-- and write R. They must not require this module (circular).
--
-- Data buckets owned here:
--   exo_mode                     "gm" (default) | "on" | "test"           set by the hub
--   exo_run_<instance id>        "difficulty|mode|leader id|id:name:account,..."   written by the hub at launch
--   exo_state_<instance id>      the durable part of R (Lua table literal), saved on stage change, bank, alarm
--   exo_active_<char id>         "<instance id>" while the character may return; deleted on retire and at the end
--   exo_last_<char id>           summary line of their last run
-- The run log lives in exo_report_<run key> (exodus_report.lua). Pay owns exo_paid_/claim_/daily_/best_ keys.
-- ============================================================================

local cfg      = require("exodus_config")
local report   = require("exodus_report")
local scale    = require("exodus_scale")
local pay      = require("exodus_pay")
local stages   = require("exodus_stages")
local director = require("exodus_director")
local text     = require("exodus_text")

local exo = { cfg = cfg }

-- Numbers the spec fixes that are not tuning (so not in the config)
local TICK            = "exo_tick"
local MARQUEE_MS      = 5000   -- how long an on-screen notice stays up
local PROMPT_SECONDS  = 15     -- the seal prompt repeats at most this often per character
local ERROR_REPEAT    = 30     -- a failing tick phase tells GMs at most this often
local OVER_SECONDS    = { success = 180, fail = 120 }   -- instance life left once the run is over
local EVENT_NPC_FIRST, EVENT_NPC_LAST = 1210202, 1210299   -- leftovers to depop on resume (not the controller)

local STAGES = { "staging", "captains", "lock", "towers", "winch", "gate", "exit" }
-- Leaving a stage completes its checkpoint (cfg.pay.checkpoints / checkpoint_stage: gate is complete when Thane falls)
local LEAVE_CHECKPOINT, IS_CHECKPOINT = {}, {}
for _, cp in ipairs(cfg.pay.checkpoints) do
    IS_CHECKPOINT[cp] = true
    local st = cfg.pay.checkpoint_stage and cfg.pay.checkpoint_stage[cp]
    if st then LEAVE_CHECKPOINT[st] = cp end
end
-- Keys of R that are rebuilt, not saved: live entity ids, the sample in progress, per-hit markers.
-- The report is saved in its own bucket (exo_report_<run key>), so a long log never crowds the state.
local TRANSIENT = { mobs = true, sample = true, hit_at = true, special_hit = true, report = true,
                    fights = true, trash_pool = true, sec_dmg = true,
                    report_bytes = true, report_dropped_by = true, report_flushed_at = true }   -- (the log's own: rebuilt from its bucket)

local R = nil                -- this zone's run (see launch / resume)
local time_offset = 0        -- exo gm clock moves time; saved in R.time_offset
local rand_fn = math.random
local prompt_at = {}         -- char id -> last seal prompt (transient)
local error_at = {}          -- tick phase -> last time GMs were told about an error

exo.strict = false           -- tests set true: errors in guarded calls are raised instead of logged

-- ---------------------------------------------------------------------------- keys
function exo.key_run(instance_id)   return "exo_run_" .. instance_id end
function exo.key_state(instance_id) return "exo_state_" .. instance_id end
function exo.key_active(char_id)    return "exo_active_" .. char_id end
function exo.key_last(char_id)      return "exo_last_" .. char_id end
exo.KEY_MODE = "exo_mode"

-- ---------------------------------------------------------------------------- basics
function exo.R() return R end
function exo.now() return os.time() + time_offset end
function exo.shift_time(seconds)
    time_offset = time_offset + seconds
    if R then R.time_offset = time_offset end
end
function exo.rand(a, b) return rand_fn(a, b) end
function exo.set_rand(fn) rand_fn = fn or math.random end

-- Tests only: forget the run and the clock offset
function exo._reset()
    R, time_offset, prompt_at, error_at = nil, 0, {}, {}
end

function exo.in_event()
    return eq.get_zone_short_name() == cfg.zone.short_name
        and eq.get_zone_instance_version() == cfg.zone.version
        and eq.get_zone_instance_id() > 0
end

function exo.is_gm(client) return client:Admin() >= cfg.gm_status end

function exo.mode()
    local m = eq.get_data(exo.KEY_MODE) or ""
    if m == "on" or m == "test" then return m end
    return "gm"
end

-- 125 -> "2:05"
function exo.clock(seconds)
    seconds = math.max(0, math.floor(seconds))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- "A, B and C"
function exo.names(list)
    if #list <= 1 then return list[1] or "" end
    return table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list]
end

-- ---------------------------------------------------------------------------- messaging
-- client:Message is printf-formatted by the engine: a raw % would eat arguments, so double it
local function escape(text) return (tostring(text):gsub("%%", "%%%%")) end

local function zone_clients()
    local out = {}
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid then out[#out + 1] = c end
    end
    return out
end

function exo.msg(client, color, text)
    if client and client.valid then client:Message(color, escape(text)) end
end

function exo.tell_all(color, text)
    local safe = escape(text)
    for _, c in ipairs(zone_clients()) do c:Message(color, safe) end
end

-- One member's on-screen notice (not printf-formatted) plus the same line in their chat
function exo.marquee(client, text)
    if not (client and client.valid) then return end
    client:SendMarqueeMessage(15, 510, 1, 100, MARQUEE_MS, text)
    exo.msg(client, 15, text)
end

-- On-screen notice (not printf-formatted) plus the same line in chat
-- A mob acting / shouting, zone-wide on the emote / shout channel (Chat::Emote 263, Chat::Shout 262,
-- common/eq_constants.h). Mob::Emote reaches only 200 units: the raid is spread wider than that.
function exo.emote(name, text)
    local safe = escape(name .. " " .. text)
    for _, c in ipairs(zone_clients()) do c:Message(263, safe) end
end
function exo.shout(name, text)
    local safe = escape(name .. " shouts, '" .. text .. "'")
    for _, c in ipairs(zone_clients()) do c:Message(262, safe) end
end

function exo.marquee_all(text)
    for _, c in ipairs(zone_clients()) do c:SendMarqueeMessage(15, 510, 1, 100, MARQUEE_MS, text) end
    exo.tell_all(15, text)
end

function exo.link(say_text, label)
    return "[" .. eq.say_link(say_text, true, label or say_text) .. "]"
end

-- ---------------------------------------------------------------------------- roster
-- A client counts as in the zone when it is valid and not linkdead
local function client_of(char_id)
    local c = eq.get_entity_list():GetClientByCharID(char_id)
    if c.valid and not c:IsLD() then return c end
    return nil
end

local function is_alive(c) return c:GetHP() > 0 and not c:IsDead() end

-- Any client of that character in the zone (linkdead or retired too): for taking the event's buffs off
function exo.client_by_char(char_id)
    local c = eq.get_entity_list():GetClientByCharID(char_id)
    if c.valid then return c end
    return nil
end

function exo.members()
    local list = {}
    if not R then return list end
    for id, m in pairs(R.roster) do
        list[#list + 1] = { id = id, name = m.name, status = m.status, client = client_of(id) }
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

function exo.active_clients()
    local out = {}
    for _, m in ipairs(exo.members()) do
        if m.status == "active" and m.client then out[#out + 1] = m.client end
    end
    return out
end

function exo.living_clients()
    local out = {}
    for _, c in ipairs(exo.active_clients()) do
        if is_alive(c) then out[#out + 1] = c end
    end
    return out
end

-- The same test as membership of living_clients(), for one character: active, in the zone, alive
function exo.living_client(char_id)
    local m = R and R.roster[char_id]
    if not m or m.status ~= "active" then return nil end
    local c = client_of(char_id)
    if c and is_alive(c) then return c end
    return nil
end

function exo.n() return R and (R.size_override or R.start_n) or 0 end
-- A living count for what scales with the raid's size (brands, waves, reinforcements): with exo gm size n, the
-- living share of n (3 of 3 alive pretending 18 count as 18). HP never uses it (it follows measured dps).
function exo.eff_living(n_living)
    if not (R and R.size_override) then return n_living end
    return math.max(n_living, math.floor(R.size_override * n_living / math.max(1, R.start_n) + 0.5))
end

function exo.near(client, spot, range)
    range = range or cfg.interact_range
    local dx, dy = client:GetX() - spot[1], client:GetY() - spot[2]
    return dx * dx + dy * dy <= range * range and math.abs(client:GetZ() - spot[3]) <= cfg.interact_z
end

-- Members still in the run (active or linkdead)
local function remaining()
    local n = 0
    for _, m in pairs(R.roster) do
        if m.status ~= "retired" then n = n + 1 end
    end
    return n
end

local function min_roster()
    if R.test then return cfg.test.min_roster end
    if R.mode == "gm" then return cfg.gm_min_roster or 1 end   -- a GM's small test group
    return cfg.min_roster
end
-- A GM may break the seal / act as leader in test and gm-mode runs
local function gm_run() return R.test or R.mode == "gm" end
local DEFAULT_DIAL = cfg.difficulty_dial or 1
-- The run's knobs into the shared modules (each instance is its own zone process): dial and hints
local function apply_knobs()
    if not R then return end
    cfg.difficulty_dial = R.dial or DEFAULT_DIAL
    text.run_mode = R.hints
end

local function anyone_linkdead()
    for _, m in pairs(R.roster) do
        if m.status == "linkdead" then return true end
    end
    return false
end

local function is_live() return R ~= nil and not R.over and R.stage ~= "staging" and R.stage ~= "over" end

-- Test runs are shortened by R.time_scale (cfg.test.time_scale, exo gm scale); 1 otherwise
function exo.time_scale() return R and R.time_scale or 1 end

-- The run's clock: test mode is run_seconds x time scale, at least test.min_run_seconds
local function run_seconds()
    if R and R.test then return math.max(cfg.test.min_run_seconds or 0, math.floor(cfg.run_seconds * exo.time_scale())) end
    return cfg.run_seconds
end

-- Seconds into the run by which `stage` should be done at clean pace (stage_budgets, cumulative, x time scale)
function exo.stage_target(stage)
    local order = { "captains", "lock", "towers", "winch", "gate", "exit" }
    local t = 0
    for _, s in ipairs(order) do
        t = t + (cfg.stage_budgets[s] or 0)
        if s == stage then return math.floor(t * exo.time_scale()) end
    end
    return nil
end

-- The rally pad in use: the last one unlocked, skipping a pad in the section Venril hunts (the next one ahead;
-- nil when there is none ahead: a rescue is then impossible). any = true: never nil (rejoining members).
local function rally_spot(any)
    local ok, i = pcall(director.rally_index, exo, R, R.rally)
    if not ok then
        if exo.strict then error(i, 0) end
        i = R.rally   -- (a director error: the plain rule)
    end
    -- (returns the spot and the index of the pad used)
    if not i then
        if not any then return nil end
        return (cfg.rally[R.rally] or cfg.rally[1]).spot, cfg.rally[R.rally] and R.rally or 1
    end
    return (cfg.rally[i] or cfg.rally[1]).spot, cfg.rally[i] and i or 1
end

local function move_to_rally(client, s)
    s = s or rally_spot(true)
    client:MovePCInstance(cfg.zone.zone_id, R.instance_id, s[1], s[2], s[3], s[4])
end

-- ---------------------------------------------------------------------------- report
function exo.log(event, fields)
    if not R then return end
    report.log(R, exo.now() - (R.launched_at or exo.now()), event, fields)
end

-- Tick phases and event handlers run guarded: one failing module must not stop the clock. The error goes to
-- the run log and (at most every ERROR_REPEAT seconds per phase) to GMs in the zone.
local function report_error(where, err)
    local text = tostring(err)
    exo.log("error", { where = where, msg = text:sub(1, 200) })
    local t = exo.now()
    if (error_at[where] or 0) + ERROR_REPEAT > t then return end
    error_at[where] = t
    for _, c in ipairs(zone_clients()) do
        if exo.is_gm(c) then exo.msg(c, 13, "Exodus script error (" .. where .. "): " .. text) end
    end
end

local function guarded(where, fn, ...)
    if exo.strict then return fn(...) end
    local res = { pcall(fn, ...) }
    if not res[1] then report_error(where, res[2]); return nil end
    return unpack(res, 2, table.maxn(res))
end

-- ---------------------------------------------------------------------------- persistence
-- A recursive writer producing a Lua table literal; strings use %q, so |, ;, quotes and newlines survive.
-- Only string/number keys and table/string/number/boolean values are written (client objects never are).
local function ser(v, out, depth)
    if depth > 32 then error("exodus: state nested too deeply to save") end
    local t = type(v)
    if t == "table" then
        out[#out + 1] = "{"
        for k, x in pairs(v) do
            local kt, xt = type(k), type(x)
            if (kt == "string" or kt == "number")
                and (xt == "table" or xt == "string" or xt == "number" or xt == "boolean") then
                out[#out + 1] = "["
                ser(k, out, depth + 1)
                out[#out + 1] = "]="
                ser(x, out, depth + 1)
                out[#out + 1] = ","
            end
        end
        out[#out + 1] = "}"
    elseif t == "string" then
        out[#out + 1] = string.format("%q", v)
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            out[#out + 1] = "0"
        elseif v == math.floor(v) and math.abs(v) < 2 ^ 53 then
            out[#out + 1] = string.format("%.0f", v)
        else
            out[#out + 1] = string.format("%.17g", v)
        end
    elseif t == "boolean" then
        out[#out + 1] = v and "true" or "false"
    else
        error("exodus: cannot save a " .. t)
    end
end

local function serialize(v)
    local out = {}
    ser(v, out, 0)
    return table.concat(out)
end

-- Loads a literal in an empty environment: nothing in it can reach the engine. nil if it does not parse.
local function deserialize(s)
    if type(s) ~= "string" or s == "" then return nil end
    local f = loadstring("return " .. s, "=exo_state")
    if not f then return nil end
    setfenv(f, {})
    local ok, t = pcall(f)
    if ok and type(t) == "table" then return t end
    return nil
end

exo._serialize, exo._deserialize = serialize, deserialize

function exo.save()
    if not R then return end
    local copy = {}
    for k, v in pairs(R) do
        if not TRANSIENT[k] then copy[k] = v end
    end
    -- director specials are keyed by entity id: meaningless after a reload
    if R.director then
        local d = {}
        for k, v in pairs(R.director) do
            if k ~= "specials" then d[k] = v end
        end
        copy.director = d
    end
    copy.time_offset = time_offset
    -- a finished run keeps no state: the server reuses instance ids, and a new run there must start fresh
    if R.over then
        eq.delete_data(exo.key_state(R.instance_id))
    else
        eq.set_data(exo.key_state(R.instance_id), serialize(copy), tostring(cfg.instance_seconds))
    end
    report.flush(R)
end

-- ---------------------------------------------------------------------------- event npcs
local function matches(info, what) return what == nil or info.kind == what or info.tag == what end

-- The npc for an entity id if it is alive and valid; drops dead ids from R.mobs
function exo.mob(entity_id)
    local m = eq.get_entity_list():GetMobID(entity_id)
    if m.valid and m:IsNPC() and not m:IsCorpse() and m:GetHP() > 0 then return m:CastToNPC() end
    if R then R.mobs[entity_id] = nil end
    return nil
end

local function ids_where(pred)
    local ids = {}
    for id, info in pairs(R.mobs) do
        if pred(info) then ids[#ids + 1] = id end
    end
    return ids
end

function exo.mobs_of(kind_or_tag)
    local out = {}
    if not R then return out end
    for _, id in ipairs(ids_where(function(info) return matches(info, kind_or_tag) end)) do
        local npc = exo.mob(id)
        if npc then out[#out + 1] = npc end
    end
    return out
end

local function depop_where(pred)
    for _, id in ipairs(ids_where(pred)) do
        local npc = exo.mob(id)
        if npc then npc:Depop() end
        R.mobs[id] = nil
    end
end

-- Depops event npcs of a kind or tag; nil = every event npc
function exo.depop(kind_or_tag)
    if not R then return end
    depop_where(function(info) return matches(info, kind_or_tag) end)
end

-- Spawns cfg.npc[kind] at spot { x, y, z, h } and registers it. The npc's own event_spawn has already run
-- inside eq.spawn2 (before its id was known), so registration, scaling and the director hook happen here.
-- focus: this spawn's own focus seconds (waves); default cfg.mobs[kind].focus
function exo.spawn(kind, spot, tag, focus)
    local type_id = cfg.npc[kind]
    if not type_id then error("exodus: no npc type for kind " .. tostring(kind)) end
    local mob = eq.spawn2(type_id, 0, 0, spot[1], spot[2], spot[3], spot[4] or 0)
    if not (mob and mob.valid) then
        exo.log("spawn_failed", { kind = kind, tag = tag })
        return nil
    end
    local npc = mob:CastToNPC()
    local info = { kind = kind, tag = tag, born = exo.now(), focus = focus,
        home = { spot[1], spot[2], spot[3], spot[4] or 0 } }
    R.mobs[npc:GetID()] = info
    -- Fighters are sized from the sample; before it exists only Veyr spawns (scale.begin sets him up)
    if cfg.mobs[kind] and R.D then scale.apply(exo, R, npc, kind, info) end
    director.on_npc_spawn(exo, R, info, npc)
    return npc
end

-- The living member nearest to npc (x, y), and the distance; build 12: members holding a standard or turning
-- the pikes are passed over while anyone else lives (an add never goes for an operator first)
function exo.nearest_living(npc)
    local best, best_d
    local x, y = npc:GetX(), npc:GetY()
    local ops = (R and stages.operators) and stages.operators(R) or {}
    local list = {}
    for _, c in ipairs(exo.living_clients()) do if not ops[c:CharacterID()] then list[#list + 1] = c end end
    if #list == 0 then list = exo.living_clients() end
    for _, c in ipairs(list) do
        if c.GetY then
            local dx, dy = c:GetX() - x, c:GetY() - y
            local d = math.sqrt(dx * dx + dy * dy)
            if not best_d or d < best_d then best, best_d = c, d end
        end
    end
    return best, best_d
end

-- Every living member goes on the mob's hate list, one picked at random on top (Hold the Line's aggro);
-- nearest: the nearest living member on top (adds that come to the raid, cfg.adds.bring_kinds)
function exo.aggro(npc, nearest)
    local alive = exo.living_clients()
    if #alive == 0 then return end
    for _, c in ipairs(alive) do npc:AddToHateList(c, 1) end
    local target = nearest and exo.nearest_living(npc) or alive[exo.rand(1, #alive)]
    npc:AddToHateList(target, 100)
    npc:SetTarget(target)
end

-- Event npcs a crashed or reloaded run left behind (not tracked in the fresh R.mobs)
local function depop_leftovers()
    for n in eq.get_entity_list():GetNPCList().entries do
        if n.valid then
            local id = n:GetNPCTypeID()
            if id >= EVENT_NPC_FIRST and id <= EVENT_NPC_LAST then n:Depop() end
        end
    end
end

-- ---------------------------------------------------------------------------- stages, checkpoints, alarm
-- What each class of event hit did, then reset (scale keeps R.capstats[stage][class] =
-- { hits, total_pct, largest_pct }, percent of the victim's own max HP)
local function log_capstats()
    for stage, classes in pairs(R.capstats or {}) do
        for class, v in pairs(classes) do
            local hits = v.hits or 0
            exo.log("hits", { stage = stage, class = class, hits = hits,
                total_pct = string.format("%.1f", v.total_pct or 0),
                avg_pct = string.format("%.1f", hits > 0 and (v.total_pct or 0) / hits or 0),
                largest_pct = string.format("%.1f", v.largest_pct or 0) })
        end
    end
    R.capstats = {}
end

function exo.checkpoint(name)
    if not R or R.over then return end
    if not IS_CHECKPOINT[name] then exo.log("checkpoint_unknown", { name = name }); return end
    if R.checkpoints[name] then return end
    R.checkpoints[name] = true
    R.checkpoint_at = R.checkpoint_at or {}
    R.checkpoint_at[name] = exo.now()   -- (Venril's move grace: director.grace_until)
    pay.bank(exo, R, name)
    for i, r in ipairs(cfg.rally) do
        if r.after == name and i > R.rally then R.rally = i end
    end
    local total = 0
    for _, marks in pairs(R.bank) do total = total + marks end
    exo.log("checkpoint", { name = name, living = #exo.living_clients(), banked_total = total, rally = R.rally })
    -- (build 11 correction: the stage's leftover wave sentries go with its bank; cfg.waves.clear_on_bank)
    local st = (cfg.pay.checkpoint_stage and cfg.pay.checkpoint_stage[name]) or name
    if cfg.waves.clear_on_bank and cfg.waves[st] and st ~= "chamber" then
        local n = #exo.mobs_of("wave_" .. st)
        if n > 0 then
            exo.depop("wave_" .. st)
            exo.log("wave_cleared", { name = st, count = n })
        end
    end
    exo.save()
end

function exo.set_stage(name)
    if not R or R.over or R.stage == name then return end
    local old, t = R.stage, exo.now()
    local cp = LEAVE_CHECKPOINT[old]
    if cp then exo.checkpoint(cp) end
    log_capstats(old)
    exo.log("stage", { from = old, to = name, took = t - (R.stage_at or t), left = R.deadline and (R.deadline - t) or nil })
    R.stage, R.stage_at = name, t
    exo.save()
    stages.enter(exo, R, name)
    director.on_stage(exo, R, name)
    exo.save()   -- what the stage set up on entry (e.g. the riddle) survives a reload
end

function exo.add_alarm(n, reason)
    if not R or R.over or not n or n == 0 then return end
    local old = R.alarm or 0
    local new = math.max(0, math.min(cfg.alarm.max, old + n))
    if new == old then return end
    R.alarm = new
    exo.log("alarm", { from = old, to = new, reason = reason })
    text.send(exo, "alarm_rises", { n = new, reason = reason and (" (" .. reason .. ")") or "" })
    director.on_alarm(exo, R, old, new)
    exo.save()
end

-- ---------------------------------------------------------------------------- leaving the run
local function clear_active(char_id)
    if tonumber(eq.get_data(exo.key_active(char_id))) == R.instance_id then eq.delete_data(exo.key_active(char_id)) end
end

local function set_linkdead(char_id, why)
    local m = R.roster[char_id]
    if not m or m.status ~= "active" then return end
    -- (build 13, live b12 try 3: the 16 who stepped through the Way Out disconnected at the hub and were marked
    -- linkdead, told "90 seconds to return", and settled as not finished. Out through the Way Out is away by design)
    if m.escaped then return end
    m.status, m.dc_at = "linkdead", exo.now()
    exo.log("linkdead", { who = m.name, why = why })
    exo.tell_all(13, string.format("%s has left the castle. They have %d seconds to return before their escape ends.",
        m.name, cfg.disconnect_seconds))
end

-- Their escape ends: banked marks are kept (paid at the end), the clear is lost, the exit no longer waits
local function retire(char_id, why)
    local m = R.roster[char_id]
    if not m or m.status == "retired" then return end
    m.status, m.dc_at, m.retire_why = "retired", nil, why
    clear_active(char_id)
    exo.log("retire", { who = m.name, why = why })
    exo.tell_all(13, string.format("%s's escape ends (%s). They keep what they banked.", m.name, why))
end

-- Build 8, the exit: a member who stepped through the Way Out (status stays active, m.escaped set) goes to the
-- hub; their launch record is cleared (the hub offers no return), pay comes at the settle as for anyone absent
-- (a claim at the Keeper, titles with it)
function exo.send_out(client)
    local id = client:CharacterID()
    -- (the exit checkpoint is theirs as they leave; the settle banks the rest once: pay.bank_one)
    if not R.over then guarded("bank", pay.bank_one, exo, R, "exit", client) end
    local h = cfg.hub
    if R.over then
        exo.msg(client, 15, "You are out of Karnor's Castle.")
    else
        clear_active(id)
        exo.save()
        exo.msg(client, 15, "You are out of Karnor's Castle. Your share is settled when the escape ends: the Herald of Events in The Void holds it for you.")
    end
    client:MovePC(h.zone_id, h.x, h.y, h.z, h.h)
end

-- Left behind when the Way Out closed: their escape ends (banked marks kept, the clear lost)
function exo.leave_behind(char_id)
    retire(char_id, "left behind")
end

-- A roster member not yet seen in the instance within cfg.arrival_grace seconds of the launch is still
-- arriving (members finish zoning over several seconds): not linkdead, no leadership change, no messages
local function arriving(m)
    return not m.seen and exo.now() - (R.launched_at or exo.now()) < (cfg.arrival_grace or 0)
end

-- The leader must be an active member in the zone; otherwise leadership passes on. It returns to the launch's
-- leader (R.first_leader_id) whenever they are active and here again.
local function check_leader()
    local first = R.first_leader_id and R.roster[R.first_leader_id]
    if first and R.leader_id ~= R.first_leader_id and first.status == "active" and not first.escaped and client_of(R.first_leader_id) then
        R.leader_id = R.first_leader_id
        exo.log("leader", { who = first.name, why = "returned" })
        exo.tell_all(15, first.name .. " is back and leads the escape again.")
        return
    end
    local lm = R.roster[R.leader_id]
    if lm and lm.status == "active" and (client_of(R.leader_id) or arriving(lm)) then return end
    for _, m in ipairs(exo.members()) do
        if m.status == "active" and m.client then
            R.leader_id = m.id
            exo.log("leader", { who = m.name })
            exo.tell_all(15, m.name .. " now leads the escape.")
            return
        end
    end
end

-- Active members not in the zone become linkdead; linkdead too long become retired.
-- Coming back is handled on enter_zone (which also moves them to the rally pad).
local function sweep()
    local t = exo.now()
    for id, m in pairs(R.roster) do
        local here = client_of(id)
        if here then m.seen = true end
        if m.escaped then
            -- (out through the Way Out: away by design)
        elseif m.status == "active" and not here then
            if not arriving(m) then set_linkdead(id, "left the zone") end
        elseif m.status == "linkdead" and R.stage ~= "exit" and t - (m.dc_at or t) >= cfg.disconnect_seconds then
            -- (build 14: once the gate falls (the exit stage) the return grace stops counting: a member linkdead
            -- then is carried to the end and finishes)
            retire(id, "did not return in time")
        end
    end
    check_leader()
end

-- ---------------------------------------------------------------------------- the end
local RATING_NAME = { bronze = "Bronze", silver = "Silver", gold = "Gold" }

local function difficulty_name() return R.difficulty == "heroic" and "Heroic" or "Normal" end

local function summary_for(char_id, success, rating, seconds, paid)
    local m = R.roster[char_id]
    local marks = (type(paid) == "table" and paid[char_id]) or R.bank[char_id] or 0
    local cur = cfg.pay.currency_name
    if success and pay.finished(m) then
        return string.format("Exodus (%s): you escaped Karnor's Castle in %s. Rating %s. You earned %d %s.",
            difficulty_name(), exo.clock(seconds), RATING_NAME[rating] or tostring(rating), marks, cur)
    elseif success then
        return string.format("Exodus (%s): your raid escaped in %s, but your escape ended early (%s). You keep %d %s, banked at the checkpoints you reached: no rating bonus, no titles.",
            difficulty_name(), exo.clock(seconds), tostring(m.retire_why or "withdrew"), marks, cur)
    end
    return string.format("Exodus (%s) failed: %s (stage %s). You keep %d banked %s.",
        difficulty_name(), R.result, R.fail_stage or "?", marks, cur)
end

-- Common to finish and fail. success: rating and seconds are set.
local function end_run(success, result, rating, seconds)
    local t = exo.now()
    R.over, R.result, R.fail_stage = true, result, R.stage
    log_capstats(R.stage)
    exo.log("stage", { from = R.stage, to = "over", took = t - (R.stage_at or t) })
    R.stage, R.stage_at = "over", t
    guarded("effects", director.end_effects, exo, R, "run end")   -- brands, snares, burns, bleeds, fixates
    exo.depop()
    R.mobs = {}

    -- exo gm pay off: nothing persistent but the report and a stats row. Best times and titles: public runs
    -- without GM assistance, or a gm/test run whose GM said exo gm pay on (and used nothing else)
    local pay_on = R.pay ~= "off"
    local public = exo.records_on()
    local paid = pay_on and guarded("settle", pay.settle, exo, R, success, rating) or {}
    local new_best = false
    if success and pay_on then
        if public then new_best = guarded("record", pay.record, exo, R, rating, seconds) == true end
        for _, c in ipairs(exo.active_clients()) do
            if public then guarded("titles", pay.titles, exo, R, c, rating) end
            guarded("passport", pay.passport, c)
        end
        -- (out through the Way Out, at the hub now: titles wait with their claim, the passport is set by id)
        -- (build 14: and anyone linkdead inside the grace: finished, away; pay.finished)
        for id, m in pairs(R.roster) do
            if pay.finished(m) and not client_of(id) then
                if public then guarded("titles", pay.pend_titles, exo, R, id, rating) end
                guarded("passport", pay.passport_id, id)
            end
        end
    end

    guarded("stats", exo.record_stats, success, result, seconds)
    exo.log("result", { result = result, rating = rating, seconds = seconds, rescues_used = R.rescues_used,
        alarm = R.alarm, guided = R.flags.guided, runner_escaped = R.flags.runner_escaped, bell = R.flags.bell,
        D_sample = R.D_sample and math.floor(R.D_sample) or nil, D_final = R.D and math.floor(R.D) or nil,
        ratchets = R.ratchets or 0,
        new_best = new_best, calibration = R.calibration, assisted = R.assisted and "yes" or "no",
        pay = R.pay or "on", gm_pay = R.gm_pay and "yes" or nil, ref_suggest = exo.ref_suggest() })
    local stamp = " (" .. os.date("!%Y-%m-%d %H:%M UTC", t) .. ")"
    for id, m in pairs(R.roster) do
        local line = summary_for(id, success, rating, seconds, paid)
        exo.log("marks", { who = m.name, status = m.status, banked = R.bank[id] or 0,
            paid = type(paid) == "table" and paid[id] or nil })
        if pay_on then pay.set_last(id, line .. stamp) end
        clear_active(id)
        local c = client_of(id)
        if c then exo.msg(c, 15, line) end
    end

    if success then
        local names = {}
        for _, m in ipairs(exo.members()) do
            if m.status == "active" then names[#names + 1] = m.name end
        end
        exo.marquee_all(string.format("You escape Karnor's Castle! %s, %s.", RATING_NAME[rating] or tostring(rating), exo.clock(seconds)))
        if new_best and cfg.announce_records then
            eq.world_wide_message(15, string.format("[Exodus] %s escaped Karnor's Castle (%s, %s) in %s: a new server record!",
                exo.names(names), difficulty_name(), RATING_NAME[rating] or tostring(rating), exo.clock(seconds)))
        end
    else
        exo.marquee_all("The escape fails: " .. result .. ".")
    end
    exo.tell_all(15, "The way out is open. The castle closes in " .. exo.clock(success and OVER_SECONDS.success or OVER_SECONDS.fail) .. ".")
    exo.save()
    -- the run is done: its state and launch record go (a reused instance id must never load them)
    eq.delete_data(exo.key_state(R.instance_id))
    eq.delete_data(exo.key_run(R.instance_id))
    eq.update_instance_timer(R.instance_id, success and OVER_SECONDS.success or OVER_SECONDS.fail)
end

-- One scoreboard record per run end (report.stats_record), appended to exo_stats_<yyyymmdd>
function exo.record_stats(success, result, seconds)
    local d = R.director or {}
    local cause
    if success then cause = "escaped"
    elseif result:find("^void") then cause = "void"
    elseif result == "time ran out" then cause = "clock"
    elseif result == "ended by a GM" then cause = "gm_end"
    elseif R.flags.last_fell_venril or guarded("venril", director.hunting_raid, exo, R) == true then cause = "venril"
    elseif result == "too few left" then cause = "too_few"
    elseif result == "withdrawn" then cause = "withdrawn"
    else cause = "wipe" end
    local rec = report.stats_record({
        run = R.run_key, size = R.start_n, difficulty = R.difficulty, dial = cfg.difficulty_dial or 1,
        result = success and "escaped" or "failed", stage = R.fail_stage or R.stage, seconds = seconds or 0,
        deaths = R.flags.deaths or 0, rescues = R.rescues_used or 0, alarm = R.alarm or 0,
        heralds = R.flags.heralds_escaped or 0, venril = R.flags.caught_by_venril == true,
        enrage = d.thane ~= nil and d.thane.enraged == true, cause = cause, ratchets = R.ratchets or 0,
        assisted = R.assisted == true, mode = (R.pay == "off" and "test") or R.mode or "on",
    })
    local key = report.stats_key(exo.now())
    local old = eq.get_data(key) or ""
    eq.set_data(key, old == "" and rec or (old .. ";" .. rec), tostring((cfg.stats and cfg.stats.keep_days or 14) * 86400))
    exo.log("stats", { key = key, cause = cause })
end

-- Success: the exit hold completed (called by stages). On a tie with the deadline the clock wins.
function exo.finish()
    if not R or R.over then return end
    if R.deadline and exo.now() >= R.deadline then exo.fail("time ran out"); return end
    local full = true
    for _, m in pairs(R.roster) do
        if m.status ~= "active" then full = false end
    end
    local rating = pay.rating_of({
        full_roster = full, guided = R.flags.guided, rescues_used = R.rescues_used,
        runner_escaped = R.flags.runner_escaped, bell = R.flags.bell, difficulty = R.difficulty,
    })
    end_run(true, "escaped", rating, exo.now() - (R.started_at or exo.now()))
end

-- reason: "time ran out" | "everyone fell" | "too few left" | "withdrawn" | "void: <why>". Pays banked marks only.
function exo.fail(reason)
    if not R or R.over then return end
    end_run(false, reason, nil, R.started_at and (exo.now() - R.started_at) or 0)
end

-- ---------------------------------------------------------------------------- launch and resume
local function spawn_seal() exo.spawn("seal", cfg.spots.seal, "seal") end

local function spawn_veyr()
    local npc = exo.spawn("veyr", cfg.spots.veyr, "veyr")
    if npc and not R.D then scale.begin(exo, R, npc) end
end

-- R from the hub's launch record "difficulty|mode|leader id|id:name:account,..."
local function launch(instance_id, record)
    local difficulty, mode, leader, list = record:match("^(%a+)|(%a*)|(%d+)|(.*)$")
    if not difficulty then return false end
    local roster, count, first = {}, 0, nil
    for id, name, account in list:gmatch("(%d+):([^:,]+):(%d+)") do
        id = tonumber(id)
        roster[id] = { name = name, status = "active", account_id = tonumber(account) }
        count = count + 1
        first = first or id
    end
    if count == 0 then return false end
    local t = exo.now()
    leader = tonumber(leader)
    R = {
        run_key = instance_id .. "-" .. t, instance_id = instance_id, record = record,
        difficulty = difficulty == "heroic" and "heroic" or "normal", mode = mode, test = mode == "test",
        time_scale = mode == "test" and (cfg.test.time_scale or 1) or 1,
        venril_slack = mode == "test" and (cfg.test.venril_slack or 1) or nil,
        leader_id = roster[leader] and leader or first, first_leader_id = roster[leader] and leader or first,
        roster = roster, start_n = count, size_override = nil,
        stage = "staging", stage_at = t, launched_at = t, started_at = nil, deadline = nil,
        D = nil, D_raw = nil, H = nil, E = nil, calibration = false, sample = nil,
        alarm = 0, alarm_fired = {},
        rescues_left = exo.rescue_pool(count, mode == "test"), rescues_used = 0,
        bank = {}, checkpoints = {}, capstats = {},
        flags = { guided = false, runner_escaped = false },
        rally = 1, mobs = {},
        riddle = nil, towers = nil, winch = nil, gate = nil, exit = nil,
        director = { heralds = {}, specials = {}, picks = {} },
        warned = {}, dead_ticks = 0, over = false, result = nil,
        hit_at = {}, special_hit = {}, report = {}, time_offset = time_offset,
    }
    local names = {}
    for _, m in ipairs(exo.members()) do names[#names + 1] = m.name end
    exo.log("launch", { run = R.run_key, difficulty = R.difficulty, mode = mode, n = count,
        leader = roster[R.leader_id].name, rescues = R.rescues_left, roster = names })
    spawn_seal()
    guarded("venril", director.on_stage, exo, R, "staging")   -- Venril watches from beside the seal
    exo.save()
    return true
end

-- Rescue pool: base + floor(n / per_chars), at least min (test mode: at least test.min_rescues)
function exo.rescue_pool(n, test)
    local rc = cfg.rescue
    local pool = math.max(rc.min or 0, rc.base + math.floor(n / rc.per_chars))
    if test and cfg.test.min_rescues then pool = math.max(pool, cfg.test.min_rescues) end
    return pool
end

-- The saved run comes back: leftovers go, the saved stage starts again from its beginning (stages.enter),
-- keeping the clock, alarm, bank, rescues, D/H/E and the riddle facts. Past the deadline: void, pay the bank.
local function resume()
    time_offset = R.time_offset or 0
    R.mobs, R.sample, R.hit_at, R.special_hit = {}, nil, {}, {}
    R.director = R.director or { heralds = {}, picks = {} }
    R.director.specials = {}
    R.capstats = R.capstats or {}
    report.restore(R)
    -- every ability's source mob is about to be depopped: its roots, snares, burns and bleeds end now
    guarded("effects", director.end_effects, exo, R, "resume")
    if R.over then return end
    depop_leftovers()
    if R.deadline and exo.now() >= R.deadline then
        exo.log("resume", { stage = R.stage, late = true })
        exo.fail("void: the run was interrupted past its deadline")
        return
    end
    exo.log("resume", { stage = R.stage, left = R.deadline and (R.deadline - exo.now()) or nil })
    if R.stage == "staging" then
        spawn_seal()
        director.on_stage(exo, R, R.stage)   -- Venril beside the seal
    else
        -- before the lock the sample starts over on a fresh Veyr; after it stages brings back whichever captain is due
        if R.stage == "captains" and not R.D then spawn_veyr() end
        R.stage_at = exo.now()
        stages.enter(exo, R, R.stage)
        director.on_stage(exo, R, R.stage)   -- re-runs this stage's herald and brings Venril back where he stood
        exo.tell_all(15, "The castle shifts around you: this part of the escape begins again. The clock kept running.")
    end
    exo.save()
end

-- Loads this instance's run: saved state first, else the hub's launch record. False when there is none.
function exo.load()
    R = nil
    if not exo.in_event() then return false end
    local instance_id = eq.get_zone_instance_id()
    local saved = eq.get_data(exo.key_state(instance_id)) or ""
    local record = eq.get_data(exo.key_run(instance_id)) or ""
    if saved ~= "" then
        local t = deserialize(saved)
        -- a stale state (an earlier run on a reused instance id): over, or saved for another launch record
        local stale = not (t and t.run_key and t.roster) or t.over
            or (record ~= "" and t.record ~= nil and t.record ~= record)
        if stale then
            eq.delete_data(exo.key_state(instance_id))
            eq.debug("exodus: stale exo_state_" .. instance_id .. " ignored (" .. tostring(t and t.run_key) .. ")")
        else
            R = t
            apply_knobs()
            resume()
            return true
        end
    end
    if record == "" then return false end
    local ok = launch(instance_id, record)
    apply_knobs()
    return ok
end

-- ---------------------------------------------------------------------------- the seal
-- by: who broke the seal (the report's leader=), default the current leader (a GM stage jump)
local function begin_clock(by)
    local t = exo.now()
    R.started_at, R.deadline = t, t + run_seconds()
    exo.depop("seal")
    exo.log("seal", { leader = by or (R.roster[R.leader_id] or {}).name, members = remaining(), run_seconds = run_seconds(),
        scale = exo.time_scale() })
    guarded("venril", director.venril_schedule, exo, R)
end

local function seal(client)
    local id = client:CharacterID()
    local m = R.roster[id]
    if R.stage ~= "staging" then exo.msg(client, 15, "The seal is already broken."); return end
    if not m or m.status ~= "active" then exo.msg(client, 13, "You are not part of this escape."); return end
    -- only the current leader; in test and gm-mode runs a GM may too. Everyone must be here, except in test runs
    -- (a gm-mode small-group test still waits for its whole group)
    if id ~= R.leader_id and not (gm_run() and exo.is_gm(client)) then
        exo.msg(client, 13, "Only " .. R.roster[R.leader_id].name .. ", who leads the escape, can break the seal.")
        return
    end
    if not exo.near(client, cfg.spots.seal) then exo.msg(client, 13, "Stand at the seal to break it."); return end
    if not R.test then
        local away = {}
        for _, x in ipairs(exo.members()) do
            if x.status == "linkdead" or (x.status == "active" and not x.client) then away[#away + 1] = x.name end
        end
        if #away > 0 then
            exo.msg(client, 13, "Wait for everyone: " .. exo.names(away) .. (#away == 1 and " is" or " are") .. " not here yet.")
            return
        end
    end
    if remaining() < min_roster() then
        exo.msg(client, 13, string.format("At least %d must escape together.", min_roster()))
        return
    end
    -- Everyone starts whole: a member may arrive hurt or still bleeding from a previous run. Mob:Heal is
    -- Mob::RestoreHealth (lua_mob.cpp:3946, mob.h:1482); SetMana (lua_mob.cpp:4088); Client:SetEndurance
    -- (lua_client.cpp:4275); BuffFadeDetrimental (lua_mob.cpp:3592). Any Exodus effect left over ends too.
    guarded("effects", director.end_effects, exo, R, "seal")
    local refreshed = 0
    for _, c in ipairs(exo.living_clients()) do
        c:Heal()
        c:SetMana(c:GetMaxMana())
        c:SetEndurance(c:GetMaxEndurance())
        c:BuffFadeDetrimental()
        refreshed = refreshed + 1
    end
    exo.log("refresh", { members = refreshed })
    begin_clock(m.name)
    spawn_veyr()
    exo.set_stage("captains")
    exo.marquee_all(string.format("The seal breaks! You have %s to escape Karnor's Castle.", exo.clock(run_seconds())))
    exo.tell_all(15, "Captain Veyr steps out to take your measure. Strike him together: the castle learns your strength.")
end

-- In staging: whoever may break the seal gets its link when standing by it
local function seal_prompts(t)
    for _, c in ipairs(exo.active_clients()) do
        local id = c:CharacterID()
        if (id == R.leader_id or (gm_run() and exo.is_gm(c))) and exo.near(c, cfg.spots.seal) and (prompt_at[id] or 0) + PROMPT_SECONDS <= t then
            prompt_at[id] = t
            exo.msg(c, 15, "The seal of Venril's chamber. Breaking it starts the clock: " .. exo.link("exo seal", "break the seal"))
        end
    end
end

-- ---------------------------------------------------------------------------- deaths
-- Returns what event_death returns: 1 cancels the death (a rescue), 0 lets it happen
local function on_death(client)
    if not is_live() then return 0 end
    local id = client:CharacterID()
    local m = R.roster[id]
    if not m or m.status ~= "active" then return 0 end
    -- whose death it is, judged where and when they fell (death_complete is too late: the body has moved)
    m.by_venril = guarded("venril", director.venril_death, exo, R, client) == true or nil
    -- every lethal hit gets a death line: what struck them (scale.on_player_damage keeps the last hit)
    local hit = R.last_hit and R.last_hit[id]
    -- the stats row's deaths: every lethal hit that reached event_death, rescued or not (rescues = those rescued)
    R.flags.deaths = (R.flags.deaths or 0) + 1
    local function death_line(rescue)
        exo.log("death", { who = m.name, rescue = rescue, cause = hit and hit.cause or "unknown",
            by = hit and hit.by or "unknown", amount = hit and hit.amount or nil, through = hit and hit.through or nil,
            hp_before = hit and hit.through and (hit.through - client:GetMaxHP()) or nil })
    end
    if R.rescues_left <= 0 then
        death_line("none_left")
        return 0
    end
    -- Wipe rule: the last one standing is not dragged back (test mode may waive it so one character can test this)
    local others = 0
    for _, c in ipairs(exo.living_clients()) do
        if c:CharacterID() ~= id then others = others + 1 end
    end
    -- (test and gm-mode runs: a lone member is still rescued, so one character can test the death hook)
    if others == 0 and not (gm_run() and cfg.test.solo_rescue) then
        death_line("last_standing")
        return 0
    end
    -- Venril hunts the section of every rally pad left: nowhere to be dragged to
    local pad, pad_i = rally_spot()
    if not pad then
        m.by_venril = true
        death_line("venril")
        exo.tell_all(13, string.format("%s falls where Venril Sathir hunts: there is nowhere to drag them.", m.name))
        return 0
    end
    m.by_venril = nil
    death_line("used")
    R.rescues_left, R.rescues_used = R.rescues_left - 1, R.rescues_used + 1
    -- The engine only zeroes negative HP after a cancelled death: restore it here, drop every hate list entry,
    -- strip lingering damage over time so the rescue holds, and carry them back to the rally pad
    client:SetHP(math.max(1, math.floor(client:GetMaxHP() * cfg.rescue.hp_pct / 100)))
    client:BuffFadeDetrimental()
    guarded("rescue_effects", director.on_rescue, exo, R, client)   -- burns, bleeds, brands, snares, marks, fixates end
    eq.get_entity_list():RemoveFromHateLists(client)
    move_to_rally(client, pad)
    exo.log("rescue", { who = m.name, left = R.rescues_left, rally = pad_i, unlocked = R.rally })
    exo.tell_all(13, string.format("%s falls and is dragged back. Rescues left: %d.", m.name, R.rescues_left))
    exo.save()
    return 1
end

-- A real death in a live run ends that member's escape
local function on_death_complete(client)
    if not is_live() then return end
    local id = client:CharacterID()
    local m = R.roster[id]
    if not m or m.status == "retired" then return end
    -- a member struck down by Dominion or fallen in the section Venril hunts (judged at on_death) is his
    local his = m.by_venril or guarded("venril", director.in_venril_section, exo, R, client) == true
    m.by_venril = nil
    if his then
        R.flags.venril_kills = (R.flags.venril_kills or 0) + 1
        R.flags.caught_by_venril = true
    end
    R.flags.last_fell_venril = his and true or false
    exo.log("death", { who = m.name, final = true, by = his and "venril" or nil })
    retire(id, "fell")
    exo.save()
end

-- ---------------------------------------------------------------------------- status
local function status(client)
    local id = client:CharacterID()
    local t = exo.now()
    local lines = {}
    local function add(s) lines[#lines + 1] = s end
    add(string.format("Exodus (%s), %d escaping. Stage: %s.", difficulty_name(), remaining(), R.stage))
    if R.over then
        add("This escape is over: " .. tostring(R.result) .. ".")
        for _, s in ipairs(lines) do exo.msg(client, 15, s) end
        return
    end
    if is_live() then
        for _, s in ipairs(guarded("status", stages.status_lines, exo, R, client) or {}) do add(s) end
    end
    if R.deadline then
        local target = exo.stage_target(R.stage)
        add(text.line(cfg, "st_time", { left = exo.clock(R.deadline - t),
            pace = target and string.format(" Pace: this stage done by %s into the run.", exo.clock(target)) or "" }))
    else
        add(string.format("The clock (%s) starts when %s breaks the seal.", exo.clock(run_seconds()),
            (R.roster[R.leader_id] or {}).name or "the leader"))
    end
    add(text.line(cfg, "st_alarm", { alarm = R.alarm, max = cfg.alarm.max, rescues = R.rescues_left,
        mood = text.mood(cfg, R.alarm or 0) }))
    if is_live() then
        for _, s in ipairs(guarded("status", director.status_lines, exo, R) or {}) do add(s) end
    end
    local dead, away, outside = {}, {}, {}
    local ex = cfg.spots.exit
    for _, m in ipairs(exo.members()) do
        if m.status == "linkdead" then
            away[#away + 1] = string.format("%s (%ds)", m.name, math.max(0, cfg.disconnect_seconds - (t - (m.dc_at or t))))
            outside[#outside + 1] = m.name
        elseif m.status == "active" and R.roster[m.id].escaped then
            -- (out)
        elseif m.status == "active" and m.client then
            if not is_alive(m.client) then
                dead[#dead + 1] = m.name
                outside[#outside + 1] = m.name
            elseif not exo.near(m.client, ex, cfg.exit.radius) or math.abs(m.client:GetZ() - ex[3]) > cfg.exit.z then
                outside[#outside + 1] = m.name
            end
        end
    end
    if #dead > 0 then add("Down: " .. exo.names(dead) .. ".") end
    if #away > 0 then add("Not in the castle: " .. exo.names(away) .. ".") end
    if R.stage == "exit" and cfg.exit.proximity_counts and #outside > 0 then add("Not in the exit circle: " .. exo.names(outside) .. ".") end
    local links = { exo.link("exo status", "status") }
    if R.stage == "staging" and (id == R.leader_id or (gm_run() and exo.is_gm(client))) then table.insert(links, 1, exo.link("exo seal", "break the seal")) end
    local m = R.roster[id]
    if m and m.status ~= "retired" then links[#links + 1] = exo.link("exo retire", "withdraw") end
    add(table.concat(links, " "))
    for _, s in ipairs(lines) do exo.msg(client, 15, s) end
end

-- ---------------------------------------------------------------------------- withdrawing
local function retire_cmd(client, confirmed)
    local id = client:CharacterID()
    local m = R.roster[id]
    if R.over or not m or m.status == "retired" or m.escaped then exo.msg(client, 15, "You have no escape to withdraw from."); return end
    if not confirmed then
        exo.msg(client, 13, "Withdraw from the escape? You keep what you banked, but you lose the clear and cannot come back. "
            .. exo.link("exo retire confirm", "yes, withdraw"))
        return
    end
    retire(id, "withdrew")
    -- the last member still in the escape withdrew: the run ends as withdrawn (not a wipe)
    if remaining() == 0 then exo.fail("withdrawn") else exo.save() end
    local h = cfg.hub
    client:MovePC(h.zone_id, h.x, h.y, h.z, h.h)
end

-- ---------------------------------------------------------------------------- GM / test commands
local function stage_index(name)
    for i, s in ipairs(STAGES) do
        if s == name then return i end
    end
    return nil
end

-- Everything that belongs to a stage (Venril and his hounds follow the clock, not the stage)
local function depop_stage_mobs()
    depop_where(function(info) return info.kind ~= "venril" and info.kind ~= "hound" end)
end

-- A stage skipped by a GM jump: its checkpoint is granted and its flags set as if it went right
local function skip_through(stage)
    local cp = LEAVE_CHECKPOINT[R.stage]
    if cp then exo.checkpoint(cp) end
    R.stage, R.stage_at = stage, exo.now()
    if stage == "captains" then
        -- the riddle and the director's picks are drawn on captains entry; nothing of it may stay up
        stages.enter(exo, R, stage)
        director.on_stage(exo, R, stage)
        depop_stage_mobs()
    elseif stage == "towers" and R.difficulty == "heroic" and R.flags.bell == nil then
        R.flags.bell = true
    end
end

local function gm_stage(client, target)
    local ti, ci = stage_index(target), stage_index(R.stage)
    if not ti or ti < 2 or not ci or ti <= ci then
        exo.msg(client, 13, "Jump forward to one of: captains lock towers winch gate exit.")
        return
    end
    if target ~= "captains" and not R.D then
        exo.msg(client, 13, "No damage sample yet: say exo gm dps <raid dps> first.")
        return
    end
    if R.stage == "staging" then begin_clock() end
    depop_stage_mobs()
    for i = ci + 1, ti - 1 do skip_through(STAGES[i]) end
    if target == "captains" then spawn_veyr() end
    exo.log("gm", { cmd = "stage", to = target, by = client:GetCleanName() })
    exo.set_stage(target)
    exo.msg(client, 15, "Stage: " .. target .. ".")
end

-- The sample result as if Veyr had measured it: total is the raw raid DPS, locked by the same code as a real
-- sample (clamp, H, E, Veyr). A value under the floor is refused rather than voiding the test run.
local function gm_dps(client, total)
    if total / exo.n() < cfg.sample.floor_dps then
        exo.msg(client, 13, string.format("Under the floor of %d per character: the sample would void the run.", cfg.sample.floor_dps))
        return
    end
    exo.log("gm", { cmd = "dps", total = total })
    if not scale.lock(exo, R, total) then return end
    exo.save()
    exo.msg(client, 15, string.format("Sample locked: D %.0f, H %.0f, E %d%s.", R.D, R.H, R.E, R.calibration and " (calibration)" or ""))
end

local function num_or_dash(v) return v and string.format("%.0f", v) or "-" end

-- One line an automated client can parse
-- (fields are only ever added at the end: venril=<watch|hunt>:<section> next=<seconds until he comes, or ->)
local function state_line(char_id)
    local left = R.deadline and num_or_dash(math.max(0, R.deadline - exo.now())) or "-"
    local where, nxt = "-", "-"
    if not R.over then
        local a, b = guarded("venril", director.venril_state, exo, R)
        if a then where, nxt = a, b end
    end
    return string.format("STATE stage=%s left=%s alarm=%d rescues=%d D=%s H=%s E=%s bank=%d over=%s result=%s venril=%s next=%s scale=%s",
        R.stage, left, R.alarm, R.rescues_left, num_or_dash(R.D), num_or_dash(R.H), num_or_dash(R.E),
        R.bank[char_id] or 0, tostring(R.over == true), R.result or "-", where, nxt, tostring(exo.time_scale()))
end

-- Today's scoreboard (data bucket exo_stats_<yyyymmdd>): runs by cause and by stage reached
local function gm_stats(client, day)
    local key = report.stats_key(day or exo.now())
    for _, line in ipairs(report.stats_lines(eq.get_data(key) or "", key)) do exo.msg(client, 15, line) end
end

-- The oath answer and its current nonce, and the bell answer while one is pending
local function gm_riddle(client)
    local r = R.riddle
    if r then
        exo.msg(client, 15, string.format("RIDDLE post=%d gesture=%s nonce=%s", r.answer.post, r.answer.gesture,
            r.nonce and tostring(r.nonce) or "-"))
    else
        exo.msg(client, 15, "RIDDLE none")
    end
    local T = R.towers
    if T and T.bell and not T.bell_done then exo.msg(client, 15, "BELL answer=" .. T.bell.answer_index) end
end

local function find_member(name)
    for id, m in pairs(R.roster) do
        if m.name:lower() == name then return id end
    end
    return nil
end

-- GM commands that do not change the run: they never mark it assisted
local GM_QUIET = { state = true, riddle = true, report = true, stats = true, help = true, pay = true }
local CAST_NAMES = { cinder = "cinder_writ", frost = "frost_writ", chant = "mending_chant", brand = "charm",
    mark = "hunters_mark", fixate = "fixate", judgment = "judgment", shockwave = "shockwave",
    laststand = "last_stand", dominion = "dominion", enrage = "enrage" }

local function before_seal(client, what)
    if R.stage == "staging" then return true end
    exo.msg(client, 13, what .. " is set before the seal.")
    return false
end

-- exo gm reset: everything of this run goes (mobs, members' active buckets and instance places, the saved
-- state and the launch record); the report stays. Members are sent back to the hub.
local function gm_reset(client)
    report.flush(R)
    guarded("effects", director.end_effects, exo, R, "reset")
    exo.depop()
    exo.depop("venril")
    local h = cfg.hub
    for id in pairs(R.roster) do
        clear_active(id)
        local c = client_of(id)
        if c then c:MovePC(h.zone_id, h.x, h.y, h.z, h.h) end
        eq.remove_from_instance_by_char_id(R.instance_id, id)
    end
    eq.delete_data(exo.key_state(R.instance_id))
    eq.delete_data(exo.key_run(R.instance_id))
    R.over, R.result = true, "reset"
    exo.msg(client, 15, "The run is reset: members released, state cleared.")
    R = nil
end

-- exo gm visit <prop>: the GM stands about visit.distance from a prop on open floor, facing it (stepped back along
-- the line toward the stage's working spot, else offset); exo gm visit venril [stage]: the stage's working spot
-- facing his vantage, and with a stage name he takes it up now (test and gm-mode runs)
local function heading_to(from, to)
    local h = math.atan2(to[1] - from[1], to[2] - from[2]) / (2 * math.pi) * 512
    return math.floor(h % 512 + 0.5) % 512
end

function exo.visit_spot(prop, toward, dist)
    dist = dist or (cfg.visit and cfg.visit.distance) or 18
    local dx, dy = (toward and toward[1] or prop[1] + 1) - prop[1], (toward and toward[2] or prop[2]) - prop[2]
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then dx, dy, len = 1, 0, 1 end
    local x, y = prop[1] + dx / len * dist, prop[2] + dy / len * dist
    local z = prop[3]   -- (the prop's floor: 18 units off, the slope is small; MovePC lands on the floor below)
    local at = { x, y, z }
    at[4] = heading_to(at, prop)
    return at
end

-- Build 8 names: pikes = the winch prop, ring = the lever (winch / lever still work)
local VISIT_ALIAS = { pikes = "winch", pike = "winch", ring = "lever", way = "exit", wayout = "exit" }
local VISIT_FROM_KEY = { winch = "pikes", lever = "ring" }
local function visit_prop(name)
    local sp, v = cfg.spots, cfg.visit or {}
    name = VISIT_ALIAS[name] or name
    local posts = { post1 = 1, post2 = 2, post3 = 3 }
    if posts[name] then return sp.posts[posts[name]], v.toward.posts end
    if name == "west" or name == "east" then return sp.standards[name], v.toward.standards end
    if name == "door" then
        local door = eq.get_entity_list():FindDoor(sp.lock_door)
        if door and door.valid then return { door:GetX(), door:GetY(), door:GetZ() }, v.toward.door end
        return nil
    end
    if sp[name] then return sp[name], v.toward[name] end
    return nil
end

-- (build 10) Where a visit puts the GM's z: the zone map's floor under x, y (Mob:FindGroundZ, which wraps
-- Mob::GetGroundZ, mob.cpp:5809: it looks down from the mob's OWN z + the offset given, so the offset is
-- (z_hint + 10) - its z) plus the client's standing offset, the engine's model offset 0.2 x size x 3.125 (a size-6
-- player: floor + 3.75; the towers yard: floor 0.05, /loc 3.8). No floor (no map, BEST_Z_INVALID -99999): the
-- configured z. visit.lift (0) on top. Build 9's constant lift of 4 left the GM floating at 17.8 at the door (the
-- client does not settle after a move), and without it she sank: the configured z values are not reliable.
-- Build 11 correction (`exo gm visit door` -> z 17.8 "floor" on a spot z of 12.6: the ray from spot z + 10, and
-- the engine adds Map:FindBestZHeightAdjust (1) more, met something 5 above the floor): the ray starts
-- visit.ray_above (3) over the spot's z (the engine's own +1, ground.engine_adjust, taken off), and a standing z
-- (floor + standing offset) more than visit.max_off (4) off the spot's z is not used: the configured z.
local function visit_z(client, x, y, z_hint)
    local v = cfg.visit or {}
    local lift = v.lift or 0
    local adjust = (cfg.ground and cfg.ground.engine_adjust) or 1
    if client and client.FindGroundZ and client.GetZ then
        local start = z_hint + (v.ray_above or 3)
        local ok, g = pcall(function()
            return client:FindGroundZ(x, y, (start - adjust) - client:GetZ())
        end)
        -- (build 12: an answer above the start is the engine's upward fallback, not a floor)
        if ok and g and g > -99000 and g <= start + 0.05 then
            local size = client.GetSize and client:GetSize() or 6
            if not size or size <= 0 then size = 6 end
            local z = g + 0.2 * size * 3.125
            if math.abs(z - z_hint) <= (v.max_off or 4) then return z + lift, "floor" end
            return z_hint + lift, string.format("config; ground %.1f rejected", g)
        end
    end
    return z_hint + lift, "config"
end

local function gm_visit(client, what, stage)
    if what == "keeper" then
        local h = cfg.hub
        local at = exo.visit_spot({ h.x, h.y, h.z }, nil)
        exo.msg(client, 15, "To the Herald of Events in The Void (you leave the castle).")
        -- (another zone: its map is not this zone's; the configured z)
        client:MovePC(h.zone_id, at[1], at[2], at[3] + ((cfg.visit and cfg.visit.lift) or 0), at[4])
        return
    end
    if what == "venril" then
        local named = stage
        stage = stage or R.stage
        local work = cfg.visit.work[stage]
        local vantage = cfg.venril.watch[stage]
        if not (work and vantage) then exo.msg(client, 13, "Stages: staging captains lock towers winch gate exit."); return end
        local wz, wsrc = visit_z(client, work[1], work[2], work[3])
        client:MovePCInstance(cfg.zone.zone_id, R.instance_id, work[1], work[2], wz, heading_to(work, vantage))
        if named then
            if not gm_run() then
                exo.msg(client, 13, "He takes up another vantage only in test and gm-mode runs.")
            else
                local ok, why = director.gm_show_venril(exo, R, stage)
                if not ok then exo.msg(client, 13, why) end
            end
        end
        exo.msg(client, 15, string.format("At the %s working spot %.1f, %.1f, z %.1f (%s), facing Venril's vantage (%d, %d).",
            stage, work[1], work[2], wz, wsrc, vantage[1], vantage[2]))
        return
    end
    local prop, toward = visit_prop(what)
    if not prop then
        exo.msg(client, 13, "exo gm visit seal|post1|post2|post3|west|east|pikes|ring|door|exit|keeper|venril [stage]")
        return
    end
    -- (build 8) a known-open viewing spot when configured (visit.from), facing the prop; else stepped back
    local key = VISIT_ALIAS[what] or what
    local from = cfg.visit and cfg.visit.from and (cfg.visit.from[VISIT_FROM_KEY[key] or key] or cfg.visit.from[what])
    local at
    if from then
        at = { from[1], from[2], from[3] }
        local aim = cfg.visit.aim and (cfg.visit.aim[VISIT_FROM_KEY[key] or key] or cfg.visit.aim[what])
        at[4] = heading_to(at, aim or prop)
    else
        at = exo.visit_spot(prop, toward)
    end
    -- (the Way Out stands only from Thane's death: shown for the visit, the same prop the exit uses)
    if key == "exit" and #exo.mobs_of("way_out") == 0 then exo.spawn("way_out", cfg.spots.exit, "way_out") end
    local z, src = visit_z(client, at[1], at[2], at[3])
    client:MovePCInstance(cfg.zone.zone_id, R.instance_id, at[1], at[2], z, at[4])
    exo.msg(client, 15, string.format("Viewing the %s from %.1f, %.1f, z %.1f (%s; spot z %.1f) (heading %d).", what, at[1], at[2], z,
        src, at[3], at[4]))
end

-- Whether this run banks marks, and why (for KNOBS): calibration = no reference dps for the raid's size bracket
-- (cfg.sample.reference_dps_per_char); a calibration run banks nothing unless it is a test run (pay.bank).
-- Before the sample it is predicted from the bracket. Returns calibration (yes|no|pending), why, marks (yes|no).
function exo.pay_status()
    local bracket = scale.bracket(cfg, exo.n())
    local cal
    if R.D then cal = R.calibration and "yes" or "no"
    else cal = (cfg.sample.reference_dps_per_char[bracket] == nil) and "yes" or "no" end
    if R.pay == "off" then return cal, "pay_off", "no" end
    if cal == "yes" and R.gm_pay then return cal, "gm_pay", "yes" end   -- (build 13: exo gm pay on)
    if cal == "yes" and not R.test then return cal, "no_reference_" .. bracket, "no" end
    if cal == "yes" then return cal, "test_run_pays_calibration", "yes" end
    return cal, "reference_" .. bracket, "yes"
end

-- Best times and titles: public runs without GM assistance, or a gm/test run whose GM said exo gm pay on (and
-- used nothing else); never a calibration run paid only by exo gm pay on (build 13)
function exo.records_on()
    if R.pay == "off" or R.assisted then return false end
    if R.gm_pay then
        local cal = R.calibration
        if not R.D then cal = cfg.sample.reference_dps_per_char[scale.bracket(cfg, exo.n())] == nil end   -- (predicted)
        if cal then return false end
    end
    return R.mode == "on" or R.pay_explicit == true
end

-- (build 13) "<bracket>:<dps per character>" to set as cfg.sample.reference_dps_per_char[bracket]: the run's pay D
-- (highest confirmed, else the sample's) per member at the sample; nil before the sample
function exo.ref_suggest()
    if not R or not R.D then return nil end
    local d = scale.pay_d and scale.pay_d(R) or R.D
    local n = exo.n()
    if not d or n <= 0 then return nil end
    return scale.bracket(cfg, n) .. ":" .. string.format("%d", math.floor(d / n))
end

local function gm_cmd(client, words)
    if not exo.is_gm(client) then exo.msg(client, 13, "GM commands are for GMs."); return end
    local cmd, arg = words[3], words[4]
    local num = tonumber(arg)
    if not cmd or cmd == "help" then
        for _, l in ipairs(text.GM_HELP) do exo.msg(client, 15, l) end
        return
    end
    -- every command is in the report; all but the quiet ones mark the run assisted (no best times, no titles)
    exo.log("gm", { who = client:GetCleanName(), cmd = table.concat(words, "_", 3), __order = { "who", "cmd" } })
    if not GM_QUIET[cmd] and not R.assisted then R.assisted = true; exo.save() end
    if (cmd == "stage" or cmd == "goto") and arg then
        gm_stage(client, arg)
    elseif cmd == "skip" then
        -- the current stage done legitimately: its checkpoint banks and the next stage starts
        local ci = stage_index(R.stage)
        if R.stage == "exit" then exo.finish()
        elseif ci and STAGES[ci + 1] then gm_stage(client, STAGES[ci + 1]) end
    elseif cmd == "end" and (arg == "escaped" or arg == "failed") then
        if arg == "escaped" then
            if R.deadline and exo.now() >= R.deadline then exo.shift_time(-1) end
            exo.finish()
        else
            exo.fail("ended by a GM")
        end
    elseif cmd == "reset" then
        gm_reset(client)
        return
    elseif cmd == "size" and num then
        if not before_seal(client, "The size") then return end
        R.size_override = num > 0 and math.floor(num) or nil
        R.rescues_left = exo.rescue_pool(exo.n(), R.test)
        exo.save()
        exo.msg(client, 15, string.format("Size for everything that scales with it: %d (rescue pool %d; HP follows measured dps).",
            exo.n(), R.rescues_left))
    elseif cmd == "dial" and num then
        if not before_seal(client, "The dial") then return end
        R.dial = math.max(0.1, math.min(5, num))
        apply_knobs()
        exo.save()
        exo.msg(client, 15, "Difficulty dial: " .. tostring(R.dial) .. ".")
    elseif cmd == "hints" and (arg == "vague" or arg == "explicit") then
        R.hints = arg
        apply_knobs()
        exo.save()
        exo.msg(client, 15, "Hints: " .. arg .. ".")
    elseif cmd == "pay" and (arg == "on" or arg == "off") then
        R.pay = arg
        R.pay_explicit = (arg == "on") or nil
        -- (build 13) gm_pay: a calibration run (no reference dps for its bracket) banks and pays like a test run;
        -- it sets no records or titles. Per run: gone when the run ends.
        R.gm_pay = (arg == "on") or nil
        exo.save()
        exo.msg(client, 15, arg == "off" and "Pay OFF: no marks, titles, records or claims; the report and a test stats row only."
            or "Pay ON: marks paid (a calibration run too: marks=yes why=gm_pay, no records then); best times and titles too if nothing else assists a run with a reference.")
    elseif cmd == "cast" and arg then
        local name = CAST_NAMES[arg]
        if not name then exo.msg(client, 13, "exo gm cast cinder|frost|chant|brand|mark|fixate|judgment|shockwave|laststand|dominion|enrage [name]"); return end
        local target = nil
        if words[5] then
            local id = find_member(words[5])
            target = id and client_of(id)
            if not target then exo.msg(client, 13, "No member named " .. words[5] .. " here."); return end
        end
        local ok, why = director.gm_cast(exo, R, name, target)
        exo.msg(client, ok and 15 or 13, ok and ("Cast: " .. arg .. ".") or why)
    elseif cmd == "visit" and arg then
        gm_visit(client, arg, words[5])
    elseif cmd == "rescues" and num then
        R.rescues_left = math.max(0, math.floor(num))
        exo.save()
        exo.msg(client, 15, "Rescues left: " .. R.rescues_left .. ".")
    elseif cmd == "alarm" and num then
        num = math.max(0, math.min(cfg.alarm.max, math.floor(num)))
        if num > R.alarm then
            exo.add_alarm(num - R.alarm, "gm")
        else
            exo.log("alarm", { from = R.alarm, to = num, reason = "gm" })
            R.alarm = num
            exo.save()
        end
        exo.msg(client, 15, "Alarm: " .. R.alarm .. ".")
    elseif cmd == "clock" and num then
        if not R.deadline then exo.msg(client, 13, "The clock has not started."); return end
        exo.shift_time((R.deadline - exo.now()) - num)
        exo.log("gm", { cmd = "clock", left = num })
        exo.save()
        exo.msg(client, 15, "Time left: " .. exo.clock(R.deadline - exo.now()) .. ".")
    elseif cmd == "dps" and num and num > 0 then
        gm_dps(client, num)
    elseif cmd == "members" and num then   -- (the old name of exo gm size, kept)
        R.size_override = num > 0 and math.floor(num) or nil
        exo.log("gm", { cmd = "members", n = exo.n() })
        exo.save()
        exo.msg(client, 15, "Size for the math: " .. exo.n() .. ".")
    elseif cmd == "kill" then
        -- fighters only: props and Venril are not enemies
        local ids = ids_where(function(info) return cfg.mobs[info.kind] ~= nil end)
        for _, id in ipairs(ids) do
            local npc = exo.mob(id)
            if npc then
                if R.mobs[id] then R.mobs[id].gm_killed = true end
                npc:Kill()
            end
        end
        exo.msg(client, 15, #ids .. " event npcs killed.")
    elseif cmd == "dc" and arg then
        local id = find_member(arg)
        if not id then exo.msg(client, 13, "No member named " .. arg .. "."); return end
        set_linkdead(id, "gm")
        exo.save()
    elseif cmd == "rescue" and num then
        R.rescues_left = math.max(0, math.floor(num))
        exo.save()
        exo.msg(client, 15, "Rescues left: " .. R.rescues_left .. ".")
    elseif cmd == "save" or cmd == "load" then
        exo.save()
        local ok = exo.load()
        exo.msg(client, 15, ok and ("Run reloaded at stage " .. R.stage .. ".") or "Reload found no run.")
    elseif cmd == "report" then
        report.flush(R)
        exo.msg(client, 15, "Report written to " .. report.key(R.run_key) .. ".")
    elseif cmd == "riddle" then
        gm_riddle(client)
    elseif cmd == "state" then
        -- Venril's jittered schedule for this run (seconds after the seal), only shown here; before the STATE
        -- line so the STATE line stays the last one (automated clients read it)
        local due = guarded("venril", director.venril_due_text, exo, R)
        if due then exo.msg(client, 15, "VENRIL " .. due) end
        local cal, cal_why, marks = exo.pay_status()
        exo.msg(client, 15, string.format("KNOBS mode=%s size=%s scale=%s dial=%s slack=%s venril=%s hints=%s pay=%s assisted=%s records=%s calibration=%s marks=%s why=%s",
            R.mode or "on", tostring(exo.n()), tostring(exo.time_scale()), tostring(R.dial or DEFAULT_DIAL),
            tostring(R.venril_slack or 1), R.venril_off and "off" or "on", text.mode(cfg), R.pay or "on",
            R.assisted and "yes" or "no",
            exo.records_on() and "yes" or "no",
            cal, marks, cal_why)
            -- (build 13, appended) the suggested reference_dps_per_char for this bracket from this run
            .. " ref_suggest=" .. (exo.ref_suggest() or "-"))
        exo.msg(client, 15, state_line(client:CharacterID()))
    elseif cmd == "stats" then
        gm_stats(client)
    elseif cmd == "scale" and num then
        -- the run's time scale (fights, holds, budgets, Venril): before the seal only
        if R.stage ~= "staging" then exo.msg(client, 13, "The time scale is set before the seal."); return end
        R.time_scale = math.max(0.05, math.min(4, num))
        exo.log("gm", { cmd = "scale", scale = R.time_scale })
        exo.save()
        exo.msg(client, 15, string.format("Time scale: %s (clock %s).", tostring(R.time_scale), exo.clock(run_seconds())))
    elseif cmd == "venril" then
        -- his schedule x slack (before the seal), off/on (fight tests), or a forced state
        local opt, x = arg, tonumber(words[5])
        if opt == "watch" or opt == "warn" or opt == "hunt" then
            local ok, why = director.gm_venril(exo, R, opt, words[5])
            local said = "Venril: " .. opt .. "."
            if opt == "hunt" then said = string.format("Venril: hunt, held %d s whoever is there.", cfg.venril.force_hold or 60) end
            exo.msg(client, ok and 15 or 13, ok and said or why)
            exo.save()
            return
        end
        if opt == "slack" and x then
            if R.stage ~= "staging" then exo.msg(client, 13, "Venril's slack is set before the seal."); return end
            R.venril_slack = math.max(0.1, math.min(20, x))
            exo.log("gm", { cmd = "venril_slack", slack = R.venril_slack })
            exo.msg(client, 15, "Venril's slack: " .. tostring(R.venril_slack) .. ".")
        elseif opt == "off" or opt == "on" then
            R.venril_off = (opt == "off") or nil
            exo.log("gm", { cmd = "venril_" .. opt })
            exo.msg(client, 15, "Venril is " .. (R.venril_off and "OFF (he only watches)" or "ON") .. ".")
        else
            exo.msg(client, 15, "exo gm venril slack <x> | off | on | watch | warn [section] | hunt [section]")
        end
        exo.save()
    else
        exo.msg(client, 15, "Unknown: say exo gm help.")
    end
end

-- ---------------------------------------------------------------------------- the tick
local function tick()
    local t = exo.now()
    sweep()
    if R.over then return end
    if R.deadline then
        if t >= R.deadline then exo.fail("time ran out"); return end
        local left = R.deadline - t
        local due = false
        for _, w in ipairs(cfg.warn_at) do
            if left <= w and not R.warned[w] then R.warned[w], due = true, true end
        end
        -- one notice even when a clock jump passes several thresholds in one tick
        if due then exo.marquee_all(string.format("%s left to escape!", exo.clock(left))) end
    end
    if not is_live() then
        seal_prompts(t)
        return
    end
    -- (build 12) the run log reaches its bucket every report_flush_seconds while the run is live, not only at
    -- saves (stage changes): a stall is never blind
    if t - (R.report_flushed_at or 0) >= (cfg.report_flush_seconds or 30) then
        R.report_flushed_at = t
        guarded("report", report.flush, R)
    end
    -- Wipe: nobody standing and nobody away who may still come back (members loading in after a zone restart
    -- are linkdead, not fallen). Real deaths retire at once, so the wipe is judged before the roster floor.
    local living = #exo.living_clients()
    -- (build 8: at the exit, with members already out and nobody left who could follow, the run settles)
    if living == 0 and not anyone_linkdead() and R.stage == "exit" and stages.out_count(R) > 0 then
        local dying = false
        for _, c in ipairs(exo.active_clients()) do if c:GetHP() <= 0 and not c:IsDead() then dying = true end end
        if not dying then guarded("exit", stages.settle_exit, exo, R, "all_out") return end
    end
    if living == 0 and not anyone_linkdead() then
        R.dead_ticks = R.dead_ticks + 1
        -- a member lying unconscious (HP <= 0, not yet dead: no event_death yet) still gets their death and its
        -- rescue: the wipe waits for it, at most wipe_dying_ticks
        local dying = false
        for _, c in ipairs(exo.active_clients()) do if c:GetHP() <= 0 and not c:IsDead() then dying = true end end
        if R.dead_ticks >= (dying and (cfg.wipe_dying_ticks or 15) or cfg.wipe_ticks) then exo.fail("everyone fell") end
        return
    end
    R.dead_ticks = 0
    if living > 0 and remaining() < min_roster() then exo.fail("too few left"); return end
    guarded("scale", scale.tick, exo, R, t)
    if R.over then return end
    guarded("stages", stages.tick, exo, R, t)
    if R.over then return end
    guarded("director", director.tick, exo, R, t)
    if R.over then return end
    guarded("grounding", exo.tick_grounding)
    guarded("adds", exo.tick_adds)
    guarded("prompts", stages.prompts, exo, R, t)
end

-- ---------------------------------------------------------------------------- event entry points
-- Controller (npc 1210201): loads the run and starts the 1 s tick
function exo.controller_spawn(e)
    if not exo.in_event() then return end
    if not R then guarded("load", exo.load) end
    if R and not R.over then eq.set_timer(TICK, 1000) end
end

function exo.controller_timer(e)
    if e.timer ~= TICK then return end
    if not R then guarded("load", exo.load) end   -- a quest reload cleared the module: resume from the bucket
    if not R or R.over then eq.stop_timer(TICK); return end
    guarded("tick", tick)
    if not R or R.over then eq.stop_timer(TICK) end
end

local function on_npc_event(name, e)
    if name == "spawn" then return 0 end   -- registration happens in exo.spawn (see there)
    local npc = e.self
    -- At death_complete the engine has already cleared the npc's entity id (GetID() is 0): the event carries it
    local id = (name == "death_complete" and e.killed_entity_id) or npc:GetID()
    local info = R.mobs[id]
    if name == "say" then
        local client = e.other
        if not (client and client.valid) or not (e.message or ""):lower():find("hail") then return 0 end
        if info and info.kind == "seal" and R.stage == "staging" then
            exo.msg(client, 15, "The seal of Venril's chamber. Breaking it starts the clock: " .. exo.link("exo seal", "break the seal"))
        elseif info and info.kind == "way_out" and is_live() then
            local m = R.roster[client:CharacterID()]
            if m and m.status == "active" then stages.leave(exo, R, client, exo.now()) end
        else
            status(client)
        end
        return 0
    end
    if not info then
        if name == "death_complete" then exo.log("death_untracked", { id = id, type = npc:GetNPCTypeID() }) end
        return 0
    end
    if name == "damage_taken" then
        if (e.damage or 0) > 0 then
            if not info.hit_at then info.hit_at = exo.now() end   -- (its fight starts here)
            -- "fought" (exo.keep_grounded, exo.bring_add) needs contact: the hitter (member or pet) within
            -- ground.melee of it across the ground. A proc, DoT or bolt from further off never holds the guard
            -- (live: trickle damage reset Vor's unreachable wait while he stood on a block nobody could reach)
            local by = e.other
            if by and by.valid then
                local dx, dy = by:GetX() - npc:GetX(), by:GetY() - npc:GetY()
                if dx * dx + dy * dy <= ((cfg.ground and cfg.ground.melee) or 25) ^ 2 then info.last_hit_at = exo.now() end
            end
        end
        if info.kind == "veyr" and R.D == nil and R.sample then scale.on_npc_damage(exo, R, e)
        elseif R.D then return scale.on_fight_damage(exo, R, info, e) or 0 end
    elseif name == "combat" then
        if e.joined and not info.engaged_at then
            info.engaged_at = exo.now()
            exo.keep_grounded(id, info)
        end
    elseif name == "death_complete" then
        R.mobs[id] = nil
        info.id = id
        -- a GM kill (exo gm kill, #kill: Mob::Kill is Death(this, 0, ...), mob.cpp:4777): the killer is itself and
        -- no damage; it credits nothing and never ratchets (scale.on_fight_end)
        local how = (info.gm_killed or (e.killer_id or 0) == id or ((e.damage or 0) <= 0 and (e.killer_id or 0) == 0)) and "gm" or nil
        local m = cfg.mobs[info.kind]
        if m and m.class ~= "trash" then
            -- balance numbers: max HP at death (D x focus, raised by any floor or catch-up), the design seconds
            -- (focus), the fight from the first damage it took (engaged = from its first engagement) and, for
            -- Veyr, from the lock (his fight includes the sample); dps = the raid's damage dealt to it after the
            -- lock / its fight seconds (scale's fight clock, from its first damage)
            local now = exo.now()
            local fight = (info.hit_at or info.engaged_at) and (now - (info.hit_at or info.engaged_at)) or nil
            local engaged = info.engaged_at and (now - info.engaged_at) or nil
            local after = info.kind == "veyr" and R.locked_at and (now - R.locked_at) or nil
            local hp = info.max_hp or (R.D and math.floor(scale.d_now(exo, R) * scale.focus_of(exo, R, info.kind, info))) or nil
            local dealt, fsecs, factive, feng = scale.fight_summary(R, id, cfg.correction and cfg.correction.gap_seconds)
            -- (build 7: engaged= is its engaged time, the scale's measure; aggro= the seconds since its first
            -- engagement, the old engaged=; dps = dealt / engaged)
            exo.log("kill", { kind = info.kind, tag = info.tag, stage = R.stage, fight = fight, fight_after_lock = after, how = how,
                aggro = engaged, max_hp = hp and string.format("%.0f", hp) or nil, focus = scale.focus_of(exo, R, info.kind, info),
                dealt = dealt and string.format("%.0f", dealt) or nil, clock = fsecs, active = factive, engaged = feng,
                dps = (dealt and feng and feng > 0) and string.format("%.0f", dealt / feng) or nil })
        end
        guarded("ratchet", scale.on_fight_end, exo, R, info, id, how)
        guarded("stages.death", stages.on_npc_death, exo, R, info, npc)
        guarded("director.death", director.on_npc_death, exo, R, info, npc)
        -- kills change what a reload brings back (Veyr's death, tracked mobs, herald outcomes)
        if not R.over then exo.save() end
    end
    return 0
end

-- Elites kept on their floor (live build 4: Vor chased a member under the west tower and stood at z 20.7, out
-- of melee reach; nothing in the script moves him: the engine's pathing / FixZ put him on the level above).
-- Each floor is the engine's ground query (build 10, below). On first engage and every tick: an elite whose
-- floor is more than ground.max_dz off its spawn floor AND off the floor of every living member within
-- ground.near is put back on its spawn point (GMMove, its hate list kept); at most once per ground.cooldown
-- seconds, and never (nor unstuck, nor leashed) while any member's damage reached it in the last
-- ground.hit_seconds (a fight in reach is never interrupted).
local function is_elite_kind(kind)
    local m = cfg.mobs[kind]
    return m and m.class ~= "trash"
end

-- Build 10 (raid test b9 try 1: `regrounded floor=23.4 home_floor=0.0 kind=vor z=3.8`, then -13.5, -13.6, a
-- leash mid-fight; Vor ran 1.89x his design): no floor is inferred from z and model offsets any more. Each floor
-- is the engine's: Mob:FindGroundZ (Mob::GetGroundZ, mob.cpp:5809, the zone map's best z under x, y looking down
-- from the asking mob's own z + the offset given), asked at the elite's x, y from just above its z, at a member's
-- x, y from just above theirs, at the spawn point from just above its z. No answer (no map loaded: BEST_Z_INVALID
-- -99999): nothing is done.
-- Build 12 (live b11 try 1: `regrounded floor=35.0 / 14.0 / -38.0 home_floor=0.0 kind=vor z=3.8`, idle at his
-- spawn, nobody fighting). The exact engine semantics (zone/lua_mob.cpp:1590, mob.cpp:5809, map.cpp:34):
--   mob:FindGroundZ(x, y, off)  ->  Mob::GetGroundZ(x, y, z_offset = off): start = (x, y, mob's OWN z + off),
--   Map::FindBestZ adds Map:FindBestZHeightAdjust (1) to start z, casts a ray straight DOWN and returns the first
--   surface hit (dropped if under the zone's underworld z); if nothing is hit below it casts UP and returns the
--   first surface ABOVE the start (dropped over the zone's max_z); nothing either way: -99999.
-- So "the floor under (x, y) nearest below height z" is  mob:FindGroundZ(x, y, (z - 1) - mob:GetZ()),  and an
-- answer above z means there was no floor under the start (the upward fallback): not a floor.
-- Build 11's elite ray started at its z - 0.625 x size + 1, assuming the engine's model offset was in its z; an
-- npc at its spawn point stands at the spawn's z (3.8 for Vor, not yet moved by the engine), so the start was
-- 4.6 UNDER his floor: the answers were the surfaces above him (14, 35) or under the yard (-38). Now: every
-- ray starts at the given z (a member's or spot's standing z; the elite's own z), an answer above the start is
-- discarded, and so is one more than ground.max_plausible (25) from the asker's z (logged ground_invalid once
-- per elite). An invalid floor means nothing is done.
local function floor_at(npc, x, y, z)
    if not (npc and npc.FindGroundZ) then return nil end
    local adjust = (cfg.ground and cfg.ground.engine_adjust) or 1
    local ok, g = pcall(function() return npc:FindGroundZ(x, y, (z - adjust) - npc:GetZ()) end)
    if not ok or not g or g <= -99000 then return nil end
    if g > z + 0.05 then return nil end   -- (the upward fallback: no floor under the start)
    if math.abs(g - z) > ((cfg.ground and cfg.ground.max_plausible) or 25) then return nil end
    return g
end
exo.floor_at = floor_at
local function npc_floor(npc) return floor_at(npc, npc:GetX(), npc:GetY(), npc:GetZ()) end
local function home_floor_of(npc, info)
    if not info.home_floor then info.home_floor = floor_at(npc, info.home[1], info.home[2], info.home[3]) end
    return info.home_floor
end
-- A living member on npc's hate list
function exo.has_living_hate(npc)
    local ok, list = pcall(function() return npc:GetHateList() end)
    if not ok or not list then return false end
    for ent in list.entries do
        local m = ent.ent
        if m and m.valid and m:IsClient() and m:GetHP() > 0 then return true end
    end
    return false
end

-- member damage within ground.hit_seconds: plainly reachable; nothing moves it or touches its hate
local function fought_recently(info, now)
    local g = cfg.ground
    return info.last_hit_at and now - info.last_hit_at <= (g.hit_seconds or 3)
end

-- The leash: members on its hate list whose floor is off its spawn floor drop to 1 hate, never one within
-- ground.melee of it (or whose floor the engine cannot tell); with nobody kept, its hate list is wiped (it
-- re-aggros on whoever is down there)
local function leash(npc, info, home_floor)
    local g = cfg.ground
    local lowered, kept = 0, 0
    local x, y = npc:GetX(), npc:GetY()
    for ent in npc:GetHateList().entries do
        local m = ent.ent
        if m and m.valid and m:IsClient() then
            local dx, dy = m:GetX() - x, m:GetY() - y
            local f = floor_at(npc, m:GetX(), m:GetY(), m:GetZ())
            if math.sqrt(dx * dx + dy * dy) > (g.melee or 25) and f and math.abs(f - home_floor) > g.max_dz then
                npc:SetHate(m, 1)
                lowered = lowered + 1
            else
                kept = kept + 1
            end
        end
    end
    if kept == 0 then npc:WipeHateList() end
    exo.log("leashed", { kind = info.kind, lowered = lowered, wiped = (kept == 0) and "yes" or nil })
end

function exo.keep_grounded(id, info, now)
    local g = cfg.ground
    if not (g and g.max_dz) or not info.home or not is_elite_kind(info.kind) then return false end
    local npc = exo.mob(id)
    if not npc then return false end
    now = now or exo.now()
    if fought_recently(info, now) then info.stuck_since, info.unreach_since = nil, nil return false end
    local home = info.home
    -- Build 12 gate: nothing at all unless the elite is off its spawn point (more than ground.home_radius), has a
    -- living member on its hate list, and has gone ground.stuck_seconds with no member damage reaching it (it
    -- cannot reach, or be reached by, the one it wants). An idle elite at its spawn is never moved.
    local hx, hy = npc:GetX() - home[1], npc:GetY() - home[2]
    if hx * hx + hy * hy <= (g.home_radius or 10) ^ 2 then info.stuck_since, info.unreach_since = nil, nil return false end
    if not exo.has_living_hate(npc) then info.stuck_since, info.unreach_since = nil, nil return false end
    info.unreach_since = info.unreach_since or now
    if now - info.unreach_since < (g.stuck_seconds or 12) then return false end
    local home_floor = home_floor_of(npc, info)
    local floor = npc_floor(npc)
    if not home_floor or not floor then
        if not info.ground_invalid then
            info.ground_invalid = true
            exo.log("ground_invalid", { kind = info.kind, z = string.format("%.1f", npc:GetZ()),
                floor = floor and string.format("%.1f", floor) or "none", home_floor = home_floor and string.format("%.1f", home_floor) or "none" })
        end
        return false
    end
    if exo.unstick(npc, info, now, home_floor, floor) then return true end
    -- (holding a target within ground.near on another floor: the stuck rule's wait is running; it moves it onto
    -- the target)
    if info.stuck_since then
        local t = npc:GetTarget()
        if t and t.valid then
            local dx, dy = t:GetX() - npc:GetX(), t:GetY() - npc:GetY()
            if math.sqrt(dx * dx + dy * dy) <= (g.near or 60) then return false end
        end
    end
    if math.abs(floor - home_floor) <= g.max_dz then return false end
    if info.regrounded_at and now - info.regrounded_at < (g.cooldown or 10) then return false end
    local x, y = npc:GetX(), npc:GetY()
    for _, c in ipairs(exo.living_clients()) do
        local dx, dy = c:GetX() - x, c:GetY() - y
        local d = math.sqrt(dx * dx + dy * dy)
        if d <= (g.near or 60) then
            local cf = floor_at(npc, c:GetX(), c:GetY(), c:GetZ())
            -- (on the floor of a member near it, or a member whose floor is unknown: it followed the raid)
            if not cf or math.abs(cf - floor) <= g.max_dz then return false end
        end
    end
    local again = info.regrounded_at and now - info.regrounded_at <= (g.leash_seconds or 30)
    npc:GMMove(home[1], home[2], home[3], home[4])
    info.regrounded = (info.regrounded or 0) + 1
    info.regrounded_at = now
    info.unreach_since = now   -- (build 12: a fresh wait before anything moves it again)
    exo.log("regrounded", { kind = info.kind, z = string.format("%.1f", npc:GetZ()), floor = string.format("%.1f", floor),
        home_floor = string.format("%.1f", home_floor), times = info.regrounded })
    -- the leash (build 7): back up there again soon after a reground: it is chasing someone it cannot reach
    if again then leash(npc, info, home_floor) end
    return true
end

-- Stuck (build 7; live build 6 fights run 2: Vor on the west tower's upper level at z 20.5-21.4, straight above
-- the solo at z 3.8, hitting him for 8k through the floor for 300 s while nothing could reach him): an elite whose
-- floor is off its spawn floor, that has held a member as its target for ground.stuck_seconds (12) without taking
-- any member's damage, its floor more than ground.stuck_dz (3) off that member's floor, goes onto the member if
-- the member stands on its spawn floor, else back on its spawn point; logged `unstuck`, then the leash.
-- (build 10: every floor from the engine's ground query; any member damage resets the wait)
function exo.unstick(npc, info, now, home_floor, floor)
    local g = cfg.ground
    if not g.stuck_seconds then return false end
    local t = npc:GetTarget()
    local ok = t and t.valid and t:IsClient() and npc:IsEngaged()
    local tfloor = ok and floor_at(npc, t:GetX(), t:GetY(), t:GetZ())
    if not tfloor then ok = false end
    if ok and math.abs(floor - tfloor) <= (g.stuck_dz or 3) then ok = false end
    -- (only off its own spawn floor: one standing at home is where the fight belongs; members above it come down)
    if ok and math.abs(floor - home_floor) <= (g.stuck_dz or 3) then ok = false end
    if not ok then info.stuck_since = nil return false end
    -- (build 12: the wait already ran in keep_grounded's gate: unreachable since info.unreach_since)
    info.stuck_since = info.stuck_since or info.unreach_since or now
    if now - info.stuck_since < g.stuck_seconds then return false end
    local from_z = npc:GetZ()
    local to = "home"
    -- (build 13: never onto a member standing more than ground.max_plausible off the spawn spot's z: live b12
    -- try 3 had a member at z -24 under the gate bridge; that one is not followed, the elite goes home)
    if math.abs(tfloor - home_floor) <= g.max_dz and math.abs(t:GetZ() - info.home[3]) <= (g.max_plausible or 25) then
        npc:GMMove(t:GetX(), t:GetY(), t:GetZ(), npc:GetHeading())
        to = "target"
    else
        local h = info.home
        npc:GMMove(h[1], h[2], h[3], h[4])
    end
    info.stuck_since = nil
    info.regrounded_at = now
    info.unreach_since = now   -- (build 12: a fresh wait before anything moves it again)
    info.unstuck = (info.unstuck or 0) + 1
    exo.log("unstuck", { kind = info.kind, z = string.format("%.1f", from_z), target_z = string.format("%.1f", t:GetZ()),
        floor = string.format("%.1f", floor), target_floor = string.format("%.1f", tfloor), to = to, times = info.unstuck })
    leash(npc, info, home_floor)
    return true
end

-- Adds come to the raid (build 11 correction, cfg.adds): an add of bring_kinds with no living member within
-- reach for bring_seconds (x time scale), not fought in ground.hit_seconds, is moved to bring_dist from the
-- nearest living member on the side it stands, its hate kept (re-aggroed, nearest on top, if the engine dropped
-- its hate list). Logged add_brought.
function exo.bring_add(id, info, now)
    local a = cfg.adds
    if not (a and a.bring_kinds and a.bring_kinds[info.kind]) then return false end
    local npc = exo.mob(id)
    if not npc then return false end
    if fought_recently(info, now) then info.far_since = nil return false end
    local c, d = exo.nearest_living(npc)
    if not c or d <= (a.reach or 40) then info.far_since = nil return false end
    -- (build 13: never placed by a member more than ground.max_plausible off its own spawn z: one under the
    -- floor or up a wall is not followed)
    if info.home and math.abs(c:GetZ() - info.home[3]) > ((cfg.ground and cfg.ground.max_plausible) or 25) then
        if not info.bring_skipped then
            info.bring_skipped = true
            exo.log("add_bring_skipped", { kind = info.kind, member_z = string.format("%.1f", c:GetZ()) })
        end
        info.far_since = nil
        return false
    end
    info.far_since = info.far_since or now
    if now - info.far_since < (a.bring_seconds or 12) * exo.time_scale() then return false end
    local k = (a.bring_dist or 15) / d
    local x, y = c:GetX() + (npc:GetX() - c:GetX()) * k, c:GetY() + (npc:GetY() - c:GetY()) * k
    local h = npc:GetHeading()
    -- (build 12) on the floor there nearest under the member's height, + its own model offset; no valid floor
    -- there: onto the member's own spot
    local f = exo.floor_at(npc, x, y, c:GetZ())
    if f then
        local size = npc.GetSize and npc:GetSize() or 6
        if not size or size <= 0 then size = 6 end
        npc:GMMove(x, y, f + 0.2 * size * 3.125, h)
    else
        npc:GMMove(c:GetX(), c:GetY(), c:GetZ(), h)
    end
    if not npc:IsEngaged() then exo.aggro(npc, true) end
    info.far_since = nil
    info.brought = (info.brought or 0) + 1
    exo.log("add_brought", { kind = info.kind, tag = info.tag, from = string.format("%.0f", d), times = info.brought })
    return true
end

function exo.tick_adds()
    local now = exo.now()
    for id, info in pairs(R.mobs or {}) do
        if cfg.adds and cfg.adds.bring_kinds and cfg.adds.bring_kinds[info.kind] then exo.bring_add(id, info, now) end
    end
end

-- A fighter: a cfg.mobs kind that attacks (not a runner, not a prop)
local function is_fighter(kind)
    local m = cfg.mobs[kind]
    return m and m.melee ~= false
end

-- Perched (live 2026-12-15 probe and fights run: Vor stood on a solid block by herald post 1, x -375.8..-359.8,
-- y 98..112, top 10-12 over the yard, feet at 12.0; a fighter on the yard beside it had no line to him and its
-- melee failed silently; Iven was seen on a ~10-high object). Any fighter whose floor is more than ground.perch_dz
-- above the floor of the nearest living member on its hate list within ground.near, with no such member on its
-- own floor, for ground.perch_seconds, is put on that member's floor at his spot (or on its spawn point if he
-- stands more than ground.max_plausible off its spawn z). Damage is not asked at all, only where it and its
-- attackers stand: procs, DoTs and bolts landing on it cannot hold it up there. Logged
-- `regrounded ... why=perched`; a second move within ground.leash_seconds brings the leash.
function exo.unperch(id, info, now)
    local g = cfg.ground
    if not (g and g.perch_dz) or not info.home or not is_fighter(info.kind) then return false end
    local npc = exo.mob(id)
    if not npc then return false end
    now = now or exo.now()
    local floor = npc_floor(npc)
    if not floor then info.perch_since = nil return false end
    local ok, list = pcall(function() return npc:GetHateList() end)
    if not ok or not list then info.perch_since = nil return false end
    local x, y = npc:GetX(), npc:GetY()
    local best, best_d, best_f
    for ent in list.entries do
        local m = ent.ent
        if m and m.valid and m:IsClient() and m:GetHP() > 0 then
            local dx, dy = m:GetX() - x, m:GetY() - y
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= (g.near or 60) then
                local f = floor_at(npc, m:GetX(), m:GetY(), m:GetZ())
                -- (one on its floor, or one whose floor the engine cannot tell: not perched; live 12-16: below
                -- every hater, in the basement under the yard, is as unreachable as above them)
                if not f or math.abs(f - floor) <= g.perch_dz then info.perch_since = nil return false end
                if not best_d or d < best_d then best, best_d, best_f = m, d, f end
            end
        end
    end
    if not best then info.perch_since = nil return false end
    info.perch_since = info.perch_since or now
    if now - info.perch_since < (g.perch_seconds or 3) then return false end
    local home, to = info.home, "target"
    local from_z = npc:GetZ()
    -- (a tethered elite, ground.tether, is never put on a floor off its own: home instead; already there: nothing)
    local tt = g.tether and g.tether.kinds and g.tether.kinds[info.kind]
    local hf = tt and home_floor_of(npc, info)
    local off_home = tt and (not hf or math.abs(best_f - hf) > (g.tether.dz or 5))
    if off_home then
        local hx, hy = npc:GetX() - home[1], npc:GetY() - home[2]
        if hx * hx + hy * hy <= (g.home_radius or 10) ^ 2 and floor and hf and math.abs(floor - hf) <= (g.tether.dz or 5) then
            info.perch_since = nil
            return false
        end
    end
    if off_home or math.abs(best:GetZ() - home[3]) > (g.max_plausible or 25) then
        npc:GMMove(home[1], home[2], home[3], home[4])
        to = "home"
    else
        local size = npc.GetSize and npc:GetSize() or 6
        if not size or size <= 0 then size = 6 end
        npc:GMMove(best:GetX(), best:GetY(), best_f + 0.2 * size * 3.125, npc:GetHeading())
    end
    local again = info.regrounded_at and now - info.regrounded_at <= (g.leash_seconds or 30)
    info.perch_since = nil
    info.regrounded = (info.regrounded or 0) + 1
    info.regrounded_at = now
    info.unreach_since = now
    exo.log("regrounded", { kind = info.kind, z = string.format("%.1f", from_z), floor = string.format("%.1f", floor),
        target_floor = string.format("%.1f", best_f), why = "perched", to = to, times = info.regrounded })
    local home_floor = home_floor_of(npc, info)
    if again and home_floor then leash(npc, info, home_floor) end
    return true
end

-- Back home when its fight drops (live: Vor stayed where he had stopped): a placed fighter (not of
-- cfg.adds.bring_kinds, which go to the raid) with an empty hate list, more than ground.home_radius off its spawn
-- point for ground.return_seconds, is put back on it (GMMove), wherever it stopped. Logged `returned_home`.
function exo.return_home(id, info, now)
    local g = cfg.ground
    if not (g and g.return_seconds) or not info.home or not is_fighter(info.kind) then return false end
    if cfg.adds and cfg.adds.bring_kinds and cfg.adds.bring_kinds[info.kind] then return false end
    local npc = exo.mob(id)
    if not npc then return false end
    now = now or exo.now()
    local home = info.home
    local hx, hy = npc:GetX() - home[1], npc:GetY() - home[2]
    if npc:IsEngaged() or hx * hx + hy * hy <= (g.home_radius or 10) ^ 2 then info.away_since = nil return false end
    info.away_since = info.away_since or now
    if now - info.away_since < g.return_seconds then return false end
    local from = math.sqrt(hx * hx + hy * hy)
    npc:GMMove(home[1], home[2], home[3], home[4])
    info.away_since = nil
    exo.log("returned_home", { kind = info.kind, from = string.format("%.0f", from) })
    return true
end

-- The yard tether (live 12-16: Vor, engaged, followed his top-hate target off his yard: 200 s in the basement under
-- the thin yard floor east of x -234 at feet -28 with the raid straight above him, then on the upper walk at z 51-55
-- until ~950; no rule fired, a member in melee kept the stuck rule off). An elite of ground.tether.kinds fights on
-- its own floor near its spot: its floor more than tether.dz off its spawn floor (above or below), or (radius > 0)
-- farther than that radius from its spot, for tether.seconds, and it is put back on its spot (GMMove: hate list and
-- HP kept). No dependence on damage. Logged `tethered kind= from= floor= why=floor|range times=`; a second tether
-- within ground.leash_seconds brings the leash (members off its spawn floor, not in melee, drop to 1 hate).
function exo.tether(id, info, now)
    local g = cfg.ground
    local t = g and g.tether
    local radius = t and t.kinds and t.kinds[info.kind]
    if not radius or not info.home then return false end
    local npc = exo.mob(id)
    if not npc then return false end
    now = now or exo.now()
    local home = info.home
    local hx, hy = npc:GetX() - home[1], npc:GetY() - home[2]
    local d = math.sqrt(hx * hx + hy * hy)
    local hf, f = home_floor_of(npc, info), npc_floor(npc)
    local why
    if hf and f and math.abs(f - hf) > (t.dz or 5) then why = "floor"
    elseif radius > 0 and d > radius then why = "range" end
    if not why then info.tether_since = nil return false end
    info.tether_since = info.tether_since or now
    if now - info.tether_since < (t.seconds or 3) then return false end
    local again = info.tethered_at and now - info.tethered_at <= (g.leash_seconds or 30)
    npc:GMMove(home[1], home[2], home[3], home[4])
    info.tether_since = nil
    info.tethered_at = now
    info.tethered = (info.tethered or 0) + 1
    info.unreach_since, info.perch_since, info.away_since = now, nil, nil
    exo.log("tethered", { kind = info.kind, from = string.format("%.0f", d), floor = f and string.format("%.1f", f) or "none",
        home_floor = hf and string.format("%.1f", hf) or "none", why = why, times = info.tethered })
    if again and hf then leash(npc, info, hf) end
    return true
end

function exo.tick_grounding()
    local now = exo.now()
    for id, info in pairs(R.mobs or {}) do
        if info.home and not exo.tether(id, info, now) and not exo.unperch(id, info, now) then
            if is_elite_kind(info.kind) then exo.keep_grounded(id, info, now) end
            exo.return_home(id, info, now)
        end
    end
end

-- name: "spawn" | "death_complete" | "damage_taken" | "combat" | "say"
function exo.npc_event(name, e)
    if name == "death_complete" and not (R and not R.over and exo.in_event()) then
        eq.debug("exodus: death_complete dropped: R=" .. tostring(R ~= nil) .. " over=" .. tostring(R and R.over) .. " in_event=" .. tostring(exo.in_event()))
    end
    if not R or R.over or not exo.in_event() then return 0 end
    return guarded("npc." .. name, on_npc_event, name, e) or 0
end

local function on_say(client, message)
    local raw = (message or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local msg = raw:lower()
    if not msg:find("^exo") then return end
    if msg:find("^exo gm stats") and exo.is_gm(client) and not R then gm_stats(client); return end
    if (msg == "exo gm help" or msg == "exo gm") and exo.is_gm(client) and not R then
        for _, l in ipairs(text.GM_HELP) do exo.msg(client, 15, l) end
        return
    end
    if not R then exo.load() end
    if not R then
        if exo.is_gm(client) then exo.msg(client, 13, "No Exodus run in this instance.") end
        return
    end
    local words = {}
    for w in msg:gmatch("%S+") do words[#words + 1] = w end
    local cmd = words[2]
    if cmd == "status" or cmd == nil then
        status(client)
    elseif cmd == "seal" then
        seal(client)
    elseif cmd == "retire" then
        retire_cmd(client, words[3] == "confirm")
    elseif cmd == "gm" then
        gm_cmd(client, words)
    elseif is_live() then
        local m = R.roster[client:CharacterID()]
        if not m or m.status ~= "active" then return end
        if not stages.on_say(exo, R, client, raw) then
            exo.msg(client, 15, "Nothing happens. " .. exo.link("exo status", "status"))
        end
    end
end

local function on_enter_zone(client)
    if not R then exo.load() end
    if not R then return end
    pay.claim(exo, client)
    local id = client:CharacterID()
    local m = R.roster[id]
    if not m then return end
    m.seen = true
    guarded("marks", director.fade_stale_marks, exo, R, client)   -- (left mid-mark: the icon goes)
    if R.over then
        exo.msg(client, 15, "This escape is over: " .. tostring(R.result) .. ".")
        return
    end
    if m.status == "retired" then
        exo.msg(client, 13, "Your escape has ended. You may leave the castle.")
        return
    end
    if m.escaped then
        exo.msg(client, 15, "You are already out of the castle; your share is settled when the escape ends.")
        return
    end
    -- (the window may have closed while the zone was down: the sweep has not caught it yet)
    if m.status == "linkdead" and R.stage ~= "exit" and exo.now() - (m.dc_at or exo.now()) >= cfg.disconnect_seconds then
        retire(id, "did not return in time")
        exo.save()
        exo.msg(client, 13, "You were gone too long: your escape has ended. You may leave the castle.")
        return
    end
    if m.status == "linkdead" then
        m.status, m.dc_at = "active", nil
        exo.log("back", { who = m.name })
        exo.tell_all(15, m.name .. " is back in the castle.")
        check_leader()   -- the launch's leader takes the lead back
        exo.save()
    end
    if is_live() then
        -- rejoining a running escape: at the last rally pad, not where the hub drops arrivals
        local s = rally_spot(true)
        if not exo.near(client, s) then move_to_rally(client, s) end
        exo.msg(client, 15, "You rejoin the escape. " .. exo.link("exo status", "status"))
    else
        exo.msg(client, 15, string.format("Exodus (%s): %s leads. The clock starts when the seal is broken. %s",
            difficulty_name(), (R.roster[R.leader_id] or {}).name or "your leader", exo.link("exo status", "status")))
    end
end

-- Zone lines and gates are shut for members still escaping; moves inside the castle (rescues, rally
-- returns) and respawns after a real death always pass
local function on_zone(client, e)
    if R.over or e.zone_id == cfg.zone.zone_id then return 0 end
    local m = R.roster[client:CharacterID()]
    if not m or m.status ~= "active" or m.escaped or not is_alive(client) then return 0 end
    exo.msg(client, 13, "The castle holds you: there is no way out until the escape ends. To give up, "
        .. exo.link("exo retire", "withdraw") .. " and you will be taken back to The Void.")
    return -1
end

local function on_click_door(e)
    if R.over or R.checkpoints.lock or e.door:GetDoorID() ~= cfg.spots.lock_door then return 0 end
    exo.msg(e.self, 13, "The lock holds fast: the oath in Venril's chamber is still unanswered.")
    return 1
end

-- name: "say" | "death" | "death_complete" | "damage_taken" | "zone" | "click_door" | "enter_zone" | "disconnect"
function exo.player_event(name, e)
    if not exo.in_event() then return 0 end
    local client = e.self
    if name == "say" then
        guarded("say", on_say, client, e.message)
        return 0
    elseif name == "enter_zone" then
        guarded("enter_zone", on_enter_zone, client)
        return 0
    end
    if not R then return 0 end
    if name == "death" then
        return guarded("death", on_death, client) or 0
    elseif name == "death_complete" then
        guarded("death_complete", on_death_complete, client)
    elseif name == "damage_taken" then
        if not is_live() then return 0 end
        local out = guarded("damage", scale.on_player_damage, exo, R, client, e) or 0
        -- (a rune can swallow the engine's number: the replacement is what struck them)
        if (e.damage or 0) > 0 or out > 0 then R.hit_at[client:CharacterID()] = exo.now() end
        return out
    elseif name == "zone" then
        return guarded("zone", on_zone, client, e) or 0
    elseif name == "click_door" then
        return guarded("click_door", on_click_door, e) or 0
    elseif name == "disconnect" then
        if not R.over then
            set_linkdead(client:CharacterID(), "disconnected")
            exo.save()
        end
    end
    return 0
end

return exo
