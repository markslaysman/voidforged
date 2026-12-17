-- ============================================================================
-- EXODUS SCALE (exodus_scale.lua)
-- Deploy to: lua_modules/exodus_scale.lua
--
-- Captain Veyr's damage sample (D), the median max HP of the raid (H), the equivalent tier (E), every event
-- NPC's HP and engine hit band from them, and the guaranteed damage every event hit deals to a member. The pure
-- half (middle_two, clamp, median, bracket, share) takes plain values; the engine half receives core's table
-- `exo` and the run state `R`.
-- Damage totals can pass 2^31: they stay Lua doubles and reach the engine as "%.0f" strings.
-- ============================================================================

local scale = {}
local active_floor

-- Pure: the mean of list[from..#list] (nil when empty)
local function mean_from(list, from)
    local n, sum = 0, 0
    for i = from, #list do sum = sum + list[i]; n = n + 1 end
    return n > 0 and sum / n or nil
end

-- SpecialAbility ids (common/emu_constants.h)
local SA_MEZ_IMMUNE    = 13
local SA_CHARM_IMMUNE  = 14
local SA_STUN_IMMUNE   = 15
local SA_FEAR_IMMUNE   = 17
local SA_DISABLE_MELEE = 39   -- Mob::IsMeleeDisabled: the AI never swings (mob_ai.cpp melee block)

local INT_MAX = 2147483647    -- min_hit / max_hit are parsed with Strings::ToInt; a quest event returns an int
-- An NPC's HP is int64 all the way (ModifyNPCStat max_hp: Strings::ToBigInt, zone/npc.cpp:3563; Mob::max_hp /
-- current_hp int64, zone/mob.h:1690; Lua SetHP / GetHP / GetMaxHP int64 through luabind's long / long long
-- converters, zone/lua_mob.cpp:239/489/494). Only hits are 32-bit. Max HP is held under 2^50 (Lua doubles are exact
-- to 2^53): 18 on Heroic live had Thane's raise capped at 2^31-1 (`capped=yes max_to=2147483647`).
local HP_MAX = 2 ^ 50
local SPELL_UNKNOWN = 65535   -- melee hits report spell id 0 or 65535

local function num(x) return string.format("%.0f", math.floor(x)) end

-- Whole part of a product of decimals: 50000 x 2 / 100 x 1.15 is 1149.9999... in binary, and means 1150
local function whole(x) return math.floor(x + 1e-6) end

local function join(list)
    local t = {}
    for i, v in ipairs(list) do t[i] = num(v) end
    return table.concat(t, "/")
end

local function sorted_copy(list)
    local t = {}
    for i, v in ipairs(list) do t[i] = v end
    table.sort(t)
    return t
end

-- ---------------------------------------------------------------------------- pure
-- Sort the bins, average the middle two (the middle one for an odd count), per second.
-- Drops the slowest bin (ramp-up) and the fastest (burst openers).
function scale.middle_two(bins, bin_seconds)
    local s = sorted_copy(bins)
    local n = #s
    if n == 0 then return 0 end
    local mid
    if n % 2 == 0 then
        mid = (s[n / 2] + s[n / 2 + 1]) / 2
    else
        mid = s[(n + 1) / 2]
    end
    return mid / bin_seconds
end

-- Hold raw within [low_pct, high_pct] of ref_total. Returns the value and "low" / "high" / nil (which edge bit).
function scale.clamp(raw, ref_total, low_pct, high_pct)
    local lo = ref_total * low_pct / 100
    local hi = ref_total * high_pct / 100
    if raw < lo then return lo, "low" end
    if raw > hi then return hi, "high" end
    return raw, nil
end

-- Median of a list of numbers (average of the middle two for an even count); nil for an empty list.
function scale.median(list)
    local s = sorted_copy(list)
    local n = #s
    if n == 0 then return nil end
    if n % 2 == 1 then return s[(n + 1) / 2] end
    return (s[n / 2] + s[n / 2 + 1]) / 2
end

-- Size bracket name for n characters (the first bracket whose max covers n; the last one beyond that).
function scale.bracket(cfg, n)
    for _, b in ipairs(cfg.size_brackets) do
        if n <= b.max then return b.name end
    end
    return cfg.size_brackets[#cfg.size_brackets].name
end

-- ---------------------------------------------------------------------------- engine helpers
local function set_max_hp(npc, hp)
    npc:ModifyNPCStat("max_hp", num(math.min(math.max(hp, 1), HP_MAX)))
    -- max_hp only lowers current HP (NPC::ModifyNPCStat), so fill it up
    npc:SetHP(npc:GetMaxHP())
end

-- The engine's own hit band (melee class band x H, the raid's median max HP), or no melee at all (heralds).
-- Members never take these numbers (scale.on_player_damage replaces every landed hit); pets and other
-- non-members do, and the engine needs a band to produce hits at all.
local function set_hits(exo, R, npc, m, H)
    npc:ModifyNPCStat("attack_delay", tostring(m.delay))
    npc:SetSpecialAbility(21, 1)   -- FleeingImmunity: no event mob ever runs at low health (also set in the SQL)
    local band = m.melee ~= false and exo.cfg.damage.melee[m.class]
    if not band then
        npc:SetSpecialAbility(SA_DISABLE_MELEE, 1)
        return
    end
    local mult = (R.difficulty == "heroic") and exo.cfg.heroic.hit_mult or 1
    local lo = math.min(math.max(whole(H * band[1] / 100 * mult), 1), INT_MAX)
    local hi = math.min(math.max(whole(H * band[2] / 100 * mult), lo), INT_MAX)
    -- the engine keeps min <= max after each call, so this order is safe from any starting band
    npc:ModifyNPCStat("max_hit", num(hi))
    npc:ModifyNPCStat("min_hit", num(lo))
end

local function set_cc(npc, m)
    if m.hard_cc_immune then
        npc:SetSpecialAbility(SA_MEZ_IMMUNE, 1)
        npc:SetSpecialAbility(SA_CHARM_IMMUNE, 1)
        npc:SetSpecialAbility(SA_STUN_IMMUNE, 1)
        npc:SetSpecialAbility(SA_FEAR_IMMUNE, 1)
    end
end

-- Median max HP of the living members (nil if nobody is alive)
local function measure_h(exo)
    local hps = {}
    for _, c in ipairs(exo.living_clients()) do hps[#hps + 1] = c:GetMaxHP() end
    return scale.median(hps)
end

-- The active roster character id a damaging mob counts for: a client, or a pet's client owner (counted once,
-- to the owner). nil for anyone else.
local function roster_char(R, mob)
    if not mob or not mob.valid then return nil end
    if not mob:IsClient() then
        if mob:GetOwnerID() == 0 then return nil end
        mob = mob:GetOwner()
        if not mob or not mob.valid or not mob:IsClient() then return nil end
    end
    local id = mob:CastToClient():CharacterID()
    local m = R.roster and R.roster[id]
    if m and m.status == "active" then return id end
    return nil
end

local function attacker_of(e)
    if e.other and e.other.valid then return e.other end
    if (e.entity_id or 0) == 0 then return nil end
    return eq.get_entity_list():GetMobID(e.entity_id)
end

