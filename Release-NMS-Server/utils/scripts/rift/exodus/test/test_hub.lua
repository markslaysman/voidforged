-- Unit tests for lua_modules/exodus_hub.lua (Exodus's part of the hub NPC) with hand-made fakes.
-- VF: the hub is the Herald of Events (seb_siege/quests/thevoida/1210100.lua). load_hub() below plays the Herald's
-- part: a hail pays a claim and opens the [Exodus] entry when it is offered; other words go to Exodus as "exodus <words>"
-- (the links' text), "exo ..." GM commands as they are. The scenarios drive the real Herald script.
local cfg = dofile(EXO .. "/lua_modules/exodus_config.lua")
package.loaded["exodus_config"] = cfg

local data, calls, claims

local function reset()
    data, calls, claims = {}, { assign = {}, remove = {}, create = {} }, 0
    package.loaded["exodus_pay"] = { claim = function(exo, client) claims = claims + 1 end, __stub = true }
    package.loaded["exodus_core"] = { __stub = true }
end

local live_instances = {}
local eqf = {
    get_data = function(k) return data[k] or "" end,
    set_data = function(k, v, ttl) data[k] = v; data["ttl:" .. k] = ttl end,
    delete_data = function(k) data[k] = nil end,
    say_link = function(text, silent, label) return label end,
    create_instance = function(...) calls.create[#calls.create + 1] = { ... }; return 77 end,
    assign_to_instance_by_char_id = function(i, c) calls.assign[#calls.assign + 1] = { i, c } end,
    remove_from_instance_by_char_id = function(i, c) calls.remove[#calls.remove + 1] = { i, c } end,
    check_instance_by_char_id = function(i, c) return live_instances[i] == true end,
}

local percent_seen = false
local function check_text(t) if tostring(t):find("%%") then percent_seen = true end end

local function mk_client(id, name, admin, dist)
    local c = { valid = true, id = id, name = name, admin = admin or 0, dist = dist or 10, moves = {}, msgs = {}, leader = true }
    function c:Admin() return self.admin end
    function c:CharacterID() return self.id end
    function c:AccountID() return 1000 + self.id end
    function c:GetCleanName() return self.name end
    function c:CalculateDistance() return self.dist end
    function c:IsRaidGrouped() return self.raid ~= nil end
    function c:IsGrouped() return self.group ~= nil end
    function c:GetRaid() return self.raid or { valid = false } end
    function c:GetGroup() return self.group or { valid = false } end
    function c:IsClient() return true end
    function c:CastToClient() return self end
    function c:MovePCInstance(...) self.moves[#self.moves + 1] = { ... } end
    function c:Message(color, text) check_text(text); self.msgs[#self.msgs + 1] = text end
    return c
end

local function mk_raid(members, leader)
    local raid = { valid = true }
    function raid:GetMember(i) return members[i + 1] or { valid = false } end
    function raid:IsLeader(c) return c == leader end
    for _, m in ipairs(members) do m.raid = raid end
    return raid
end

local function mk_group(members, leader)
    local g = { valid = true }
    function g:GetMember(i) return members[i + 1] or { valid = false } end
    function g:IsLeader(c) return c == leader end
    for _, m in ipairs(members) do m.group = g end
    return g
end

local function mk_npc()
    local npc = { says = {} }
    function npc:Say(t) check_text(t); self.says[#self.says + 1] = t end
    function npc:GetCleanName() return "Herald of Events" end
    return npc
end

local function say_all(npc) return table.concat(npc.says, "\n") end

-- Loads a fresh copy of the module and returns a function(client, text) -> npc
local function load_hub()
    local env = setmetatable({ eq = eqf }, { __index = _G })
    local f = assert(loadfile(EXO .. "/lua_modules/exodus_hub.lua"))
    setfenv(f, env)
    local hub = f()
    return function(client, text)
        local npc = mk_npc()
        local before = #client.msgs
        local t = text:lower()
        if t:find("hail") then
            -- the Herald: an offered [Exodus] entry, clicked (its pitch pays the claim); else the claim alone, and
            -- typing "exodus" answers with the refusal
            if hub.menu_link(client) then hub.on_say(npc, client, "exodus")
            else hub.claim(client); hub.on_say(npc, client, "exodus") end
        elseif t:find("^%s*exo ") then
            hub.on_say(npc, client, text)
        else
            hub.on_say(npc, client, "exodus " .. text)
        end
        -- (VF: Exodus answers in tells; collect them as its lines)
        for i = before + 1, #client.msgs do
            local t = client.msgs[i]:match("^Herald of Events tells you, '(.*)'$")
            if t then npc.says[#npc.says + 1] = t end
        end
        return npc
    end
end

local function raid_of(n, leader_idx)
    local ms = {}
    for i = 1, n do ms[i] = mk_client(i, "Raider" .. string.char(64 + i)) end
    mk_raid(ms, ms[leader_idx or 1])
    return ms
end

local results, failed = {}, false
local function test(name, fn)
    reset(); live_instances = {}; percent_seen = false
    local ok, err = pcall(fn)
    if ok and percent_seen then ok, err = false, "raw percent in player text" end
    print((ok and "PASS " or "FAIL ") .. name .. (ok and "" or (": " .. tostring(err))))
    if not ok then failed = true end
end
local function eq_(a, b, what) if a ~= b then error((what or "value") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function has(s, pat) if not s:find(pat, 1, true) then error("missing '" .. pat .. "' in: " .. s, 2) end end
local function lacks(s, pat) if s:find(pat, 1, true) then error("unexpected '" .. pat .. "' in: " .. s, 2) end end

test("gm mode: non-GM refused on hail, GM served", function()
    local hub = load_hub()
    local p, gm = mk_client(1, "Plain"), mk_client(2, "Gamemaster", 200)
    local n = hub(p, "Hail, Keeper")
    eq_(#n.says, 1, "one line"); lacks(n.says[1], "launch")
    -- (build 13: a refused hail still pays the member's pending claim, e.g. from a GM's gm-mode run)
    eq_(claims, 1, "the refused member's claim is paid")
    local n2 = hub(p, "launch normal"); eq_(#n2.says, 1, "refused on launch"); has(n2.says[1], "not yet mine")
    local n3 = hub(gm, "hail"); has(say_all(n3), "launch normal"); eq_(claims, 2, "claim paid")
end)

test("on mode: everyone allowed", function()
    local hub = load_hub(); data.exo_mode = "on"
    local n = hub(mk_client(1, "Plain"), "hail")
    has(say_all(n), "preview"); has(say_all(n), "launch heroic"); has(say_all(n), "records")
    lacks(say_all(n), "retire")
end)

test("hail pitch and return/retire links with an active run", function()
    local hub = load_hub(); data.exo_mode = "on"
    local c = mk_client(1, "Plain"); data.exo_active_1 = "5"
    local t = say_all(hub(c, "hail"))
    has(t, "Seal of Sathir"); has(t, "40 minutes"); has(t, "return"); has(t, "retire")
end)

test("GM mode commands", function()
    local hub = load_hub()
    local gm, p = mk_client(2, "Gamemaster", 200), mk_client(1, "Plain")
    hub(gm, "exo open"); eq_(data.exo_mode, "on"); has(gm.msgs[#gm.msgs], "OPEN")
    hub(gm, "exo gm"); eq_(data.exo_mode, "gm"); has(gm.msgs[#gm.msgs], "GM ONLY")
    hub(gm, "exo test"); eq_(data.exo_mode, "test"); has(gm.msgs[#gm.msgs], "TEST")
    hub(gm, "exo status"); eq_(data.exo_mode, "test"); has(gm.msgs[#gm.msgs], "TEST")
    hub(p, "exo open"); eq_(data.exo_mode, "test", "non-GM cannot switch")
    -- only the exact words switch: exo gm stats (and any other exo gm ...) leave the mode alone
    data.exo_mode = "on"
    local before = #gm.msgs
    hub(gm, "exo gm stats"); eq_(data.exo_mode, "on", "exo gm stats does not flip the mode")
    eq_(#gm.msgs > before, true, "exo gm stats answers at the hub")
    has(gm.msgs[#gm.msgs], "STATS")
    hub(gm, "exo gm state"); eq_(data.exo_mode, "on", "nor does another exo gm command")
    hub(gm, "exo gmx"); eq_(data.exo_mode, "on", "not a prefix")
end)

test("preview numbers", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(6); ms[6].dist = 999; ms[5].dist = 10
    local t = say_all(hub(ms[1], "preview"))
    has(t, "5 would go (minimum 6, maximum 72): too few")
    has(t, "Rescue pool: 3."); has(t, "1 more stand too far")
    local ms2 = raid_of(13)
    local n = hub(ms2[1], "preview"); has(say_all(n), "13 would go"); has(say_all(n), "Rescue pool: 5.")
    local rules = table.concat(ms2[1].msgs, "\n")
    has(rules, "1. "); has(rules, "5. "); has(rules, "Heroic:"); has(rules, "not open yet")
end)

test("preview lists members staying behind", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(7); data.exo_active_3 = "9"
    local t = say_all(hub(ms[1], "preview"))
    has(t, "6 would go"); has(t, "RaiderC stays behind")
end)

test("test mode: non-GM member is taken out of the roster", function()
    local hub = load_hub(); data.exo_mode = "test"
    local ms = raid_of(7); ms[1].admin = 200
    ms[2].admin = 200; ms[3].admin = 200; ms[4].admin = 200; ms[5].admin = 200; ms[6].admin = 200
    local t = say_all(hub(ms[1], "preview"))
    has(t, "6 would go"); has(t, "RaiderG stays behind")
end)

test("gm mode: a GM launches with the whole group (non-GMs too), 1 or more; a non-GM cannot launch", function()
    local hub = load_hub(); data.exo_mode = "gm"
    local ms = raid_of(3); ms[1].admin = 200
    hub(ms[1], "launch normal")
    eq_(data.exo_run_77, "normal|gm|1|1:RaiderA:1001,2:RaiderB:1002,3:RaiderC:1003", "non-GM members come along")
    eq_(#ms[2].moves, 1, "a non-GM member moves in")
    reset(); data.exo_mode = "gm"
    local solo = mk_client(5, "Gamemaster", 200)
    hub(solo, "launch normal"); eq_(data.exo_run_77, "normal|gm|5|5:Gamemaster:1005", "a GM alone (minimum 1)")
    reset(); data.exo_mode = "gm"
    local p = raid_of(6)   -- a non-GM leader of 6
    local n = hub(p[1], "launch normal"); eq_(#calls.create, 0, "no launch by a non-GM"); eq_(#n.says, 1, "refused"); has(n.says[1], "not yet mine")
    -- a non-GM member of a GM-launched run may still hail, return and retire
    data.exo_active_2 = "77"; live_instances[77] = true
    local b = mk_client(2, "RaiderB")
    has(say_all(hub(b, "hail")), "return")
    hub(b, "return"); eq_(#b.moves, 1, "returns")
    has(say_all(hub(b, "launch normal")), "Only a GM")
    has(say_all(hub(b, "retire")), "banked will be paid")
    -- and no exo gm command works for them at the hub
    hub(b, "exo open"); eq_(data.exo_mode, "gm", "non-GM cannot switch")
    local before = #b.msgs   -- (VF: the Shade's tells above are messages too)
    hub(b, "exo gm help"); eq_(#b.msgs, before, "no help for non-GMs")
end)

test("exo gm help at the hub (GM)", function()
    local hub = load_hub()
    local gm = mk_client(2, "Gamemaster", 200)
    hub(gm, "exo gm help")
    has(table.concat(gm.msgs, "\n"), "exo gm cast"); has(table.concat(gm.msgs, "\n"), "exo gm reset")
    eq_(data.exo_mode, nil, "help does not flip the mode")
end)

test("launch refused for non-leader", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(6, 1)
    local t = say_all(hub(ms[2], "launch normal"))
    has(t, "Only your leader"); eq_(#calls.create, 0)
end)

test("launch refused under minimum and over maximum", function()
    local hub = load_hub(); data.exo_mode = "on"
    local t = say_all(hub(raid_of(5)[1], "launch normal")); has(t, "at least 6"); has(t, "5 would go")
    -- the raid holds at most 72, so lower the cap to reach the over-maximum branch
    local old = cfg.max_roster; cfg.max_roster = 8
    t = say_all(hub(raid_of(9)[1], "launch normal")); cfg.max_roster = old
    has(t, "At most 8"); has(t, "and 9 would")
    eq_(#calls.create, 0)
end)

test("launch refused with an active run", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(6); data.exo_active_1 = "5"
    has(say_all(hub(ms[1], "launch normal")), "still going"); eq_(#calls.create, 0)
end)

test("heroic closed", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(6)
    has(say_all(hub(ms[1], "launch heroic")), "Heroic is not open yet."); eq_(#calls.create, 0)
end)

test("heroic in gm mode: a GM leader may launch it; an ordinary player in open mode may not (heroic_enabled false)", function()
    eq_(cfg.pay.heroic_enabled, false, "the shipped config keeps Heroic closed")
    local hub = load_hub(); data.exo_mode = "gm"
    local gm = mk_client(1, "Gamemaster", 200)
    hub(gm, "launch heroic")
    has(data.exo_run_77, "heroic|gm|1|1:Gamemaster:1001")
    hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(6)
    local before = #calls.create
    has(say_all(hub(ms[1], "launch heroic")), "Heroic is not open yet."); eq_(#calls.create, before)
    -- (and an ordinary leader in gm mode is refused before that: only a GM begins it)
    hub = load_hub(); data.exo_mode = "gm"
    has(say_all(hub(raid_of(6)[1], "launch heroic")), "Only a GM can begin the escape now."); eq_(#calls.create, before)
end)

test("heroic allowed in test mode", function()
    local hub = load_hub(); data.exo_mode = "test"
    local gm = mk_client(1, "Gamemaster", 200)
    hub(gm, "launch heroic")
    has(data.exo_run_77, "heroic|test|1|1:Gamemaster:1001")
end)

test("raid launch of 6 writes the record, active buckets and moves everyone", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(6, 1)
    hub(ms[1], "launch normal")
    eq_(calls.create[1][1], "karnor"); eq_(calls.create[1][2], 62); eq_(calls.create[1][3], 7200)
    eq_(data.exo_run_77, "normal|on|1|1:RaiderA:1001,2:RaiderB:1002,3:RaiderC:1003,4:RaiderD:1004,5:RaiderE:1005,6:RaiderF:1006")
    eq_(data["ttl:exo_run_77"], "7200")
    eq_(#calls.assign, 6)
    for i, m in ipairs(ms) do
        eq_(data["exo_active_" .. i], "77"); eq_(data["ttl:exo_active_" .. i], "7200")
        eq_(calls.assign[i][1], 77); eq_(calls.assign[i][2], i)
        eq_(#m.moves, 1); local mv = m.moves[1]
        eq_(mv[1], 102); eq_(mv[2], 77); eq_(mv[3], -739); eq_(mv[4], -111); eq_(mv[5], 12.6); eq_(mv[6], 0)
    end
end)

test("members out of range stay behind on launch", function()
    local hub = load_hub(); data.exo_mode = "on"
    local ms = raid_of(7); ms[7].dist = 500
    hub(ms[1], "launch normal")
    eq_(#calls.assign, 6); eq_(#ms[7].moves, 0); eq_(data.exo_active_7, nil)
    lacks(data.exo_run_77, "RaiderG")
end)

test("group launch works for the group leader", function()
    local hub = load_hub(); data.exo_mode = "test"
    local gm = mk_client(1, "Gamemaster", 200)
    local b = mk_client(2, "Bee", 200)
    mk_group({ gm, b }, gm)
    hub(gm, "launch normal")
    eq_(#calls.assign, 2); eq_(data.exo_run_77, "normal|test|1|1:Gamemaster:1001,2:Bee:1002")
end)

test("test mode allows a solo launch; normal mode does not", function()
    local hub = load_hub(); data.exo_mode = "test"
    local gm = mk_client(1, "Gamemaster", 200)
    hub(gm, "launch normal")
    eq_(data.exo_run_77, "normal|test|1|1:Gamemaster:1001"); eq_(#gm.moves, 1)
    reset(); data.exo_mode = "on"
    has(say_all(hub(mk_client(3, "Solo"), "launch normal")), "at least 6")
end)

test("return moves into a live instance, clears a stale bucket", function()
    local hub = load_hub(); data.exo_mode = "on"
    local c = mk_client(1, "Plain"); data.exo_active_1 = "77"; live_instances[77] = true
    hub(c, "return")
    eq_(#c.moves, 1); eq_(c.moves[1][2], 77); eq_(c.moves[1][3], -739)
    live_instances[77] = nil
    local t = say_all(hub(c, "return")); has(t, "nothing to return to"); eq_(data.exo_active_1, nil); eq_(#c.moves, 1)
    t = say_all(hub(c, "return")); has(t, "nothing to return to")
end)

test("retire clears the bucket and leaves the instance", function()
    local hub = load_hub(); data.exo_mode = "on"
    local c = mk_client(1, "Plain"); data.exo_active_1 = "77"
    local t = say_all(hub(c, "retire"))
    eq_(data.exo_active_1, nil); eq_(calls.remove[1][1], 77); eq_(calls.remove[1][2], 1)
    has(t, "banked will be paid when the run ends")
    has(say_all(hub(c, "retire")), "no escape to retire")
end)

test("records formatting", function()
    local hub = load_hub(); data.exo_mode = "on"
    local c = mk_client(1, "Plain")
    data["exo_best_normal_6-11"] = "gold|754|Anna, Bob, Cy|1700000000"
    data["exo_mybest_normal_6-11_1"] = "silver|905|Anna, Bob|1765000000"   -- (the shape pay.record writes)
    data.exo_last_1 = "Exodus cleared in 14:02, Silver, 5 marks"
    hub(c, "records")
    local t = table.concat(c.msgs, "\n")
    has(t, "Normal 6-11 record: Gold in 12:34, Anna, Bob, Cy. Your best: Silver in 15:05.")
    has(t, "Normal 12-23 record: none yet. Your best: none.")
    has(t, "Heroic 24+ record: none yet.")
    has(t, "Your last run: Exodus cleared in 14:02")
    eq_(#c.msgs, 7, "six brackets plus last")
end)

test("% in dynamic text is escaped for Message", function()
    local hub = load_hub(); data.exo_mode = "on"
    local c = mk_client(1, "Plain"); data.exo_last_1 = "100% done"
    local raw = c.Message
    local seen
    c.Message = function(self, color, text) seen = text end
    hub(c, "records")
    eq_(seen, "Your last run: 100%% done")
    percent_seen = false
end)

print(failed and "SOME TESTS FAILED" or "ALL TESTS PASSED")
return not failed
