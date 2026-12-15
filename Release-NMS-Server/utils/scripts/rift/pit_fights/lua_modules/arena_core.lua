-- ============================================================================
-- PIT FIGHTS: schedule, matchups, the secret result, bets, settlement, weekly ladder
-- Deploy to: lua_modules/arena_core.lua
--
-- A match is named by its fight time (epoch seconds). Its result is fixed by a hash of the server's secret
-- salt (data bucket ab_salt, written once by the SQL) and the match id, weighted to the posted odds, so the
-- Bookie and the arena always agree without talking to each other, and no player can see it in advance.
-- Bets, pools and payouts live in data buckets. Only The Void's Bookie writes bets and settles.
-- ============================================================================

local cfg = require("arena_config")
local ab = { cfg = cfg }

local DAY, WEEK, KEEP = 86400, 604800, tostring(30 * 86400)

local function now() return os.time() end
-- The game reads message text as a printf format, so every % must be doubled or it prints garbage
function ab.esc(s) return (tostring(s):gsub("%%", "%%%%")) end

local function get(k) return eq.get_data(k) or "" end
local function set(k, v, ttl) if ttl then eq.set_data(k, v, ttl) else eq.set_data(k, v) end end

function ab.commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

function ab.duration(sec)
    sec = math.max(0, math.floor(sec))
    local h, m = math.floor(sec / 3600), math.floor(sec % 3600 / 60)
    if h > 0 then return string.format("%dh %dm", h, m) end
    if m > 0 then return string.format("%dm", m) end
    return string.format("%ds", sec)
end

-- "a=1,b=2" <-> { a = 1, b = 2 }
local function parse_kv(s)
    local t = {}
    for k, v in (s or ""):gmatch("([%w_]+)=(%d+)") do t[k] = tonumber(v) end
    return t