-- ---------------------------------------------------------------------------- Veyr's sample
-- Veyr gets a huge pool while he is measured, and a provisional band from the raid as it stands
function scale.begin(exo, R, veyr)
    local cfg = exo.cfg
    local bins = {}
    for i = 1, cfg.sample.bins do bins[i] = 0 end
    R.sample = { opened_at = nil, bins = bins, veyr_id = veyr:GetID() }
    set_max_hp(veyr, cfg.sample.veyr_sample_hp)
    local m = cfg.mobs.veyr
    set_hits(exo, R, veyr, m, measure_h(exo) or 0)
    set_cc(veyr, m)
end

-- Veyr's event_damage_taken while the sample runs. Returns nothing (the damage stands).
function scale.on_npc_damage(exo, R, e)
    local S = R.sample
    if R.D ~= nil or not S then return end
    if not e.self or e.self:GetID() ~= S.veyr_id then return end
    if (e.damage or 0) <= 0 then return end
    if not roster_char(R, attacker_of(e)) then return end
    local now = exo.now()
    if not S.opened_at then
        S.opened_at = now
        exo.log("sample_open", {})
    end
    local width = exo.cfg.sample.seconds / exo.cfg.sample.bins
    local i = math.floor((now - S.opened_at) / width) + 1
    if i >= 1 and i <= #S.bins then S.bins[i] = S.bins[i] + e.damage end
end

-- Someone from the roster (or a roster pet) is still on Veyr's hate list
local function engaged(R, veyr)
    for ent in veyr:GetHateList().entries do
        if roster_char(R, ent.ent) then return true end
    end
    return false
end

-- Turn a raid DPS into D, H, E and lock Veyr's stats. Used by tick, and by core's "exo gm dps <n>".
-- Returns false if the run was voided.
function scale.lock(exo, R, d_raw)
    local cfg = exo.cfg
    local n = exo.n()
    local bins = R.sample and R.sample.bins or {}
    local veyr_id = R.sample and R.sample.veyr_id
    R.sample = nil
    local per_char = d_raw / n
    if per_char < cfg.sample.floor_dps then
        exo.log("sample", { bins5s = join(bins), D_raw = num(d_raw), per_char = num(per_char), result = "void" })
        exo.fail("void: no damage sample")
        return false
    end
    local H = measure_h(exo)
    if not H then
        exo.fail("void: sample interrupted")
        return false
    end
    local bracket = scale.bracket(cfg, n)
    local ref = cfg.sample.reference_dps_per_char[bracket]
    local D, side
    if ref then
        D, side = scale.clamp(d_raw, ref * n, cfg.sample.clamp_low, cfg.sample.clamp_high)
        R.calibration = false
    else
        D, side = d_raw, nil
        R.calibration = true
    end
    R.D_raw, R.D, R.H = d_raw, D, H
    -- D is the dps of the members living at the lock (D_living); spawns scale it to those living then
    R.D_living = math.max(1, scale.members_left(R) or n)
    R.locked_at = exo.now()   -- core's kill line: Veyr's fight after the lock (fight_after_lock)
    R.E = require("exodus_pay").tier_for(cfg, D / n)

    -- (a GM lock may come with no sample running: Veyr is then whichever is up)
    local veyr = (veyr_id and exo.mob(veyr_id)) or exo.mobs_of("veyr")[1]
    if veyr then scale.apply(exo, R, veyr, "veyr", R.mobs and R.mobs[veyr:GetID()]) end
    R.D_sample = D
    R.D_peak = math.max(R.D_peak or 0, D)
    R.D_open = D

    exo.log("sample", {
        -- (build 8: bins5s = each 5 s bin's TOTAL damage; D_raw = the middle two bins' mean / 5, the raid's dps)
        bins5s = join(bins), D_raw = num(d_raw), D = num(D), clamp = side or "none",
        bracket = bracket, n = n, H = num(H), E = R.E, calibration = R.calibration and "yes" or "no",
    })
    exo.tell_all(15, "The castle has taken your measure.")
    if exo.save then exo.save() end   -- the measure must survive a reload (a resumed captains stage would sample again)
    return true
end

function scale.tick(exo, R, now)
    if R.D ~= nil then scale.tick_fights(exo, R, now) return end
    local S = R.sample
    if not S or not S.opened_at then return end
    local veyr = exo.mob(S.veyr_id)
    if not veyr then
        R.sample = nil
        exo.fail("void: sample interrupted")
        return
    end
    local cfg = exo.cfg
    if now - S.opened_at >= cfg.sample.seconds then
        scale.lock(exo, R, scale.middle_two(S.bins, cfg.sample.seconds / cfg.sample.bins))
        return
    end
    if engaged(R, veyr) then
        S.empty_since = nil
    else
        -- a member can drop off his list for a moment (a rescue, a feign, a zone line): grace_seconds in a row
        S.empty_since = S.empty_since or now
        if now - S.empty_since < (cfg.sample.grace_seconds or 0) then return end
        exo.log("sample", { result = "void", why = "nobody engaged", seconds = now - S.empty_since })
        R.sample = nil
        exo.fail("void: sample interrupted")
        return
    end
    -- Topped up every second while he is measured, so no raid, however strong, can kill him inside the window
    veyr:SetHP(veyr:GetMaxHP())
end

-- ---------------------------------------------------------------------------- every event NPC
-- Called by exo.spawn for each new NPC. Kinds without a mobs entry (props, controller, marker) are untouched.
-- Before D exists only Veyr spawns: he starts the sample instead.
-- info: the mob's R.mobs entry (info.focus overrides the kind's focus; info.max_hp records what was set)
function scale.focus_of(exo, R, kind, info)
    local m = exo.cfg.mobs[kind]
    local f = (info and info.focus) or (m and m.focus) or 0
    return f * (R.time_scale or 1)
end

function scale.apply(exo, R, npc, kind, info)
    local m = exo.cfg.mobs[kind]
    if not m then return end
    if R.D == nil then
        if kind == "veyr" and not R.sample then scale.begin(exo, R, npc) end
        return
    end
    local hp = math.max(1, scale.d_now(exo, R) * scale.focus_of(exo, R, kind, info))
    set_max_hp(npc, hp)
    if info then info.max_hp, info.spawn_max, info.D_at = math.floor(hp), math.floor(hp), R.D end
    set_hits(exo, R, npc, m, R.H or 0)
    set_cc(npc, m)
end

-- ---------------------------------------------------------------------------- the ratchet and catch-up
-- Veyr's 20 s sample only sets the first D. Every elite's whole fight measures the raid again, so holding back
-- during the sample gains nothing (cfg.ratchet, cfg.catchup). Everything here reads cumulative evidence (a fight's
-- total damage over its engaged seconds), never a short window: an honest opener runs at 3x D for its first
-- seconds (live: sample 439k, first seconds 1.48M) and must not read as a sandbag.
--   * R.fights[npc id] = { kind, dealt, own, secs, first, spawn_max, raised_at }: for an elite (Veyr from the lock,
--     Orra, Vor, Iven, Thane), the seconds it had someone on its hate list (its focus clock), the raid's damage to
--     all event mobs in those seconds (its adds count: the raid was fighting) and its own damage taken.
--     R.trash_pool = { dealt, secs }: trash fought while no elite is (a pool is judged once no trash is up).
--     Per second, trash counts only its most-hit mob (splash on a pack is not counted twice).
--   * Ratchet: only at an elite's death (dealt / max(secs, min_engaged) x share) and for the trash pool (after
--     ratchet.min_seconds x time_scale); D = max(D, measured x share), never lowered; later spawns use it.
--   * Catch-up: from max(start_pct of its scaled focus, min_seconds) into the fight, at most once per every s:
--     avg = own / max(secs, min_engaged); if secs + HP / avg < fast_pct of focus, HP (and max HP, the bar keeps
--     its percent) rise so the fight lasts to target_pct of focus at min(avg, its design rate) (spawn HP / focus,
--     i.e. D): an opener decays, so the raise never assumes the burst goes on; a raid far above D is held by the
--     floor and measured at the death. At most max_mult x its spawn HP.
--   * The floor (lethal protection only): before min_fight_pct of its scaled focus, a member's hit that would kill
--     the elite or leave it under floor_pct of its spawn HP is met by first adding avg x (that point - secs) to its
--     HP (avg as above, this hit included). Any other hit is untouched, at second 0 too.
local function is_elite(cfg, kind)
    local m = cfg.mobs[kind]
    return m and m.class ~= "trash"
