-- ============================================================================
-- MOCK EQEMU WORLD (test/mock_eq.lua) for offline Exodus runs.   local W = require("mock_eq")
--
-- A strict stand-in for the zone process: the `eq` table, entity list, clients, NPCs, doors, raids,
-- groups, hate lists, data buckets, quest timers and script loading. It runs the real quest scripts and
-- lua_modules unmodified.
--
-- Strictness (the point of the file):
--   * Every method/field lookup on a mock object or on `eq` that the mock does not define raises an error
--     naming it, and says whether the real engine has such a binding (it greps the engine source).
--   * Every defined method mirrors a real luabind `.def(...)` (see test/README.md for file:line) and its
--     overloads: argument count and types are checked the way luabind matches them (a number is not a
--     string, nil is not a Mob, a Mob is not a Client, ...).
--   * Objects carry their static luabind type: eq.spawn2 and GetMobID return a Mob (CastToNPC/CastToClient
--     needed for NPC/Client methods), raid:GetMember a Client, group:GetMember a Mob.
--   * Objects of entities that died, depopped or left the zone report .valid == false and error on use.
--     A failed lookup returns an invalid stub (.valid == false) that errors on any method call.
--   * Client:Message / Say / Shout / Emote / world_wide_message / zone_emote text is printf-formatted by
--     the engine: a '%' not part of '%%' is an error ("printf hazard"). Marquee text is NOT formatted
--     (strcpy in Client::SendMarqueeMessage), so there a '%%' is the error: it would show literally.
--
-- Time: W.time (integer seconds; os.time() returns it). W.advance(n) steps one second at a time: moves
-- NPCs, expires stuns, fires due quest timers (eq.set_timer timers repeat until stopped, as in the engine).
-- ============================================================================

local W = {}