end
local function kv_string(t)
    local keys = {}
    for k, v in pairs(t) do if v > 0 then keys[#keys + 1] = k end end
    table.sort(keys)
    local parts = {}
    for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. t[k] end
    return table.concat(parts, ",")
end

function ab.currency(word)
    word = (word or ""):lower()
    for _, c in ipairs(cfg.currencies) do
        if c.key == word then return c end
        for _, w in ipairs(c.words) do if w == word then return c end end
    end
end

-- "12,500 platinum and 40 Chronal Shards"
function ab.amounts_text(t)
    local parts = {}
    for _, c in ipairs(cfg.currencies) do
        if (t[c.key] or 0) > 0 then parts[#parts + 1] = ab.commas(t[c.key]) .. " " .. c.name end
    end
    if #parts == 0 then return "nothing" end
    return table.concat(parts, " and ")
end

-- ---------------------------------------------------------------------------- schedule

-- The schedule (cfg.schedule) as slots: { sec = seconds after local midnight, days = { [0..6] = true } } (0 = Sunday),
-- sorted by time. Two lines at the same time are merged. Local time = UTC + cfg.tz_offset_hours.
local OFF = (cfg.tz_offset_hours or 0) * 3600
local WEEKDAY = { sun = 0, mon = 1, tue = 2, wed = 3, thu = 4, fri = 5, sat = 6 }
local DAY_NAME = { [0] = "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function log(msg) pcall(eq.debug, ab.esc("[Pit Fights] " .. msg)) end

ab.slots = {}
do
    local by_sec = {}
    for i, s in ipairs(cfg.schedule or {}) do
        local h, mi = tonumber(s.hour), tonumber(s.min or 0)
        if not (h and mi and h >= 0 and h < 24 and mi >= 0 and mi < 60 and h == math.floor(h) and mi == math.floor(mi)) then
            log("schedule line " .. i .. " left out: hour 0-23 and min 0-59 needed")
        else
            local sec = h * 3600 + mi * 60
            local slot = by_sec[sec]
            if not slot then
                slot = { sec = sec, days = {} }
                by_sec[sec] = slot
                ab.slots[#ab.slots + 1] = slot
            end
            if s.days == nil or s.days == "daily" then
                for d = 0, 6 do slot.days[d] = true end
            elseif type(s.days) == "table" then
                for _, w in ipairs(s.days) do
                    local d = WEEKDAY[tostring(w):lower():sub(1, 3)]
                    if d then slot.days[d] = true else log("schedule line " .. i .. ": unknown day '" .. tostring(w) .. "'") end
                end
            else
                log("schedule line " .. i .. ": days must be \"daily\" or a list like { \"mon\", \"fri\" }")
            end
        end
    end
    table.sort(ab.slots, function(x, y) return x.sec < y.sec end)
end

local function local_day(t) return math.floor((t + OFF) / DAY) end
local function weekday(ld) return (ld + 4) % 7 end   -- day 0 (1 Jan 1970) was a Thursday

-- Fights per week, and fights in a week before weekday wd (for numbering fights in order)
local per_week, before_day = 0, {}
for d = 0, 6 do
    before_day[d] = per_week
    for _, s in ipairs(ab.slots) do if s.days[d] then per_week = per_week + 1 end end
end

-- The scheduled fight number for fight time `at` (consecutive fights have consecutive numbers), or nil if `at`
-- isn't a scheduled time (a GM test)
function ab.slot_index(at)
    for k, s in ipairs(ab.slots) do
        local n = at + OFF - s.sec
        if n % DAY == 0 then
            local ld = n / DAY
            local wd = weekday(ld)
            if s.days[wd] then
                local idx = math.floor((ld - wd) / 7) * per_week + before_day[wd]
                for j = 1, k - 1 do if ab.slots[j].days[wd] then idx = idx + 1 end end
                return idx
            end
        end
    end
end

function ab.is_scheduled(at) return ab.slot_index(at) ~= nil end

-- Scheduled fight times from `back` days before t to `ahead` days after (no GM test)
function ab.scheduled_near(t, back, ahead)
    local out, today = {}, local_day(t)
    for ld = today - back, today + ahead do
        local wd = weekday(ld)
        for _, s in ipairs(ab.slots) do
            if s.days[wd] then out[#out + 1] = ld * DAY + s.sec - OFF end
        end
    end
    return out
end

-- "daily at 7:00 PM Central" / "Mon, Wed and Fri at 7:00 PM Central; Sat at 2:00 PM Central"
function ab.schedule_text()
    local parts = {}
    for _, s in ipairs(ab.slots) do
        local days = {}
        for d = 0, 6 do if s.days[d] then days[#days + 1] = DAY_NAME[d] end end
        if #days > 0 then
            local h, mi = math.floor(s.sec / 3600), math.floor(s.sec % 3600 / 60)
            local time = string.format("%d:%02d %s %s", (h + 11) % 12 + 1, mi, h < 12 and "AM" or "PM", cfg.tz_label or "")
            local when = #days == 7 and "daily" or (#days == 1 and days[1]
                or table.concat(days, ", ", 1, #days - 1) .. " and " .. days[#days])
            parts[#parts + 1] = when .. " at " .. time:gsub("%s+$", "")
        end
    end
    if #parts == 0 then return "not scheduled" end
    return table.concat(parts, "; ")
end

-- ---------------------------------------------------------------------------- on / test / off

-- ab_mode: "on" (everyone), "test" (runs, but only GMs see the Bookie, bets and announcements) or "off" (nothing
-- runs; bets already placed still settle). Missing = off. Read at most every 5 s.
local mode_cache, mode_read_at = nil, -1
function ab.mode()
    local t = now()
    if t - mode_read_at >= 5 then
        local v = get("ab_mode")
        mode_cache, mode_read_at = (v == "on" or v == "test") and v or "off", t
    end
    return mode_cache
end
function ab.set_mode(v)
    set("ab_mode", v)
    mode_read_at = -1
end
function ab.is_gm(client) return client and client.valid and client:Admin() >= cfg.gm_status end
-- May this player see and use Pit Fights right now?
function ab.open_to(client)
    local mode = ab.mode()
    return mode == "on" or (mode == "test" and ab.is_gm(client))
end

-- Hides an NPC from players (invisible, untargetable) unless Pit Fights is on; called on its timer
local HIDE_LEVEL, NO_TARGET, HIDE_RACE = 200, 11, 127
function ab.apply_visibility(npc)
    local hide = ab.mode() ~= "on"
    if npc:GetEntityVariable("ab_hidden") == (hide and "1" or "0") then return end
    if npc:GetEntityVariable("ab_body") == "" then npc:SetEntityVariable("ab_body", tostring(npc:GetBodyType())) end
    -- Invisibility alone shows to anyone with see invisible, so the hidden NPC also wears the Invisible Man
    -- model. Untargetable comes from npc_types bodytype 11 (body type only reaches clients in the spawn packet).
    if npc:GetEntityVariable("ab_race") == "" then
        local r = npc:GetRace()
        npc:SetEntityVariable("ab_race", tostring(r == HIDE_RACE and (cfg.npc_race or 1) or r))
    end
    if hide then
        npc:SetInvisible(HIDE_LEVEL)
        npc:SetBodyType(NO_TARGET, false)
        npc:SendIllusionPacket({ race = HIDE_RACE })
        eq.set_timer("ab_hide_again", 1000)   -- the spawn packet can reach clients after the first one
    else
        npc:SetInvisible(0)
        local body = tonumber(npc:GetEntityVariable("ab_body")) or 1
        npc:SetBodyType(body == NO_TARGET and 1 or body, false)
        npc:SendIllusionPacket({ race = tonumber(npc:GetEntityVariable("ab_race")) or 1 })
    end
    npc:SetEntityVariable("ab_hidden", hide and "1" or "0")
end
-- Call from the NPC's event_timer
function ab.on_hide_timer(npc, timer)
    if timer ~= "ab_hide_again" then return false end
    eq.stop_timer(timer)
    if npc:GetEntityVariable("ab_hidden") == "1" then npc:SendIllusionPacket({ race = HIDE_RACE }) end
    return true
end

-- The GM test fight time, read at most every 5 s (data buckets aren't cached by the server: every read is a query)
local test_cache, test_read_at = nil, -1
function ab.test_at()
    local t = now()
    if t - test_read_at >= 5 then test_cache, test_read_at = tonumber(get("ab_test_at")), t end
    return test_cache
end
function ab.forget_test() test_read_at = -1 end

-- Fight times near now: the scheduled ones from three days back to eight ahead, plus a GM test fight if set
local function fight_times(t)
    local out = ab.scheduled_near(t, 3, 8)
    local test = ab.test_at()
    if test then out[#out + 1] = test end
    table.sort(out)
    return out
end

function ab.next_fight_at(t)
    t = t or now()
    for _, at in ipairs(fight_times(t)) do
        if at > t then return at end
    end
end

-- Fights that have started, newest first (for the arena and for settlement)
function ab.past_fight_times(t)
    t = t or now()
    local out = {}
    for _, at in ipairs(fight_times(t)) do
        if at <= t then table.insert(out, 1, at) end
    end
    return out
end

-- The fight running now (started, not yet settled), or nil; with seconds until it settles
function ab.fight_in_progress(t)
    t = t or now()
    local at = ab.past_fight_times(t)[1]
    if not at or t >= at + cfg.fight_seconds + cfg.settle_after + 60 then return nil end
    local m = ab.match(at)
    if not m or m.void or ab.is_settled(m) then return nil end
    return m, math.max(0, at + cfg.fight_seconds + cfg.settle_after - t)
end

-- Drops a pending GM test fight (bets already on it still settle when its time comes)
function ab.cancel_test()
    local at = ab.test_at()
    eq.delete_data("ab_test_at")
    eq.delete_data("ab_test_mu")
    ab.forget_test()
    return at
end

-- Weeks start Monday 00:00 UTC, shifted back by week_shift_hours so a Sunday-evening (US) fight, which is
-- Monday in UTC, still counts for the week it was played in
function ab.week_of(t) return math.floor((t - (cfg.week_shift_hours or 0) * 3600 - 4 * DAY) / WEEK) end

-- ---------------------------------------------------------------------------- matches

-- The roster: bosses that can be drawn (a key of letters and digits, a name, race and size, at least one damage
-- trait, not retired). A boss that fails is left out of new pairs and named in the zone log.
local DAMAGE = { burst = true, dot = true, drain = true, stun = true, enrage = true }
local function valid_boss(key, b)
    if type(key) ~= "string" or not key:match("^%w+$") or type(b) ~= "table" or not (b.name and b.race and b.size) then return false end
    for _, t in ipairs(b.traits or {}) do if DAMAGE[t.kind] then return true end end
    return false
end
ab.roster = {}
for key, b in pairs(cfg.bosses) do
    if valid_boss(key, b) then
        if not b.retired then ab.roster[#ab.roster + 1] = key end
    else
        pcall(eq.debug, ab.esc("[Pit Fights] boss '" .. tostring(key) .. "' left out: it needs a name, race, size and a damage trait"))
    end
end
table.sort(ab.roster)

-- A pair's posted odds (boss A's chance in percent): rating A / (A + B), rounded to cfg.odds.step, within min-max
function ab.odds_for(a, b)
    local o = cfg.odds or { min = 30, max = 70, step = 5 }
    local ra, rb = cfg.bosses[a].rating or 100, cfg.bosses[b].rating or 100
    local pct = math.floor(100 * ra / (ra + rb) / o.step + 0.5) * o.step
    return math.max(o.min, math.min(o.max, pct))
end

-- Every pair once per cycle, shuffled by a seed from the secret (so the order can't be worked out ahead), with no
-- boss two days running and a random side for each.
local cycle_cache = {}
local function cycle_order(c)
    local key = c .. ":" .. table.concat(ab.roster, ",")
    if cycle_cache.key == key then return cycle_cache.list end
    local list = {}
    for i = 1, #ab.roster do for j = i + 1, #ab.roster do list[#list + 1] = { ab.roster[i], ab.roster[j] } end end
    local s = ab.hash(ab.salt() or "arena", "cycle:" .. key) % 2147483646 + 1
    local function rand(n) s = (s * 16807) % 2147483647; return s % n + 1 end
    for i = #list, 2, -1 do local j = rand(i); list[i], list[j] = list[j], list[i] end
    local function clash(p, q) return p[1] == q[1] or p[1] == q[2] or p[2] == q[1] or p[2] == q[2] end
    for i = 2, #list do
        if clash(list[i - 1], list[i]) then
            for k = i + 1, #list do
                if not clash(list[i - 1], list[k]) then list[i], list[k] = list[k], list[i]; break end
            end
        end
    end
    for i, p in ipairs(list) do if rand(2) == 2 then list[i] = { p[2], p[1] } end end
    cycle_cache.key, cycle_cache.list = key, list
    return list
end

-- The pair for fight number d (ab.slot_index)
function ab.pair_for_index(d)
    local n = #ab.roster * (#ab.roster - 1) / 2
    if n < 1 then return nil end
    local p = cycle_order(math.floor(d / n))[d % n + 1]
    return p[1], p[2]
end

-- The match at fight time `at`: its pair and odds are stored the first time anyone looks, so later config edits
-- never change a match that is already posted. If a stored boss is no longer in the config, the match is called
-- off (m.void): no fight, and every bet on it is refunded.
local match_cache = {}
function ab.match(at)
    local id = tostring(at)
    if match_cache[id] then return match_cache[id] end
    local stored = get("ab_m_" .. id)
    local a, b, odds = stored:match("^(%w+)|(%w+)|(%d+)$")
    local void = false
    if a then
        void = not (cfg.bosses[a] and cfg.bosses[b])
    else
        if not ab.salt() then return nil end   -- no secret: nothing is posted (the order is seeded by it)
        if ab.test_at() == at then a, b = get("ab_test_mu"):match("^(%w+)|(%w+)$") end
        if not (a and a ~= b and cfg.bosses[a] and cfg.bosses[b]) then a, b = ab.pair_for_index(ab.slot_index(at) or math.floor(at / DAY)) end
        if not a then return nil end
        odds = ab.odds_for(a, b)
        set("ab_m_" .. id, a .. "|" .. b .. "|" .. odds, KEEP)
    end
    odds = tonumber(odds)
    local function name(k) return cfg.bosses[k] and cfg.bosses[k].name or k end
    local m = { id = id, at = at, a = a, b = b, odds = { a = odds, b = 100 - odds }, void = void,
                name = { a = name(a), b = name(b) } }
    match_cache[id] = m
    return m
end

function ab.matchup_text(m)
    return string.format("%s (%d%%) against %s (%d%%)", m.name.a, m.odds.a, m.name.b, m.odds.b)
end

-- ---------------------------------------------------------------------------- the secret result

-- The secret, written once by the SQL. Never created here: a transient empty read must not change results.
local salt_cache
function ab.salt()
    if salt_cache then return salt_cache end
    local s = get("ab_salt")
    if #s < 16 then return nil end
    salt_cache = s
    return s
end

-- 31-bit modular multiply without losing precision (Lua 5.1 numbers are doubles)
local P = 2147483647
local function mulmod(a, b)
    local hi, lo = math.floor(b / 65536), b % 65536
    return ((a * hi % P) * 65536 + a * lo) % P
end

-- Non-linear keyed hash: three rounds over the salt and the message with two multiplied states, so results
-- can't be solved back to the salt from observed outcomes the way a linear hash can.
function ab.hash(salt, msg)
    local str = salt .. "#" .. msg .. "#" .. salt
    local h1, h2 = 1234567, 7654321
    for _ = 1, 3 do
        for i = 1, #str do
            local c = str:byte(i)
            h1 = mulmod(h1 + c + 1, h2 % P + 7919)
            h2 = mulmod((h2 + h1) % P + 1, (h1 + c * 104729) % P + 3)
        end
    end
    return (h1 + mulmod(h2, 48271)) % P
end

-- "a" or "b" (nil if the salt is missing). Never shown to players before the fight; the arena script and the
-- Bookie compute the same answer.
function ab.winner(m)
    local salt = ab.salt()
    if not salt then return nil end
    return (ab.hash(salt, "win:" .. m.id .. ":" .. m.a .. ":" .. m.b) % 10000) < m.odds.a * 100 and "a" or "b"
end

function ab.loser_of(side) return side == "a" and "b" or "a" end

-- ---------------------------------------------------------------------------- bets

local function bet_key(m, char_id) return "ab_bet_" .. m.id .. "_" .. char_id end
local function pool_key(m, side, cur) return "ab_pool_" .. m.id .. "_" .. side .. "_" .. cur end

function ab.get_bet(m, char_id)
    local side, rest = get(bet_key(m, char_id)):match("^([ab]);(.*)$")
    if not side then return nil end
    return { side = side, amounts = parse_kv(rest) }
end

function ab.pool(m, side, cur) return tonumber(get(pool_key(m, side, cur))) or 0 end

local function add_pool(m, side, cur, amount)
    set(pool_key(m, side, cur), tostring(ab.pool(m, side, cur) + amount), KEEP)
end

local function add_bettor(m, char_id, name)
    local key = "ab_who_" .. m.id
    local list = get(key)
    if (("," .. list .. ","):find("," .. char_id .. ":", 1, true)) then return end
    set(key, (list == "" and "" or list .. ",") .. char_id .. ":" .. name, KEEP)
end

-- Matches with money on them that haven't settled (so a match can't drop out of view with stakes in it)
local function open_ids()
    local out = {}
    for id in get("ab_open"):gmatch("%d+") do out[#out + 1] = id end
    return out
end
local function set_open(ids) set("ab_open", table.concat(ids, ",")) end
local function mark_open(m)
    for _, id in ipairs(open_ids()) do if id == m.id then return end end
    local ids = open_ids(); ids[#ids + 1] = m.id; set_open(ids)
end
local function mark_closed(m)
    local keep = {}
    for _, id in ipairs(open_ids()) do if id ~= m.id then keep[#keep + 1] = id end end
    set_open(keep)
end

local function bettors(m)
    local out = {}
    for id, name in get("ab_who_" .. m.id):gmatch("(%d+):([^,]+)") do out[#out + 1] = { id = tonumber(id), name = name } end
    return out
end

local function has_funds(client, c, amount)
    if c.kind == "money" then return client:GetCarriedMoney() >= amount * 1000 end
    return client:GetAlternateCurrencyValue(c.id) >= amount
end

local function take(client, c, amount)
    if c.kind == "money" then return client:TakeMoneyFromPP(amount * 1000, true) end
    return client:RemoveAlternateCurrencyValue(c.id, amount)
end

local function give(client, c, amount)
    if amount <= 0 then return end
    if c.kind == "money" then client:AddMoneyToPP(0, 0, 0, amount, true)
    else client:AddAlternateCurrencyValue(c.id, amount) end
end

function ab.betting_open(m, t) return (t or now()) < m.at end

-- Returns ok, message
function ab.place_bet(client, m, side, c, amount)
    local char_id = client:CharacterID()
    if not ab.salt() or not ab.open_to(client) then return false, "The arena is closed today. Come back later." end
    if not ab.betting_open(m) then return false, "Betting on that fight is closed." end
    if m.void then return false, "That fight has been called off." end
    if not amount or amount ~= math.floor(amount) or amount <= 0 then return false, "Name a whole amount." end
    local bet = ab.get_bet(m, char_id)
    if bet and bet.side ~= side then
        return false, string.format("You already backed %s. You can add to that bet, not switch sides.", m.name[bet.side])
    end
    if amount < c.min then return false, string.format("The smallest bet is %s %s.", ab.commas(c.min), c.name) end
    local already = bet and bet.amounts[c.key] or 0
    if already + amount > c.cap then
        return false, string.format("The limit is %s %s a fight; you have %s on it already.", ab.commas(c.cap), c.name, ab.commas(already))
    end
    if not has_funds(client, c, amount) then return false, string.format("You don't have %s %s.", ab.commas(amount), c.name) end
    if not take(client, c, amount) then return false, "The coin didn't change hands. Try again." end
    local amounts = bet and bet.amounts or {}
    amounts[c.key] = already + amount
    set(bet_key(m, char_id), side .. ";" .. kv_string(amounts), KEEP)
    add_pool(m, side, c.key, amount)
    add_bettor(m, char_id, client:GetCleanName())
    mark_open(m)
    return true, string.format("%s %s on %s. Your bet on this fight: %s.", ab.commas(amount), c.name, m.name[side], ab.amounts_text(amounts))
end

-- GM test: money on a side from nobody (character 0), so payouts can be tested with one character
function ab.seed_pool(m, side, c, amount)
    add_pool(m, side, c.key, amount)
    mark_open(m)
end

-- ---------------------------------------------------------------------------- owed winnings

local function owed_key(char_id) return "ab_owed_" .. char_id end

-- "plat=5,shards=2;#1796#1797#": the amounts owed, then the last 20 matches already credited, in one value, so
-- a settlement rerun after a crash can never credit the same match twice
local function owed_parts(char_id)
    local kv, ids = get(owed_key(char_id)):match("^([^;]*);?(.*)$")
    return parse_kv(kv), ids or ""
end

function ab.owed(char_id) return (owed_parts(char_id)) end

local function credit(char_id, match_id, amounts)
    if char_id == 0 or not next(amounts) then return end
    local t, ids = owed_parts(char_id)
    if ids:find("#" .. match_id .. "#", 1, true) then return end
    for k, v in pairs(amounts) do if v > 0 then t[k] = (t[k] or 0) + v end end
    local list = {}
    for id in ids:gmatch("#(%d+)#") do list[#list + 1] = id end
    list[#list + 1] = match_id
    while #list > 20 do table.remove(list, 1) end
    set(owed_key(char_id), kv_string(t) .. ";#" .. table.concat(list, "##") .. "#")
end

-- Pays everything owed. Returns the amounts paid (empty table if nothing).
function ab.collect(client)
    local t, ids = owed_parts(client:CharacterID())
    if not next(t) then return t end
    set(owed_key(client:CharacterID()), ";" .. ids)   -- keep the list of credited matches
    for _, c in ipairs(cfg.currencies) do give(client, c, t[c.key] or 0) end
    return t
end

-- ---------------------------------------------------------------------------- weekly ladder

local function wk_key(week, char_id) return "ab_wk_" .. week .. "_" .. char_id end

function ab.week_record(week, char_id)
    local p, c, n = get(wk_key(week, char_id)):match("^(%d+);(%d+);(%d+)$")
    return { points = tonumber(p) or 0, correct = tonumber(c) or 0, picks = tonumber(n) or 0 }
end

-- Top entries: { {id, name, points, correct, picks}, ... }
function ab.week_top(week)
    local out = {}
    for id, name, p, c, n in get("ab_wktop_" .. week):gmatch("(%d+):([^:;]+):(%d+):(%d+):(%d+)") do
        out[#out + 1] = { id = tonumber(id), name = name, points = tonumber(p), correct = tonumber(c), picks = tonumber(n) }
    end
    table.sort(out, ab.ranks_above)   -- lists saved before the hit-rate change come back in the new order
    return out
end

-- Ranked by hit rate (correct / picks). Fewer than cfg.ladder_min_picks picks sorts below everyone who has
-- enough, so one lucky pick can't top the week. Ties: more correct picks, then more picks.
function ab.hit_rate(e) return e.picks > 0 and math.floor(e.correct * 100 / e.picks) or 0 end
function ab.qualifies(e) return e.picks >= (cfg.ladder_min_picks or 1) end
function ab.ranks_above(x, y)
    local qx, qy = ab.qualifies(x), ab.qualifies(y)
    if qx ~= qy then return qx end
    local rx, ry = x.correct * y.picks, y.correct * x.picks   -- exact compare of x.correct/x.picks vs y's
    if rx ~= ry then return rx > ry end
    if x.correct ~= y.correct then return x.correct > y.correct end
    if x.picks ~= y.picks then return x.picks > y.picks end
    return x.id < y.id
end

local function update_week_top(week, entries)
    local by_id = {}
    for _, e in ipairs(ab.week_top(week)) do by_id[e.id] = e end
    for _, e in ipairs(entries) do by_id[e.id] = e end
    local list = {}
    for _, e in pairs(by_id) do list[#list + 1] = e end
    table.sort(list, ab.ranks_above)
    local parts = {}
    for i = 1, math.min(10, #list) do
        local e = list[i]
        parts[#parts + 1] = string.format("%d:%s:%d:%d:%d", e.id, e.name, e.points, e.correct, e.picks)
    end
    set("ab_wktop_" .. week, table.concat(parts, ";"), tostring(8 * WEEK))
end

-- ---------------------------------------------------------------------------- reports

local report_cache, settled_cache = {}, {}

function ab.report(m)
    if report_cache[m.id] then return report_cache[m.id] end
    local r = get("ab_rep_" .. m.id)
    if r == "" then return nil end
    local lines = {}
    for line in r:gmatch("[^|]+") do lines[#lines + 1] = line end
    report_cache[m.id] = lines
    return lines
end

function ab.save_report(m, lines)
    set("ab_rep_" .. m.id, table.concat(lines, "|"), KEEP)
    report_cache[m.id] = lines
end

function ab.is_settled(m)
    if settled_cache[m.id] then return true end
    local done = get("ab_set_" .. m.id) ~= ""
    if done then settled_cache[m.id] = true end
    return done
end

-- ---------------------------------------------------------------------------- settlement

-- Server-wide: to everyone when on, to GMs only in test mode, to nobody when off
local function announce(msg)
    local mode = ab.mode()
    if mode == "on" then eq.world_wide_message(15, ab.esc("[Pit Fights] " .. msg))
    elseif mode == "test" then eq.world_wide_message(15, ab.esc("[Pit Fights test] " .. msg), cfg.gm_status) end
end

local function tell(char_id, msg)
    if char_id > 0 then eq.cross_zone_message_player_by_char_id(15, char_id, ab.esc(msg)) end
end

-- Pays out one match. Safe to run again after a crash part-way: each bettor is marked as paid in the same
-- step that credits them, and the match is marked settled only at the end.
function ab.settle(m)
    if ab.is_settled(m) then return end
    local w = ab.winner(m)
    if not w then return end   -- no salt: never settle on a guess
    local l = ab.loser_of(w)

    local pools, contested, any_contested = {}, {}, false
    for _, c in ipairs(cfg.currencies) do
        pools[c.key] = { a = ab.pool(m, "a", c.key), b = ab.pool(m, "b", c.key) }
        contested[c.key] = not m.void and pools[c.key].a > 0 and pools[c.key].b > 0
        any_contested = any_contested or contested[c.key]
    end

    local upset = m.odds[w] < 50
    local week = ab.week_of(m.at)
    local ranked = ab.is_scheduled(m.at)   -- GM test fights never count on the weekly ladder
    local ladder, winners, paid = {}, 0, {}
    for _, who in ipairs(bettors(m)) do
        local bet = ab.get_bet(m, who.id)
        if bet then
            local got, refund, counted = {}, {}, false
            for _, c in ipairs(cfg.currencies) do
                local stake = bet.amounts[c.key] or 0
                if stake > 0 then
                    if not contested[c.key] then
                        refund[c.key] = stake
                    else
                        counted = true
                        if bet.side == w then
                            -- whole numbers: the losing pool less the cut, shared by stake
                            local p = pools[c.key]
                            local pot = math.floor(p[l] * (100 - cfg.house_cut_pct) / 100)
                            got[c.key] = stake + math.floor(stake * pot / p[w])
                            paid[c.key] = (paid[c.key] or 0) + got[c.key]
                        end
                    end
                end
            end
            if counted and bet.side == w then winners = winners + 1 end
            local marker = "ab_paid_" .. m.id .. "_" .. who.id
            if get(marker) == "" then
                local all = {}
                for k, v in pairs(got) do all[k] = (all[k] or 0) + v end
                for k, v in pairs(refund) do all[k] = (all[k] or 0) + v end
                credit(who.id, m.id, all)
                if counted and ranked then
                    local r = ab.week_record(week, who.id)
                    r.picks = r.picks + 1
                    if bet.side == w then
                        r.correct = r.correct + 1
                        r.points = r.points + cfg.points_correct + (upset and cfg.points_upset or 0)
                    end
                    set(wk_key(week, who.id), r.points .. ";" .. r.correct .. ";" .. r.picks, tostring(8 * WEEK))
                end
                set(marker, "1", KEEP)
                local msg = m.void and string.format("[Pit Fights] %s against %s was called off. ", m.name.a, m.name.b)
                    or string.format("[Pit Fights] %s won. ", m.name[w])
                if next(got) then msg = msg .. "Your bet returns " .. ab.amounts_text(got) .. "."
                elseif counted then msg = msg .. "Your bet on " .. m.name[bet.side] .. " lost." end
                if next(refund) then
                    msg = msg .. (m.void and " Refunded: " or " Refunded (nobody took the other side): ") .. ab.amounts_text(refund) .. "."
                end
                if next(got) or next(refund) then msg = msg .. " Collect from the Pit Bookie in The Void." end
                msg = msg:gsub("%s+$", ""):gsub("  +", " ")
                tell(who.id, msg)
            end
            if counted and ranked then
                local r = ab.week_record(week, who.id)
                ladder[#ladder + 1] = { id = who.id, name = who.name, points = r.points, correct = r.correct, picks = r.picks }
            end
        end
    end
    if #ladder > 0 then update_week_top(week, ladder) end

    -- A new week: crown last week's best record
    local last_week = tonumber(get("ab_last_week"))
    if ranked and last_week and week > last_week then
        local top = ab.week_top(last_week)[1]
        if top and ab.qualifies(top) then
            announce(string.format("Weekly champion: %s, %d%% (%d of %d picks right).", top.name, ab.hit_rate(top), top.correct, top.picks))
        end
    end
    if ranked and (not last_week or week > last_week) then set("ab_last_week", tostring(week)) end
    set("ab_last", m.id, KEEP)
    set("ab_set_" .. m.id, m.void and "void" or w, KEEP)
    settled_cache[m.id] = true
    mark_closed(m)
    if m.void then
        if #bettors(m) > 0 then announce(string.format("%s against %s was called off. Every bet is refunded.", m.name.a, m.name.b)) end
        return
    end

    local line = string.format("%s defeats %s%s!", m.name[w], m.name[l], upset and string.format(" (an upset at %d%%)", m.odds[w]) or "")
    if any_contested then
        if winners == 0 then
            line = line .. " No one backed the winner; the pot goes to the house."
        else
            line = line .. string.format(" %d %s %s.", winners, winners == 1 and "winner collects" or "winners collect", ab.amounts_text(paid))
        end
    end
    if any_contested or ab.report(m) then announce(line) end
end

local done_at, failed = {}, {}

-- Settles every fight that has finished, oldest first: recent fights, plus every match with money on it
-- (called by the Bookie in The Void only)
function ab.settle_due(t)
    t = t or now()
    if eq.get_zone_instance_id() ~= 0 then return end
    local seen, due = {}, {}
    local function consider(at)
        if not at or seen[at] or done_at[at] or t < at + cfg.fight_seconds + cfg.settle_after then return end
        seen[at] = true
        local m = ab.match(at)
        if not m then return end
        if ab.is_settled(m) or (get("ab_who_" .. m.id) == "" and not ab.report(m)) then
            done_at[at] = true   -- settled, or past its time with nothing to settle: stop asking
        else
            due[#due + 1] = m
        end
    end
    for _, at in ipairs(ab.past_fight_times(t)) do consider(at) end
    for _, id in ipairs(open_ids()) do consider(tonumber(id)) end
    table.sort(due, function(x, y) return x.at < y.at end)
    -- One bad match must not stop the others (or jam the Bookie, which calls this on every say)
    local settled = 0
    for _, m in ipairs(due) do
        local ok, err = pcall(ab.settle, m)
        if ok and ab.is_settled(m) then settled = settled + 1 end
        if not ok and not failed[m.id] then
            failed[m.id] = true
            pcall(eq.debug, ab.esc("[Pit Fights] settling match " .. m.id .. " failed: " .. tostring(err)))
        end
    end
    return settled
end

-- ---------------------------------------------------------------------------- announcements

local function once(m, tag)
    local key = "ab_said_" .. m.id .. "_" .. tag
    if get(key) ~= "" then return false end
    set(key, "1", tostring(2 * DAY))
    return true
end

-- The [Watch the fight] link in arena announcements. Clicking it makes the player say "arena watch", which
-- the global player script (EVENT_SAY in global_player.pl) answers by moving them to the stands while the
-- gate bucket exists. The bucket holds the spot and expires two minutes after the fight.
local function watch_link() return "[" .. eq.say_link("arena watch", true, "Watch the fight") .. "]" end

local function open_gate(m, t)
    local s = cfg.spectate
    local ttl = m.at + cfg.fight_seconds + 120 - t
    if ttl > 0 then set("ab_gate", table.concat({ cfg.zone.zone_id, s[1], s[2], s[3], s[4] }, "|"), tostring(ttl)) end
end

-- Server-wide countdown (seconds before the fight); each goes out once, only when it's due (a GM test that
-- starts inside a window doesn't fire the earlier ones)
local COUNTDOWN = { 600, 300, 120, 60, 30, 10 }

local function countdown_text(m, s)
    if s == 120 then
        return string.format("%s and %s take the field! The fight starts in 2 minutes.", m.name.a, m.name.b)
    elseif s >= 60 then
        return string.format("%s in %d minute%s! Last bets with the Pit Bookie in The Void.", ab.matchup_text(m), s / 60, s == 60 and "" or "s")
    end
    return string.format("%d seconds until %s and %s fight!", s, m.name.a, m.name.b)
end

-- Called every few seconds by the Bookie
function ab.announce_tick(t)
    t = t or now()
    if ab.mode() == "off" then return end
    local at = ab.next_fight_at(t)
    local m = at and ab.match(at)
    local opened = false
    if m and not m.void then
        if t >= at - cfg.announce_before and t < at - cfg.open_before and once(m, "hour") then
            announce(string.format("In %s: %s. Place your bets with the Pit Bookie in The Void.",
                ab.duration(at - t), ab.matchup_text(m)))
        elseif t >= at - cfg.open_before and once(m, "open") then
            opened = true
            open_gate(m, t)
            announce(string.format("The arena is open: %s in %s. %s, and get your bets in with the Pit Bookie in The Void.",
                ab.matchup_text(m), ab.duration(at - t), watch_link()))
        end
        for _, s in ipairs(COUNTDOWN) do
            if t >= at - s and t < at - s + 15 and once(m, "c" .. s) then
                -- right after "the arena is open" (short GM tests), skip the countdown line that lands with it
                if not opened then
                    open_gate(m, t)
                    announce(countdown_text(m, s) .. " " .. watch_link())
                end
                break
            end
        end
    end
    local last = ab.past_fight_times(t)[1]
    local lm = last and ab.match(last)
    if lm and not lm.void and t < last + cfg.late_start and once(lm, "start") then
        local m = lm
        open_gate(m, t)
        announce(string.format("Bets are closed. %s and %s are fighting now! %s", m.name.a, m.name.b, watch_link()))
    end
end

return ab
