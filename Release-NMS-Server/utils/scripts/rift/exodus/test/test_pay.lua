-- Unit tests for exodus_pay: pure math, then banking/settlement/claims/records through a fake core.
local cfg = require("exodus_config")
local pay = require("exodus_pay")

local failed = 0
local function check(group, ok, what)
    if not ok then failed = failed + 1; print("  FAIL " .. group .. ": " .. what) end
end
local function eqv(group, got, want, what) check(group, got == want, what .. " got " .. tostring(got) .. " want " .. tostring(want)) end
local function close(a, b) return math.abs(a - b) < 1e-6 end
local function done(group, f0)
    print(string.format("%-12s %s", group, failed == f0 and "ok" or "FAILED"))
end

-- fake engine -------------------------------------------------------------
local buckets, T = {}, 1000
local ttls, cz = {}, {}
eq = {
    get_data = function(k) return buckets[k] or "" end,
    set_data = function(k, v, ttl) buckets[k] = v; ttls[k] = ttl end,
    delete_data = function(k) buckets[k] = nil end,
    cross_zone_message_player_by_char_id = function(t, id, msg) cz[#cz + 1] = { id = id, text = msg } end,
}
local function fake_client(id, name)
    local c = { id = id, name = name, grants = {}, titles = {}, msgs = {} }
    function c:CharacterID() return self.id end
    function c:GetCleanName() return self.name end
    function c:AddAlternateCurrencyValue(cur, n) self.grants[#self.grants + 1] = { cur, n } end
    function c:CheckTitle(s) return self.titles[s] == true end
    function c:EnableTitleSet(s) self.titles[s] = true end
    return c
end
local function total(c) local t = 0 for _, g in ipairs(c.grants) do t = t + g[2] end return t end

local world
local function new_world(n)
    buckets = {}
    world = { clients = {}, told = {}, logs = {} }
    local roster = {}
    for i = 1, n do
        world.clients[i] = fake_client(i, "Name" .. i)
        roster[i] = { name = "Name" .. i, status = "active" }
    end
    world.R = { run_key = "7-100", difficulty = "normal", roster = roster, bank = {}, E = 75, start_n = n, test = false }
    world.exo = {
        cfg = cfg, now = function() return T end, n = function() return world.R.size_override or world.R.start_n end,
        msg = function(c, col, t) c.msgs[#c.msgs + 1] = t end,
        tell_all = function(col, t) world.told[#world.told + 1] = t end,
        log = function(ev, f) world.logs[#world.logs + 1] = ev end,
        members = function()
            local out = {}
            for id, m in pairs(world.R.roster) do
                out[#out + 1] = { id = id, name = m.name, status = m.status, client = world.clients[id] }
            end
            return out
        end,
        living_clients = function()
            local out = {}
            for id, m in pairs(world.R.roster) do
                if m.status == "active" and world.clients[id] then out[#out + 1] = world.clients[id] end
            end
            return out
        end,
    }
    return world
end

-- expected table ------------------------------------------------------------
local f0 = failed
local exp = {
    [0]   = { 1, 5, 6, 7, 11, 22 },
    [75]  = { 8, 40, 50, 60, 90, 180 },
    [250] = { 26, 130, 162, 195, 292, 585 },
    [500] = { 51, 255, 318, 382, 573, 1147 },
}
local on = { pay = {}, heroic = cfg.heroic }
for k, v in pairs(cfg.pay) do on.pay[k] = v end
on.pay.heroic_enabled, on.pay.daily_enabled = true, true
for E, row in pairs(exp) do
    local per = pay.per_checkpoint(E)
    eqv("table", per, row[1], "per E=" .. E)
    local bank = per * 5
    eqv("table", pay.settle_amount(cfg, bank, "bronze", "normal", false), row[2], "bronze " .. E)
    eqv("table", pay.settle_amount(cfg, bank, "silver", "normal", false), row[3], "silver " .. E)
    eqv("table", pay.settle_amount(cfg, bank, "gold", "normal", false), row[4], "gold " .. E)
    eqv("table", pay.settle_amount(on, bank, "gold", "heroic", false), row[5], "heroic gold " .. E)
    eqv("table", pay.settle_amount(on, bank, "gold", "heroic", true), row[6], "daily heroic gold " .. E)
end
done("table", f0)

-- flags on and off ---------------------------------------------------------
f0 = failed
eqv("flags", pay.settle_amount(cfg, 100, "gold", "heroic", true), 150, "flags off ignore heroic and daily")
eqv("flags", pay.settle_amount(on, 100, "bronze", "normal", true), 200, "daily only")
eqv("flags", pay.settle_amount(on, 100, "bronze", "heroic", false), 150, "heroic only")
eqv("flags", pay.settle_amount(on, 100, "bronze", "normal", false), 100, "plain")
local heroic_only = { pay = {}, heroic = cfg.heroic }
for k, v in pairs(cfg.pay) do heroic_only.pay[k] = v end
heroic_only.pay.heroic_enabled = true
eqv("flags", pay.settle_amount(heroic_only, 100, "bronze", "heroic", true), 150, "daily flag off, heroic on")
done("flags", f0)

-- trash_hp -----------------------------------------------------------------
f0 = failed
check("trash_hp", close(pay.trash_hp(cfg, 1), 14750), "tier 1")
check("trash_hp", close(pay.trash_hp(cfg, 300), 14750 * (1 + 0.15 * 299)), "tier 300 has no ramp yet")
check("trash_hp", close(pay.trash_hp(cfg, 400), 14750 * (1 + 0.15 * 399) * 1.2), "tier 400 half ramp")
check("trash_hp", close(pay.trash_hp(cfg, 500), 1566302.5), "tier 500 = " .. pay.trash_hp(cfg, 500))
done("trash_hp", f0)

-- tier_for -----------------------------------------------------------------
f0 = failed
local ks = cfg.pay.tier.kill_seconds
eqv("tier_for", pay.tier_for(cfg, 0), 0, "zero dps")
eqv("tier_for", pay.tier_for(cfg, 14749 / ks), 0, "just below tier 1")
eqv("tier_for", pay.tier_for(cfg, 14750 / ks), 1, "exactly tier 1")
eqv("tier_for", pay.tier_for(cfg, pay.trash_hp(cfg, 120) / ks), 120, "exactly tier 120")
eqv("tier_for", pay.tier_for(cfg, (pay.trash_hp(cfg, 120) + pay.trash_hp(cfg, 121)) / 2 / ks), 120, "between 120 and 121")
eqv("tier_for", pay.tier_for(cfg, pay.trash_hp(cfg, 400) / ks), 400, "tier 400 in the ramp")
eqv("tier_for", pay.tier_for(cfg, pay.trash_hp(cfg, 500) / ks), 500, "exactly 500")
eqv("tier_for", pay.tier_for(cfg, 1e9), 500, "above 500 caps")
done("tier_for", f0)

-- rating_of ----------------------------------------------------------------
f0 = failed
local function facts(t)
    local f = { full_roster = true, guided = false, rescues_used = 0, runner_escaped = false, bell = nil, difficulty = "normal" }
    for k, v in pairs(t) do f[k] = v end
    return f
end
eqv("rating_of", pay.rating_of(facts{}), "gold", "clean normal")
eqv("rating_of", pay.rating_of(facts{ full_roster = false }), "bronze", "someone retired")
-- guided caps at Silver (the cost the guide link states; was bronze, which contradicted that text)
eqv("rating_of", pay.rating_of(facts{ guided = true }), "silver", "guided")
eqv("rating_of", pay.rating_of(facts{ guided = true, full_roster = false }), "bronze", "guided and someone retired")
eqv("rating_of", pay.rating_of(facts{ rescues_used = 2 }), "gold", "rescues at the limit")
eqv("rating_of", pay.rating_of(facts{ rescues_used = 3 }), "silver", "rescues over")
eqv("rating_of", pay.rating_of(facts{ runner_escaped = true }), "silver", "runner escaped")
eqv("rating_of", pay.rating_of(facts{ difficulty = "heroic", bell = true }), "gold", "heroic bell right")
eqv("rating_of", pay.rating_of(facts{ difficulty = "heroic", bell = false }), "silver", "heroic bell wrong")
eqv("rating_of", pay.rating_of(facts{ difficulty = "heroic", bell = nil }), "silver", "heroic bell unanswered")
eqv("rating_of", pay.rating_of(facts{ difficulty = "heroic", bell = true, runner_escaped = true }), "gold", "heroic ignores runner")
done("rating_of", f0)

-- bank ---------------------------------------------------------------------
f0 = failed
local w = new_world(3)
w.R.roster[3].status = "retired"
pay.bank(w.exo, w.R, "lock")
eqv("bank", w.R.bank[1], 8, "member 1")
eqv("bank", w.R.bank[3], nil, "retired gets nothing")
pay.bank(w.exo, w.R, "towers")
eqv("bank", w.R.bank[2], 16, "second checkpoint adds")
check("bank", w.clients[1].msgs[1]:find("Checkpoint: lock. Banked 8 Chronal Marks (run total 8)", 1, true) ~= nil, "message text: " .. w.clients[1].msgs[1])
w = new_world(2)
w.R.calibration = true
pay.bank(w.exo, w.R, "lock")
eqv("bank", w.R.bank[1], nil, "calibration banks nothing")
w.R.test = true
pay.bank(w.exo, w.R, "lock")
eqv("bank", w.R.bank[1], 8, "calibration banks in test")
w = new_world(1)
w.R.E = nil
pay.bank(w.exo, w.R, "lock")
eqv("bank", w.R.bank[1], 1, "no E banks 1")
done("bank", f0)

-- settle -------------------------------------------------------------------
f0 = failed
w = new_world(3)
w.R.bank = { [1] = 40, [2] = 40, [3] = 40 }
w.R.roster[3].status = "retired"
local paid = pay.settle(w.exo, w.R, true, "gold")
eqv("settle", total(w.clients[1]), 60, "finisher gold")
eqv("settle", total(w.clients[3]), 40, "retired gets plain bank on a success")
eqv("settle", w.clients[1].grants[1][1], cfg.pay.currency_id, "currency id")
pay.settle(w.exo, w.R, true, "gold")
eqv("settle", #w.clients[1].grants, 1, "double settle pays once")
eqv("settle", #w.clients[3].grants, 1, "double settle pays once (retired)")
eqv("settle", paid[1], 60, "returned amount")
check("settle", buckets["exo_last_1"] and buckets["exo_last_1"]:find("cleared, Gold", 1, true), "summary stored")
-- failure: plain bank, no multiplier
w = new_world(2)
w.R.bank = { [1] = 40, [2] = 40 }
w.R.result = "time ran out"
pay.settle(w.exo, w.R, false, nil)
eqv("settle", total(w.clients[1]), 40, "failure pays the plain bank")
check("settle", buckets["exo_last_1"]:find("time ran out", 1, true) ~= nil, "failure summary")
-- zero bank: no grant
w = new_world(1)
pay.settle(w.exo, w.R, true, "gold")
eqv("settle", #w.clients[1].grants, 0, "zero bank pays nothing")
-- crash between marker and grant: no second pay
w = new_world(1)
w.R.bank = { [1] = 40 }
buckets["exo_paid_7-100_1"] = "1"
pay.settle(w.exo, w.R, true, "gold")
eqv("settle", #w.clients[1].grants, 0, "existing marker blocks payment")
-- daily bonus (flags on) applies once per 24 h
w = new_world(1)
w.exo.cfg = on
w.R.bank = { [1] = 40 }
pay.settle(w.exo, w.R, true, "bronze")
eqv("settle", total(w.clients[1]), 80, "first daily doubles")
w.R.run_key = "7-200"
pay.settle(w.exo, w.R, true, "bronze")
eqv("settle", total(w.clients[1]), 120, "second run in 24 h: plain")
-- daily stays unused on a failure
w = new_world(1)
w.exo.cfg = on
w.R.bank = { [1] = 40 }
pay.settle(w.exo, w.R, false, nil)
eqv("settle", buckets["exo_daily_1"], nil, "failure does not spend the daily")
done("settle", f0)

-- claims -------------------------------------------------------------------
f0 = failed
w = new_world(2)
w.R.bank = { [1] = 40, [2] = 40 }
local off = w.clients[2]
w.clients[2] = nil   -- member 2 is not in the zone
pay.settle(w.exo, w.R, true, "silver")
eqv("claim", total(off), 0, "offline not paid directly")
check("claim", (buckets["exo_claim_2"] or ""):match("^50|") ~= nil, "claim stored: " .. tostring(buckets["exo_claim_2"]))
eqv("claim", pay.claim(w.exo, fake_client(9, "None")), 0, "no claim")
eqv("claim", pay.claim(w.exo, off), 50, "claim pays")
eqv("claim", total(off), 50, "granted")
eqv("claim", buckets["exo_claim_2"], nil, "claim cleared")
eqv("claim", pay.claim(w.exo, off), 0, "second claim pays nothing")
eqv("claim", total(off), 50, "still 50")
-- sums with an existing claim
w = new_world(1)
w.R.bank = { [1] = 40 }
buckets["exo_claim_1"] = "10|older run"
local c1 = w.clients[1]
w.clients[1] = nil
pay.settle(w.exo, w.R, true, "bronze")
check("claim", buckets["exo_claim_1"]:match("^50|") ~= nil, "sums: " .. tostring(buckets["exo_claim_1"]))
eqv("claim", pay.claim(w.exo, c1), 50, "summed claim paid")
done("claim", f0)

-- build 14: away at the end ---------------------------------------------------
f0 = failed
-- banking: linkdead (inside the grace) and out through the Way Out bank unseen; retired does not; each once
w = new_world(4)
w.R.roster[2].status = "linkdead"; w.clients[2] = nil
w.R.roster[3].escaped = 500; w.clients[3] = nil
w.R.roster[4].status = "retired"; w.clients[4] = nil
w.R.bank_cps = {}
pay.bank(w.exo, w.R, "lock")
eqv("away", w.R.bank[1], 8, "in the castle")
eqv("away", w.R.bank[2], 8, "linkdead inside the grace banks")
eqv("away", w.R.bank[3], 8, "out through the Way Out banks")
eqv("away", w.R.bank[4], nil, "retired banks nothing")
pay.bank(w.exo, w.R, "lock")
eqv("away", w.R.bank[2], 8, "once per checkpoint")
-- settle: finished whether in the castle, linkdead or out; retired keeps the plain bank and is told why
w.R.bank = { [1] = 40, [2] = 40, [3] = 40, [4] = 40 }
w.R.roster[4].retire_why = "withdrew"
cz = {}
pay.settle(w.exo, w.R, true, "gold")
eqv("away", total(w.clients[1]), 60, "in person: gold")
check("away", buckets["exo_claim_2"]:match("^60|"), "linkdead: gold by claim " .. buckets["exo_claim_2"])
check("away", buckets["exo_claim_3"]:match("^60|"), "out: gold by claim")
check("away", buckets["exo_claim_4"]:match("^40|") and buckets["exo_claim_4"]:find("no rating bonus", 1, true)
    and buckets["exo_claim_4"]:find("withdrew", 1, true), "retired: plain bank, says why: " .. buckets["exo_claim_4"])
eqv("away", ttls["exo_claim_2"], nil, "a claim never expires")
eqv("away", #cz, 3, "each absent member is told wherever they are")
check("away", cz[1].id == 2 and cz[1].text:find("60 Chronal Marks", 1, true) and cz[1].text:find("Herald of Events", 1, true), "the line: " .. cz[1].text)
check("away", tonumber(ttls["exo_paid_7-100_2"]) >= cfg.instance_seconds, "the paid marker outlives any saved state (instance_seconds)")
-- two runs' claims add up and both texts stay
w.R.run_key = "7-101"
pay.settle(w.exo, w.R, true, "gold")
local v = buckets["exo_claim_2"]
check("away", v:match("^120|") and select(2, v:gsub("cleared, Gold", "")) == 2 and v:find(" + ", 1, true), "two runs add up: " .. v)
local back = fake_client(2, "Name2")
eqv("away", pay.pending(2), 120, "pending")
eqv("away", pay.claim(w.exo, back), 120, "both paid at once")
check("away", back.msgs[1]:find("Claimed 120 Chronal Marks", 1, true), "claimed line: " .. back.msgs[1])
eqv("away", pay.pending(2), 0, "nothing pending after")
-- titles wait without expiry
pay.pend_titles(w.exo, w.R, 2, "gold")
eqv("away", ttls["exo_titles_2"], nil, "titles never expire")
done("away", f0)

-- records ------------------------------------------------------------------
f0 = failed
w = new_world(8)
w.R.roster[1].name = "Zed|x;y"
eqv("record", pay.record(w.exo, w.R, "silver", 900), true, "first record")
eqv("record", buckets["exo_best_normal_6-11"]:match("^silver|900|") ~= nil, true, "stored in 6-11 bracket")
check("record", not buckets["exo_best_normal_6-11"]:find("[;x]|"), "names clean")
eqv("record", select(2, buckets["exo_best_normal_6-11"]:gsub("|", "")), 3, "four fields")
eqv("record", pay.record(w.exo, w.R, "silver", 950), false, "slower is not a record")
eqv("record", pay.record(w.exo, w.R, "silver", 800), true, "faster is")
eqv("record", pay.record(w.exo, w.R, "bronze", 100), false, "faster bronze loses to silver")
eqv("record", pay.record(w.exo, w.R, "gold", 1400), true, "slower gold beats silver")
check("record", buckets["exo_mybest_normal_6-11_1"]:match("^gold|1400|") ~= nil, "personal best")
eqv("record", #w.told, 3, "announced each server record")
w.R.difficulty = "heroic"
eqv("record", pay.record(w.exo, w.R, "bronze", 1500), true, "separate heroic board")
w.R.start_n = 30
eqv("record", pay.record(w.exo, w.R, "bronze", 1500), true, "separate bracket")
check("record", buckets["exo_best_heroic_24+"] ~= nil, "24+ bracket key")
w.R.size_override = 12
pay.record(w.exo, w.R, "bronze", 1500)
check("record", buckets["exo_best_heroic_12-23"] ~= nil, "size_override picks bracket")
w.R.test = true
eqv("record", pay.record(w.exo, w.R, "gold", 1), false, "test runs write no records")
-- retired members get no personal best
w = new_world(2)
w.R.roster[2].status = "retired"
pay.record(w.exo, w.R, "gold", 700)
eqv("record", buckets["exo_mybest_normal_6-11_2"], nil, "retired: none")
check("record", pay.parse_record("gold|700|A and B|5").names == "A and B", "parse")
done("record", f0)

-- titles and passport ------------------------------------------------------
f0 = failed
w = new_world(1)
local c = w.clients[1]
pay.titles(w.exo, w.R, c, "bronze")
check("titles", c.titles[cfg.titles.escapee] and not c.titles[cfg.titles.unseen], "escapee only")
w.R.difficulty = "heroic"
pay.titles(w.exo, w.R, c, "silver")
check("titles", not c.titles[cfg.titles.unseen], "heroic silver: no unseen")
pay.titles(w.exo, w.R, c, "gold")
check("titles", c.titles[cfg.titles.unseen], "heroic gold: unseen")
local n = #c.msgs
pay.titles(w.exo, w.R, c, "gold")
eqv("titles", #c.msgs, n, "no repeat message")
pay.passport(c)
eqv("titles", buckets["exo_passport_karnor_1"], "1", "passport")
eqv("titles", pay.commas(1147), "1,147", "commas")
eqv("titles", pay.commas(1566302.5), "1,566,302", "commas big")
done("titles", f0)

-- top-up to the final D ----------------------------------------------------
f0 = failed
w = new_world(2)
local ks2 = cfg.pay.tier.kill_seconds
w.R.E = 75
w.R.D = pay.trash_hp(cfg, 75) / ks2 * 2
pay.bank(w.exo, w.R, "lock")
w.R.roster[2].status = "retired"
pay.bank(w.exo, w.R, "towers")           -- member 2 gone: banks one checkpoint only
eqv("topup", w.R.bank[1], 2 * pay.per_checkpoint(75), "two at E 75")
-- the ratchet raised D to tier 250 per member: every banked checkpoint is topped up to the final tier
w.R.D = pay.trash_hp(cfg, 250) / ks2 * 2
pay.top_up(w.exo, w.R)
eqv("topup", w.R.E, 250, "E from the final D")
eqv("topup", w.R.bank[1], 2 * pay.per_checkpoint(250), "member 1 topped up")
eqv("topup", w.R.bank[2], 1 * pay.per_checkpoint(250), "member 2: only what they banked")
local b1 = w.R.bank[1]
pay.top_up(w.exo, w.R)
eqv("topup", w.R.bank[1], b1, "idempotent")
done("topup", f0)

print(failed == 0 and "ALL PAY TESTS PASSED" or (failed .. " FAILURES"))
if failed > 0 then return false end
