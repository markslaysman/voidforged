-- Unit tests for exodus_scale: the pure math, then the engine half against small fake exo / R / npc / client
-- tables. Run: python test/run.py test/test_scale.lua

local cfg = require("exodus_config")
local pay_calls = {}
package.loaded["exodus_pay"] = {
    tier_for = function(c, dps) pay_calls[#pay_calls + 1] = dps; return 77 end,
}
package.loaded["exodus_scale"] = nil
local scale = require("exodus_scale")

local failures, count = 0, 0
local function test(name, fn)
    count = count + 1
    local ok, err = pcall(fn)
    if ok then print("ok   " .. name) else failures = failures + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end
local function eq_(a, b, what)
    if a ~= b then error(string.format("%s: expected %s, got %s", what or "value", tostring(b), tostring(a)), 2) end
end
local function near(a, b, what)
    if math.abs(a - b) > 1e-6 then error(string.format("%s: expected %s, got %s", what or "value", tostring(b), tostring(a)), 2) end
end

-- ---------------------------------------------------------------------------- fakes
local function fake_client(char_id, max_hp)
    local c = { valid = true, char_id = char_id, max_hp = max_hp }
    function c:IsClient() return true end
    function c:CastToClient() return self end
    function c:CharacterID() return self.char_id end
    function c:GetMaxHP() return self.max_hp end
    function c:GetHP() return self.hp or self.max_hp end
    function c:GetOwnerID() return 0 end
    function c:IsPet() return false end
    return c
end

local function fake_pet(owner, owner_entity_id)
    local p = { valid = true }
    function p:IsClient() return false end
    function p:IsPet() return true end
    function p:GetOwnerID() return owner and owner_entity_id or 0 end
    function p:GetOwner() return owner end
    return p
end

local function fake_npc(id)
    local n = { valid = true, id = id, stats = { max_hp = "1000", min_hit = "10", max_hit = "20" }, hp = 1000,
                abilities = {}, hate = {} }
    function n:GetID() return self.id end
    function n:IsClient() return false end
    function n:GetOwnerID() return 0 end
    function n:ModifyNPCStat(k, v)
        assert(type(v) == "string", "stat " .. k .. " not a string")
        assert(not v:find("[eE%.]"), "stat " .. k .. " not a plain integer: " .. v)
        self.stats[k] = v
        -- mirror NPC::ModifyNPCStat: max_hp lowers current HP only; min/max keep min <= max
        if k == "max_hp" then self.hp = math.min(self.hp, tonumber(v)) end
        if k == "min_hit" and tonumber(self.stats.max_hit) < tonumber(v) then self.stats.max_hit = v end
        if k == "max_hit" and tonumber(self.stats.min_hit) > tonumber(v) then self.stats.min_hit = v end
    end
    function n:GetMaxHP() return tonumber(self.stats.max_hp) end
    function n:SetHP(hp) self.hp = hp end
    function n:SetSpecialAbility(a, v) self.abilities[a] = v end
    function n:GetHateList()
        local i, list = 0, self.hate
        return { entries = function() i = i + 1; local m = list[i]; return m and { ent = m } or nil end }
    end
    return n
end

local function fake_exo(opts)
    local x = { cfg = cfg, t = 1000, size = opts.n or 6, living = opts.living or {}, mobs = opts.mobs or {},
                logs = {}, fails = {}, told = {} }
    x.rolls = {}
    function x.now() return x.t end
    function x.rand(a, b) x.rolls[#x.rolls + 1] = { a, b }; return x.pick and x.pick(a, b) or a end
    function x.n() return x.size end
    function x.living_clients() return x.living end
    function x.mob(id) return x.mobs[id] end
    function x.log(ev, f) x.logs[#x.logs + 1] = { ev = ev, f = f } end
    function x.fail(r) x.fails[#x.fails + 1] = r end
    function x.tell_all(color, text) x.told[#x.told + 1] = text end
    return x
end

local function fake_R()
    return { difficulty = "normal", stage = "captains", mobs = {},
             roster = { [1] = { name = "A", status = "active" }, [2] = { name = "B", status = "active" },
                        [3] = { name = "C", status = "retired" } } }
end

-- ---------------------------------------------------------------------------- pure
test("middle_two worked example: 300k 480k 520k 1.5M over 5 s = 100k DPS", function()
    eq_(scale.middle_two({ 1500000, 300000, 520000, 480000 }, 5), 100000)
end)
test("middle_two does not reorder the caller's bins", function()
    local b = { 4, 1, 3, 2 }
    scale.middle_two(b, 1)
    eq_(b[1], 4); eq_(b[4], 2)
end)
test("middle_two odd count uses the middle bin", function() eq_(scale.middle_two({ 9, 1, 5 }, 5), 1) end)
test("middle_two beyond 2^31 stays exact", function()
    eq_(scale.middle_two({ 3e10, 4e10, 5e10, 6e10 }, 5), 9e9)
end)
test("clamp inside the band", function()
    local v, s = scale.clamp(100, 100, 75, 125); eq_(v, 100); eq_(s, nil)
end)
test("clamp lower edge exactly 75% is not clamped", function()
    local v, s = scale.clamp(75, 100, 75, 125); eq_(v, 75); eq_(s, nil)
end)
test("clamp upper edge exactly 125% is not clamped", function()
    local v, s = scale.clamp(125, 100, 75, 125); eq_(v, 125); eq_(s, nil)
end)
test("clamp below", function() local v, s = scale.clamp(10, 100, 75, 125); eq_(v, 75); eq_(s, "low") end)
test("clamp above", function() local v, s = scale.clamp(1e12, 100, 75, 125); eq_(v, 125); eq_(s, "high") end)
test("median odd", function() eq_(scale.median({ 5, 1, 3 }), 3) end)
test("median even", function() eq_(scale.median({ 4, 1, 3, 2 }), 2.5) end)
test("median single and empty", function() eq_(scale.median({ 7 }), 7); eq_(scale.median({}), nil) end)
test("bracket edges", function()
    eq_(scale.bracket(cfg, 1), "6-11"); eq_(scale.bracket(cfg, 11), "6-11"); eq_(scale.bracket(cfg, 12), "12-23")
    eq_(scale.bracket(cfg, 23), "12-23"); eq_(scale.bracket(cfg, 24), "24+"); eq_(scale.bracket(cfg, 72), "24+")
    eq_(scale.bracket(cfg, 500), "24+")
end)

-- ---------------------------------------------------------------------------- sample
local function sample_setup()
    local a, b, c = fake_client(1, 100000), fake_client(2, 200000), fake_client(3, 900000)
    local veyr = fake_npc(50)
    local exo = fake_exo({ n = 2, living = { a, b }, mobs = { [50] = veyr } })
    local R = fake_R()
    R.mobs[50] = { kind = "veyr" }
    scale.apply(exo, R, veyr, "veyr")   -- D unset: starts the sample
    return exo, R, veyr, a, b, c
end
local function hit(scale_, exo, R, veyr, who, dmg) scale_.on_npc_damage(exo, R, { self = veyr, other = who, damage = dmg, entity_id = 9 }) end

test("apply before D starts the sample on Veyr only", function()
    local exo, R, veyr = sample_setup()
    eq_(R.sample.veyr_id, 50)
    eq_(veyr.stats.max_hp, "1000000000000000", "sample hp")
    eq_(veyr.hp, 1000000000000000, "full hp")
    eq_(#R.sample.bins, 4)
    eq_(R.sample.opened_at, nil)
    eq_(veyr.abilities[13], 1, "hard cc immune")
    local s = fake_npc(51)
    scale.apply(exo, R, s, "sentry")
    eq_(s.stats.max_hp, "1000", "sentry untouched before D")
end)

test("on_npc_damage: eligibility, window and bins", function()
    local exo, R, veyr, a, b, c = sample_setup()
    hit(scale, exo, R, veyr, c, 999)                       -- retired: ignored
    hit(scale, exo, R, veyr, fake_pet(nil), 999)           -- ownerless pet
    hit(scale, exo, R, veyr, fake_npc(77), 999)            -- npc (no IsClient): guard below
    eq_(R.sample.opened_at, nil, "not opened by ineligible hits")
    hit(scale, exo, R, veyr, a, 0)                         -- non-positive
    eq_(R.sample.opened_at, nil, "not opened by 0 damage")
    hit(scale, exo, R, veyr, a, 100)                       -- opens at t=1000, bin 1
    eq_(R.sample.opened_at, 1000)
    exo.t = 1004; hit(scale, exo, R, veyr, fake_pet(b, 12), 50)   -- pet of active b: bin 1
    exo.t = 1005; hit(scale, exo, R, veyr, b, 7)           -- bin 2
    exo.t = 1019; hit(scale, exo, R, veyr, a, 3)           -- bin 4
    exo.t = 1020; hit(scale, exo, R, veyr, a, 1000)        -- past the window: dropped
    eq_(R.sample.bins[1], 150); eq_(R.sample.bins[2], 7); eq_(R.sample.bins[3], 0); eq_(R.sample.bins[4], 3)
    local other = fake_npc(60)
    scale.on_npc_damage(exo, R, { self = other, other = a, damage = 5 })
    eq_(R.sample.bins[4], 3, "other npcs do not count")
end)

test("tick locks D, H, E and Veyr after the window (unclamped = calibration)", function()
    local exo, R, veyr, a, b = sample_setup()
    veyr.hate = { a }
    local bins = { 300000, 480000, 520000, 1500000 }
    for i, d in ipairs(bins) do exo.t = 1000 + (i - 1) * 5; hit(scale, exo, R, veyr, a, d) end
    scale.tick(exo, R, 1019)
    eq_(R.D, nil, "not before 20 s")
    scale.tick(exo, R, 1020)
    eq_(R.D_raw, 100000); eq_(R.D, 100000); eq_(R.calibration, true)
    eq_(R.H, 150000, "median of 100k and 200k")
    eq_(R.E, 77); eq_(pay_calls[#pay_calls], 50000, "tier_for gets D per character")
    eq_(veyr.stats.max_hp, string.format("%.0f", 100000 * cfg.mobs.veyr.focus))
    eq_(veyr.hp, 100000 * cfg.mobs.veyr.focus, "veyr full")
    eq_(veyr.stats.min_hit, "12000"); eq_(veyr.stats.max_hit, "18000")   -- elite 8-12 percent of H
    eq_(veyr.stats.attack_delay, "30")
    eq_(R.sample, nil)
    eq_(exo.told[1], "The castle has taken your measure.")
    eq_(exo.logs[#exo.logs].ev, "sample"); eq_(exo.logs[#exo.logs].f.bins5s, "300000/480000/520000/1500000")
    eq_(#exo.fails, 0)
end)

test("tick clamps to the bracket reference", function()
    local exo, R, veyr, a = sample_setup()
    veyr.hate = { a }
    cfg.sample.reference_dps_per_char["6-11"] = 20000   -- ref total 40k, band 30k..50k
    for i, d in ipairs({ 300000, 480000, 520000, 1500000 }) do exo.t = 1000 + (i - 1) * 5; hit(scale, exo, R, veyr, a, d) end
    scale.tick(exo, R, 1020)
    cfg.sample.reference_dps_per_char["6-11"] = nil
    eq_(R.D_raw, 100000); eq_(R.D, 50000); eq_(R.calibration, false)
    eq_(exo.logs[#exo.logs].f.clamp, "high")
end)

test("floor: a tiny sample voids the run", function()
    local exo, R, veyr, a = sample_setup()
    veyr.hate = { a }
    hit(scale, exo, R, veyr, a, 10)
    scale.tick(exo, R, 1020)
    eq_(exo.fails[1], "void: no damage sample"); eq_(R.D, nil)
end)

test("lock clamps high and low, with huge numbers as plain strings", function()
    local exo, R, veyr = sample_setup()
    cfg.sample.reference_dps_per_char["6-11"] = 1e9      -- ref total 2e9, band 1.5e9..2.5e9
    scale.lock(exo, R, 9e9)
    eq_(R.D, 2.5e9); eq_(R.calibration, false); eq_(exo.logs[#exo.logs].f.clamp, "high")
    eq_(veyr.stats.max_hp, string.format("%d", 2.5e9 * cfg.mobs.veyr.focus), "2.5e9 x focus written without exponent")
    local exo2, R2 = sample_setup()
    scale.lock(exo2, R2, 1e8)
    cfg.sample.reference_dps_per_char["6-11"] = nil
    eq_(R2.D, 1.5e9); eq_(exo2.logs[#exo2.logs].f.clamp, "low")
end)

test("tick: Veyr gone voids at once; nobody on him voids after the grace seconds", function()
    local exo, R, veyr, a = sample_setup()
    hit(scale, exo, R, veyr, a, 100)
    veyr.hate = { fake_pet(a, 3) }                       -- a's pet still on him: fine
    scale.tick(exo, R, 1005)
    eq_(#exo.fails, 0)
    local g = cfg.sample.grace_seconds
    veyr.hate = {}
    scale.tick(exo, R, 1006)
    eq_(#exo.fails, 0, "first empty second: grace")
    veyr.hate = { a }                                    -- back on him: the grace resets
    scale.tick(exo, R, 1007)
    veyr.hate = {}
    for t = 1008, 1008 + g - 1 do scale.tick(exo, R, t) end
    eq_(#exo.fails, 0, "still within " .. g .. " s")
    scale.tick(exo, R, 1008 + g)
    eq_(exo.fails[1], "void: sample interrupted"); eq_(R.sample, nil)
    scale.tick(exo, R, 1009 + g)
    eq_(#exo.fails, 1, "fails once")
    local exo2, R2, veyr2, a2 = sample_setup()
    hit(scale, exo2, R2, veyr2, a2, 100)
    exo2.mobs[50] = nil
    scale.tick(exo2, R2, 1003)
    eq_(exo2.fails[1], "void: sample interrupted")
end)

test("tick does nothing before the first hit", function()
    local exo, R = sample_setup()
    scale.tick(exo, R, 5000)
    eq_(#exo.fails, 0); eq_(R.D, nil)
end)

-- ---------------------------------------------------------------------------- apply
test("apply after D: hp, hit band, heroic mult, delay", function()
    local exo = fake_exo({})
    local R = fake_R(); R.D = 3e9; R.H = 1000000
    local n = fake_npc(70)
    scale.apply(exo, R, n, "thane")
    eq_(n.stats.max_hp, string.format("%d", 3e9 * cfg.mobs.thane.focus)); eq_(n.hp, 3e9 * cfg.mobs.thane.focus)
    eq_(n.stats.min_hit, "100000"); eq_(n.stats.max_hit, "150000"); eq_(n.stats.attack_delay, "32")   -- thane 10-15
    eq_(n.abilities[15], 1, "thane stun immune")
    R.difficulty = "heroic"
    local s = fake_npc(71)
    scale.apply(exo, R, s, "sentry")
    eq_(s.stats.min_hit, "46000"); eq_(s.stats.max_hit, "80500")   -- trash 4-7 percent x 1.15
    eq_(s.abilities[15], nil, "sentry not cc immune")
end)

test("apply: herald never melees; props untouched", function()
    local exo = fake_exo({})
    local R = fake_R(); R.D = 1e6; R.H = 50000
    local h = fake_npc(72)
    scale.apply(exo, R, h, "herald")
    eq_(h.abilities[39], 1, "DisableMelee"); eq_(h.stats.max_hp, "6000000")
    eq_(h.stats.min_hit, "10", "hit band left alone")
    local p = fake_npc(73)
    scale.apply(exo, R, p, "standard")
    eq_(p.stats.max_hp, "1000")
end)

-- ---------------------------------------------------------------------------- guaranteed damage
local function dmg_setup(difficulty)
    local exo = fake_exo({})
    local R = fake_R(); R.difficulty = difficulty or "normal"; R.stage = "towers"
    R.mobs = { [5] = { kind = "sentry" }, [6] = { kind = "veyr" }, [7] = { kind = "thane" }, [8] = { kind = "herald" },
               [9] = { kind = "hound" } }
    return exo, R
end

test("share: percent of the victim's own max HP, heroic factor, ceiling, at least 1", function()
    eq_(scale.share(cfg, "normal", 100000, 7), 7000)
    eq_(scale.share(cfg, "heroic", 100000, 7), 8050)
    eq_(scale.share(cfg, "normal", 100000, 90), 60000, "Normal ceiling 60")
    eq_(scale.share(cfg, "heroic", 100000, 90), 69000, "Heroic ceiling 60 x 1.15")
    eq_(scale.share(cfg, "normal", 10, 4), 1, "at least 1")
    eq_(scale.share(cfg, "heroic", 50000, 16), 9200, "16 x 50000 x 1.15 is 9200, not 9199")
    local check_ceiling = cfg.damage.ceiling * cfg.heroic.hit_mult
    assert(check_ceiling < 100, "a member at full HP can never die to one event hit")
end)

test("roll: integer basis points within the band", function()
    local exo = fake_exo({})
    eq_(scale.roll(exo, { 4, 7 }), 4); eq_(exo.rolls[1][1], 400); eq_(exo.rolls[1][2], 700)
    exo.pick = function(a, b) return b end
    eq_(scale.roll(exo, { 8, 12 }), 12)
end)

test("melee from each class lands its band of the victim's max HP, whatever the engine made of it", function()
    for _, difficulty in ipairs({ "normal", "heroic" }) do
        local mult = difficulty == "heroic" and 1.15 or 1
        local exo, R = dmg_setup(difficulty)
        local c = fake_client(1, 200000)
        for _, case in ipairs({ { 5, "trash", 4, 7 }, { 6, "elite", 8, 12 }, { 7, "thane", 10, 15 } }) do
            local id, class, lo, hi = case[1], case[2], case[3], case[4]
            exo.pick = function(a) return a end
            -- a rune swallowed it (DMG_RUNE -6), a spell rune made it 0, or it landed for 188
            for _, raw in ipairs({ -6, 0, 188, 5000000 }) do
                eq_(scale.on_player_damage(exo, R, c, { entity_id = id, damage = raw, spell_id = 65535 }),
                    math.floor(200000 * lo / 100 * mult + 1e-6), difficulty .. " " .. class .. " low from " .. raw)
            end
            exo.pick = function(a, b) return b end
            eq_(scale.on_player_damage(exo, R, c, { entity_id = id, damage = 1, spell_id = 0 }),
                math.floor(200000 * hi / 100 * mult + 1e-6), difficulty .. " " .. class .. " high")
        end
        local st = R.capstats.towers
        eq_(st.trash.hits, 5); eq_(st.elite.hits, 5); eq_(st.thane.hits, 5)
        near(st.trash.largest_pct, 7 * mult, "largest pct"); near(st.thane.total_pct, (4 * 10 + 15) * mult, "total pct")
    end
end)

test("not ours: other attackers, damage shields, non-members, unmarked spells, runners", function()
    local exo, R = dmg_setup()
    local c = fake_client(1, 100000)
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 99, damage = 50000, spell_id = 0 }), 0, "not an event mob")
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 5, damage = 50, is_damage_shield = true }), 0, "damage shield")
    eq_(scale.on_player_damage(exo, R, fake_client(3, 100000), { entity_id = 5, damage = 50, spell_id = 0 }), 0, "retired")
    eq_(scale.on_player_damage(exo, R, fake_client(4, 100000), { entity_id = 5, damage = 50, spell_id = 0 }), 0, "not on the roster")
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 5, damage = 50, spell_id = 334 }), 0, "an unmarked spell")
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 8, damage = 50, spell_id = 0 }), 0, "a herald never melees")
    eq_(R.capstats, nil, "nothing counted")
end)

test("a marked special lands its exact amount; another victim of the same npc is plain melee", function()
    local exo, R = dmg_setup()
    local c, other = fake_client(1, 100000), fake_client(2, 80000)
    R.special_hit = { [7] = { char_id = 1, amount = 40000, class = "judgment" } }
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 7, damage = 0, spell_id = 2508 }), 40000)
    eq_(R.special_hit[7].landed, 40000, "landed noted")
    eq_(scale.on_player_damage(exo, R, other, { entity_id = 7, damage = 10, spell_id = 65535 }), 8000, "thane melee 10")
    near(R.capstats.towers.judgment.largest_pct, 40, "judgment pct")
end)

test("during Veyr's sample a hit leaves at least min_hp_pct; after the lock it does not", function()
    local exo, R = dmg_setup()
    R.D, R.sample = nil, { opened_at = 1000 }
    local c = fake_client(1, 100000)
    exo.pick = function(a, b) return b end              -- elite 12 percent
    c.hp = 100000
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), 12000, "room enough: the full share")
    c.hp = 15000
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), 15000 - 100000 * cfg.sample.min_hp_pct / 100,
        "clamped to leave min_hp_pct")
    c.hp = 10000
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), -1, "at the floor: zeroed")
    R.D, R.sample = 1, nil
    c.hp = 50000
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), 12000, "after the lock: the full share")
end)