end

local function fight_of(R, id, info)
    R.fights = R.fights or {}
    local f = R.fights[id]
    if not f then
        f = { kind = info.kind, dealt = 0, secs = 0, own = 0, active = 0, act_hist = {}, hist = {}, living = 0, present = 0,
              own_since = 0, eng = 0, quiet = 0, q = {}, spawn_max = info.spawn_max or info.max_hp }
        R.fights[id] = f
    end
    return f
end

-- An elite's design rate: its spawn HP over its scaled focus (D x members' share, per second)
local function design_rate_of(exo, R, kind, f)
    return (f.spawn_max or 0) / math.max(1, scale.focus_of(exo, R, kind))
end

-- The raid damage a second needs to count as fighting: correction.active_rate_pct of the design rate
function active_floor(exo, R, info, f)
    local c = exo.cfg.correction
    return design_rate_of(exo, R, info.kind, f) * ((c and c.active_rate_pct) or 10) / 100
end

-- For core's kill line: the damage it took from the raid and its fight seconds
-- (returns damage dealt to it, its clock seconds, its active seconds, its engaged seconds; the killing second
-- counted as an active one, with a short pause before it)
function scale.fight_summary(R, id, gap)
    local f = R.fights and R.fights[id]
    if not f then return nil end
    local pending = (R.sec_dmg and R.sec_dmg.own[id]) or 0
    local add = (pending > 0) and 1 or 0
    local q = (add == 1 and (f.quiet or 0) > 0 and (f.quiet or 0) < (gap or 3)) and f.quiet or 0
    return (f.own or 0) + pending, (f.secs or 0) + add, (f.active or 0) + add, (f.eng or 0) + add + q
end