local unpack = unpack or table.unpack
local EXO_ROOT = rawget(_G, "EXO") or "."
-- (the server's string.findi, used by the Herald of Events: case-insensitive find)
string.findi = string.findi or function(s, p) return s:lower():find(p:lower()) end
W.engine_src = EXO_ROOT .. "/../../../zone/"        -- engine bindings (for error messages and self-tests)
W.quest_root = EXO_ROOT .. "/quests"
W.npc_types = {}                                    -- [type id] = { name, hp, mindmg, maxdmg, level, speed }
W.default_hp = 100000
W.say_range = 200                                   -- NPCs within this hear W.say (see README: real = target)
W.verbose = false                                   -- print messages as they happen
W.calls, W.timer_cpu, W.timer_calls, W.timer_n = 0, 0, 0, 0   -- cost probe (see step_second)
-- Buff spells the mock knows (Mob::ApplySpellBuff does nothing for a spell without a buff duration,
-- spell_effects.cpp:11464-11476). From spells_new on the local server (2026-12-14):
--   22717 Beritoza's Pollen Doom Effect Slow: effectid1 3 (SE_MovementSpeed) -40, resisttype 0, buffduration 5
-- The mark icons (cfg.marks): detrimental, resisttype 0, no cast text, effect 254 (blank) or 10 (CHA +0):
--   5386 Omen-Bard-PH (icon 148), 5413 Shroud of Erana Parry (icon 55), 24193 / 24194 Banish Dreams (icon 32),
--   42072 NOT USED (icon 5)
W.buff_spells = {
    [22717] = { name = "Beritoza's Pollen Doom Effect Slow", snare = 40, duration = 5 },
    [5386]  = { name = "Omen-Bard-PH", duration = 3 },
    [5413]  = { name = "Shroud of Erana Parry", duration = 140 },
    [24193] = { name = "Banish Dreams", duration = 1 },
    [24194] = { name = "Banish Dreams", duration = 1 },
    [42072] = { name = "NOT USED", duration = 1 },
}

local real_os_time = os.time
os.time = function(t) if t then return real_os_time(t) end return W.time end

-- ---------------------------------------------------------------------------- small helpers
local function fail(msg, level) error("mock_eq: " .. msg, (level or 1) + 1) end

local function trunc(n) if n >= 0 then return math.floor(n) end return -math.floor(-n) end

-- Return value of a quest event as the engine reads it: lua_isnumber (numbers and numeric strings), else 0
local function event_int(r)
    local n = (type(r) == "number" or type(r) == "string") and tonumber(r) or nil
    return n and trunc(n) or 0
end

local function printf_text(s, where)
    if type(s) ~= "string" then fail(where .. ": text is " .. type(s), 3) end
    if s:gsub("%%%%", ""):find("%%") then fail("printf hazard in " .. where .. ": " .. s, 3) end
    return (s:gsub("%%%%", "%%"))
end

local function dist3(a, b) local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z return math.sqrt(dx * dx + dy * dy + dz * dz) end

-- ---------------------------------------------------------------------------- engine source lookup
-- Which binding files a kind's methods come from (inheritance as in the luabind class_ declarations)
local KIND_FILES = {
    entity = { "lua_entity.cpp" },
    mob = { "lua_mob.cpp", "lua_entity.cpp" },
    client = { "lua_client.cpp", "lua_mob.cpp", "lua_entity.cpp" },
    npc = { "lua_npc.cpp", "lua_mob.cpp", "lua_entity.cpp" },
    door = { "lua_door.cpp", "lua_entity.cpp" },
    entity_list = { "lua_entity_list.cpp" }, raid = { "lua_raid.cpp" }, group = { "lua_group.cpp" },
    eq = { "lua_general.cpp" },
}
local src_cache = {}
local function src_lines(file)
    if src_cache[file] == nil then
        local f = io.open(W.engine_src .. file, "r")
        local lines = false
        if f then lines = {} for l in f:lines() do lines[#lines + 1] = l end f:close() end
        src_cache[file] = lines
    end
    return src_cache[file]
end

-- "lua_mob.cpp:3810" if the engine binds `name` for this kind, false if it does not, nil if no source
function W.real_binding(kind, name)
    local any = false
    for _, file in ipairs(KIND_FILES[kind] or {}) do
        local lines = src_lines(file)
        if lines then
            any = true
            local needle = 'def("' .. name .. '"'
            for i, l in ipairs(lines) do
                if l:find(needle, 1, true) then return file .. ":" .. i end
            end
        end
    end
    if any then return false end
    return nil
end

-- ---------------------------------------------------------------------------- method registry
-- M[kind][name] = { sigs = { "n,s", ... } or nil, fn = function(ent, ...) }. Inheritance via PARENT.
local M = { entity = {}, mob = {}, client = {}, npc = {}, door = {}, entity_list = {}, raid = {}, group = {}, eq = {} }
local PARENT = { mob = "entity", client = "mob", npc = "mob", door = "entity" }

local function def(kind, name, sigs, fn) M[kind][name] = { sigs = sigs, fn = fn } end

local function find_method(kind, name)
    local k = kind
    while k do
        local m = M[k][name]
        if m then return m end
        k = PARENT[k]
    end
end

-- The static type a view kind satisfies for an argument letter (luabind: derived -> base only)
local ARG_OK = {
    m = { mob = true, client = true, npc = true },
    c = { client = true },
    N = { npc = true },
    D = { door = true },
}

local VIEW = setmetatable({}, { __mode = "k" })     -- view -> { ent = , kind = , session = }

local function arg_matches(letter, v)
    local t = type(v)
    if letter == "any" then return true end
    if letter == "n" then return t == "number" end
    if letter == "s" then return t == "string" end
    if letter == "S" then return t == "string" or t == "nil" end
    if letter == "b" then return t == "boolean" end
    local ok = ARG_OK[letter]
    if ok then local r = VIEW[v] return r ~= nil and ok[r.kind] == true end
    return false
end

local function describe(v)
    local r = VIEW[v]
    if r then return r.kind .. (r.ent and "" or "(invalid)") end
    return type(v)
end

local function check_sigs(where, sigs, args, n)
    if not sigs then return end
    for _, sig in ipairs(sigs) do
        local letters = {}
        if sig ~= "" then for l in sig:gmatch("[^,]+") do letters[#letters + 1] = l end end
        if #letters == n then
            local ok = true
            for i = 1, n do if not arg_matches(letters[i], args[i]) then ok = false break end end
            if ok then return end
        end
    end
    local got = {}
    for i = 1, n do got[i] = describe(args[i]) end
    local want = {}
    for i, s in ipairs(sigs) do want[i] = "(" .. s .. ")" end
    fail(string.format("no matching overload: %s(%s); real overloads %s  [n=number s=string S=string/nil b=bool m=Mob c=Client N=NPC]",
        where, table.concat(got, ", "), table.concat(want, " ")), 4)
end

-- ---------------------------------------------------------------------------- world state
local ents, chars, doors_by_id, timers, raids, groups, instances, scripts, npc_script_of, npc_script_explicit
local next_entity_id, timer_seq, owner_stack, deferred_depop
local player_env, player_searched

-- Is this entity's view live? (session nil = a test handle that follows the entity)
local function live(r)
    local e = r.ent
    return e ~= nil and e.alive and (r.session == nil or r.session == e.session)
end

-- ---------------------------------------------------------------------------- views (luabind objects)
local VIEW_MT = {}
local view_cache = setmetatable({}, { __mode = "k" })   -- ent -> { [kind .. session] = view }

-- Test-only fields readable/writable on client/NPC views (not engine API; documented in README)
local TEST_FIELDS = { log = true, zoned_to = true, speed = true, rooted = true, mezzed = true, in_zone = true,
                      rune = true, spell_rune = true, buffs = true, mana = true, endur = true }

local function method_wrapper(kind, name, m)
    return function(self, ...)
        local r = VIEW[self]
        if not r then fail(kind .. ":" .. name .. " called with '.' instead of ':' (or on a non-object)", 2) end
        if not r.ent then fail(kind .. ":" .. name .. " called on an invalid " .. kind .. " object (check .valid first)", 2) end
        if not live(r) then
            fail(kind .. ":" .. name .. " called on a stale " .. kind .. " (" .. tostring(r.ent.name) ..
                " died, depopped or left the zone; look it up again each tick)", 2)
        end
        local n = select("#", ...)
        check_sigs(kind .. ":" .. name, m.sigs, { ... }, n)
        W.calls = W.calls + 1
        if W.call_names then W.call_names[name] = (W.call_names[name] or 0) + 1 end
        return m.fn(r.ent, ...)
    end
end

local wrappers = {}
for kind in pairs(M) do
    wrappers[kind] = {}
    VIEW_MT[kind] = {
        __index = function(v, key)
            local r = VIEW[v]
            if key == "valid" then return live(r) end
            if key == "null" then return not live(r) end
            local m = find_method(kind, key)
            if m then
                local w = wrappers[kind][key]
                if not w or w.m ~= m then w = { m = m, f = method_wrapper(kind, key, m) } wrappers[kind][key] = w end
                return w.f
            end
            if TEST_FIELDS[key] and r.ent then return r.ent[key] end
            local real = W.real_binding(kind, key)
            if real then
                fail(string.format("%s:%s exists in the engine (%s) but the mock does not implement it: add W.allow(%q, %q, fn)",
                    kind, key, real, kind, key), 2)
            end
            for _, other in ipairs({ "client", "npc", "mob", "door" }) do
                local elsewhere = other ~= kind and W.real_binding(other, key)
                if elsewhere then
                    fail(string.format("%s has no method '%s': the engine binds it on %s (%s); cast first (static luabind type matters)",
                        kind, tostring(key), other, elsewhere), 2)
                end
            end
            fail(string.format("%s has no method or field '%s'%s", kind, tostring(key),
                real == false and " (and the engine has no such binding either)" or ""), 2)
        end,
        __newindex = function(v, key, val)
            local r = VIEW[v]
            if TEST_FIELDS[key] and r.ent then r.ent[key] = val return end
            fail("cannot set field '" .. tostring(key) .. "' on a " .. kind .. " object", 2)
        end,
        __tostring = function(v)
            local r = VIEW[v]
            return kind .. "<" .. (r.ent and tostring(r.ent.name) .. "#" .. tostring(r.ent.id) or "invalid") .. ">"
        end,
    }
end

-- A script-facing object of `kind` for ent (session-bound: goes stale when the entity leaves)
local function as(ent, kind, follow)
    if not ent then return W.invalid(kind) end
    local key = kind .. (follow and "*" or tostring(ent.session))
    local c = view_cache[ent]
    if not c then c = {} view_cache[ent] = c end
    if not c[key] then
        local v = setmetatable({}, VIEW_MT[kind])
        VIEW[v] = { ent = ent, kind = kind, session = (not follow) and ent.session or nil }
        c[key] = v
    end
    return c[key]
end
W.as = as

local invalid_stubs = {}
function W.invalid(kind)
    if not invalid_stubs[kind] then
        local v = setmetatable({}, VIEW_MT[kind])
        VIEW[v] = { ent = nil, kind = kind }
        invalid_stubs[kind] = v
    end
    return invalid_stubs[kind]
end

-- Internal state table behind a view (for scenario assertions)
function W.state(v)
    local r = VIEW[v]
    if not r then fail("W.state: not a mock object", 2) end
    return r.ent
end

local function ent_of(v) local r = VIEW[v] return r and live(r) and r.ent or nil end
local function mob_kind(e) return e.etype end      -- "client" | "npc"

-- Read-only strict record (hate entries, spell stubs)
local function record(kind, fields)
    return setmetatable({}, {
        __index = function(_, k)
            if fields[k] ~= nil then return fields[k] end
            fail(kind .. " has no field '" .. tostring(k) .. "'", 2)
        end,
        __newindex = function(_, k) fail("cannot set '" .. tostring(k) .. "' on a " .. kind, 2) end,
    })
end

-- A luabind iterator list: only `.entries` (a fresh iterator each access), like Lua_*_List
local function list_of(kind, items)
    return setmetatable({}, {
        __index = function(_, k)
            if k == "entries" then
                local i = 0
                return function() i = i + 1 return items[i] end
            end
            fail(kind .. " has no field '" .. tostring(k) .. "' (iterate with `for x in list.entries do`)", 2)
        end,
        __newindex = function() fail("cannot set fields on a " .. kind, 2) end,
    })
end

-- ---------------------------------------------------------------------------- messages
local function log_msg(ce, kind, color, text, from)
    local m = { t = W.time, kind = kind, color = color, text = text, from = from,
                to = ce and ce.name or nil, char_id = ce and ce.char_id or nil }
    if ce then ce.log[#ce.log + 1] = m end
    W.messages[#W.messages + 1] = m
    if W.verbose then print(string.format("  [%s%s] %s", kind, ce and (" > " .. ce.name) or "", text)) end
end

local function clients_in_zone()
    local list = {}
    for _, e in ipairs(W.entities()) do if e.etype == "client" then list[#list + 1] = e end end
    return list
end

local function npc_speech(e, kind, text, range)
    for _, c in ipairs(clients_in_zone()) do
        if not range or dist3(c, e) <= range then log_msg(c, kind, 0, text, e.name) end
    end
    W.speech[#W.speech + 1] = { t = W.time, kind = kind, from = e.name, text = text }
end

-- ---------------------------------------------------------------------------- scripts and events
local function new_env() return setmetatable({}, { __index = _G }) end

local function load_script(path)
    if scripts[path] then return scripts[path] end
    local f, err = loadfile(path)
    if not f then fail("cannot load script " .. path .. ": " .. tostring(err), 3) end
    local env = new_env()
    setfenv(f, env)
    f()
    scripts[path] = env
    return env
end

local function file_exists(p) local f = io.open(p, "r") if f then f:close() return true end return false end

function W.load_npc_script(path, type_id)
    local env = load_script(path)
    if type_id then npc_script_explicit[type_id] = env end
    return env
end

function W.load_player_script(path)
    player_env = load_script(path)
    player_searched = "explicit"
    return player_env
end

local function script_for_type(type_id)
    if npc_script_explicit[type_id] then return npc_script_explicit[type_id] end
    if npc_script_of[type_id] == nil then
        local z = W.zone
        local candidates = {
            string.format("%s/%s/v%d/%d.lua", W.quest_root, z.short_name, z.version, type_id),
            string.format("%s/%s/%d.lua", W.quest_root, z.short_name, type_id),
            -- (VF: the hub is the Herald of Events, whose script lives with Seb siege)
            string.format("%s/../seb_siege/quests/%s/%d.lua", EXO_ROOT, z.short_name, type_id),
        }
        npc_script_of[type_id] = false
        for _, p in ipairs(candidates) do
            if file_exists(p) then npc_script_of[type_id] = load_script(p) break end
        end
    end
    return npc_script_of[type_id] or nil
end

local function get_player_env()
    if not player_searched then
        player_searched = true
        local z = W.zone
        for _, p in ipairs({ string.format("%s/%s/v%d/player.lua", W.quest_root, z.short_name, z.version),
                             string.format("%s/%s/player.lua", W.quest_root, z.short_name) }) do
            if file_exists(p) then player_env = load_script(p) break end
        end
    end
    return player_env
end

local function traceback(err)
    if type(err) == "string" and err:find("stack traceback", 1, true) then return err end
    return debug.traceback(tostring(err), 2)
end

-- Runs env[fname](e) with `owner` as the current script owner (eq.set_timer, eq.depop). Returns the raw
-- return value and whether the handler exists.
local function run_event(env, owner, fname, e)
    if not env then return nil, false end
    local f = rawget(env, fname)
    if type(f) ~= "function" then return nil, false end
    owner_stack[#owner_stack + 1] = owner
    local ok, r = xpcall(function() return f(e) end, traceback)
    owner_stack[#owner_stack] = nil
    if owner and deferred_depop[owner] and not W._owner_in_stack(owner) then   -- eq.depop(): after the event
        deferred_depop[owner] = nil
        W._remove(owner)
    end
    if not ok then error(r, 0) end
    return r, true
end

function W._owner_in_stack(o) for _, x in ipairs(owner_stack) do if x == o then return true end end return false end

local function fire_npc(e, fname, ev)
    if e.script_stale then e.script, e.script_stale = script_for_type(e.type_id), nil end   -- after W.reload_quests
    ev.self = as(e, "npc")
    return run_event(e.script, e, fname, ev)
end

local function fire_player(c, fname, ev)
    ev.self = as(c, "client")
    return run_event(get_player_env(), c, fname, ev)
end

local function current_owner() return owner_stack[#owner_stack] end

-- ---------------------------------------------------------------------------- entities
-- (sorted once per change of the entity set; callers get a copy)
local entity_cache = nil
function W.entities()
    if not entity_cache then
        entity_cache = {}
        for _, e in pairs(ents) do entity_cache[#entity_cache + 1] = e end
        table.sort(entity_cache, function(a, b) return a.id < b.id end)
    end
    local list = {}
    for i, e in ipairs(entity_cache) do list[i] = e end
    return list
end

local function alloc_id() next_entity_id = next_entity_id + 1 return next_entity_id end

local function hate_index(npc, other)
    for i, h in ipairs(npc.hate) do if h.ent == other then return i end end
end

local function combat_event(npc, other, joined)
    if npc.alive then fire_npc(npc, "event_combat", { other = other and as(other, "mob") or W.invalid("mob"), joined = joined }) end
end

local function remove_hate(npc, other)
    local i = hate_index(npc, other)
    if not i then return end
    table.remove(npc.hate, i)
    if #npc.hate == 0 then combat_event(npc, nil, false) end
end

local function add_hate(npc, other, hate, damage)
    if npc.etype ~= "npc" or not other or other == npc or not other.alive then return end
    local i = hate_index(npc, other)
    if i then
        local h = npc.hate[i]
        h.hate = h.hate + (hate or 0)
        h.damage = h.damage + (damage or 0)
        return
    end
    local was = #npc.hate > 0
    npc.hate[#npc.hate + 1] = { ent = other, hate = hate or 0, damage = damage or 0 }
    if not was then combat_event(npc, other, true) end
end

-- Takes an entity out of the zone: hate lists, timers (NPCs), lookups. Views go stale.
function W._remove(e)
    if not e.alive then return end
    e.alive = false
    ents[e.id] = nil
    entity_cache = nil
    if e.etype == "door" then doors_by_id[e.door_id] = nil end
    for _, o in pairs(ents) do if o.etype == "npc" then remove_hate(o, e) end end
    if e.etype == "npc" then
        e.hate = {}
        for k, t in pairs(timers) do if t.owner == e then timers[k] = nil end end
    else
        for k, t in pairs(timers) do if t.owner == e then timers[k] = nil end end
        e.in_zone = false
    end
end

local function place(e)
    e.id = alloc_id()
    e.session = (e.session or 0) + 1
    e.alive = true
    ents[e.id] = e
    entity_cache = nil
end

-- ---------------------------------------------------------------------------- clients
-- W.client{ name, char_id, account_id, admin, gm, hp, max_hp, x, y, z, h, level, class } (not in zone yet)
function W.client(o)
    o = o or {}
    local cid = o.char_id or (#W.all_clients + 1)
    if chars[cid] then fail("W.client: char_id " .. cid .. " already exists", 2) end
    local e = {
        etype = "client", char_id = cid, account_id = o.account_id or cid + 1000,
        name = o.name or ("Char" .. cid), admin = o.admin or 0, gm = o.gm or false,
        max_hp = o.max_hp or o.hp or 50000, x = o.x or 0, y = o.y or 0, z = o.z or 0, h = o.h or 0,
        level = o.level or 70, class = o.class or 1, race = o.race or 1,
        currency = {}, titles = {}, items = {}, vars = {}, log = {}, alive = false, in_zone = false,
        dead = false, linkdead = false, owner_id = 0, buffs = {}, rune = o.rune or 0, spell_rune = o.spell_rune or 0,
        max_mana = o.max_mana or 10000, max_endur = o.max_endur or 5000,
    }
    e.hp = o.hp or e.max_hp
    e.mana, e.endur = o.mana or e.max_mana, o.endur or e.max_endur
    chars[cid] = e
    W.all_clients[#W.all_clients + 1] = e
    return as(e, "client", true)
end

-- Puts a client in the zone without firing events (scenario setup)
-- (build 14) a client walks into an npc's proximity box: its event_enter (other = the client)
function W.enter_proximity(c, npc)
    local e, n = W.state(c), W.state(npc)
    local p = n.proximity
    if not p then return false end
    if e.x < p[1] or e.x > p[2] or e.y < p[3] or e.y > p[4] then return false end
    fire_npc(n, "event_enter", { other = as(e, "client") })
    return true
end

-- (build 14) logged out entirely (no cross-zone message reaches them); W.connect logs them back in
function W.log_out(c)
    local e = W.state(c)
    if e.alive then W.disconnect(c) end
    e.logged_out = true
end

function W.connect(c)
    local e = W.state(c)
    if e.alive then return c end
    place(e)
    e.in_zone, e.dead, e.linkdead, e.zoned_to, e.logged_out = true, false, false, nil, nil
    if e.hp <= 0 then e.hp = e.max_hp end
    return c
end

function W.add_client(o) return W.connect(W.client(o)) end

-- Adds the client to the zone and fires the player script's event_enter_zone
function W.enter_zone(c, x, y, z)
    local e = W.state(c)
    W.connect(c)
    if x then e.x, e.y, e.z = x, y, z end
    fire_player(e, "event_enter_zone", {})
    return c
end

-- Fires event_disconnect and removes the client from the zone
function W.disconnect(c)
    local e = W.state(c)
    if not e.alive then return end
    fire_player(e, "event_disconnect", {})
    W._remove(e)
end

function W.linkdead(c, on) W.state(c).linkdead = (on ~= false) end

function W.move(c, x, y, z) local e = W.state(c) e.x, e.y, e.z = x, y, z or e.z end

-- ---------------------------------------------------------------------------- NPCs
local function new_npc(type_id, x, y, z, h)
    local t = W.npc_types[type_id] or {}
    local name = t.name or ("npc_" .. type_id)
    local e = {
        etype = "npc", type_id = type_id, base_name = name, name = name,
        max_hp = t.hp or W.default_hp, min_dmg = t.mindmg or 100, max_dmg = t.maxdmg or 200,
        level = t.level or 70, class = t.class or 1, race = t.race or 1,
        x = x or 0, y = y or 0, z = z or 0, h = h or 0, speed = t.speed or 40,
        stats = {}, vars = {}, hate = {}, special = {}, owner_id = 0, stunned_until = 0,
        rooted = false, mezzed = false, invul = false, dest = nil, in_zone = true, buffs = {}, rune = 0, spell_rune = 0,
    }
    e.hp = e.max_hp
    place(e)
    e.script = script_for_type(type_id)
    return e
end

-- eq.spawn2 semantics, for scenarios: returns an NPC handle (follows the entity)
function W.spawn(type_id, x, y, z, h)
    local e = new_npc(type_id, x, y, z, h)
    fire_npc(e, "event_spawn", {})
    return as(e, "npc", true)
end

-- A pet owned by `owner` (client or NPC handle); attacks through W.hit credit the pet
function W.pet(owner, o)
    o = o or {}
    local e = new_npc(o.type_id or 999999, o.x, o.y, o.z, 0)
    e.owner_id = W.state(owner).id
    e.name = o.name or (W.state(owner).name .. "`s_pet")
    e.is_pet = true
    return as(e, "npc", true)
end

-- Live NPC handles by type id (spawn order)
function W.npcs(type_id)
    local out = {}
    for _, e in ipairs(W.entities()) do
        if e.etype == "npc" and (not type_id or e.type_id == type_id) then out[#out + 1] = as(e, "npc", true) end
    end
    return out
end

function W.mez(npc, on) W.state(npc).mezzed = (on ~= false) end

-- ---------------------------------------------------------------------------- doors
-- W.add_door{ door_id, name, x, y, z, h, open }
function W.add_door(o)
    local e = { etype = "door", door_id = o.door_id, name = o.name or ("DOOR" .. o.door_id), x = o.x or 0, y = o.y or 0,
                z = o.z or 0, h = o.h or 0, open = o.open or false, lockpick = 0, opentype = o.opentype or 0,
                keyitem = 0, opened_by = {} }
    place(e)
    doors_by_id[o.door_id] = e
    return as(e, "door", true)
end

function W.door(door_id) return doors_by_id[door_id] and as(doors_by_id[door_id], "door", true) or nil end

-- ---------------------------------------------------------------------------- damage and death
local function spell_obj(spell_id)
    local valid = spell_id ~= nil and spell_id > 0 and spell_id ~= 65535
    return record("spell", { valid = valid, null = not valid, ID = function() return spell_id end })
end

local function kill_npc(e, killer, damage, spell_id, skill)
    local ev = function()
        return { other = killer and as(killer, "mob") or W.invalid("mob"), killer_id = killer and killer.id or 0,
                 damage = damage or 0, skill_id = skill or 0, spell = spell_obj(spell_id),
                 killed_entity_id = e.id }
    end
    local r = fire_npc(e, "event_death", ev())
    if event_int(r) ~= 0 then
        if e.hp <= 0 then e.hp = 1 end
        return false
    end
    e.hp, e.dying = 0, true
    fire_npc(e, "event_death_complete", ev())
    W._remove(e)
    return true
end

local function kill_client(c, killer, damage, spell_id, skill)
    local ev = function()
        return { other = killer and as(killer, "mob") or W.invalid("mob"), killer_id = killer and killer.id or 0,
                 damage = damage or 0, skill = skill or 0, spell = spell_obj(spell_id), killed_entity_id = c.id }
    end
    local r = fire_player(c, "event_death", ev())
    if event_int(r) ~= 0 then
        if c.hp <= 0 then c.hp = 1 end
        return false
    end
    c.hp, c.dead = 0, true
    -- Client::Death: BuffFadeNonPersistDeath (attack.cpp:2138-2141, rule Spells:BuffsFadeOnDeath, true locally)
    c.buffs = {}
    for _, o in pairs(ents) do if o.etype == "npc" then remove_hate(o, c) end end
    fire_player(c, "event_death_complete", ev())
    -- The engine sends the dead character to their bind point: they leave this zone
    if c.alive then
        W._remove(c)
        c.zoned_to = { zone_id = "bind", reason = "death" }
    end
    return true
end

-- Mob::Damage -> CommonDamage (zone/attack.cpp:4364): invulnerability, hate, then only `damage > 0` (:4423)
-- goes on: runes (melee ReduceDamage :4506, a fully absorbed hit is DMG_RUNE -6; spell AffectMagicalDamage
-- :4514, fully absorbed = 0), event_damage_taken (:4578; > 0 replaces, < 0 zeroes), HP, death.
-- A miss (0) or an avoided hit (negative: block -1 .. dodge -4) never reaches the event.
local DMG_RUNE = -6
local function damage(victim, attacker, amount, spell_id, skill, avoidable, buffslot, buff_tic)
    if not victim.alive or victim.dying or victim.dead then return 0 end
    if victim.invul then return 0 end
    spell_id, skill = spell_id or 65535, skill or 0
    if victim.etype == "npc" and attacker and attacker.alive then add_hate(victim, attacker, amount, amount) end
    if amount <= 0 then return 0 end
    local valid_spell = spell_id > 0 and spell_id ~= 65535
    if valid_spell and (victim.spell_rune or 0) > 0 then
        local a = math.min(victim.spell_rune, amount)
        victim.spell_rune, amount = victim.spell_rune - a, amount - a
    elseif not valid_spell and (victim.rune or 0) > 0 then
        local a = math.min(victim.rune, amount)
        victim.rune, amount = victim.rune - a, amount - a
        if amount < 1 then amount = DMG_RUNE end
    end
    local before = victim.hp
    local ev = {
        other = attacker and as(attacker, "mob") or W.invalid("mob"), entity_id = attacker and attacker.id or 0,
        damage = amount, spell_id = spell_id, skill_id = skill, is_damage_shield = false,
        is_avoidable = avoidable ~= false, buff_slot = buffslot or -1, is_buff_tic = buff_tic or false,
        special_attack = 0,
    }
    local r
    if victim.etype == "npc" then r = fire_npc(victim, "event_damage_taken", ev) else r = fire_player(victim, "event_damage_taken", ev) end
    local o = event_int(r)
    if o > 0 then amount = o elseif o < 0 then amount = 0 end
    if amount <= 0 or not victim.alive then return 0 end
    W.hits[#W.hits + 1] = { t = W.time, victim = victim.name, char_id = victim.char_id, before = before,
        max = victim.max_hp, landed = amount, attacker = attacker and attacker.name, attacker_type = attacker and attacker.type_id,
        spell_id = spell_id, tic = buff_tic or false }
    victim.hp = victim.hp - amount
    -- Mob::HasDied (attack.cpp:6195): an NPC dies at HP <= 0; a client only at HP <= -(DelayDeath + 11)
    -- (client.h GetDelayDeath): between, it lies unconscious with no event_death (victim.delay_death, default 0)
    if victim.etype == "npc" and victim.hp <= 0 then
        kill_npc(victim, attacker, amount, spell_id, skill)
    elseif victim.etype ~= "npc" and victim.hp <= -((victim.delay_death or 0) + 11) then
        kill_client(victim, attacker, amount, spell_id, skill)
    end
    return amount
end

-- Scenario helpers: returns the damage that landed after the script's override
function W.hit(attacker, npc, amount, spell_id, skill)
    return damage(W.state(npc), attacker and W.state(attacker) or nil, amount, spell_id, skill, true)
end

function W.npc_hits(npc, client, amount, spell_id, skill)
    return damage(W.state(client), npc and W.state(npc) or nil, amount, spell_id, skill, true)
end

-- ---------------------------------------------------------------------------- player actions
function W.say(c, text, only_npc)
    local e = W.state(c)
    if not e.alive then fail("W.say: " .. e.name .. " is not in the zone", 2) end
    local r = fire_player(e, "event_say", { message = text, language = 0 })
    for _, n in ipairs(W.entities()) do
        if n.etype == "npc" and n.alive and (only_npc == nil and dist3(n, e) <= W.say_range or only_npc and W.state(only_npc) == n) then
            fire_npc(n, "event_say", { other = as(e, "client"), message = text, language = 0 })
        end
    end
    return r
end

-- Clicks the most recent saylink with this label (or text) that the client was shown
function W.click_link(c, label)
    for i = #W.links, 1, -1 do
        local l = W.links[i]
        if l.label == label or l.text == label then return W.say(c, l.text) end
    end
    fail("W.click_link: no saylink labelled '" .. tostring(label) .. "'", 2)
end

function W.click_door(c, door_id)
    local e, d = W.state(c), doors_by_id[door_id]
    if not d then fail("W.click_door: no door " .. tostring(door_id), 2) end
    local r = fire_player(e, "event_click_door", { door = as(d, "door") })
    if event_int(r) == 0 then d.open = not d.open end
    return r
end

-- Fires event_zone; a negative return cancels, else the client leaves for zone_id
function W.try_zone(c, zone_id, instance_id, instance_version)
    local e = W.state(c)
    local r = fire_player(e, "event_zone", {
        from_zone_id = W.zone.zone_id, from_instance_id = W.zone.instance_id, from_instance_version = W.zone.version,
        zone_id = zone_id, instance_id = instance_id or 0, instance_version = instance_version or 0,
    })
    if event_int(r) >= 0 then
        W._remove(e)
        e.zoned_to = { zone_id = zone_id, instance_id = instance_id or 0, via = "zoneline" }
    end
    return r
end

-- ---------------------------------------------------------------------------- raids and groups
local function make_party(store, kind, leader, members)
    local list, seen = {}, {}
    local function add(v) local e = W.state(v) if not seen[e] then seen[e] = true list[#list + 1] = e end end
    add(leader)
    for _, m in ipairs(members or {}) do add(m) end
    local p = { etype = kind, id = #store + 1, leader = list[1], members = list, alive = true, session = 1, name = kind }
    store[#store + 1] = p
    for _, e in ipairs(list) do e[kind] = p end
    return as(p, kind, true)
end

function W.make_raid(leader, members) return make_party(raids, "raid", leader, members) end
function W.make_group(leader, members) return make_party(groups, "group", leader, members) end

-- ---------------------------------------------------------------------------- data buckets
local function bucket_live(k)
    local b = W.buckets[k]
    if not b then return nil end
    if b.exp > 0 and b.exp < W.time then W.buckets[k] = nil return nil end
    return b
end
W.bucket = function(k) local b = bucket_live(k) return b and b.v or nil end

-- ---------------------------------------------------------------------------- time
-- One second: movement, stuns, then due timers (by due time, then the order they were set)
local function step_second()
    W.time = W.time + 1
    for _, e in ipairs(W.entities()) do
        if e.etype == "npc" and e.dest and not e.rooted and not e.mezzed and e.stunned_until <= W.time then
            local d = e.dest
            local dx, dy, dz = d.x - e.x, d.y - e.y, d.z - e.z
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            local step = e.speed * (d.walk and 0.5 or 1)
            if len <= step then
                e.x, e.y, e.z = d.x, d.y, d.z
                if d.h then e.h = d.h end
                e.dest = nil
            else
                e.x, e.y, e.z = e.x + dx / len * step, e.y + dy / len * step, e.z + dz / len * step
            end
        end
    end
    for _, e in ipairs(W.entities()) do
        for id, b in pairs(e.buffs or {}) do if b.expires <= W.time then e.buffs[id] = nil end end
    end
    local due = {}
    for _, t in pairs(timers) do if t.due <= W.time then due[#due + 1] = t end end
    table.sort(due, function(a, b) if a.due ~= b.due then return a.due < b.due end return a.seq < b.seq end)
    for _, t in ipairs(due) do
        if timers[t.key] == t and t.owner.alive then
            t.due = t.due + t.every
            -- cost probe: CPU seconds and engine calls (bindings + eq.*) inside npc timers (the controller tick)
            local c0, k0 = os.clock(), W.calls
            if t.owner.etype == "npc" then fire_npc(t.owner, "event_timer", { timer = t.name })
            else fire_player(t.owner, "event_timer", { timer = t.name }) end
            if t.owner.etype == "npc" then
                W.timer_cpu, W.timer_calls, W.timer_n = W.timer_cpu + os.clock() - c0, W.timer_calls + W.calls - k0, W.timer_n + 1
            end
        end
    end
end

function W.advance(seconds)
    for _ = 1, seconds or 1 do step_second() end
end

-- ---------------------------------------------------------------------------- zone identity
function W.set_zone(short_name, zone_id, version, instance_id)
    W.zone = { short_name = short_name, zone_id = zone_id, version = version or 0, instance_id = instance_id or 0,
               long_name = short_name }
    if W.zone.instance_id > 0 and not instances[W.zone.instance_id] then
        instances[W.zone.instance_id] = { zone = short_name, version = W.zone.version, expires = W.time + 7200, chars = {} }
    end
    npc_script_of = {}
    if player_searched ~= "explicit" then player_env, player_searched = nil, false end
end

-- ============================================================================ ENGINE API
-- ---------------------------------------------------------------------------- Entity (lua_entity.cpp)
-- Real engine: a dead npc's entity id is already 0 inside event_death_complete (seen on the local server 2026-12-14)
def("entity", "GetID", { "" }, function(e) if e.dying then return 0 end return e.id end)
def("entity", "IsClient", { "" }, function(e) return e.etype == "client" end)
def("entity", "IsNPC", { "" }, function(e) return e.etype == "npc" end)
def("entity", "IsMob", { "" }, function(e) return e.etype == "client" or e.etype == "npc" end)
def("entity", "IsCorpse", { "" }, function(e) return false end)    -- corpses are not modelled
def("entity", "IsDoor", { "" }, function(e) return e.etype == "door" end)
def("entity", "CastToClient", { "" }, function(e)
    if e.etype ~= "client" then fail("CastToClient on a " .. e.etype .. " (" .. e.name .. "): check IsClient() first", 3) end
    return as(e, "client")
end)
def("entity", "CastToNPC", { "" }, function(e)
    if e.etype ~= "npc" then fail("CastToNPC on a " .. e.etype .. " (" .. e.name .. "): check IsNPC() first", 3) end
    return as(e, "npc")
end)
def("entity", "CastToMob", { "" }, function(e)
    if e.etype == "door" then fail("CastToMob on a door", 3) end
    return as(e, "mob")
end)

-- ---------------------------------------------------------------------------- Mob (lua_mob.cpp)
-- Hate list
def("mob", "AddToHateList", { "m", "m,n", "m,n,n", "m,n,n,b", "m,n,n,b,b", "m,n,n,b,b,b" }, function(e, other, hate, dmg)
    add_hate(e, ent_of(other), hate or 0, dmg or 0)
end)
local function hate_live(e, filter)
    local out = {}
    for _, h in ipairs(e.hate or {}) do
        if h.ent.alive and (not filter or filter(h.ent)) then out[#out + 1] = h end
    end
    return out
end
local function hate_top(e, filter)
    local best
    for _, h in ipairs(hate_live(e, filter)) do if not best or h.hate > best.hate then best = h end end
    return best and best.ent
end
local function is_client(x) return x.etype == "client" end
def("mob", "GetHateTop", { "" }, function(e) return as(hate_top(e), "mob") end)
def("mob", "GetHateTopClient", { "" }, function(e) return as(hate_top(e, is_client), "client") end)
def("mob", "GetHateRandom", { "" }, function(e)
    local l = hate_live(e) return #l > 0 and as(l[math.random(#l)].ent, "mob") or W.invalid("mob")
end)
def("mob", "GetHateRandomClient", { "" }, function(e)
    local l = hate_live(e, is_client) return #l > 0 and as(l[math.random(#l)].ent, "client") or W.invalid("client")
end)
local function hate_entries(list)
    local out = {}
    for i, h in ipairs(list) do
        out[i] = record("HateEntry", { ent = as(h.ent, "mob"), hate = h.hate, damage = h.damage, frenzy = false, valid = true, null = false })
    end
    return list_of("HateList", out)
end
def("mob", "GetHateList", { "" }, function(e) return hate_entries(hate_live(e)) end)
def("mob", "GetHateListClients", { "", "n" }, function(e, range)
    return hate_entries(hate_live(e, function(x) return is_client(x) and (not range or range == 0 or dist3(e, x) <= range) end))
end)
def("mob", "GetHateListCount", { "" }, function(e) return #hate_live(e) end)
def("mob", "GetHateAmount", { "m", "m,b" }, function(e, other, is_dmg)
    local i = hate_index(e, ent_of(other)) if not i then return 0 end
    return is_dmg and e.hate[i].damage or e.hate[i].hate
end)
def("mob", "SetHate", { "m", "m,n", "m,n,n" }, function(e, other, hate, dmg)
    local o = ent_of(other) local i = hate_index(e, o)
    if not i then add_hate(e, o, hate or 0, dmg or 0) return end
    e.hate[i].hate = hate or 0
    if dmg then e.hate[i].damage = dmg end
end)
def("mob", "WipeHateList", { "" }, function(e)
    if e.hate and #e.hate > 0 then e.hate = {} combat_event(e, nil, false) end
end)
-- HP
def("mob", "GetHP", { "" }, function(e) return e.hp end)
def("mob", "GetMaxHP", { "" }, function(e) return e.max_hp end)
def("mob", "SetHP", { "n" }, function(e, hp) e.hp = hp >= e.max_hp and e.max_hp or trunc(hp) end)
def("mob", "GetHPRatio", { "" }, function(e) return e.max_hp == 0 and 0 or e.hp / e.max_hp * 100 end)
def("mob", "HealDamage", { "n", "n,m" }, function(e, amt) e.hp = math.min(e.max_hp, e.hp + amt) end)
-- Mob:Heal() is Mob::RestoreHealth (lua_mob.cpp:3946, mob.h:1482: SetMaxHP + HP update)
def("mob", "Heal", { "" }, function(e) e.hp = e.max_hp end)
def("mob", "GetMaxMana", { "" }, function(e) return e.max_mana or 0 end)
def("mob", "SetMana", { "n" }, function(e, v) e.mana = math.max(0, math.min(e.max_mana or 0, trunc(v))); return e.mana end)
def("client", "GetMaxEndurance", { "" }, function(e) return e.max_endur or 0 end)
def("client", "SetEndurance", { "n" }, function(e, v) e.endur = math.max(0, math.min(e.max_endur or 0, trunc(v))) end)
-- Position and movement
def("mob", "GetX", { "" }, function(e) return e.x end)
def("mob", "GetY", { "" }, function(e) return e.y end)
def("mob", "GetZ", { "" }, function(e) return e.z end)
def("mob", "GetHeading", { "" }, function(e) return e.h end)
def("mob", "SetHeading", { "n" }, function(e, h) e.h = h end)
def("mob", "GMMove", { "n,n,n", "n,n,n,n", "n,n,n,n,b" }, function(e, x, y, z, h)
    e.x, e.y, e.z = x, y, z
    if h then e.h = h end
    e.dest = nil
end)
def("mob", "RunTo", { "n,n,n" }, function(e, x, y, z) e.dest = { x = x, y = y, z = z } end)
def("mob", "WalkTo", { "n,n,n" }, function(e, x, y, z) e.dest = { x = x, y = y, z = z, walk = true } end)
def("mob", "StopNavigation", { "" }, function(e) e.dest = nil end)
def("mob", "SetRunning", { "b" }, function(e, on) e.running = on end)
def("mob", "IsMoving", { "" }, function(e) return e.dest ~= nil end)
def("mob", "CalculateDistance", { "n,n,n", "m" }, function(e, a, b, c)
    if type(a) == "number" then return dist3(e, { x = a, y = b, z = c }) end
    local o = ent_of(a)
    if not o then return 0 end
    return dist3(e, o)
end)
def("mob", "GetCloseMobList", { "", "n", "n,b" }, function(e, range)
    local out = {}
    for _, o in ipairs(W.entities()) do
        if o ~= e and o.etype ~= "door" and (not range or range == 0 or dist3(e, o) <= range) then out[#out + 1] = as(o, "mob") end
    end
    return list_of("MobList", out)
end)
def("mob", "FaceTarget", { "m" }, function(e) end)
-- Conditions
def("mob", "IsStunned", { "" }, function(e) return (e.stunned_until or 0) > W.time end)
def("mob", "Stun", { "n" }, function(e, ms) e.stunned_until = W.time + math.max(1, math.ceil(ms / 1000)) end)
def("mob", "UnStun", { "" }, function(e) e.stunned_until = 0 end)
def("mob", "IsMezzed", { "" }, function(e) return e.mezzed == true end)
def("mob", "IsRooted", { "" }, function(e)
    if e.rooted == true then return true end
    for id in pairs(e.buffs or {}) do if W.buff_spells[id] and W.buff_spells[id].root then return true end end
    return false
end)
def("mob", "SetPseudoRoot", { "b" }, function(e, on) e.rooted = on end)
def("mob", "IsEngaged", { "" }, function(e) return #hate_live(e) > 0 end)
def("mob", "IsPet", { "" }, function(e) return e.is_pet == true end)
def("mob", "GetOwnerID", { "" }, function(e) return e.owner_id or 0 end)
def("mob", "GetOwner", { "" }, function(e) return as(ents[e.owner_id or 0], "mob") end)
def("mob", "SetInvul", { "b" }, function(e, on) e.invul = on end)
def("mob", "GetInvul", { "" }, function(e) return e.invul == true end)
def("mob", "IsCasting", { "" }, function(e) return false end)
def("mob", "InterruptSpell", { "n", "" }, function(e) end)
-- Buffs: only W.buff_spells (all detrimental). Mob::ApplySpellBuff -> SpellOnTarget(spell, this, ..., duration)
-- (spell_effects.cpp:11464): the mock lands it whole (resist type none). Duration in ticks of 6 s; 0 = the spell's.
def("mob", "ApplySpellBuff", { "n", "n,n", "n,n,n" }, function(e, id, ticks)
    local sp = W.buff_spells[id]
    if not sp then fail("ApplySpellBuff: spell " .. tostring(id) .. " is not in W.buff_spells (add it with its DB row)", 3) end
    -- (duration <= -1: permanent until faded, spell_effects.cpp:11478)
    if ticks and ticks < 0 then ticks = 1e6 end
    ticks = (ticks and ticks > 0) and ticks or sp.duration
    e.buffs[id] = { ticks = ticks, expires = W.time + ticks * 6 }
    W.buff_log[#W.buff_log + 1] = { t = W.time, who = e.name, spell_id = id, ticks = ticks }
end)
def("mob", "FindBuff", { "n", "n,n" }, function(e, id) return e.buffs[id] ~= nil end)
def("mob", "BuffFadeAll", { "" }, function(e) e.buffs = {} end)
def("mob", "BuffFadeDetrimental", { "" }, function(e) e.buffs = {} end)
def("mob", "BuffFadeBySpellID", { "n" }, function(e, id) e.buffs[id] = nil end)
-- Cosmetic packets (recorded): OP_BeginCast (spells.cpp:672) and OP_SpellEffect (mob.cpp:4494)
def("mob", "SendBeginCast", { "n,n" }, function(e, id, ms)
    W.fx[#W.fx + 1] = { t = W.time, kind = "begin_cast", who = e.name, id = id, ms = ms }
end)
def("mob", "SendSpellEffect", { "n,n,n,b,n", "n,n,n,b,n,b", "n,n,n,b,n,b,c" }, function(e, id)
    W.fx[#W.fx + 1] = { t = W.time, kind = "effect", who = e.name, id = id }
end)
-- Mob::DoKnockback (mob.cpp:6792): a position push packet to a client; nothing for an NPC. Recorded only.
def("mob", "DoKnockback", { "m,n,n" }, function(e, from, back, up)
    if e.etype == "client" then W.knockbacks[#W.knockbacks + 1] = { t = W.time, who = e.name, from = ent_of(from) and ent_of(from).name, back = back, up = up } end
end)
-- Identity
def("mob", "GetNPCTypeID", { "" }, function(e) return e.type_id or 0 end)
def("mob", "GetCleanName", { "" }, function(e) return (e.name:gsub("_", " "):gsub("%d+$", "")) end)
def("mob", "GetName", { "" }, function(e) return e.etype == "npc" and (e.name .. "000") or e.name end)
def("mob", "TempName", { "S", "" }, function(e, n) e.name = n or e.base_name or e.name end)
def("mob", "GetLevel", { "" }, function(e) return e.level end)
def("mob", "SetLevel", { "n", "n,b" }, function(e, l) e.level = l end)
def("mob", "GetClass", { "" }, function(e) return e.class end)
def("mob", "GetRace", { "" }, function(e) return e.race end)
def("mob", "ChangeSize", { "n", "n,b" }, function(e, s) e.size = s end)
def("mob", "GetSize", { "" }, function(e) return e.size or 6 end)
-- Mob::GetGroundZ (mob.cpp:5809): the best floor under x, y from the mob's own z + z_offset; BEST_Z_INVALID
-- (-99999) with no map. W.ground_z(x, y, from_z) stands in for the zone map (nil: no map loaded).
def("mob", "FindGroundZ", { "n,n", "n,n,n" }, function(e, x, y, off)
    if not W.ground_z then return -99999 end
    return W.ground_z(x, y, (e.z or 0) + (off or 0) + 1) or -99999   -- (+1: the rule Map:FindBestZHeightAdjust)
end)
def("mob", "SetAppearance", { "n", "n,b" }, function(e, a) e.appearance = a end)
def("mob", "GetTarget", { "" }, function(e) return as(e.target and e.target.alive and e.target or nil, "mob") end)
def("mob", "SetTarget", { "m" }, function(e, t) e.target = ent_of(t) end)
def("mob", "SetSpecialAbility", { "n,n" }, function(e, a, v) e.special[a] = v end)
def("mob", "GetSpecialAbility", { "n" }, function(e, a) return e.special and e.special[a] or 0 end)
-- Entity variables
def("mob", "GetEntityVariable", { "s" }, function(e, k) return e.vars[k] or "" end)
def("mob", "SetEntityVariable", { "s,s" }, function(e, k, v) e.vars[k] = v end)
def("mob", "EntityVariableExists", { "s" }, function(e, k) return e.vars[k] ~= nil end)
def("mob", "DeleteEntityVariable", { "s" }, function(e, k) local had = e.vars[k] ~= nil e.vars[k] = nil return had end)
-- Speech
def("mob", "Say", { "S", "S,n" }, function(e, s) npc_speech(e, "say", printf_text(s or "", e.name .. ":Say"), 200) end)
def("mob", "Shout", { "S", "S,n" }, function(e, s) npc_speech(e, "shout", printf_text(s or "", e.name .. ":Shout"), nil) end)
def("mob", "Emote", { "S" }, function(e, s) npc_speech(e, "emote", printf_text(s or "", e.name .. ":Emote"), 200) end)
def("mob", "Message", { "n,S" }, function(e, color, s)
    local text = printf_text(s or "", "Message to " .. e.name)
    if e.etype == "client" then log_msg(e, "msg", color, text) end
end)
-- Spells (recorded only)
def("mob", "SpellFinished", { "n,m", "n,m,n", "n,m,n,n", "n,m,n,n,n", "n,m,n,n,n,n", "n,m,n,n,n,n,b" }, function(e, id, t)
    W.casts[#W.casts + 1] = { t = W.time, caster = e.name, spell_id = id, target = ent_of(t) and ent_of(t).name }
    return true
end)
def("mob", "CastSpell", { "n,n", "n,n,n", "n,n,n,n", "n,n,n,n,n", "n,n,n,n,n,n", "n,n,n,n,n,n,n,n", "n,n,n,n,n,n,n,n,n" },
    function(e, id, target_id)
        W.casts[#W.casts + 1] = { t = W.time, caster = e.name, spell_id = id, target = ents[target_id] and ents[target_id].name }
        return true
    end)
-- Damage and death
def("mob", "Damage", { "m,n,n,n", "m,n,n,n,b", "m,n,n,n,b,n", "m,n,n,n,b,n,b" }, function(e, from, amount, spell_id, skill, avoidable, slot, tic)
    damage(e, ent_of(from), amount, spell_id, skill, avoidable, slot, tic)
end)
def("mob", "Kill", { "" }, function(e)       -- Mob::Kill(): Death(this, 0, SPELL_UNKNOWN, HandtoHand)
    if e.etype == "npc" then kill_npc(e, e, 0, 65535, 0) else e.hp = 0 kill_client(e, e, 0, 65535, 0) end
end)
def("mob", "Depop", { "b", "" }, function(e)
    if e.etype ~= "npc" then fail("Depop on a client is not modelled", 3) end
    W._remove(e)
end)

-- ---------------------------------------------------------------------------- Client (lua_client.cpp)
def("client", "CharacterID", { "" }, function(e) return e.char_id end)
def("client", "AccountID", { "" }, function(e) return e.account_id end)
def("client", "Admin", { "" }, function(e) return e.admin end)
def("client", "GetGM", { "" }, function(e) return e.gm == true end)
def("client", "SetGM", { "b" }, function(e, on) e.gm = on end)
def("client", "IsDead", { "" }, function(e) return e.dead == true end)
def("client", "IsLD", { "" }, function(e) return e.linkdead == true end)
def("client", "IsSitting", { "" }, function(e) return e.sitting == true end)
def("client", "SendMarqueeMessage", { "n,s", "n,s,n", "n,n,n,n,n,s" }, function(e, a, b, c, d, f, g)
    local text = type(b) == "string" and b or g
    if text:find("%%%%") then
        fail("marquee text is not printf-formatted (strcpy): '%%' would show literally: " .. text, 3)
    end
    log_msg(e, "marquee", a, text)
end)
local function move_client(e, zone_id, instance_id, x, y, z, h)
    if zone_id == W.zone.zone_id and instance_id == W.zone.instance_id then
        e.x, e.y, e.z, e.h = x, y, z, h
        W.moves[#W.moves + 1] = { t = W.time, char_id = e.char_id, x = x, y = y, z = z }
    else
        W._remove(e)
        e.zoned_to = { zone_id = zone_id, instance_id = instance_id, x = x, y = y, z = z, h = h }
    end
end
def("client", "MovePC", { "n,n,n,n,n" }, function(e, zone_id, x, y, z, h) move_client(e, zone_id, 0, x, y, z, h) end)
def("client", "MovePCInstance", { "n,n,n,n,n,n" }, function(e, zone_id, inst, x, y, z, h) move_client(e, zone_id, inst, x, y, z, h) end)
def("client", "AddAlternateCurrencyValue", { "n,n" }, function(e, id, amt) e.currency[id] = (e.currency[id] or 0) + amt end)
def("client", "GetAlternateCurrencyValue", { "n" }, function(e, id) return e.currency[id] or 0 end)
def("client", "SetAlternateCurrencyValue", { "n,n" }, function(e, id, amt) e.currency[id] = amt end)
def("client", "CheckTitle", { "n" }, function(e, set) return e.titles[set] == true end)
def("client", "EnableTitleSet", { "n" }, function(e, set) e.titles[set] = true end)
def("client", "IsRaidGrouped", { "" }, function(e) return e.raid ~= nil end)
def("client", "GetRaid", { "" }, function(e) return e.raid and as(e.raid, "raid") or W.invalid("raid") end)
def("client", "IsGrouped", { "" }, function(e) return e.group ~= nil end)
def("client", "GetGroup", { "" }, function(e) return e.group and as(e.group, "group") or W.invalid("group") end)
def("client", "SummonItem", { "n", "n,n", "n,n,n", "n,n,n,n", "n,n,n,n,n", "n,n,n,n,n,n", "n,n,n,n,n,n,n", "n,n,n,n,n,n,n,b", "n,n,n,n,n,n,n,b,n" },
    function(e, id, charges) e.items[#e.items + 1] = { id = id, charges = charges } end)
def("client", "ChangeLastName", { "s" }, function(e, s) e.last_name = s end)

-- ---------------------------------------------------------------------------- NPC (lua_npc.cpp)
local NPC_STATS = {}
for s in ("ac str sta agi dex wis int _int cha max_hp max_mana mr fr cr cor pr dr phr runspeed special_attacks " ..
          "special_abilities attack_speed attack_delay atk accuracy avoidance trackable min_hit max_hit attack_count " ..
          "see_invis see_invis_undead see_hide see_improved_hide hp_regen hp_regen_per_second mana_regen level aggro " ..
          "assist slow_mitigation loottable_id healscale spellscale npc_spells_id npc_spells_effects_id " ..
          "heroic_strikethrough keeps_sold_items"):gmatch("%S+") do NPC_STATS[s] = true end
def("npc", "ModifyNPCStat", { "s,s" }, function(e, stat, value)
    local s = stat:lower()
    if not NPC_STATS[s] then fail("ModifyNPCStat: unknown stat '" .. stat .. "' (the engine ignores it silently)", 3) end
    e.stats[s] = value
    local n = tonumber(value) or 0
    if s == "max_hp" then
        e.max_hp = trunc(n)                             -- lowers current HP if above; never raises it
        if e.hp > e.max_hp then e.hp = e.max_hp end
    elseif s == "min_hit" then e.min_dmg = trunc(n)
    elseif s == "max_hit" then e.max_dmg = trunc(n)
    elseif s == "level" then e.level = trunc(n)
    elseif s == "attack_delay" then e.attack_delay = trunc(n)
    elseif s == "special_abilities" then e.special_abilities = value
    end
end)
def("npc", "GetMinDMG", { "" }, function(e) return e.min_dmg end)
def("npc", "GetMaxDMG", { "" }, function(e) return e.max_dmg end)
def("npc", "MoveTo", { "n,n,n,n,b" }, function(e, x, y, z, h) e.dest = { x = x, y = y, z = z, h = h } end)
def("npc", "IsOnHatelist", { "m" }, function(e, o) return hate_index(e, ent_of(o)) ~= nil end)
def("npc", "GetNPCHate", { "m" }, function(e, o) local i = hate_index(e, ent_of(o)) return i and e.hate[i].hate or 0 end)
def("npc", "ChangeLastName", { "s" }, function(e, s) e.last_name = s end)
def("npc", "GetSwarmOwner", { "" }, function(e) return 0 end)
def("npc", "GetGrid", { "" }, function(e) return 0 end)

-- ---------------------------------------------------------------------------- Door (lua_door.cpp)
-- There is no IsOpen binding: the mock keeps the state in W.state(door).open for assertions.
def("door", "GetID", { "" }, function(e) return e.id end)
def("door", "GetDoorID", { "" }, function(e) return e.door_id end)
def("door", "GetDoorName", { "" }, function(e) return e.name end)
def("door", "GetX", { "" }, function(e) return e.x end)
def("door", "GetY", { "" }, function(e) return e.y end)
def("door", "GetZ", { "" }, function(e) return e.z end)
def("door", "GetHeading", { "" }, function(e) return e.h end)
def("door", "ForceOpen", { "m", "m,b" }, function(e, who) e.open = true e.opened_by[#e.opened_by + 1] = ent_of(who) and ent_of(who).name end)
def("door", "ForceClose", { "m", "m,b" }, function(e) e.open = false end)
def("door", "SetDisableTimer", { "b" }, function(e, on) e.disable_timer = on end)   -- true: stays open
def("door", "GetDisableTimer", { "" }, function(e) return e.disable_timer == true end)
def("door", "GetLockPick", { "" }, function(e) return e.lockpick end)
def("door", "SetLockPick", { "n" }, function(e, v) e.lockpick = v end)
def("door", "GetOpenType", { "" }, function(e) return e.opentype end)
def("door", "SetOpenType", { "n" }, function(e, v) e.opentype = v end)
def("door", "GetKeyItem", { "" }, function(e) return e.keyitem end)
def("door", "SetKeyItem", { "n" }, function(e, v) e.keyitem = v end)

-- ---------------------------------------------------------------------------- Raid / Group
def("raid", "GetID", { "" }, function(p) return p.id end)
def("raid", "RaidCount", { "" }, function(p) return #p.members end)
def("raid", "GetMember", { "n" }, function(p, i)       -- Lua_Client; null when the slot is empty or not in zone
    local m = p.members[i + 1]
    return (m and m.alive) and as(m, "client") or W.invalid("client")
end)
def("raid", "GetLeader", { "" }, function(p) return p.leader.alive and as(p.leader, "client") or W.invalid("client") end)
def("raid", "GetLeaderName", { "" }, function(p) return p.leader.name end)
def("raid", "IsLeader", { "S", "c" }, function(p, who)
    if type(who) == "string" then return p.leader.name == who end
    return ent_of(who) == p.leader
end)
def("raid", "IsRaidMember", { "S", "c" }, function(p, who)
    for _, m in ipairs(p.members) do
        if (type(who) == "string" and m.name == who) or ent_of(who) == m then return true end
    end
    return false
end)
def("group", "GetID", { "" }, function(p) return p.id end)
def("group", "GroupCount", { "" }, function(p) return #p.members end)
def("group", "GetMember", { "n" }, function(p, i)      -- Lua_Mob (cast it)
    local m = p.members[i + 1]
    return (m and m.alive) and as(m, "mob") or W.invalid("mob")
end)
def("group", "GetLeader", { "" }, function(p) return p.leader.alive and as(p.leader, "mob") or W.invalid("mob") end)
def("group", "GetLeaderName", { "" }, function(p) return p.leader.name end)
def("group", "IsLeader", { "S", "m" }, function(p, who)
    if type(who) == "string" then return p.leader.name == who end
    return ent_of(who) == p.leader
end)
def("group", "IsGroupMember", { "S", "m" }, function(p, who)
    for _, m in ipairs(p.members) do
        if (type(who) == "string" and m.name == who) or ent_of(who) == m then return true end
    end
    return false
end)

-- ---------------------------------------------------------------------------- EntityList (lua_entity_list.cpp)
local function find_ent(pred)
    for _, e in ipairs(W.entities()) do if pred(e) then return e end end
end
local function mobs_where(pred)
    local out = {}
    for _, e in ipairs(W.entities()) do if pred(e) then out[#out + 1] = e end end
    return out
end
local function views(list, kind) local out = {} for i, e in ipairs(list) do out[i] = as(e, kind) end return out end
local entity_list_ent = { etype = "entity_list", name = "entity_list", alive = true, session = 1, id = 0 }

def("entity_list", "GetClientList", { "" }, function() return list_of("ClientList", views(mobs_where(is_client), "client")) end)
def("entity_list", "GetNPCList", { "" }, function()
    return list_of("NPCList", views(mobs_where(function(e) return e.etype == "npc" end), "npc"))
end)
def("entity_list", "GetMobList", { "" }, function()
    return list_of("MobList", views(mobs_where(function(e) return e.etype ~= "door" end), "mob"))
end)
def("entity_list", "GetDoorsList", { "" }, function()
    return list_of("DoorList", views(mobs_where(function(e) return e.etype == "door" end), "door"))
end)
def("entity_list", "GetMobID", { "n" }, function(_, id)
    local e = ents[id] return (e and e.etype ~= "door") and as(e, "mob") or W.invalid("mob")
end)
def("entity_list", "GetMob", { "S", "n" }, function(_, k)
    local e
    if type(k) == "number" then e = ents[k] else e = find_ent(function(x) return x.etype ~= "door" and x.name == k end) end
    return (e and e.etype ~= "door") and as(e, "mob") or W.invalid("mob")
end)
def("entity_list", "GetClientByCharID", { "n" }, function(_, cid)
    local e = chars[cid] return (e and e.alive) and as(e, "client") or W.invalid("client")
end)
def("entity_list", "GetClientByID", { "n" }, function(_, id)
    local e = ents[id] return (e and e.etype == "client") and as(e, "client") or W.invalid("client")
end)
def("entity_list", "GetClientByName", { "S" }, function(_, n)
    local e = find_ent(function(x) return x.etype == "client" and n and x.name:lower() == n:lower() end)
    return e and as(e, "client") or W.invalid("client")
end)
def("entity_list", "GetNPCByID", { "n" }, function(_, id)
    local e = ents[id] return (e and e.etype == "npc") and as(e, "npc") or W.invalid("npc")
end)
def("entity_list", "GetNPCByNPCTypeID", { "n" }, function(_, t)
    local e = find_ent(function(x) return x.etype == "npc" and x.type_id == t end)
    return e and as(e, "npc") or W.invalid("npc")
end)
def("entity_list", "GetMobByNpcTypeID", { "n" }, function(_, t)
    local e = find_ent(function(x) return x.etype == "npc" and x.type_id == t end)
    return e and as(e, "mob") or W.invalid("mob")
end)
def("entity_list", "IsMobSpawnedByNpcTypeID", { "n" }, function(_, t)
    return find_ent(function(x) return x.etype == "npc" and x.type_id == t end) ~= nil
end)
def("entity_list", "GetDoorsByDoorID", { "n" }, function(_, id)
    return doors_by_id[id] and as(doors_by_id[id], "door") or W.invalid("door")
end)
def("entity_list", "FindDoor", { "n" }, function(_, id)      -- EntityList::FindDoor(uint8 door_id)
    local d = doors_by_id[id % 256]
    return (id % 256 ~= 0 and d) and as(d, "door") or W.invalid("door")
end)
def("entity_list", "GetDoorsByID", { "n" }, function(_, id)
    local e = ents[id] return (e and e.etype == "door") and as(e, "door") or W.invalid("door")
end)
def("entity_list", "RemoveFromHateLists", { "m", "m,b" }, function(_, who, set_to_one)
    local o = ent_of(who)
    if not o then return end
    for _, n in pairs(ents) do
        if n.etype == "npc" then
            if set_to_one then local i = hate_index(n, o) if i then n.hate[i].hate = 1 end
            else remove_hate(n, o) end
        end
    end
end)

-- ---------------------------------------------------------------------------- eq.* (lua_general.cpp)
local function owner_or_fail(fn)
    local o = current_owner()
    if not o then fail(fn .. " called outside any quest event (no owning NPC/client)", 4) end
    return o
end

local function set_timer(name, ms, mob)
    local o = mob and ent_of(mob) or owner_or_fail("eq.set_timer")
    if not o then return end
    local key = tostring(o.id) .. ":" .. tostring(o.session) .. ":" .. name
    local every = math.max(1, math.ceil(ms / 1000))
    timer_seq = timer_seq + 1
    timers[key] = { key = key, owner = o, name = name, every = every, due = W.time + every, seq = timer_seq }
end
local function timer_key(name, mob)
    local o = mob and ent_of(mob) or owner_or_fail("eq timer call")
    return o and (tostring(o.id) .. ":" .. tostring(o.session) .. ":" .. name)
end

def("eq", "spawn2", { "n,n,n,n,n,n,n" }, function(type_id, grid, unused, x, y, z, h)
    local e = new_npc(type_id, x, y, z, h)
    fire_npc(e, "event_spawn", {})
    return e.alive and as(e, "mob") or W.invalid("mob")
end)
def("eq", "unique_spawn", { "n,n,n,n,n,n", "n,n,n,n,n,n,n" }, function(type_id, grid, unused, x, y, z, h)
    if find_ent(function(x2) return x2.etype == "npc" and x2.type_id == type_id end) then return W.invalid("mob") end
    local e = new_npc(type_id, x, y, z, h or 0)
    fire_npc(e, "event_spawn", {})
    return e.alive and as(e, "mob") or W.invalid("mob")
end)
def("eq", "get_entity_list", { "" }, function() return as(entity_list_ent, "entity_list") end)
-- Data buckets: expiry string "<n>" seconds or "<n>s|m|h|d|y"; expired when expires < now (DataBucket)
def("eq", "get_data", { "s" }, function(k) local b = bucket_live(k) return b and b.v or "" end)
-- (build 14) eq.cross_zone_message_player_by_char_id (zone/lua_general.cpp:2545): reaches the character wherever
-- they are logged in; recorded in W.cz_messages, and logged on the client when it is one of ours in some zone
-- (W.all_clients: in_zone here, or elsewhere/zoned but not logged out: e.logged_out)
def("eq", "cross_zone_message_player_by_char_id", { "n,n,s" }, function(t, id, msg)
    W.cz_messages = W.cz_messages or {}
    W.cz_messages[#W.cz_messages + 1] = { char_id = id, text = msg, t = W.time }
    for _, ce in ipairs(W.all_clients or {}) do
        if ce.char_id == id and not ce.logged_out then log_msg(ce, "cz", t, msg) end
    end
end)
-- (build 14) proximity: recorded on the npc running the script; W.enter_proximity fires its event_enter
def("eq", "set_proximity", { "n,n,n,n", "n,n,n,n,n,n", "n,n,n,n,n,n,b" }, function(a, b, c, d)
    local o = owner_stack[#owner_stack]
    if o then o.proximity = { a, b, c, d } end
end)
def("eq", "set_data", { "s,s", "s,s,s" }, function(k, v, exp)
    local e = 0
    if exp and exp ~= "" then
        local n = tonumber(exp:match("^%-?%d+")) or 0
        local last, first = exp:sub(-1):lower(), exp:sub(1, 1)
        if first:match("%a") or last:match("%a") then
            local unit = tonumber((exp:gsub("%D", ""))) or 0
            local lower = exp:lower()
            if lower == "f" then n = 0
            elseif lower:find("s") then n = unit elseif lower:find("m") then n = unit * 60
            elseif lower:find("h") then n = unit * 3600 elseif lower:find("d") then n = unit * 86400
            elseif lower:find("y") then n = unit * 31556926 else n = 0 end
        end
        e = W.time + n
    end
    W.buckets[k] = { v = v, exp = e }
end)
def("eq", "delete_data", { "s" }, function(k) local had = bucket_live(k) ~= nil W.buckets[k] = nil return had end)
def("eq", "get_data_expires", { "s" }, function(k) local b = bucket_live(k) return tostring(b and b.exp or 0) end)
def("eq", "get_data_remaining", { "s" }, function(k) local b = bucket_live(k) return tostring((b and b.exp or 0) - W.time) end)
-- Quest timers (repeat until stopped; owned by the running script's NPC/client unless a mob is given)
def("eq", "set_timer", { "s,n", "s,n,I", "s,n,m", "s,n,E" }, set_timer)
def("eq", "stop_timer", { "s", "s,I", "s,m", "s,E" }, function(name, mob)
    local k = timer_key(name, mob) if k then timers[k] = nil end
end)
def("eq", "stop_all_timers", { "", "I", "m", "E" }, function(mob)
    local o = mob and ent_of(mob) or owner_or_fail("eq.stop_all_timers")
    for k, t in pairs(timers) do if t.owner == o then timers[k] = nil end end
end)
def("eq", "has_timer", { "s" }, function(name) return timers[timer_key(name)] ~= nil end)
def("eq", "get_remaining_time", { "s" }, function(name)
    local t = timers[timer_key(name)] return t and (t.due - W.time) * 1000 or 0
end)
def("eq", "say_link", { "s", "s,b", "s,b,s" }, function(text, silent, label)
    W.links[#W.links + 1] = { text = text, silent = silent or false, label = label }
    return (label and label ~= "") and label or text
end)
-- Instances
def("eq", "create_instance", { "S,n,n" }, function(zone, version, duration)
    W.next_instance = W.next_instance + 1
    instances[W.next_instance] = { zone = zone, version = version, expires = W.time + duration, chars = {} }
    return W.next_instance
end)
def("eq", "destroy_instance", { "n" }, function(id) instances[id] = nil end)
def("eq", "assign_to_instance_by_char_id", { "n,n" }, function(id, cid)
    local i = instances[id] if not i then return end
    for _, c in ipairs(i.chars) do if c == cid then return end end
    i.chars[#i.chars + 1] = cid
end)
def("eq", "remove_from_instance_by_char_id", { "n,n" }, function(id, cid)
    local i = instances[id] if not i then return end
    for k, c in ipairs(i.chars) do if c == cid then table.remove(i.chars, k) return end end
end)
def("eq", "check_instance_by_char_id", { "n,n" }, function(id, cid)
    local i = instances[id]
    if not i or i.expires < W.time then return false end
    for _, c in ipairs(i.chars) do if c == cid then return true end end
    return false
end)
def("eq", "get_characters_in_instance", { "n" }, function(id)
    local out, i = {}, instances[id]
    if i then for k, c in ipairs(i.chars) do out[k] = c end end
    return out
end)
def("eq", "update_instance_timer", { "n,n" }, function(id, seconds)
    if instances[id] then instances[id].expires = W.time + seconds end
end)
def("eq", "get_instance_timer", { "" }, function()
    local i = instances[W.zone.instance_id] return i and math.max(0, i.expires - W.time) or 0
end)
def("eq", "get_instance_timer_by_id", { "n" }, function(id)
    local i = instances[id] return i and math.max(0, i.expires - W.time) or 0
end)
-- Zone identity
def("eq", "get_zone_short_name", { "" }, function() return W.zone.short_name end)
def("eq", "get_zone_long_name", { "" }, function() return W.zone.long_name end)
def("eq", "get_zone_id", { "" }, function() return W.zone.zone_id end)
def("eq", "get_zone_instance_id", { "" }, function() return W.zone.instance_id end)
def("eq", "get_zone_instance_version", { "" }, function() return W.zone.version end)
-- Messages
def("eq", "world_wide_message", { "n,S", "n,S,n", "n,S,n,n" }, function(color, s)
    local text = printf_text(s or "", "eq.world_wide_message")
    W.world[#W.world + 1] = { t = W.time, color = color, text = text }
    log_msg(nil, "world", color, text)
end)
def("eq", "zone_emote", { "n,S" }, function(color, s)
    local text = printf_text(s or "", "eq.zone_emote")
    for _, c in ipairs(clients_in_zone()) do log_msg(c, "zone_emote", color, text) end
end)
def("eq", "debug", { "s", "s,n" }, function(s) W.debug_log[#W.debug_log + 1] = s if W.verbose then print("DEBUG: " .. s) end end)
-- Depop: eq.depop() removes the running NPC after its event returns; eq.depop(type) the first NPC of a type
local function depop_self()
    local o = owner_or_fail("eq.depop")
    if not o or o.etype ~= "npc" then fail("eq.depop needs an NPC owner", 4) end
    deferred_depop[o] = true
end
def("eq", "depop", { "", "n" }, function(t)
    if not t or t == 0 then depop_self() return end
    local e = find_ent(function(x) return x.etype == "npc" and x.type_id == t end)
    if e and e == current_owner() then depop_self() elseif e then W._remove(e) end
end)
def("eq", "depop_all", { "", "n" }, function(t)
    for _, e in ipairs(W.entities()) do
        if e.etype == "npc" and (not t or t == 0 or e.type_id == t) then
            if e == current_owner() then deferred_depop[e] = true else W._remove(e) end
        end
    end
end)

-- Strict `eq` table: functions wrapped with overload checks; unknown names error
local function build_eq()
    local fns = {}
    local mt = {
        __index = function(_, k)
            local m = M.eq[k]
            if m then
                if not fns[k] or fns[k].m ~= m then
                    fns[k] = { m = m, f = function(...)
                        check_sigs("eq." .. k, m.sigs, { ... }, select("#", ...))
                        W.calls = W.calls + 1
                        if W.call_names then W.call_names["eq." .. k] = (W.call_names["eq." .. k] or 0) + 1 end
                        return m.fn(...)
                    end }
                end
                return fns[k].f
            end
            local real = W.real_binding("eq", k)
            if real then fail(string.format("eq.%s exists in the engine (%s) but the mock does not implement it: add W.allow(\"eq\", %q, fn)", k, real, k), 2) end
            fail("eq." .. tostring(k) .. " does not exist" .. (real == false and " in the engine either" or ""), 2)
        end,
        __newindex = function(_, k) fail("cannot assign eq." .. tostring(k), 2) end,
    }
    return setmetatable({}, mt)
end

-- ---------------------------------------------------------------------------- extension
-- Adds a method the mock lacks. It must be a real engine binding for that kind (checked against the
-- source). fn(state, ...) gets the internal state table (W.as(state, kind) makes an object of it).
-- For kind "eq", fn(...) gets the call's arguments. sigs (optional) = overloads as in def().
function W.allow(kind, name, fn, sigs)
    if not M[kind] then fail("W.allow: unknown kind " .. tostring(kind), 2) end
    local real = W.real_binding(kind, name)
    if real == false then fail("W.allow: " .. kind .. ":" .. name .. " is not a real engine binding", 2) end
    def(kind, name, sigs, fn)
end

-- Every mock method name, by kind (for the self-test that checks them against the engine)
function W.methods()
    local out = {}
    for kind, t in pairs(M) do for name in pairs(t) do out[#out + 1] = { kind = kind, name = name } end end
    table.sort(out, function(a, b) if a.kind ~= b.kind then return a.kind < b.kind end return a.name < b.name end)
    return out
end

-- ---------------------------------------------------------------------------- scenario queries
-- Texts this client received (or every message when c is nil), optionally only those containing `needle`
function W.texts(c, needle)
    local src = c and W.state(c).log or W.messages
    local out = {}
    for _, m in ipairs(src) do
        if not needle or m.text:find(needle, 1, true) then out[#out + 1] = m.text end
    end
    return out
end
function W.saw(c, needle) return #W.texts(c, needle) > 0 end
function W.timers()
    local out = {}
    for _, t in pairs(timers) do out[#out + 1] = { owner = t.owner.name, name = t.name, every = t.every, due = t.due } end
    return out
end
function W.instance(id) return instances[id] end

-- A quest reload or a new zone process: script environments and exodus_ modules load again on next use.
-- World state (entities, buckets, timers, time) is untouched; W.crash() also removes every NPC.
local function drop_exodus_modules()
    for name in pairs(package.loaded) do
        if type(name) == "string" and name:sub(1, 7) == "exodus_" then package.loaded[name] = nil end
    end
end

function W.reload_quests()
    scripts, npc_script_of, npc_script_explicit = {}, {}, {}
    for _, e in pairs(ents) do if e.etype == "npc" then e.script_stale = true end end
    player_env, player_searched = nil, false
    drop_exodus_modules()
end

-- Zone crash / restart with the same clients: every NPC (and its timers) is gone, scripts reload
function W.crash()
    for _, e in ipairs(W.entities()) do
        if e.etype == "npc" then W._remove(e) end
    end
    W.reload_quests()
end

-- ---------------------------------------------------------------------------- reset
function W.reset()
    ents, chars, doors_by_id, timers, raids, groups, instances, scripts = {}, {}, {}, {}, {}, {}, {}, {}
    W.ground_z = nil
    entity_cache = nil
    npc_script_of, npc_script_explicit = {}, {}
    next_entity_id, timer_seq, owner_stack, deferred_depop = 100, 0, {}, {}
    player_env, player_searched = nil, false
    W.time = 1700000000
    W.buckets, W.messages, W.links, W.world, W.speech, W.casts, W.moves, W.debug_log = {}, {}, {}, {}, {}, {}, {}, {}
    W.cz_messages = {}
    W.hits, W.fx, W.knockbacks, W.buff_log = {}, {}, {}, {}
    W.calls, W.timer_cpu, W.timer_calls, W.timer_n = 0, 0, 0, 0
    W.all_clients = {}
    W.next_instance = 2000
    W.set_zone("karnor", 102, 62, 1000)
    drop_exodus_modules()
    _G.eq = build_eq()
end

W.reset()
return W