-- A client lies unconscious (no EVENT_DEATH, no rescue) between 0 and -(DelayDeath + 11) HP: a hit that empties a
-- member takes them a full max HP below zero so it always reaches event_death (live: a silent solo death)
test("a lethal guaranteed hit (melee or a bleed tick) goes past the unconscious band", function()
    local exo, R = dmg_setup()
    R.D = 1
    local c = fake_client(1, 100000)
    exo.pick = function(a, b) return b end
    c.hp = 5
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), 100005, "melee: hp + max")
    c.hp = 12000
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), 112000, "exactly lethal too")
    c.hp = 12001
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 5, spell_id = 0 }), 12000, "not lethal: the share")
    R.special_hit = { [6] = { char_id = 1, amount = 5000, class = "bleed" } }
    c.hp = 3000
    eq_(scale.on_player_damage(exo, R, c, { entity_id = 6, damage = 1, spell_id = 19247 }), 103000, "a lethal bleed tick")
end)

test("hound fixate: +bonus on its fixed member only, under the ceiling", function()
    local exo, R = dmg_setup()
    R.director = { effects = { fixate = { [9] = 1 } } }
    exo.pick = function(a, b) return b end
    eq_(scale.on_player_damage(exo, R, fake_client(1, 100000), { entity_id = 9, damage = 5, spell_id = 0 }), 10500, "7 x 1.5")
    eq_(scale.on_player_damage(exo, R, fake_client(2, 100000), { entity_id = 9, damage = 5, spell_id = 0 }), 7000, "others 7")
end)