-- Pure: the rate the raid reached in at least k of these seconds (the k-th highest value; 0 if fewer)
function scale.sustained(hist, k)
    if not hist or #hist < k or k < 1 then return 0 end
    local s = sorted_copy(hist)
    return s[#s - k + 1]
end

-- Pure (build 10): the SUSTAINED rate: the best average over any `window` contiguous seconds of hist; a fight
-- shorter than one window is its whole mean (dealt / engaged). Spikes move it by spike / window at most.
function scale.sustained_rate(hist, window)
    local n = hist and #hist or 0
    if n == 0 then return 0 end
    window = math.max(1, math.floor(window or 1))
    if n <= window then
        local sum = 0
        for _, v in ipairs(hist) do sum = sum + v end
        return sum / n
    end
    return scale.peak_rate(hist, window)
end

-- Pure: each second held at the k-th highest second (one giant hit, or up to k-1 burst seconds, counts as an
-- ordinary good second)
function scale.clip_k(hist, k)
    local top = scale.sustained(hist, k)
    if top <= 0 then return hist end
    local out = {}
    for i, v in ipairs(hist) do out[i] = math.min(v, top) end
    return out
end

-- living: the mean number of living members while `measured` was dealt (D is kept for R.D_living members)
-- support (build 7): the per-second evidence, the rate reached in at least ratchet.evidence_seconds (5) active
-- seconds (scale.sustained; 0 for the trash pool). One ratchet raises D at most max_step x unless that evidence
-- carries it further (then at most to the supported rate): one giant hit, or a short burst, moves D a bounded step.
local function ratchet(exo, R, measured, by, living, share, support)
    local cfg = exo.cfg
    share = share or (by == "trash" and (cfg.ratchet.trash_share or cfg.ratchet.share) or cfg.ratchet.share)
    local k = 1
    if cfg.ratchet.per_living and living and living > 0 and R.D_living then k = R.D_living / living end
    local new = math.floor(measured * k * share)
    if not R.D or new <= R.D then return false end
    local step = cfg.ratchet.max_step
    if step and new > R.D * step then
        local cap = math.floor(math.max(R.D * step, (support or 0) * k * share))
        if new > cap then
            exo.log("ratchet_bounded", { by = by, from = num(R.D), wanted = num(new), to = num(cap), support = num(support or 0) })
            new = cap
        end
    end
    exo.log("ratchet", { from = num(R.D), to = num(new), by = by, living = living and math.floor(living + 0.5) or nil })
    R.D = new
    R.D_final = new
    R.ratchets = (R.ratchets or 0) + 1
    R.D_peak = math.max(R.D_peak or 0, new)   -- (the highest D ever set: logs and labs; pay is scale.pay_d)
    R.D_open = new   -- (build 10: untested until an elite fought at it lands; see scale.judge_fight)
    R.E = require("exodus_pay").tier_for(cfg, scale.pay_d(R) / exo.n())
    exo.tell_all(15, "The castle takes your measure anew.")
    return true
end
scale.ratchet = ratchet

-- The downward correction (cfg.correction): an elite whose ENGAGED time (see fight_second) ran over slow_mult x its
-- design seconds lowers D toward its damage per engaged second (only when that is under D), never under
-- floor_of_peak x the highest D the run has had. Idle stretches (quiet gaps of gap_seconds or more) are in neither
-- the time nor the rate, so standing around never lowers D. Pay keeps the highest D.
local function correct_down(exo, R, f, measured, living)
    local c = exo.cfg.correction
    if not (c and c.slow_mult) or not R.D then return false end
    local design = scale.focus_of(exo, R, f.kind)
    -- (build 7: slow on its ENGAGED time: from its first active second, whole quiet gaps of gap_seconds or more
    -- left out. Stopping and starting does not stretch it; the pauses of a bursty raid do count. Live build 6:
    -- a solo's clock ran 1.7x its active seconds, and active < 75 percent of the clock skipped every slow fight)
    if design <= 0 or (f.eng or 0) <= design * c.slow_mult then return false end
    if (f.floored or 0) > 0 or (f.raises or 0) > 0 then return false end   -- (a raised mob is no slow fight)
    local cfg = exo.cfg
    if cfg.ratchet.per_living and living and living > 0 and R.D_living then measured = measured * R.D_living / living end
    -- (build 10: the floor guards the highest CONFIRMED D (or the sample), not the highest D ever set: an
    -- unconfirmed raise, an over-read, is corrected fully to this elite's measured rate. Raid test b8 try 3: the
    -- floor held 0.75 x an over-read 4.04M at 3.03M while Iven measured 1.86M)
    local peak = scale.confirmed_base(R)
    -- (to the measured rate itself, not x share: a raid at its D whose elite ran long behind adds is not lowered)
    local new = math.floor(math.max(measured, peak * c.floor_of_peak))
    if new >= R.D then return false end
    exo.log("correction", { kind = f.kind, from = num(R.D), to = num(new), secs = f.secs, design = math.floor(design + 0.5),
        active = f.active, engaged = f.eng, measured = num(measured), peak = num(peak) })
    R.D = new
    R.D_final = new
    R.corrections = (R.corrections or 0) + 1
    R.D_open = new   -- (the corrected D is untested; the refuted raise no longer pays)
    R.E = require("exodus_pay").tier_for(cfg, scale.pay_d(R) / exo.n())
    return true
end
scale.correct_down = correct_down

-- Build 10: CONFIRMED D. An elite spawned at D (info.D_at) that died within ratchet.confirm_mult (1.25) x its
-- design on engaged time confirms that D: R.D_confirmed = the highest so confirmed. The correction's floor is
-- floor_of_peak x max(D_confirmed, the sample's D).
function scale.confirmed_base(R)
    return math.max(R.D_confirmed or 0, R.D_sample or 0)
end

-- Pay's D (scale.pay_d): max(the highest confirmed D, the sample's D, the D now in force if no elite has yet been
-- fought at it (R.D_open)). A raise that the next elite's fight refutes (it ran slow at that D and corrected)
-- stops paying; an honest raid whose raises hold (or are never tested: the last one) is paid as before (on the
-- highest D). Marks already banked at a checkpoint are never taken back.
function scale.pay_d(R)
    local d = math.max(R.D_confirmed or 0, R.D_sample or 0, R.D_open or 0)
    return d > 0 and d or (R.D or 0)
end

-- At an elite's death (not a GM kill): confirm the D it was spawned at, or (corrected = true) mark the open D it
-- was fought at as refuted
function scale.judge_fight(exo, R, info, f, corrected)
    local d_at = info and info.D_at
    if not d_at or not R.D then return end
    local design = scale.focus_of(exo, R, f.kind)
    local rc = exo.cfg.ratchet
    if design > 0 and (f.eng or 0) <= design * (rc.confirm_mult or 1.25) then
        if d_at > (R.D_confirmed or 0) then
            R.D_confirmed = d_at
            exo.log("d_confirmed", { kind = f.kind, D = num(d_at), engaged = f.eng, design = math.floor(design + 0.5) })
        end
        if R.D_open and R.D_open <= d_at then R.D_open = nil end
    end
end

-- Members still in the escape (not retired: a linkdead member counts, so leaving the zone before a spawn gains
-- nothing). nil without a roster.
function scale.members_left(R)
    if not R.roster then return nil end
    local n = 0
    for _, m in pairs(R.roster) do if m.status ~= "retired" then n = n + 1 end end
    return n
end

-- The D a spawn uses now: with ratchet.per_living, D per member at the lock x members left now (a raid that
-- loses members faces mobs sized for those left; the per-member measure never goes down)
function scale.d_now(exo, R)
    if not R.D then return nil end
    local rc = exo.cfg.ratchet
    local living = scale.members_left(R)
    if not (rc and rc.per_living) or not R.D_living or not living or living <= 0 then return R.D end
    return R.D * living / R.D_living
end

-- Every event mob's damage from members after the lock (core's npc event_damage_taken). Returns what the event
-- returns: 0 (the hit stands) or, from the floor, a smaller replacement (> 0) that leaves the elite standing.
-- Only HP really taken off counts (build 7): a hit is credited at most the HP the mob had (the event fires before
-- SetHP, attack.cpp:4578-4602: an overkill or a 2-billion hit credits what it removed); only active roster members
-- and their pets count (no NPC, no GM #damage from outside the roster); a GM kill (Mob::Kill) fires no damage
-- event at all and so credits nothing (core marks it for on_fight_end).
function scale.on_fight_damage(exo, R, info, e)
    if not R.D or not info or not exo.cfg.mobs[info.kind] then return 0 end
    if (e.damage or 0) <= 0 or not e.self then return 0 end
    if not roster_char(R, attacker_of(e)) then return 0 end
    -- gathered per second; scale.tick_fights shares it out
    R.sec_dmg = R.sec_dmg or { elite = 0, trash = {}, own = {} }
    local sd, id, npc = R.sec_dmg, e.self:GetID(), e.self
    local damage, out = e.damage, 0
    if is_elite(exo.cfg, info.kind) then
        -- (offered: the raid's hits as made, before the floor and the HP clamp: the floor's rate reads them, held
        -- to what evidence_seconds of them reached, so a sustained real rate gets through and one giant hit does not)
        sd.offered = sd.offered or {}
        sd.offered[id] = (sd.offered[id] or 0) + damage
        local o = scale.floor_guard(exo, R, info, npc, damage)
        if o and o > 0 then out, damage = o, o end
        damage = math.min(damage, math.max(0, npc:GetHP()))
        sd.elite = sd.elite + damage
        sd.own[id] = (sd.own[id] or 0) + damage
    else
        damage = math.min(damage, math.max(0, npc:GetHP()))
        sd.trash[id] = (sd.trash[id] or 0) + damage
    end
    return out
end

-- This second's raid damage: everything on elites plus the most-hit trash mob (splash and spread on a pack
-- is not counted twice)
local function sec_total(R)
    local sd = R.sec_dmg
    if not sd then return 0, 0 end
    local best = 0
    for _, v in pairs(sd.trash) do if v > best then best = v end end
    return sd.elite + best, best
end

-- An elite's own damage per engaged second so far (this second's included): never over fewer than min_engaged
local function avg_rate(cfg, R, f, id)
    local own = (f and f.own or 0) + ((R.sec_dmg and R.sec_dmg.own[id]) or 0)
    local secs = f and f.secs or 0
    return own / math.max(secs, (cfg.catchup and cfg.catchup.min_engaged) or 3)
end

-- The raid's measured dps over a fight (never from under min_engaged seconds: one big hit is not a rate)
local function fight_rate(cfg, f)
    return f.dealt / math.max(f.secs, (cfg.catchup and cfg.catchup.min_engaged) or 3)
end

-- A raise sized from evidence, never by multiplying the current max: the HP it should have left (hp_to) on top
-- of what the raid has already dealt it (own). Max HP becomes own + hp_to (the bar shows what is left of that),
-- at most raise_cap x its current max in one raise (but never less than `need`, if given)
-- evidence, must leave it standing) and max_mult x its spawn HP in all, and never past HP_MAX (2^50). Returns the new
-- max and HP, or nil when that is no raise.
local function sized_raise(exo, npc, info, f, own, hp_to, need)
    local cu = exo.cfg.catchup
    local max, hp = npc:GetMaxHP(), npc:GetHP()
    local want = math.max(max, own + hp_to)
    local cap = math.min(max * (cu.raise_cap or 4), (f.spawn_max or max) * (cu.max_mult or 200))
    local new_max = math.min(want, math.max(cap, need or 0), HP_MAX)
    new_max = math.max(new_max, max)
    hp_to = math.min(hp_to, new_max)
    if hp_to <= hp then return nil end
    npc:ModifyNPCStat("max_hp", num(new_max))
    npc:SetHP(math.floor(hp_to))
    info.max_hp = math.floor(new_max)
    return new_max, hp_to, new_max < want
end

