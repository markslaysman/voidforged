-- ============================================================================
-- EXODUS PAY (exodus_pay.lua)
-- Deploy to: lua_modules/exodus_pay.lua
-- Equivalent tier E, Chronal Mark banking, settlement, claims, records, titles, passport.
-- Pure functions take plain values; engine functions take `exo` (core) first, because this module
-- never requires core (core requires it). Style and the claim-before-pay pattern follow Hold the Line.
-- ============================================================================
local cfg = require("exodus_config")

local pay = {}

local RANK = { bronze = 1, silver = 2, gold = 3 }

function pay.commas(n)
    local s = tostring(math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end
local commas = pay.commas

-- "A, B and C" up to four names, then "A, B, C and 9 others"; bucket separators are stripped
function pay.short_names(names)
    local list = {}
    for i, n in ipairs(names) do list[i] = n end
    table.sort(list)
    local s
    if #list <= 4 then
        if #list <= 1 then s = list[1] or ""
        else s = table.concat(list, ", ", 1, #list - 1) .. " and " .. list[#list] end
    else
        s = table.concat(list, ", ", 1, 3) .. " and " .. (#list - 3) .. " others"
    end
    return (s:gsub("[|;]", ""))
end

-- ---------------------------------------------------------------------------- pure math
-- Rift trash HP at a tier (copied from rift_core): base x linear step x the high-tier ramp.
-- Tier 0 means "below tier 1" and is priced as tier 1.
function pay.trash_hp(c, tier)
    local t = c.pay.tier
    tier = math.max(1, tier)
    local ramp = 1
    local r = t.ramp
    if tier > r.from_tier then
        local f = math.min(1, (tier - r.from_tier) / (r.to_tier - r.from_tier))
        ramp = 1 + (r.max_mult - 1) * f
    end
    return t.base_hp * (1 + t.hp_step * (tier - 1)) * ramp
end

-- Highest tier (0..max) whose trash one character kills within kill_seconds; 0 if none.
-- trash_hp rises with tier, so a binary search is exact.
function pay.tier_for(c, dps_per_char)
    local t = c.pay.tier
    local budget = (dps_per_char or 0) * t.kill_seconds
    if pay.trash_hp(c, 1) > budget then return 0 end
    local lo, hi = 1, t.max
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if pay.trash_hp(c, mid) <= budget then lo = mid else hi = mid - 1 end
    end
    return lo
end

function pay.per_checkpoint(E)
    return 1 + math.floor((E or 0) / 10)
end

-- facts: { full_roster, guided, rescues_used, runner_escaped, bell, difficulty }
-- A guided answer caps the rating at Silver: that is the cost the guide link states when the raid chooses it.
function pay.rating_of(facts, c)
    c = c or cfg
    if not facts.full_roster then return "bronze" end
    if facts.guided or (facts.rescues_used or 0) > c.pay.gold_max_rescues then return "silver" end
    local objective
    if facts.difficulty == "heroic" then objective = facts.bell == true
    else objective = not facts.runner_escaped end
    return objective and "gold" or "silver"
end

function pay.settle_amount(c, bank, rating, difficulty, daily)
    local p = c.pay
    local mult = p.rating_mult[rating] or 1
    if difficulty == "heroic" and p.heroic_enabled then mult = mult * c.heroic.pay_mult end
    if daily and p.daily_enabled then mult = mult * p.daily_mult end
    return math.floor(bank * mult + 1e-9)
end

-- ---------------------------------------------------------------------------- bucket keys
local function k_paid(R, id) return "exo_paid_" .. R.run_key .. "_" .. id end
local function k_claim(id) return "exo_claim_" .. id end
local function k_daily(id) return "exo_daily_" .. id end
local function k_last(id) return "exo_last_" .. id end
-- The one writer of exo_last_<char> (the hub's "your last run" line): pay.settle writes the settlement summary,
-- core's run end overwrites it with the dated line; both keep it pay.last_seconds (30 days)
function pay.set_last(id, line)
    eq.set_data(k_last(id), line, tostring(require("exodus_config").pay.last_seconds or 2592000))
end

local function bracket_name(exo)
    local n = exo.n()
    local list = exo.cfg.size_brackets
    for _, b in ipairs(list) do
        if n <= b.max then return b.name end
    end
    return list[#list].name
end

local function client_of(exo, id)
    for _, m in ipairs(exo.members()) do
        if m.id == id then return m.client end
    end
    return nil
end

-- ---------------------------------------------------------------------------- banking
-- One checkpoint: every living member banks per_checkpoint(E). Calibration runs bank nothing unless test.
-- One member's bank for a checkpoint (nothing twice: R.bank_got[checkpoint][id]). Build 8: a member stepping
-- through the Way Out banks the exit checkpoint as they leave (pay.bank_one), the rest when the exit settles.
local function per_now(R)
    local n = pay.per_checkpoint(R.E or 0)
    if R.calibration and not R.test and not R.gm_pay then n = 0 end   -- (build 13: exo gm pay on pays it)
    if R.pay == "off" then n = 0 end   -- (exo gm pay off: nothing is banked or paid)
    return n
end

-- (build 14: by character id; c, the client, only for the message: a linkdead member banks unseen)
local function bank_id(exo, R, checkpoint, id, n, c)
    R.bank_got = R.bank_got or {}
    R.bank_got[checkpoint] = R.bank_got[checkpoint] or {}
    if R.bank_got[checkpoint][id] then return false end
    R.bank_got[checkpoint][id] = true
    R.bank[id] = (R.bank[id] or 0) + n
    R.bank_cps[id] = (R.bank_cps[id] or 0) + 1
    if c then
        exo.msg(c, 15, string.format("Checkpoint: %s. Banked %s %s (run total %s).",
            checkpoint, commas(n), exo.cfg.pay.currency_name, commas(R.bank[id])))
    else
        -- (banked while away: no message reaches them; kept for the report and the tests' bank invariant)
        R.bank_unseen = R.bank_unseen or {}
        R.bank_unseen[id] = R.bank_unseen[id] or {}
        R.bank_unseen[id][checkpoint] = n
    end
    return true
end
local function bank_member(exo, R, checkpoint, c, n) return bank_id(exo, R, checkpoint, c:CharacterID(), n, c) end

-- Build 14: who banks a checkpoint: every living member in the castle, every LINKDEAD member still inside the
-- return grace (not retired: away for a moment, the run carries them), and every member already out through the
-- Way Out (they left with the exit banked; nothing after it, bank_got keeps it once). Retired members bank nothing
-- more. Was: the living in the zone only (a member mid-crash missed the checkpoint for good).
function pay.bankers(exo, R)
    local out, seen = {}, {}
    for _, c in ipairs(exo.living_clients()) do
        local id = c:CharacterID()
        seen[id] = true
        out[#out + 1] = { id = id, c = c }
    end
    local ids = {}
    for id in pairs(R.roster or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local m = R.roster[id]
        if not seen[id] and m.status ~= "retired" and (m.status == "linkdead" or m.escaped) then
            out[#out + 1] = { id = id, c = client_of(exo, id) }
        end
    end
    return out
end

function pay.bank(exo, R, checkpoint)
    local n = per_now(R)
    R.bank = R.bank or {}
    local count = 0
    if n > 0 then
        R.bank_cps = R.bank_cps or {}
        for _, b in ipairs(pay.bankers(exo, R)) do
            if bank_id(exo, R, checkpoint, b.id, n, b.c) then count = count + 1 end
        end
    end
    exo.log("bank", { checkpoint = checkpoint, per = n, members = count })
    if exo.save then exo.save() end
end

function pay.bank_one(exo, R, checkpoint, client)
    local n = per_now(R)
    R.bank = R.bank or {}
    if n <= 0 then return end
    R.bank_cps = R.bank_cps or {}
    if bank_member(exo, R, checkpoint, client, n) then
        exo.log("bank", { checkpoint = checkpoint, per = n, members = 1, who = client:GetCleanName() })
    end
end

-- At settlement E is taken from the FINAL D (the ratchet only raises it): every checkpoint a member banked is
-- topped up to what per_checkpoint(final E) would have banked. A raid that held back during the sample is paid
-- for what it really did, and an honest raid whose D rose later is not underpaid for its early checkpoints.
function pay.top_up(exo, R)
    if not R.D or not R.bank_cps then return end
    -- (build 10: pay's D, scale.pay_d: the highest confirmed D, the sample's, or the D in force if still untested;
    -- a raise refuted by the next elite no longer pays. Was the highest D ever set.)
    R.E = pay.tier_for(exo.cfg, require("exodus_scale").pay_d(R) / exo.n())
    local per = pay.per_checkpoint(R.E)
    local total = 0
    for id, cps in pairs(R.bank_cps) do
        local want = cps * per
        local have = R.bank[id] or 0
        if want > have then
            R.bank[id] = want
            total = total + (want - have)
        end
    end
    if total > 0 then exo.log("bank_topup", { E = R.E, per = per, added = total }) end
end

-- ---------------------------------------------------------------------------- settlement
function pay.summary_line(exo, R, char_id, success, rating, amount)
    local p = exo.cfg.pay
    local diff = (R.difficulty == "heroic") and "Heroic" or "Normal"
    local head = string.format("Exodus, %s, %d raiders: ", diff, exo.n())
    local r = R.roster and R.roster[char_id]
    if not success then
        local why = type(R.result) == "string" and R.result or "failed"
        return head .. why .. ". " .. commas(amount or 0) .. " " .. p.currency_name
            .. ", banked at the checkpoints you reached."
    end
    local name = rating and (rating:sub(1, 1):upper() .. rating:sub(2)) or "Bronze"
    if r and not pay.finished(r) then
        -- (build 14) retired before the end: the checkpoints they were there for, no rating bonus, no titles
        return head .. "cleared, " .. name .. ", but your escape ended before the end (" .. tostring(r.retire_why or "withdrew")
            .. "). " .. commas(amount or 0) .. " " .. p.currency_name .. ", banked at the checkpoints you reached (no rating bonus)."
    end
    return head .. "cleared, " .. name .. ". " .. commas(amount or 0) .. " " .. p.currency_name .. "."
end

-- Build 14: a member who finished the escape: still on the roster at a successful end (in the castle, out through
-- the Way Out wherever they are now, or linkdead inside the return grace), not retired
function pay.finished(m)
    if not m or m.status == "retired" then return false end
    return m.status == "active" or m.status == "linkdead" or m.escaped ~= nil
end

-- Marker first (a lost grant is accepted over a duplicate), then pay or add to the claim. No TTL: a claim waits
-- for ever. Two runs' claims add up; both texts are kept (" + ").
local function add_claim(id, amount, text)
    local old = eq.get_data(k_claim(id)) or ""
    local prev = tonumber(old:match("^(%d+)|")) or 0
    local prev_text = old:match("^%d+|(.*)$")
    eq.set_data(k_claim(id), (prev + amount) .. "|" .. ((prev_text and prev_text ~= "") and (prev_text .. " + ") or "") .. text)
end

-- Pays banked marks at the end of a run; safe to call twice. Returns { [char_id] = amount } for this call.
function pay.settle(exo, R, success, rating)
    local c = exo.cfg
    local p = c.pay
    local ttl = tostring(c.instance_seconds)
    local paid = {}
    local ids = {}
    for id in pairs(R.roster) do ids[#ids + 1] = id end
    table.sort(ids)
    pay.top_up(exo, R)
    for _, id in ipairs(ids) do
        local key = k_paid(R, id)
        if (eq.get_data(key) or "") == "" then
            eq.set_data(key, "1", ttl)
            local bank = (R.bank and R.bank[id]) or 0
            -- (build 13: out through the Way Out counts as finished whatever their status after: at the hub they
            -- may be logged out or gone, and are paid in full by claim)
            local rm = R.roster[id]
            local finished = success and pay.finished(rm)
            local amount = bank
            local daily = false
            if bank > 0 and finished then
                if p.daily_enabled and (eq.get_data(k_daily(id)) or "") == "" then
                    eq.set_data(k_daily(id), tostring(exo.now()), tostring(p.daily_seconds))
                    daily = true
                end
                amount = pay.settle_amount(c, bank, rating, R.difficulty, daily)
            end
            paid[id] = amount
            local line = pay.summary_line(exo, R, id, success, rating, amount)
            pay.set_last(id, line)
            if amount > 0 then
                local text = line .. (daily and " Daily bonus applied." or "")
                local cl = client_of(exo, id)
                if cl then
                    cl:AddAlternateCurrencyValue(p.currency_id, amount)
                    exo.msg(cl, 15, text)
                else
                    add_claim(id, amount, text)
                    -- (build 14) wherever they are logged in now (eq.cross_zone_message_player_by_char_id, zone/
                    -- lua_general.cpp:2545); logged out: the Keeper tells and pays them when they come near or hail
                    local note = text .. " Hail the Herald of Events in The Void to collect it."
                    if eq.cross_zone_message_player_by_char_id then
                        pcall(eq.cross_zone_message_player_by_char_id, 15, id, (note:gsub("%%", "%%%%")))
                    end
                end
            end
        end
    end
    return paid
end

-- Pays and clears a pending claim (hub hail, core on enter_zone). Returns the amount paid.
function pay.claim(exo, client)
    local id = client:CharacterID()
    local titles = eq.get_data("exo_titles_" .. id) or ""
    if titles ~= "" then
        eq.delete_data("exo_titles_" .. id)
        for x in titles:gmatch("%d+") do pay.grant_title(exo, client, tonumber(x)) end
    end
    local v = eq.get_data(k_claim(id)) or ""
    local amount, text = v:match("^(%d+)|(.*)$")
    amount = tonumber(amount)
    if not amount then return 0 end
    eq.delete_data(k_claim(id))   -- first: no double claims
    if amount > 0 then
        client:AddAlternateCurrencyValue(exo.cfg.pay.currency_id, amount)
        exo.msg(client, 15, string.format("Claimed %s %s from the Herald of Events: %s", commas(amount),
            exo.cfg.pay.currency_name, text))
    end
    return amount
end

-- Build 14: what the Keeper holds for a character: amount (0 when none) and whether titles wait
function pay.pending(char_id)
    local v = eq.get_data(k_claim(char_id)) or ""
    local amount = tonumber(v:match("^(%d+)|")) or 0
    return amount, (eq.get_data("exo_titles_" .. char_id) or "") ~= ""
end

-- ---------------------------------------------------------------------------- records
function pay.parse_record(v)
    local rating, secs, names, epoch = (v or ""):match("^(%a+)|(%d+)|(.*)|(%d+)$")
    if not rating or not RANK[rating] then return nil end
    return { rating = rating, seconds = tonumber(secs), names = names, epoch = tonumber(epoch) }
end

-- Higher rating wins, then fewer seconds.
function pay.better(rating, seconds, old)
    if not old then return true end
    local a, b = RANK[rating] or 0, RANK[old.rating] or 0
    if a ~= b then return a > b end
    return seconds < old.seconds
end

-- Personal best for each finisher and the server best for this difficulty and size bracket.
-- Test runs pretend their size, so they never write records. Returns true on a new server best.
function pay.record(exo, R, rating, seconds)
    if R.test then return false end
    seconds = math.floor(seconds)
    local bracket = bracket_name(exo)
    local diff = R.difficulty
    local names, ids = {}, {}
    for id, m in pairs(R.roster) do
        if m.status == "active" then
            ids[#ids + 1] = id
            names[#names + 1] = m.name
        end
    end
    local value = string.format("%s|%d|%s|%d", rating, seconds, pay.short_names(names), exo.now())
    for _, id in ipairs(ids) do
        local key = "exo_mybest_" .. diff .. "_" .. bracket .. "_" .. id
        if pay.better(rating, seconds, pay.parse_record(eq.get_data(key))) then eq.set_data(key, value) end
    end
    local skey = "exo_best_" .. diff .. "_" .. bracket
    if pay.better(rating, seconds, pay.parse_record(eq.get_data(skey))) then
        eq.set_data(skey, value)
        if exo.cfg.announce_records then
            exo.tell_all(15, string.format("New Exodus record (%s, %s): %s in %d:%02d by %s.", diff, bracket,
                rating, math.floor(seconds / 60), seconds % 60, pay.short_names(names)))
        end
        return true
    end
    return false
end

-- ---------------------------------------------------------------------------- titles and passport
local function grant(exo, client, set)
    if set and not client:CheckTitle(set) then
        client:EnableTitleSet(set)
        exo.msg(client, 15, "A new title is yours: check your titles.")
        return true
    end
    return false
end

pay.grant_title = grant

function pay.titles(exo, R, client, rating)
    local t = exo.cfg.titles
    grant(exo, client, t.escapee)
    if R.difficulty == "heroic" and rating == "gold" then grant(exo, client, t.unseen) end
end

function pay.passport(client)
    pay.passport_id(client:CharacterID())
end
function pay.passport_id(char_id)
    eq.set_data("exo_passport_karnor_" .. char_id, "1")
end

-- Build 8: a finisher already out through the Way Out (at the hub when the run settles): the title sets wait in
-- exo_titles_<id> and are granted with the claim (Keeper hail, or entering the castle)
local function k_titles(id) return "exo_titles_" .. id end
function pay.pend_titles(exo, R, char_id, rating)
    local t = exo.cfg.titles
    local sets = { t.escapee }
    if R.difficulty == "heroic" and rating == "gold" then sets[#sets + 1] = t.unseen end
    local old = eq.get_data(k_titles(char_id)) or ""
    local list = {}
    for x in old:gmatch("%d+") do list[#list + 1] = x end
    for _, set in ipairs(sets) do if set then list[#list + 1] = tostring(set) end end
    eq.set_data(k_titles(char_id), table.concat(list, ","))
end

return pay