test("turncoat's brand safety net: a branded member's hits are lash.pct of the victim's max; nobody hurts them", function()
    for _, difficulty in ipairs({ "normal", "heroic" }) do
        local mult = difficulty == "heroic" and 1.15 or 1
        local exo, R = dmg_setup(difficulty)
        local a, b = fake_client(1, 100000), fake_client(2, 50000)
        eq_(scale.on_player_damage(exo, R, b, { entity_id = 0, damage = 9999, other = a }), 0, "no brand: untouched")
        R.director = { effects = { charm = { [1] = { told = {} } } } }
        local lash = cfg.specials.charm.lash
        local want = math.floor(50000 * lash.pct / 100 * mult + 1e-6)
        for _ = 1, 10 do
            eq_(scale.on_player_damage(exo, R, b, { entity_id = 0, damage = 900000, other = a }), want, "lash share, no budget")
        end
        eq_(scale.on_player_damage(exo, R, a, { entity_id = 0, damage = 900000, other = b }), -1, "a teammate hitting the branded member: zeroed")
        eq_(scale.on_player_damage(exo, R, a, { entity_id = 0, damage = 900000, other = fake_pet(b) }), -1, "their pet too")
        local c3 = fake_client(5, 80000)
        R.roster[5] = { name = "E", status = "active" }
        eq_(scale.on_player_damage(exo, R, c3, { entity_id = 0, damage = 1234, other = fake_pet(a) }),
            math.floor(80000 * lash.pct / 100 * mult + 1e-6), "the branded member's pet counts as them")
        eq_(scale.on_player_damage(exo, R, c3, { entity_id = 0, damage = 1234, other = fake_client(9, 1) }), 0, "a non-member: untouched")
        eq_(scale.on_player_damage(exo, R, a, { entity_id = 0, damage = 1234, other = a }), 0, "their own damage (self): untouched")
    end
end)