local function catch_up(exo, R, npc, info, f, id)
    local cfg, cu = exo.cfg, exo.cfg.catchup
    if not f.first then return end
    local design = scale.focus_of(exo, R, info.kind, info)
    -- from start_pct (20) of its focus on its engaged time, with at least min_active (5) active seconds
    local eng = f.eng or 0
    if eng < math.max(design * (cu.start_pct or 20) / 100, cu.min_seconds or 5) then return end
    if (f.active or 0) < (cu.min_active or 5) then return end
    if f.raised_at and eng - f.raised_at < (cu.every or 5) then return end
    local hp, max = npc:GetHP(), npc:GetMaxHP()
    if hp <= 0 or max <= 0 then return end
    -- After a raise, the other way: a raise is sized on the rate so far, and a long burst opener (a solo's
    -- discipline running past the opener seconds) reads as a raid far above D. Once the recent rate shows the
    -- fight will run past slow_pct of its design, its HP comes back down so it lasts target_pct at that rate, but
    -- never under what it would have left at its design rate (an idle raid gains nothing) and never more than
    -- the raises added. (Live solo, time scale 0.5: a 13 s burst read 1.07M a second, the raise sized for it,
    -- then 473k a second: Orra 1.77x her design.)
    if (f.raises or 0) > 0 and not (f.lowered_at and eng - f.lowered_at < (cu.every or 5)) then
        local w = scale.ratchet_window(exo, R, info.kind)
        local act = f.act_hist or {}
        if #act >= w then
            local recent = {}
            for i = #act - w + 1, #act do recent[#recent + 1] = act[i] end
            local top = scale.sustained(recent, cu.clip_k or 2)
            local sum = 0
            for _, v in ipairs(recent) do sum = sum + math.min(v, top > 0 and top or v) end
            local rate = sum / w
            local target = design * cu.target_pct / 100
            local design_rate = design_rate_of(exo, R, info.kind, f)
            -- (only when the raid is back near the elite's design rate: a raid still far above it, as after an
            -- under-read sample, earned its raise)
            if rate > 0 and rate <= design_rate * (cu.slow_pct or 125) / 100 and eng < target
                and eng + hp / rate > design * (cu.slow_pct or 125) / 100 then
                local unraised = (f.spawn_max or max) - (f.own or 0)
                local floor_hp = math.max((target - eng) * design_rate, unraised, 1)
                local want = math.max((target - eng) * rate, floor_hp)
                if want < hp * 0.999 then
                    npc:SetHP(math.floor(want))
                    f.lowered_at = eng
                    exo.log("catchdown", { kind = info.kind, hp_from = num(hp), hp_to = num(want), engaged = eng,
                        rate = num(rate), max_hp = num(max) })
                    return
                end
            end
        end
    end
    if hp <= max * (cu.max_hp_pct or 35) / 100 then return end
    -- the projection: its sustained rate per engaged second (opener left out) on its engaged time
    -- (the opener left out: ratchet.skip_seconds, at most opener_pct (15) of its focus so a short test-mode fight
    -- is judged in time; then at least min_active seconds past it: a burst is never assumed to go on)
    local skip = math.min(cfg.ratchet.skip_seconds or 0, math.floor(design * (cu.opener_pct or 15) / 100))
    local hist = f.act_hist or {}
    if #hist < skip + (cu.min_active or 5) then return end
    -- The seconds after the opener, each held at the second-highest of them: one giant second is not a rate, but
    -- an uneven fighter's real damage counts. (Holding every second at the evidence_seconds-th highest of the
    -- WHOLE fight, as before, cut an uneven solo's big seconds to its small ones: live, a member who held back
    -- for the sample was read at 361k a second against a real 740k, and Orra died in 18 s of a 30 s design.)
    local post = {}
    for i = skip + 1, #hist do post[#post + 1] = hist[i] end
    local top = scale.sustained(post, cu.clip_k or 2)
    if top > 0 then
        for i, v in ipairs(post) do post[i] = math.min(v, top) end
    end
    local rate = mean_from(post, 1)   -- (per engaged second: its short pauses are in it)
    if not rate or rate <= 0 then return end
    local projected = eng + hp / rate
    if projected >= design * cu.fast_pct / 100 then return end
    local want = (design * cu.target_pct / 100 - eng) * rate
    if want <= hp * 1.001 then return end
    local new_max, hp_to, capped = sized_raise(exo, npc, info, f, f.own or 0, want)
    if not new_max then return end
    f.raised_at = eng
    f.raises = (f.raises or 0) + 1
    exo.log("catchup", { kind = info.kind, max_from = num(max), max_to = num(new_max), hp_pct = math.floor(100 * hp / max),
        hp_to = num(hp_to), secs = f.secs, active = f.active, engaged = eng, projected = math.floor(projected + 0.5), rate = num(rate),
        capped = capped and "yes" or nil })
end

-- The floor (see above), from core's npc event_damage_taken before the engine takes the hit off.
-- Build 7: the raise is sized from the fight's rate, never from the hit that triggers it (live raid test: two floors
-- took Orra from 35.6M to 220.6M max in 24 s; the hits were real, but a single 2-billion hit would have raised her
-- by 2 billion and then counted as dealt): rate = max(its design rate, its own damage before this hit per clock
-- second over at least min_engaged), HP + rate x (min_fight_pct of focus - clock). A hit still lethal after that
-- raise is cut to leave it at floor_pct of its spawn HP: the returned replacement (> 0), else nil.
local function floor_guard(exo, R, info, npc, damage)
    local cu = exo.cfg.catchup
    if not (cu and cu.min_fight_pct) then return nil end
    local id = npc:GetID()
    local f = fight_of(R, id, info)   -- (a floor can come before the fight's first tick)
    local secs = f.eng or 0   -- (its engaged time)
    local design = scale.focus_of(exo, R, info.kind, info)
    local left = design * cu.min_fight_pct / 100 - secs
    if left <= 0 then return nil end
    local hp, max = npc:GetHP(), npc:GetMaxHP()
    if hp <= 0 or max <= 0 then return nil end
    -- not lethal: untouched (floor_pct of its spawn HP: a raised max, the bar kept at its percent, must not make
    -- every later hit look lethal)
    local floor_hp = math.max(1, (info.spawn_max or max) * (cu.floor_pct or 3) / 100)
    if hp - damage >= floor_hp then return nil end
    -- (dealt before this hit: on_fight_damage has not counted it yet). The rate reads finished seconds only, and
    -- one raise per second at most: a burst of giant hits in one second is cut, it never feeds its own raise
    local before = (f.own or 0) + ((R.sec_dmg and R.sec_dmg.own[id]) or 0)
    local new_max, hp_set, capped
    local now = exo.now and exo.now() or secs
    if f.floor_at ~= now then
        f.floor_at = now
        -- the rate the raid's hits reached in evidence_seconds of its finished clock seconds (fewer seconds than
        -- that: what it offered per second, at most max_step x its design rate); never under its design rate
        local design_rate = design_rate_of(exo, R, info.kind, f)
        local rc = exo.cfg.ratchet
        local k = rc.evidence_seconds or 5
        local hist = f.off_hist or {}
        local seen
        if #hist >= k then
            -- (build 10: the k-th highest of its LAST sustained window of seconds, was of the whole fight: a burst
            -- earlier in the fight no longer sizes it; a sandbagger turning real is still sized at once. The
            -- window's mean was tried: it sized a sandbagger turning real at 0.75x honest, under the lab's 0.8)
            local w = scale.ratchet_window(exo, R, info.kind)
            if #hist > w then
                local last = {}
                for i = #hist - w + 1, #hist do last[#last + 1] = hist[i] end
                seen = scale.sustained(last, k)
            else
                seen = scale.sustained(hist, k)
            end
        else
            seen = math.min((f.offered or 0) / math.max(secs, 1), design_rate * (rc.max_step or 2))
        end
        local rate = math.max(design_rate, seen)
        new_max, hp_set, capped = sized_raise(exo, npc, info, f, before, hp + rate * math.max(left, 1))
    end
    local out
    local now_hp = npc:GetHP()
    if damage > now_hp - floor_hp then
        out = math.max(1, math.floor(now_hp - floor_hp))
    end
    if not new_max and not out then return nil end
    f.floored = (f.floored or 0) + 1
    exo.log("floor", { kind = info.kind, secs = secs, hp_from = num(hp), hp_to = num(hp_set or now_hp), max_from = num(max),
        max_to = num(new_max or max), capped = capped and "yes" or nil, hit = num(damage), cut_to = out and num(out) or nil })
    return out