-- ---------------------------------------------------------------------------- ratchet and catch-up
local function fight_setup()
    local a, b = fake_client(1, 100000), fake_client(2, 100000)
    local exo = fake_exo({ n = 2, living = { a, b }, mobs = {} })
    local R = fake_R()
    R.roster[3] = nil
    R.D, R.D_living, R.time_scale = 1000, 2, 1
    R.D_sample, R.D_open = 1000, 1000   -- (as the lock leaves them)
    local function spawn(id, kind)
        local n = fake_npc(id)
        n.engaged = true
        function n:IsEngaged() return self.engaged end
        function n:GetHP() return self.hp end
        exo.mobs[id] = n
        R.mobs[id] = { kind = kind }
        scale.apply(exo, R, n, kind, R.mobs[id])
        return n
    end
    local function deal(n, who, dmg)
        local o = scale.on_fight_damage(exo, R, R.mobs[n:GetID()], { self = n, other = who, damage = dmg, entity_id = 9 })
        if o and o > 0 then dmg = o end   -- (the floor's replacement, as the engine takes it)
        n.hp = n.hp - dmg
    end
    return exo, R, spawn, deal, a, b
end

test("ratchet: an elite's whole fight (adds included) raises D to 0.9 x measured; never lowers; E follows", function()
    local exo, R, spawn, deal, a = fight_setup()
    local orra = spawn(60, "orra")
    eq_(orra.stats.max_hp, string.format("%d", 1000 * cfg.mobs.orra.focus), "spawned at D x focus")
    local add = spawn(61, "sentry")
    for t = 1, 20 do
        deal(orra, a, 1500)
        if t <= 5 then deal(add, a, 500) end     -- the add's damage counts toward the raid's rate
        exo.t = exo.t + 1
        scale.tick(exo, R, exo.t)
    end
    scale.on_fight_end(exo, R, R.mobs[60], 60)
    -- the opener (ratchet.skip_seconds = 8, the add's seconds among them) is left out: 12 s x 1500 / 12 x 0.9
    eq_(R.D, 1350, "D ratcheted")
    eq_(R.ratchets, 1)
    eq_(R.E, 77, "E from the new D")
    eq_(exo.logs[#exo.logs].ev, "ratchet")
    -- a slower fight never lowers it
    local vor = spawn(62, "vor")
    for _ = 1, 20 do deal(vor, a, 100); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[62], 62)
    eq_(R.D, 1350, "never lowered")
    -- a short fight counts too, over at least min_engaged seconds (one huge hit is not a rate); build 7: credited
    -- only what the floor let it take, and one ratchet without 5 s of evidence is at most max_step x D
    local iven = spawn(63, "iven")
    deal(iven, a, 99999); exo.t = exo.t + 1; scale.tick(exo, R, exo.t)
    scale.on_fight_end(exo, R, R.mobs[63], 63)
    eq_(R.D, 1350 * cfg.ratchet.max_step, "one huge hit: a bounded step")
    local bounded = false
    for _, l in ipairs(exo.logs) do if l.ev == "ratchet_bounded" then bounded = true end end
    eq_(bounded, true, "ratchet_bounded logged")
end)

test("ratchet: trash alone pools (most-hit mob per second, trash_share) and judges when none is up", function()
    local exo, R, spawn, deal, a = fight_setup()
    local s1, s2 = spawn(70, "sentry"), spawn(71, "sentry")
    s1.hp, s2.hp = 1e9, 1e9   -- (only HP really taken off counts: these never run dry)
    for _ = 1, 20 do
        deal(s1, a, 3000); deal(s2, a, 1000)   -- only the 3000 counts
        exo.t = exo.t + 1
        scale.tick(exo, R, exo.t)
    end
    eq_(R.D, 1000, "not while trash is up")
    exo.mobs[70], exo.mobs[71] = nil, nil
    exo.t = exo.t + 1
    scale.tick(exo, R, exo.t)
    eq_(R.D, math.floor(3000 * cfg.ratchet.trash_share), "3000 x trash_share")
end)

-- One elite fight against a damage profile: rate(t) per second (t = 0, 1, ...) in 5 hits. Returns the seconds it
-- lived, its raises (catch-ups), the floors, whether D ratcheted mid-fight, and D after its death.
local function profile_fight(D, ts, rate, max_secs, idle_first)
    local exo, R, spawn, deal, a, b = fight_setup()
    R.D, R.D_raw, R.D_living, R.time_scale = D, D, 2, ts
    R.D_sample, R.D_open = D, D
    local veyr = spawn(85, "veyr")
    local focus = scale.focus_of(exo, R, "veyr")
    -- engaged but nobody hitting it yet (idle_first seconds): not its fight
    for _ = 1, idle_first or 0 do exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    local secs, dead, early_death = 0, false, false
    local floor_t = focus * cfg.catchup.min_fight_pct / 100
    while secs < (max_secs or 10 * focus) and not dead do
        local r = rate(secs)
        for k = 1, 5 do
            deal(veyr, (k % 2 == 0) and b or a, r / 5)
            if veyr.hp <= 0 then dead = true; if secs < floor_t then early_death = true end; break end
        end
        if dead then break end
        exo.t = exo.t + 1; scale.tick(exo, R, exo.t); secs = secs + 1
    end
    local raises, floors, mid = 0, 0, false
    for _, l in ipairs(exo.logs) do
        if l.ev == "catchup" then raises = raises + 1 end
        if l.ev == "floor" then floors = floors + 1 end
        if l.ev == "ratchet" then mid = true end
    end
    if dead then scale.on_fight_end(exo, R, R.mobs[85], 85) end
    return { secs = secs + (dead and 1 or 0), dead = dead, raises = raises, floors = floors, mid_ratchet = mid,
             early = early_death, D = R.D, focus = focus, logs = exo.logs, R = R, max_hp = veyr:GetMaxHP() }
end

-- The live honest shape (2026-12-14): 3.3x D for 8 s, then 0.9x D
test("honest opener (3.3x D for 8 s, then 0.9x D): fight 0.75-1.35x focus, no raise; D never past 1.15x the sustained rate", function()
    for _, ts in ipairs({ 0.25, 0.5, 1 }) do
        local D = 439000
        local p = profile_fight(D, ts, function(t) return t < 8 and 3.3 * D or 0.9 * D end)
        eq_(p.dead, true, "dies (focus " .. p.focus .. ")")
        eq_(p.secs >= 0.75 * p.focus and p.secs <= 1.35 * p.focus, true, "focus " .. p.focus .. ": lived " .. p.secs)
        eq_(p.raises, 0, "no raise (under half its HP before a raise may come)")
        eq_(p.mid_ratchet, false, "no ratchet while he lives")
        local peak = false
        for _, l in ipairs(p.logs) do if l.ev == "ratchet_peak" then peak = true end end
        eq_(peak, false, "the cumulative path (an opener is not a mis-sized mob)")
        eq_(p.D <= 1.15 * 0.9 * D, true, "focus " .. p.focus .. ": D " .. p.D .. " within 1.15x the sustained " .. 0.9 * D)
        print(string.format("   honest focus %d: lived %d s, raises %d, floors %d, D %d", p.focus, p.secs, p.raises, p.floors, p.D))
    end
end)

-- The live sandbag (build 3): D 18 430 from the sample, low effort for the first seconds after the lock, then the
-- real 595 000: the cumulative rate gave 46 percent; the peak window must give at least 0.8x the honest D
test("sandbag with a slow start: D at his death from the peak window, at least 0.8x the honest D", function()
    for _, ts in ipairs({ 0.25, 0.5, 1 }) do
        local p = profile_fight(18430, ts, function(t) return t < 6 and 30000 or 595000 end)
        local honest = 0.9 * 595000
        eq_(p.dead and not p.early, true, "dies, never before the floor")
        eq_(p.D >= 0.8 * honest and p.D <= 595000, true, "focus " .. p.focus .. ": D " .. p.D .. " vs honest " .. honest)
        print(string.format("   slow sandbag focus %d: lived %d s, floors %d, raises %d, D %d", p.focus, p.secs, p.floors, p.raises, p.D))
    end
end)

-- Live build 3: a catch-up on an honest Orra at 21 percent HP doubled her max HP (fight 88 s vs 60); build 6:
-- the early projection must still catch a raid at 1.5-2x its design rate (live build 5: Orra at 0.58-0.67x)
test("catch-up: never at or under max_hp_pct of its HP; a 1.5-2x raid lands within 0.8-1.3x its focus", function()
    for _, mult in ipairs({ 1.5, 2 }) do
        for _, ts in ipairs({ 0.25, 0.5, 1 }) do
            local exo, R, spawn, deal, a = fight_setup()
            R.time_scale = ts
            local orra = spawn(90, "orra")
            local focus = scale.focus_of(exo, R, "orra")
            local m0 = orra:GetMaxHP()
            local t = 0
            while orra.hp > 0 and t < 400 do
                deal(orra, a, mult * m0 / focus)
                exo.t = exo.t + 1; scale.tick(exo, R, exo.t); t = t + 1
            end
            local raises = 0
            for _, l in ipairs(exo.logs) do
                if l.ev == "catchup" then
                    raises = raises + 1
                    eq_(l.f.hp_pct > cfg.catchup.max_hp_pct, true, "a raise at " .. l.f.hp_pct .. " percent HP")
                end
            end
            eq_(t >= 0.8 * focus and t <= 1.3 * focus, true, mult .. "x, focus " .. focus .. ": lived " .. t .. " s")
            print(string.format("   %.1fx the design rate, focus %d: lived %d s (%.2fx), raises %d", mult, focus, t, t / focus, raises))
        end
    end
end)

test("steady 1.0x D: no raise, no floor, the fight lasts its focus", function()
    for _, ts in ipairs({ 0.25, 1 }) do
        local p = profile_fight(1000, ts, function() return 1000 end)
        eq_(p.raises + p.floors, 0, "untouched")
        eq_(math.abs(p.secs - p.focus) <= 1, true, "lived " .. p.secs .. " of " .. p.focus)
    end
end)

-- The live sandbag (2026-12-14): nothing for the sample (D 7 600), then the real 595 000 a second; focus 30
test("sandbag (D 7.6k, real 595k): lives at least half its focus, never dies before the floor; D ratchets at the death", function()
    local p = profile_fight(7600, 0.25, function() return 595000 end)
    eq_(p.dead, true, "he dies")
    eq_(p.early, false, "never before min_fight_pct of focus")
    eq_(p.secs >= 0.5 * p.focus, true, "lived " .. p.secs .. " s of " .. p.focus)
    local why = {}
    for _, l in ipairs(p.logs) do if l.ev == "floor" or l.ev == "catchup" then why[#why + 1] = l.ev .. ":" .. tostring(l.f.secs) .. ":" .. tostring(l.f.hp_to or l.f.max_to) end end
    eq_(p.secs <= 1.35 * p.focus, true, "not dragged out: " .. p.secs .. " " .. table.concat(why, " "))
    eq_(p.mid_ratchet, false, "no ratchet while he lives")
    eq_(p.D >= 0.6 * 595000 and p.D <= 595000, true, "D at his death near the real dps: " .. p.D)
    eq_(p.floors >= 1, true, "the floor held him")
    print(string.format("   sandbag focus %d: lived %d s, raises %d, floors %d, D %d", p.focus, p.secs, p.raises, p.floors, p.D))
end)

test("floor: lethal protection only; a non-lethal hit at second 0 is untouched; past min_fight_pct nothing", function()
    local exo, R, spawn, deal, a = fight_setup()
    local orra = spawn(86, "orra")
    local m0 = orra:GetMaxHP()
    deal(orra, a, m0 * 0.5)
    eq_(orra:GetMaxHP(), m0, "half his HP at second 0: untouched")
    local design = scale.focus_of(exo, R, "orra")
    local floor_t = design * cfg.catchup.min_fight_pct / 100
    deal(orra, a, 1e9)
    eq_(orra.hp > 0, true, "a colossal hit at second 0 never kills")
    -- (one raise is at most raise_cap x the max, or what the hit needs to leave it at floor_pct)
    eq_(orra:GetMaxHP() <= math.max(m0 * cfg.catchup.raise_cap, m0 * 0.5 + 1e9 + m0 * cfg.catchup.floor_pct / 100) + 1, true,
        "max sized from the damage dealt, not multiplied: " .. orra:GetMaxHP())
    local before = orra.hp
    deal(orra, a, m0)
    eq_(orra.hp > 0, true, "the next big hit: floored again (" .. before .. ")")
    local exo2, R2, spawn2, deal2, a2 = fight_setup()
    local o2 = spawn2(87, "orra")
    for _ = 1, math.ceil(floor_t) do deal2(o2, a2, 1000); exo2.t = exo2.t + 1; scale.tick(exo2, R2, exo2.t) end
    deal2(o2, a2, 1e9)
    eq_(o2.hp <= 0, true, "after the floor time a lethal hit kills")
end)

test("per living: spawns use D x members left / members at the lock; ratchets measure per member", function()
    local exo, R, spawn, deal, a = fight_setup()
    R.roster[2].status = "retired"   -- one of two left
    local orra = spawn(90, "orra")
    eq_(orra.stats.max_hp, string.format("%d", 500 * cfg.mobs.orra.focus), "half the HP for half the raid")
    for _ = 1, 20 do deal(orra, a, 1000); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[90], 90)
    -- 1000 dps from one member = 2000 for the lock's two, x 0.9
    eq_(R.D, 1800, "per-member measure, in the lock's frame")
end)

-- Build 5 (live build 4: Veyr's max 4.0M -> 75M -> 1.35B, 1.0M -> 4.6M -> 19.9M -> 164M): every raise is sized
-- from the damage dealt + the HP it should have left, at most raise_cap x per raise
test("floor and catch-up never compound: max HP stays near what was dealt, each raise <= raise_cap x", function()
    for _, ts in ipairs({ 0.25, 1 }) do
        local p = profile_fight(9645, ts, function() return 650000 end)
        local dealt = 0
        for _, l in ipairs(p.logs) do
            if l.ev == "floor" or l.ev == "catchup" then
                local from, to = tonumber(l.f.max_from), tonumber(l.f.max_to)
                eq_(to <= from * cfg.catchup.raise_cap + 1, true,
                    l.ev .. " at " .. l.f.secs .. ": " .. from .. " -> " .. to)
            end
        end
        dealt = 650000 * p.secs
        eq_(p.dead, true, "dies")
        eq_(p.max_hp <= 2 * dealt, true, "max at death " .. p.max_hp .. " vs dealt " .. dealt)
        print(string.format("   sandbag D 9.6k vs 650k, focus %d: lived %d s, floors %d, max %d, D %d", p.focus, p.secs, p.floors, p.max_hp, p.D))
    end
end)

test("the fight clock starts at the first damage (engaged and idle before it is not counted)", function()
    local idle = profile_fight(1000, 1, function() return 1000 end, nil, 40)
    local plain = profile_fight(1000, 1, function() return 1000 end)
    eq_(idle.secs, plain.secs, "same fight with 40 s of idle engagement first")
    eq_(idle.D, plain.D, "same measure")
end)

test("downward correction: a slow fight while fighting lowers D toward the sustained rate, floored at 0.75 x peak; pay keeps the peak", function()
    local c = cfg.correction
    -- 0.85 x D: 1.18x focus, under slow_mult: untouched
    local p = profile_fight(1000, 1, function() return 850 end)
    eq_(p.D, 1000, "0.85x D: not slow enough")
    -- 0.7 x D, every second: 1.43x focus -> 700 -> floored at 750
    p = profile_fight(1000, 1, function() return 700 end)
    eq_(p.D, math.floor(1000 * c.floor_of_peak), "0.7x D: floored at floor_of_peak x the peak")
    eq_(p.R.D_peak or 1000, 1000, "the peak is kept (pay)")
    -- 0.79 x D: 1.27x focus -> 790
    p = profile_fight(1000, 1, function() return 790 end)
    eq_(p.D < 1000 and p.D >= 750, true, "0.79x D lowered within the floor: " .. p.D)
    local saw = false
    for _, l in ipairs(p.logs) do if l.ev == "correction" then saw = true end end
    eq_(saw, true, "correction logged")
    -- build 7, engaged time: pulsing 1 s on, 2 s off at 2.1x D: the 2 s pauses (under gap_seconds) are fighting:
    -- a raid dealing 0.7x D, slow -> lowered, never under floor_of_peak
    p = profile_fight(1000, 1, function(t) return (t % 3 == 0) and 2100 or 0 end)
    local eqv_floor = math.floor(1000 * c.floor_of_peak)
    eq_(p.D >= eqv_floor, true, "pulsing 1-on-2-off: at most floor_of_peak: " .. p.D)
    -- 1 s on, 4 s off at 2.1x D: real stops (4 s >= gap_seconds) are not in its time: it measures 2.1x D, no correction
    p = profile_fight(1000, 1, function(t) return (t % 5 == 0) and 2100 or 0 end)
    local corr = false
    for _, l in ipairs(p.logs) do if l.ev == "correction" then corr = true end end
    eq_(corr, false, "1-on-4-off: no correction (it ratchets up instead): " .. p.D)
    eq_(p.D >= 1000, true, "1-on-4-off never lowers D")
    -- bursts of 1.3x D with a 1 s trickle between (0.675x D in all): a slow raid on engaged time, at most to the floor
    p = profile_fight(1000, 1, function(t) return (t % 2 == 0) and 1300 or 50 end)
    eq_(p.D >= math.floor(1000 * c.floor_of_peak) and p.D < 1000, true, "bursts with a trickle between: lowered within the floor: " .. p.D)
end)

-- Build 6 (live build 5: Vor clock=138 active=77 after a stray hit while the raid fought sentries)
test("the clock is active time: stray hits do not start it; a quiet start under reset_dealt_pct resets it", function()
    local stray = profile_fight(1000, 1, function(t) return t < 30 and 50 or 1000 end)
    local plain = profile_fight(1000, 1, function() return 1000 end)
    eq_(math.abs((stray.secs - 30) - plain.secs) <= 1, true, "stray 5 percent hits for 30 s: same fight after them (" .. stray.secs .. ")")
    -- active for 3 s (2 percent of its HP), then 15 s of nothing, then the fight: the clock starts again
    local p = profile_fight(1000, 1, function(t) return t < 3 and 800 or (t < 18 and 0 or 1000) end)
    local reset = false
    for _, l in ipairs(p.logs) do if l.ev == "fight_clock_reset" then reset = true end end
    eq_(reset, true, "fight_clock_reset logged")
end)

-- Build 6 (live build 5: Veyr's sentries at 50 percent: his kill read 456k dps while Orra read 690k)
test("the ratchet reads damage to the elite over its active seconds: time on adds does not dilute it", function()
    -- 1.2x D on it, except 15 s on its adds (nothing on it) in the middle
    local p = profile_fight(1000, 1, function(t) return (t >= 40 and t < 55) and 0 or 1200 end)
    eq_(p.D, math.floor(1200 * cfg.ratchet.share), "D from its active seconds: " .. p.D)
end)

test("kill numbers: fight_summary is the damage dealt and the fight seconds from the first damage", function()
    local exo, R, spawn, deal, a = fight_setup()
    local orra = spawn(95, "orra")
    for _ = 1, 5 do exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end   -- engaged, idle
    for _ = 1, 10 do deal(orra, a, 3000); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    local dealt, secs = scale.fight_summary(R, 95)
    eq_(dealt, 30000, "dealt")
    eq_(secs, 10, "seconds from the first damage")
end)

-- Build 7 (live raid test 2026-12-15): what may move D
test("one giant hit: the floor is sized from the rate (not the hit), the hit is cut, D does not move", function()
    -- an honest fight at exactly D, then a 2-billion hit at second 12
    local p = profile_fight(1000, 1, function(t) return t == 12 and 2e9 or 1000 end)
    eq_(p.D, 1000, "D unchanged by one giant hit: " .. p.D)
    local fl
    local fls = {}
    for _, l in ipairs(p.logs) do if l.ev == "floor" then fl = fl or l.f; fls[#fls + 1] = string.format("%s/%s/%s", tostring(l.f.secs), tostring(l.f.hit), tostring(l.f.cut_to)) end end
    eq_(fl ~= nil, true, "the floor met it")
    print("   floors: " .. table.concat(fls, " "))
    eq_(tonumber(fl.cut_to) ~= nil, true, "the hit was cut (cut_to logged)")
    local focus = scale.focus_of({ cfg = cfg }, p.R, "veyr")
    -- max HP after the floor: what was dealt + HP + design rate x the floor time left: never the hit's size
    eq_(tonumber(fl.max_to) <= 1000 * focus * 2, true, "max sized from the rate: " .. tostring(fl.max_to))
    -- and the killing blow credits only what it took off (fight_summary is never past the HP removed)
    eq_(p.max_hp <= 1000 * focus * 2, true, "max HP stays near its spawn: " .. p.max_hp)
end)

test("a short burst raises D at most max_step x; >= evidence_seconds of it carries D further", function()
    -- 6x D for 3 s then a 1-second kill: no 5 s of evidence
    local exo, R, spawn, deal, a = fight_setup()
    local o = spawn(96, "orra")
    o.hp = 1e12
    for _ = 1, 3 do deal(o, a, 6000); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[96], 96)
    eq_(R.D, 1000 * cfg.ratchet.max_step, "3 s at 6x: a bounded step " .. R.D)
    -- 20 s at 6x the new D: supported, D follows
    local exo2, R2, spawn2, deal2, a2 = fight_setup()
    local o2 = spawn2(97, "orra")
    o2.hp = 1e12
    for _ = 1, 20 do deal2(o2, a2, 6000); exo2.t = exo2.t + 1; scale.tick(exo2, R2, exo2.t) end
    scale.on_fight_end(exo2, R2, R2.mobs[97], 97)
    eq_(R2.D, math.floor(6000 * cfg.ratchet.share), "20 s of evidence at 6x: D follows " .. R2.D)
end)

test("a GM kill never ratchets (how = gm): the fight credits nothing for the kill", function()
    local exo, R, spawn, deal, a = fight_setup()
    local o = spawn(98, "orra")
    for _ = 1, 10 do deal(o, a, 1800); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[98], 98, "gm")
    eq_(R.D, 1000, "no ratchet from a GM-killed fight")
    local skipped = false
    for _, l in ipairs(exo.logs) do if l.ev == "ratchet_skipped" and l.f.why == "gm_kill" then skipped = true end end
    eq_(skipped, true, "ratchet_skipped why=gm_kill")
end)

test("engaged time: time on adds (a whole gap of gap_seconds or more) is not its fight (raid test try 4: Iven)", function()
    local function run(on_iven)
        local exo, R, spawn, deal, a = fight_setup()
        local iven = spawn(99, "iven")
        local add = spawn(100, "sentry")
        iven.hp, add.hp = 1e12, 1e12
        local design = scale.focus_of(exo, R, "iven")
        -- per 12 s: 4 s on Iven, 5 s on an add, 3 s walking back (try 4: 206 s for 45 between tower waves)
        for t = 0, math.ceil(design * 4.5) do
            local k = t % 12
            if k < 4 then deal(iven, a, on_iven) elseif k < 9 then deal(add, a, 1000) end
            exo.t = exo.t + 1; scale.tick(exo, R, exo.t)
        end
        exo.mobs[100], R.mobs[100] = nil, nil
        scale.on_fight_end(exo, R, R.mobs[99], 99)
        return R.D
    end
    eq_(run(1000), 1000, "a raid at its D on Iven between waves: not lowered")
    eq_(run(300), math.floor(1000 * cfg.correction.floor_of_peak), "a weak raid (0.3x on Iven): lowered to floor_of_peak")
end)

-- Build 7: an honest steady raid, smooth or bursty (a hit every 2 s), lands at 0.85-1.25x design on engaged time,
-- and its wall clock within 10 percent of that
test("engaged time: smooth and bursty honest raids land 0.85-1.25x design; clock within 10 percent", function()
    for _, ts in ipairs({ 0.25, 0.5, 1 }) do
        for _, shape in ipairs({ "smooth", "bursty" }) do
            local p = profile_fight(1000, ts, function(t)
                if shape == "smooth" then return 1000 end
                return (t % 2 == 0) and 2000 or 0
            end)
            local ratio = p.secs / p.focus
            eq_(ratio >= 0.85 and ratio <= 1.25, true, shape .. " focus " .. p.focus .. ": " .. string.format("%.2f", ratio))
            eq_(p.D, 1000, shape .. ": D unchanged " .. p.D)
            print(string.format("   %s focus %d: lived %d s (%.2fx), D %d", shape, p.focus, p.secs, ratio, p.D))
        end
    end
end)

-- Build 10, item 1: the support that may carry one ratchet past max_step is the SUSTAINED rate (best window of
-- max(window_seconds, window_pct of focus); a shorter fight: its mean), no longer the 5th-highest second
test("sustained rate: best window mean; a fight shorter than one window is its mean; six burst seconds carry D at most to it", function()
    eq_(scale.sustained_rate({ 1, 1, 1, 10, 10, 1 }, 2), 10, "best 2-window")
    eq_(scale.sustained_rate({ 2, 4 }, 10), 3, "shorter than the window: the mean")
    eq_(scale.sustained_rate({}, 5), 0, "nothing: 0")
    local exo, R, spawn, deal, a = fight_setup()
    local o = spawn(110, "orra")
    o.hp = 1e12
    -- 12 s: 6 s at 2x D, then 6 burst seconds at 20x (a Finishing Blow tail, raid test b8)
    for t = 1, 12 do deal(o, a, t <= 6 and 2000 or 20000); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[110], 110)
    local mean = (6 * 2000 + 6 * 20000) / 12
    eq_(R.D <= math.floor(mean * cfg.ratchet.share) + 1, true, "D at most the fight's mean x share: " .. R.D .. " (the 5th-highest second gave 18000)")
    eq_(R.D > 1000 * cfg.ratchet.max_step, true, "still past max_step: the evidence is 12 s long: " .. R.D)
end)

-- Build 10, item 2: the correction's floor guards CONFIRMED D (an elite fought at it landed within confirm_mult x
-- its design), not the highest D ever set; pay follows confirmed D (scale.pay_d)
test("confirmed D: an unconfirmed raise is corrected fully; a confirmed one keeps floor_of_peak; pay follows", function()
    local pay = require("exodus_pay")
    -- (b8 try 3 in small: Orra raises D 4x, Vor at that D runs slow at 1.8x the old D)
    local exo, R, spawn, deal, a = fight_setup()
    local o = spawn(120, "orra"); o.hp = 1e12
    for _ = 1, 20 do deal(o, a, 4000); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[120], 120)
    eq_(R.D_confirmed, 1000, "Orra (20 s, under her design) confirmed the D she was spawned at")
    eq_(R.D, math.floor(4000 * cfg.ratchet.share), "raised to 0.9 x 4000")
    eq_(R.D_open, R.D, "the raise is open (untested)")
    local raised = R.D
    local v = spawn(121, "vor"); v.hp = 1e12
    eq_(R.mobs[121].D_at, raised, "Vor spawned at the raised D")
    local slow = math.ceil(scale.focus_of(exo, R, "vor") * 1.4)
    for _ = 1, slow do deal(v, a, 1800); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[121], 121)
    eq_(R.D, 1800, "corrected fully to Vor's 1800 (the old floor: 0.75 x " .. raised .. " = " .. math.floor(0.75 * raised) .. ")")
    eq_(scale.pay_d(R), 1800, "pay: the refuted raise no longer pays")
    eq_(R.E, pay.tier_for(cfg, 1800 / exo.n()), "E from pay's D")
    eq_(R.D_peak, raised, "the peak is still logged")
    -- a confirmed raise keeps its floor
    exo, R, spawn, deal, a = fight_setup()
    o = spawn(130, "orra"); o.hp = 1e12
    for _ = 1, 20 do deal(o, a, 2200); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[130], 130)
    local d2 = R.D
    v = spawn(131, "vor"); v.hp = 1e12
    for _ = 1, scale.focus_of(exo, R, "vor") do deal(v, a, d2); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[131], 131)
    eq_(R.D_confirmed, d2, "Vor (its design time) confirmed " .. d2)
    local i = spawn(132, "iven"); i.hp = 1e12
    for _ = 1, math.ceil(scale.focus_of(exo, R, "iven") * 1.4) do deal(i, a, 500); exo.t = exo.t + 1; scale.tick(exo, R, exo.t) end
    scale.on_fight_end(exo, R, R.mobs[132], 132)
    eq_(R.D, math.floor(d2 * cfg.correction.floor_of_peak), "a weak Iven: floored at floor_of_peak x the confirmed D")
    eq_(scale.pay_d(R), d2, "pay stays on the confirmed D")