end
scale.floor_guard = floor_guard

-- Each second after the lock: engaged seconds, catch-up, and the trash pool's end
-- One second of an elite's fight (see tick_fights). Returns true when the second is on its clock.
--   f.first: the clock runs (from its first active second); f.secs: clock seconds; f.active: seconds with own >=
--   the active floor; f.eng: ENGAGED seconds (build 7): active seconds plus the quiet seconds between them when the
--   pause was shorter than correction.gap_seconds (3): a bursty raid's pauses are fighting, a real stop is not.
--   f.act_hist: its own damage in each engaged second (the ratchet, the peak, the catch-up read it); f.living /
--   f.present: summed over engaged seconds; f.q: the pending quiet seconds; f.quiet: their count.
local function fight_init(f)
    f.first, f.secs, f.active, f.eng, f.act_hist, f.own_since, f.quiet, f.q = 0, 0, 0, 0, {}, 0, 0, {}
    f.dealt, f.hist, f.living, f.present, f.off_hist = 0, {}, 0, 0, {}
end

local function engage(f, s)
    f.eng = f.eng + 1
    f.act_hist[#f.act_hist + 1] = s[1]
    f.living = f.living + s[2]
    f.present = f.present + s[3]
end

-- an active second: a short pause before it joins the engaged time
local function active_second(exo, f, mine, living, present)
    local gap = (exo.cfg.correction and exo.cfg.correction.gap_seconds) or 3
    if f.quiet > 0 and f.quiet < gap then
        for _, q in ipairs(f.q) do engage(f, q) end
    end
    f.q, f.quiet = {}, 0
    f.active = f.active + 1
    engage(f, { mine, living, present })
end

function scale.fight_second(exo, R, info, f, npc, mine, total, engaged_now, living, present)
    local c = exo.cfg.correction or {}
    local act = mine > 0 and mine >= active_floor(exo, R, info, f)
    if not f.first then
        if not act then return false end
        fight_init(f)
    end
    if not (engaged_now or mine > 0) then return false end
    f.secs = f.secs + 1
    f.dealt = f.dealt + total
    f.hist[#f.hist + 1] = total
    f.own_since = f.own_since + mine
    if act then
        active_second(exo, f, mine, living, present)
    else
        f.quiet = f.quiet + 1
        f.q[#f.q + 1] = { mine, living, present }
        local max = npc:GetMaxHP()
        if f.quiet >= (c.reset_quiet or 10) and f.own_since < max * (c.reset_dealt_pct or 5) / 100 then
            exo.log("fight_clock_reset", { kind = info.kind, secs = f.secs, active = f.active, engaged = f.eng, dealt = num(f.own_since) })
            f.first, f.secs, f.active, f.eng, f.raised_at = nil, 0, 0, 0, nil
            return false
        end
    end
    return true
end


-- The raid's damage to this elite per engaged second, its opener (ratchet.skip_seconds) left out when the fight
-- is long enough
local function own_rate(exo, R, f, hist)
    hist = hist or f.act_hist or {}
    if #hist == 0 then return 0 end
    local me = (exo.cfg.catchup and exo.cfg.catchup.min_engaged) or 3
    local skip = exo.cfg.ratchet.skip_seconds or 0
    if skip > 0 and #hist >= skip + me then return mean_from(hist, skip + 1) end
    local sum = 0
    for _, v in ipairs(hist) do sum = sum + v end
    return sum / math.max(#hist, me)
end
scale.own_rate = own_rate

function scale.tick_fights(exo, R, now)
    local cfg = exo.cfg
    if not cfg.ratchet then return end
    local total, best_trash = sec_total(R)
    local own = R.sec_dmg and R.sec_dmg.own or {}
    local offered = R.sec_dmg and R.sec_dmg.offered or {}
    R.sec_dmg = nil
    local trash_up, trash_engaged, elite_engaged = false, false, false
    local living = scale.members_left(R) or #exo.living_clients()
    local present = #exo.living_clients()   -- (standing here now: the correction's per-member frame)
    local ts = R.time_scale or 1
    for id, info in pairs(R.mobs or {}) do
        if cfg.mobs[info.kind] and info.kind ~= "herald" then
            local npc = exo.mob(id)
            if npc then
                local engaged_now = npc:IsEngaged()
                if is_elite(cfg, info.kind) then
                    local f = fight_of(R, id, info)
                    local mine = own[id] or 0
                    f.own = (f.own or 0) + mine   -- (all its damage: the evidence a raise is sized from)
                    -- Its fight clock is its ACTIVE time: it starts at the first second it takes at least
                    -- active_rate_pct of its design rate (a stray hit while the raid fights sentries is not its
                    -- fight), and goes back to zero if the fight then goes quiet reset_quiet seconds before
                    -- reset_dealt_pct of its max HP was dealt (scale.fight_second)
                    local off = offered[id] or 0
                    f.offered = (f.offered or 0) + off
                    if scale.fight_second(exo, R, info, f, npc, mine, total, engaged_now, living, present) then
                        if off > 0 then f.off_hist = f.off_hist or {}; f.off_hist[#f.off_hist + 1] = off end
                        elite_engaged = true
                        -- Veyr's first seconds after the lock against his sample: a sandbag is logged (no penalty)
                        if info.kind == "veyr" and not f.suspect_checked and R.D_raw and cfg.sample.min_share
                            and f.secs >= math.max(1, math.floor((cfg.sample.check_seconds or 5) * ts + 0.5)) then
                            f.suspect_checked = true
                            local early = (f.own_since or 0) / f.secs
                            if R.D_raw < early * cfg.sample.min_share / 100 then
                                exo.log("sandbag_suspected", { D_raw = num(R.D_raw), early = num(early), secs = f.secs })
                            end
                        end
                        if cfg.catchup then catch_up(exo, R, npc, info, f, id) end
                    end
                else
                    trash_up = true
                    if engaged_now then trash_engaged = true end
                end
            end
        end
    end
    -- trash alone (no elite fight running): the trash pool
    if not elite_engaged and (trash_engaged or best_trash > 0) then
        R.trash_pool = R.trash_pool or { dealt = 0, secs = 0 }
        R.trash_pool.dealt = R.trash_pool.dealt + best_trash
        R.trash_pool.secs = R.trash_pool.secs + 1
        R.trash_pool.living = (R.trash_pool.living or 0) + living
    end
    local tp = R.trash_pool
    if tp and not trash_up then
        if tp.secs >= cfg.ratchet.min_seconds * ts and tp.dealt > 0 then
            ratchet(exo, R, tp.dealt / tp.secs, "trash", (tp.living or 0) / tp.secs)
        end
        R.trash_pool = nil
    end
end

-- Pure: the best average over any `window` contiguous seconds of `hist` (the whole fight if shorter)
function scale.peak_rate(hist, window)
    local n = #hist
    if n == 0 then return 0 end
    local w = math.max(1, math.min(window, n))
    local sum = 0
    for i = 1, w do sum = sum + hist[i] end
    local best = sum
    for i = w + 1, n do
        sum = sum + hist[i] - hist[i - w]
        if sum > best then best = sum end
    end
    return best / math.max(w, 1)
end

-- The sustained window: max(ratchet.window_seconds, window_pct of the scaled focus)
function scale.ratchet_window(exo, R, kind)
    local rc = exo.cfg.ratchet
    -- (build 10: window_seconds x the time scale, as every other seconds knob in test runs)
    local ws = math.max(1, math.floor((rc.window_seconds or 10) * (R.time_scale or 1) + 0.5))
    return math.max(ws, math.floor(scale.focus_of(exo, R, kind) * (rc.window_pct or 25) / 100 + 0.5))
end

-- An elite died (core's death_complete): its whole fight measures the raid, however short.
-- how = "gm" (core: Mob::Kill, a GM's exo gm kill or #kill: killer itself, no damage): the fight credits nothing
-- for the kill and never ratchets D up (it ended early, on no evidence); a fight already slow may still correct.
function scale.on_fight_end(exo, R, info, id, how)
    local f = R.fights and R.fights[id]
    if not f then return end
    R.fights[id] = nil
    -- (the killing second has not been ticked yet: it counts as an active second)
    local mine = (R.sec_dmg and R.sec_dmg.own[id]) or 0
    local total = sec_total(R)
    local living = scale.members_left(R) or #exo.living_clients()
    if mine > 0 then
        f.own = (f.own or 0) + mine
        if not f.first then fight_init(f) end
        f.secs = f.secs + 1
        f.own_since = f.own_since + mine
        f.dealt = f.dealt + total
        f.hist[#f.hist + 1] = total
        active_second(exo, f, mine, living, #exo.living_clients())
    end
    if not f.first or (f.eng or 0) < 1 then return end
    -- The measure: the raid's damage to THIS elite per active second (live build 5: Veyr's clock counted the
    -- seconds spent on the two sentries he calls, so his kill read 0.66x Orra's dps), its opener left out
    -- (build 7) every second is held at the rate the raid reached in at least evidence_seconds of them: one giant
    -- hit (or one burst second) counts as an ordinary good second, never as a rate
    local rc = exo.cfg.ratchet
    -- (build 10) each engaged second held at the evidence_seconds-th highest (as before); `support`, what may
    -- carry one ratchet past max_step, is now the SUSTAINED rate (best window of scale.ratchet_window seconds;
    -- a shorter fight: its mean), no longer the k-th highest second. Under evidence_seconds of it: no support.
    local k = rc.evidence_seconds or 5
    local hist = scale.clip_k(f.act_hist, rc.clip_k or 2)
    local window = scale.ratchet_window(exo, R, f.kind)
    local support = (#hist >= k) and scale.sustained_rate(hist, window) or 0
    local measured = own_rate(exo, R, f, hist)
    -- a floor or a catch-up fired and it took missize_mult x its design rate or more: the mob was mis-sized (a
    -- sandbagged sample), so its best window is measured instead, at ratchet.peak_share (1.0): the peak stands in
    -- for the sample it corrects, and a sample carries no share (0.9 left the mock sandbagger at 0.82x honest)
    local design_rate = (f.spawn_max or 0) / math.max(1, scale.focus_of(exo, R, f.kind))
    local share
    if ((f.floored or 0) > 0 or (f.raises or 0) > 0) and (f.own_since or 0) / math.max(f.eng, 1) >= (rc.missize_mult or 3) * design_rate then
        -- (its opener, ratchet.skip_seconds, left out when the fight is long enough: a burst opener is not the
        -- rate the next elite will face)
        local skip = rc.skip_seconds or 0
        local post = hist
        if skip > 0 and #hist >= skip + window then
            post = {}
            for i = skip + 1, #hist do post[#post + 1] = hist[i] end
        end
        local peak = scale.sustained_rate(post, window)
        -- the raid's hits as made (before the floor cut them and the HP clamp), per engaged second, each second
        -- held at the second-highest: against a sandbagged sample the floor cuts the real hits, so the damage
        -- the elite took reads low (live: 300-390k a second for a real 740k)
        local off, off_sum = scale.clip_k(f.off_hist or {}, 2), 0
        for _, v in ipairs(off) do off_sum = off_sum + v end
        local offered = off_sum / math.max(f.eng, 1)
        exo.log("ratchet_peak", { kind = f.kind, cumulative = num(measured), peak = num(peak), offered = num(offered), window = window })
        measured = math.max(peak, measured, offered)
        share = rc.peak_share or 1
    end
    local per = f.living / f.eng
    -- (build 10) a fight that landed within confirm_mult x design confirms the D it was spawned at (before any
    -- ratchet it causes: that new D is open until an elite is fought at it)
    if how ~= "gm" then scale.judge_fight(exo, R, info, f) end
    local up = false
    if how == "gm" then
        exo.log("ratchet_skipped", { kind = f.kind, why = "gm_kill", secs = f.secs })
    else
        up = ratchet(exo, R, measured, f.kind, per, share, support)
    end
    local corrected = false
    if not up then
        -- the correction: the same measure (its damage per engaged second: time on its adds is a quiet gap, not in
        -- it), per member standing in its engaged seconds. (build 10: the floor reads the confirmed D; a correction
        -- replaces the open D it refuted)
        corrected = correct_down(exo, R, f, measured, f.present / f.eng)
    end

end

-- ---------------------------------------------------------------------------- guaranteed damage
-- Pure: pct percent of max_hp as whole HP, times the heroic factor and the difficulty dial, held under the
-- per-victim ceiling (ceiling x the heroic factor, never the dial), at least 1 and never past what a quest event
-- can return.
function scale.share(cfg, difficulty, max_hp, pct)
    local mult = difficulty == "heroic" and cfg.heroic.hit_mult or 1
    local amount = whole(max_hp * pct * mult * (cfg.difficulty_dial or 1) / 100)
    local ceiling = whole(max_hp * cfg.damage.ceiling * mult / 100)
    return math.max(1, math.min(amount, ceiling, INT_MAX))
end

-- A percent rolled within band { min, max } to 0.01 (exo.rand is integer and seedable)
function scale.roll(exo, band)
    return exo.rand(math.floor(band[1] * 100 + 0.5), math.floor(band[2] * 100 + 0.5)) / 100
end

-- What each class of event hit did this stage: R.capstats[stage][class] = { hits, total_pct, largest_pct }
-- (percent of the victim's own max HP; core logs and resets it at each stage change)
function scale.count(R, class, amount, max_hp)
    R.capstats = R.capstats or {}
    local stage = R.stage or "unknown"
    R.capstats[stage] = R.capstats[stage] or {}
    local st = R.capstats[stage][class]
    if not st then
        st = { hits = 0, total_pct = 0, largest_pct = 0 }
        R.capstats[stage][class] = st
    end
    local pct = max_hp > 0 and amount * 100 / max_hp or 0
    st.hits = st.hits + 1
    st.total_pct = st.total_pct + pct
    if pct > st.largest_pct then st.largest_pct = pct end
end

-- Player event_damage_taken. Returns the replacement damage (> 0), or 0 to leave the hit as the engine made it.
--
-- Engine facts (zone/attack.cpp, Mob::CommonDamage):
--   * The event fires only inside `if (damage > 0)` (attack.cpp:4423): a miss (0), an avoided hit (block -1,
--     parry -2, riposte -3, dodge -4, zone/common.h:31-34) or invulnerability (DMG_INVULNERABLE, :4378-4387)
--     never reaches it, so those stay avoided.
--   * Runes run before it: melee runes in ReduceDamage (:4506; a fully absorbed hit becomes DMG_RUNE -6,
--     :3938/:3996/:4002) and spell runes/shielding in AffectMagicalDamage (:4514; fully absorbed = 0). The event
--     still fires (:4578) with that reduced e.damage, so a rune-swallowed hit is still ours to set.
--   * A return > 0 replaces the damage, < 0 makes it 0 (:4596-4600); then SetHP and, at 0 HP, Death() and the
--     player's event_death (:4602-4625): rescues see these hits exactly as they see any other.
--   * Melee carries SPELL_UNKNOWN (NPC::Attack, attack.cpp:2511); the scripted specials mark themselves in
--     R.special_hit (transient) before their target:Damage() call.
-- Not ours: attackers that are not event mobs, damage shields, victims who are not active members, and any
-- unmarked spell from an event mob (they cast none).
-- The active member behind an attacker: the client itself, or a pet's owner (nil for anything else)
local function member_behind(R, mob)
    if not (mob and mob.valid) then return nil end
    if mob:IsPet() then
        mob = mob:GetOwner()
        if not (mob and mob.valid) then return nil end
    end
    if not mob:IsClient() then return nil end
    local cid = mob:CastToClient():CharacterID()
    local m = R.roster and R.roster[cid]
    return m and m.status == "active" and cid or nil
end

-- A member (or their pet) hitting another member while Vor's Turncoat's Brand is up (R.director.effects.charm).
-- The engine never lets one member hit another outside PvP or a duel (Mob::IsAttackAllowed, client vs client,
-- zone/aggro.cpp:906-923; a pet is judged by its owner, :898-899), so the brand's aura is scripted hits from Vor
-- (director); this is the safety net should such a hit ever arrive: a branded member's hit is lash.pct of the
-- victim's max HP (share: ceiling and Heroic multiplier), and nobody can hurt a branded member.
-- Returns nil when it is not such a hit; -1 zeroes it (attack.cpp:4596-4600).
local function brand_hit(exo, R, char_id, max_hp, e)
    local charm = R.director and R.director.effects and R.director.effects.charm
    if not (charm and next(charm)) then return nil end
    local from = member_behind(R, e.other)
    if not from or from == char_id then return nil end
    if charm[char_id] then return -1 end
    if not charm[from] then return nil end
    local amount = scale.share(exo.cfg, R.difficulty, max_hp, exo.cfg.specials.charm.lash.pct)
    scale.count(R, "charm", amount, max_hp)
    return amount
end

local player_damage
-- Returns what event_damage_taken returns (0: the engine's number stands); keeps R.last_hit[char id] = { cause,
-- by, amount } for core's death line
function scale.on_player_damage(exo, R, client, e)
    local out, cause, share = player_damage(exo, R, client, e)
    local amount = (out and out > 0) and out or ((out == 0) and (e.damage or 0) or 0)
    if amount > 0 then
        local info = R.mobs and R.mobs[e.entity_id or 0]
        local sid = e.spell_id or 0
        if not cause then cause = (sid > 0 and sid ~= SPELL_UNKNOWN) and ("spell_" .. sid) or "engine" end
        R.last_hit = R.last_hit or {}
        local by = info and info.kind
        if not by and e.other and e.other.valid and e.other.GetCleanName then by = e.other:GetCleanName():gsub("%s", "_") end
        -- (build 8: amount = the hit's own share; a hit that empties a member is sent a full max HP below zero so
        -- the engine's death fires, and that sent amount is `through` (raid test try 4 read the sent 118,532 as a
        -- Dominion of more than its 40 percent: the share was 34,532)
        R.last_hit[client:CharacterID()] = { cause = cause, by = by or "unknown", amount = math.floor(share or amount),
            through = (share and share < amount) and math.floor(amount) or nil }
    end
    return out
end

player_damage = function(exo, R, client, e)
    local char_id = client:CharacterID()
    local member = R.roster and R.roster[char_id]
    if not member or member.status ~= "active" then return 0 end
    local id = e.entity_id or 0
    local info = R.mobs and R.mobs[id]
    if not info then
        local b = brand_hit(exo, R, char_id, client:GetMaxHP(), e)
        return b or 0, b and "charm" or nil
    end
    if e.is_damage_shield then return 0, "damage_shield" end
    local cfg = exo.cfg
    local max_hp = client:GetMaxHP()
    local sp = R.special_hit and R.special_hit[id]
    local amount, class
    if sp and sp.char_id == char_id then
        amount, class = sp.amount, sp.class
        sp.landed = amount
    else
        local sid = e.spell_id or 0
        if sid > 0 and sid ~= SPELL_UNKNOWN then return 0 end
        local m = cfg.mobs[info.kind]
        local band = m and m.melee ~= false and cfg.damage.melee[m.class]
        if not band then return 0 end
        local pct = scale.roll(exo, band)
        -- a Wake Hound's fixed target takes more from that hound (director keeps the fixates)
        local fx = R.director and R.director.effects and R.director.effects.fixate
        if fx and fx[id] == char_id then pct = pct * (1 + cfg.specials.fixate.bonus_pct / 100) end
        -- an enraged Marshal Thane hits melee_mult harder (R.director.thane)
        local th = info.kind == "thane" and R.director and R.director.thane
        if th and th.enraged then pct = pct * cfg.specials.enrage.melee_mult end
        amount, class = scale.share(cfg, R.difficulty, max_hp, pct), m.class
    end
    amount = math.max(1, math.min(amount, INT_MAX))
    -- during Veyr's sample a hit never takes a member below sample.min_hp_pct (no rescue, no void)
    if R.D == nil and R.sample then
        local floor_hp = math.ceil(max_hp * (cfg.sample.min_hp_pct or 0) / 100)
        local room = client:GetHP() - floor_hp
        if amount > room then amount = room > 0 and room or -1 end
        if amount < 0 then return -1 end
    end
    scale.count(R, class, amount, max_hp)
    -- A hit that empties a member must kill: a client dies only at HP <= -(DelayDeath + 11) (Mob::HasDied,
    -- attack.cpp:6195; client.h GetDelayDeath), and between 0 and that it lies unconscious with no EVENT_DEATH, so
    -- no rescue, while the wipe rule sees nobody standing (live: a solo bled to 0 by Hunter's Mark: everyone_fell,
    -- no death, rescues unused). Taking them a full max HP below zero sends every such hit through event_death.
    local hp = client:GetHP()
    local share = amount
    if amount >= hp then amount = math.min(INT_MAX, math.max(amount, hp + max_hp)) end
    return amount, class, share
end

return scale