end)

-- Veyr then Orra in one run (D carried from Veyr's kill to Orra's spawn)
local function two_fights(sample, ts, rate)
    local exo, R, spawn, deal, a, b = fight_setup()
    R.D, R.D_raw, R.D_living, R.time_scale = sample, sample, 2, ts
    R.D_sample, R.D_open = sample, sample
    local out = {}
    for idx, kind in ipairs({ "veyr", "orra" }) do
        local id = 84 + idx
        local n = spawn(id, kind)
        local focus = scale.focus_of(exo, R, kind)
        local secs, dead = 0, false
        while secs < 10 * focus and not dead do
            local r = rate(secs)
            for k = 1, 5 do
                deal(n, (k % 2 == 0) and b or a, r / 5)
                if n.hp <= 0 then dead = true; break end
            end
            if dead then break end
            exo.t = exo.t + 1; scale.tick(exo, R, exo.t); secs = secs + 1
        end
        scale.on_fight_end(exo, R, R.mobs[id], id)
        exo.mobs[id] = nil
        out[kind] = { secs = secs + 1, focus = focus, D_after = R.D }
    end
    return out
end

-- The live held-back sample (solo, test scale 0.25): an uneven fighter (2.4M, 0, 0.6M, 0 a second) held back
-- for the sample. Every second held at the fifth-highest of the fight read him at 300-340k, no ratchet, and Orra
-- died at 0.57x. Now: the second-highest; Orra 0.8-1.3x; steady, alternating and honest fighters unchanged.
test("held-back sample, uneven fighter: Veyr's kill reads the real rate; Orra lands 0.8-1.3x (time scale 0.25 and 1)", function()
    local shapes = {
        uneven = function(t) local c = { 2400000, 0, 600000, 0 } return c[t % 4 + 1] end,
        uneven3 = function(t) local c = { 1800000, 200000, 0 } return c[t % 3 + 1] end,
        alternating = function(t) return (t % 2 == 0) and 892118 or 0 end,
        steady = function() return 446059 end,
    }
    for _, ts in ipairs({ 0.25, 1 }) do
        for _, frac in ipairs({ 0.15, 0.45, 1.0 }) do
            for name, fn in pairs(shapes) do
                local mean = 0
                for t = 0, 59 do mean = mean + fn(t) end
                mean = mean / 60
                local o = two_fights(math.floor(mean * frac), ts, fn)
                local x = o.orra.secs / o.orra.focus
                eq_(x >= 0.8 and x <= 1.3, true, string.format("%s ts %.2f held to %.2f: Orra %.2fx (D %d)", name, ts, frac, x, o.veyr.D_after))
            end
        end
    end
end)

-- The other direction (live solo, time scale 0.5): a 2.4x burst for 13 s read as the raid's rate, the catch-up
-- sized Orra for it, then 0.97x D: 1.77x her design. After a raise the recent rate brings the HP back down
-- (never under its design-rate HP, never more than the raises added).
test("long burst opener after a raise: the catch-down lands 0.8-1.3x (time scale 0.5 and 1); strong raids unchanged", function()
    for _, ts in ipairs({ 0.5, 1 }) do
        for _, blen in ipairs({ 10, 13, 20 }) do
            local p = profile_fight(485000, ts, function(t) return t < blen and 1160000 or 473000 end)
            local x = p.secs / p.focus
            eq_(x >= 0.8 and x <= 1.3, true, string.format("ts %.2f burst %d s: %.2fx", ts, blen, x))
        end
        for _, m in ipairs({ 1.5, 2 }) do
            local p = profile_fight(485000, ts, function() return m * 485000 end)
            local x = p.secs / p.focus
            eq_(x >= 0.8 and x <= 1.3, true, string.format("ts %.2f strong x%.1f: %.2fx", ts, m, x))
            for _, l in ipairs(p.logs) do eq_(l.ev ~= "catchdown", true, "a steady strong raid is never lowered") end
        end
        -- idle after a burst: never lowered under its design-rate HP
        local p = profile_fight(485000, ts, function(t) return t < 13 and 1160000 or 50000 end, 200)
        for _, l in ipairs(p.logs) do
            if l.ev == "catchdown" then
                local floor_hp = (p.focus * cfg.catchup.target_pct / 100 - l.f.engaged) * 485000
                eq_(tonumber(l.f.hp_to) >= floor_hp - 1, true, "idle raid: lowered only to its design-rate HP")
            end
        end
    end
end)

print(string.format("%d/%d passed", count - failures, count))
return failures == 0
