-- ============================================================================
-- PIT FIGHTS: the fight itself (runs in the arena zone, driven by the controller's 1 s tick)
-- Deploy to: lua_modules/arena_fight.lua
--
-- The winner is fixed (arena_core.winner). This plans how the fight goes, beat by beat, from a random
-- generator seeded by the match, so a #reload quest or a zone restart rebuilds the same fight and resumes it.
-- The fighters really fight (they hit each other on screen); their health follows the plan every second.
-- Players can't hurt, aggro, heal past or buff the result: their abilities are switched off and the plan
-- overrides health. At the end it writes a short report of why the winner won.
-- ============================================================================

local ab  = require("arena_core")
local cfg = ab.cfg

local fight = {}
local F   -- the running fight, or nil

-- ---------------------------------------------------------------------------- seeded randomness

local function rng(seed)
    local s = seed % 2147483646 + 1
    return function(lo, hi)
        s = (s * 16807) % 2147483647
        local f = (s - 1) / 2147483646
        if not lo then return f end
        return lo + math.floor(f * (hi - lo + 1))
    end
end

local function seed_of(m)
    return ab.hash(ab.salt(), "fight:" .. m.id)
end

-- ---------------------------------------------------------------------------- text

local function mmss(sec) return string.format("%d:%02d", math.floor(sec / 60), sec % 60) end

local VERB = {
    burst  = "unleashes %s on %s!",
    dot    = "sinks %s into %s!",
    drain  = "turns %s on %s, drinking deep!",
    stun   = "staggers %s with %s!",
    enrage = "erupts in %s and tears into %s!",
}

local function emote_text(t, target_name)
    if t.kind == "stun" then return string.format(VERB.stun, target_name, t.name) end
    if t.kind == "regen" then return string.format("draws on %s, and its wounds begin to close.", t.name) end
    return string.format(VERB[t.kind] or "strikes %s at %s!", t.name, target_name)
end

-- ---------------------------------------------------------------------------- the plan

local DAMAGE_KINDS = { burst = true, dot = true, drain = true, stun = true, enrage = true }

local FALLBACK = { kind = "burst", name = "a crushing blow" }   -- for a boss configured without a damage trait

local function damage_traits(boss)
    local out = {}
    for _, t in ipairs(cfg.bosses[boss].traits or {}) do if DAMAGE_KINDS[t.kind] then out[#out + 1] = t end end
    if #out == 0 then out[1] = FALLBACK end
    return out
end

-- One candidate fight: damage taken per side per beat, moves, heals and stuns, scaled so the loser hits 0 on
-- the last beat and the winner ends at its final health.
local function draft(R, m, w, n)
    local l = ab.loser_of(w)
    local boss = { a = m.a, b = m.b }
    local d = { a = {}, b = {} }            -- damage taken (negative = healed)
    local src = { a = {}, b = {} }          -- what hit each side, per beat: { name, trait }
    local stunned = { a = {}, b = {} }      -- stunned[side][i]: side deals nothing on beat i
    for i = 1, n do
        for _, s in ipairs({ "a", "b" }) do d[s][i] = R(10, 30) / 10; src[s][i] = {} end
    end
    -- Signature moves: 3-5 per side, spread over the fight
    for _, s in ipairs({ "a", "b" }) do
        local foe = ab.loser_of(s)
        local moves = damage_traits(boss[s])
        for _ = 1, R(3, 5) do
            local i = R(2, n - 1)
            local t = moves[R(1, #moves)]
            if t then
                if t.kind == "enrage" and i < n * 0.55 then i = R(math.ceil(n * 0.55), n - 1) end
                d[foe][i] = d[foe][i] + R(50, 110) / 10
                src[foe][i][#src[foe][i] + 1] = t
                if t.kind == "dot" then
                    for k = i + 1, math.min(n - 1, i + 3) do
                        d[foe][k] = d[foe][k] + 1.5
                        src[foe][k][#src[foe][k] + 1] = t
                    end
                elseif t.kind == "stun" then
                    stunned[foe][i + 1] = true
                elseif t.kind == "drain" then
                    d[s][i] = d[s][i] - 3
                end
            end
        end
        -- Regeneration: one or two heals
        for _, t in ipairs(cfg.bosses[boss[s]].traits or {}) do
            if t.kind == "regen" then
                for _ = 1, R(1, 2) do
                    local i = R(3, n - 2)
                    d[s][i] = d[s][i] - R(30, 60) / 10
                    src[s][i][#src[s][i] + 1] = t
                end
            end
        end
    end
    for _, s in ipairs({ "a", "b" }) do
        local foe = ab.loser_of(s)
        for i = 1, n do if stunned[s][i] and d[foe][i] > 0 then d[foe][i] = 0; src[foe][i] = {} end end
    end
    -- Scale: the loser falls to 0 exactly on the last beat (a finishing blow), the winner ends at w_final
    local w_final, l_before = R(6, 28), R(4, 12)
    local function scale(s, want_total)
        local pos, neg = 0, 0
        for i = 1, n do if d[s][i] > 0 then pos = pos + d[s][i] else neg = neg - d[s][i] end end
        local f = (want_total + neg) / pos
        for i = 1, n do if d[s][i] > 0 then d[s][i] = d[s][i] * f end end
    end
    d[w][n] = 0; src[w][n] = {}
    scale(w, 100 - w_final)
    d[l][n] = 0; src[l][n] = {}
    scale(l, 100 - l_before)
    d[l][n] = l_before
    local finisher = damage_traits(boss[w])
    src[l][n] = { finisher[R(1, #finisher)] }

    local hp = { a = { [0] = 100 }, b = { [0] = 100 } }
    for i = 1, n do
        for _, s in ipairs({ "a", "b" }) do hp[s][i] = math.max(0, math.min(100, hp[s][i - 1] - d[s][i])) end
    end
    hp[l][n] = 0
    return { hp = hp, d = d, src = src, w_final = w_final }
end

-- Lead history: changes, the beat the winner took the lead for good, the loser's best late lead
local function lead_info(hp, w, n)
    local l = ab.loser_of(w)
    local changes, leader, final_from = 0, nil, 1
    local max_diff, trail, trail_at, close, close_at = 0, 0, 0, 100, 0
    for i = 1, n - 1 do
        local diff = hp[w][i] - hp[l][i]
        local now = diff > 1 and w or (diff < -1 and l or leader)
        if leader and now ~= leader then changes = changes + 1 end
        if now ~= w then final_from = i + 1 end
        leader = now
        if i < n * 0.75 then max_diff = math.max(max_diff, math.abs(diff)) end
        if i >= n / 2 and -diff > trail then trail, trail_at = -diff, i end
        if i >= n * 0.6 and diff > 0 and diff < close then close, close_at = diff, i end
    end
    return { changes = changes, final_from = final_from, max_diff = max_diff, trail = trail, trail_at = trail_at,
             close = close, close_at = close_at }
end

-- Returns { hp, events = {[i] = {{by, trait, dmg|heal}}}, n, stats, lead }
local function make_plan(m, w)
    local R = rng(seed_of(m))
    local n = math.floor(cfg.fight_seconds / cfg.beat_seconds)
    -- Half the fights are decided late (the winner takes the lead for good after 60%), half are held from
    -- earlier but stay close, so who leads at any point says little about who wins.
    local late = R() < 0.55
    local plan, info
    -- Neither fighter may touch 0 before the last beat (a real hit would then kill it and restart the fight)
    local function low_early(hp)
        for i = 1, n - 1 do if hp.a[i] < 2 or hp.b[i] < 2 then return true end end
        return false
    end
    for _ = 1, 300 do
        plan = draft(R, m, w, n)
        info = lead_info(plan.hp, w, n)
        local ok = info.max_diff <= 16 and not low_early(plan.hp)
        if late then ok = ok and info.final_from >= n * 0.6
        else ok = ok and info.final_from < n * 0.6 and info.close <= 5 and info.changes >= 1 end
        if ok then break end
    end
    plan.lead, plan.n = info, n

    -- Events (what to emote) and stats (for the report)
    local events, stats = {}, {}
    for _, s in ipairs({ "a", "b" }) do stats[s] = { dealt = 0, by = {}, best = { amount = 0 }, low_since = nil } end
    for i = 1, n do
        events[i] = {}
        for _, s in ipairs({ "a", "b" }) do
            local attacker = ab.loser_of(s)
            local dmg = plan.d[s][i]
            local named
            for _, t in ipairs(plan.src[s][i]) do
                if t.kind == "regen" then
                    events[i][#events[i] + 1] = { by = s, trait = t, heal = true }
                elseif not named then
                    named = t
                end
            end
            if dmg > 0 then
                local name = named and named.name or "melee"
                local st = stats[attacker]
                st.dealt = st.dealt + dmg
                st.by[name] = (st.by[name] or 0) + dmg
                if dmg > st.best.amount then st.best = { amount = dmg, name = name, beat = i } end
                if named and (dmg >= 4 or i == n) then events[i][#events[i] + 1] = { by = attacker, trait = named, dmg = dmg } end
            end
            if plan.hp[s][i] < 20 and not stats[s].low_since then stats[s].low_since = i end
        end
    end
    plan.events, plan.stats = events, stats
    return plan
end

-- ---------------------------------------------------------------------------- report

local function top_move(st)
    local best, amount = nil, 0
    for name, d in pairs(st.by) do
        if name ~= "melee" and d > amount then best, amount = name, d end
    end
    return best, amount
end

-- The winner's named move nearest the beat it took the lead for good
local function turning_move(plan, w)
    local at = plan.lead.final_from
    for _, i in ipairs({ at, at - 1, at + 1, at - 2 }) do
        for _, e in ipairs(plan.events[i] or {}) do
            if e.by == w and e.dmg then return e.trait.name, e.dmg, i end
        end
    end
end

local function make_report(m, w, plan)
    local l = ab.loser_of(w)
    local W, L = m.name[w], m.name[l]
    local sw, sl, info, beat = plan.stats[w], plan.stats[l], plan.lead, cfg.beat_seconds
    local lines = {}
    local upset = m.odds[w] < 50 and string.format(" (an upset at %d%%)", m.odds[w]) or ""
    lines[1] = string.format("%s defeats %s with %d%% health left%s.", W, L, math.floor(plan.hp[w][plan.n]), upset)

    local move, dmg, at = turning_move(plan, w)
    local top, amount = top_move(sw)
    local share = sw.dealt > 0 and math.floor(100 * amount / sw.dealt + 0.5) or 0
    if info.trail >= 6 then
        lines[2] = string.format("Why: %s trailed by %d%% at %s, then %s turned it%s, and %s never got back in front.",
            W, math.floor(info.trail), mmss(info.trail_at * beat), move or "a run of heavy blows",
            dmg and string.format(" with a %d%% blow at %s", math.floor(dmg), mmss(at * beat)) or "", L)
    elseif info.changes >= 3 then
        lines[2] = string.format("Why: the lead changed %d times. %s took it for good at %s%s, and %s did %d%% of its damage.",
            info.changes, W, mmss(info.final_from * beat), move and (" with " .. move) or "", top or "steady blows", share)
    else
        lines[2] = string.format("Why: %s led from %s and never gave it back. %s did %d%% of its damage.",
            W, mmss(info.final_from * beat), top or "Steady blows", share)
    end

    local lmove, lamount = top_move(sl)
    if info.trail < 6 and info.close <= 5 and info.close_at > 0 then
        lines[3] = string.format("%s closed to within %d%% at %s%s but ran out of time.", L, math.max(1, math.floor(info.close + 0.5)),
            mmss(info.close_at * beat), lmove and (" behind " .. lmove) or "")
    elseif sl.best.amount > sw.best.amount and sl.best.name ~= "melee" then
        lines[3] = string.format("%s landed the biggest blow of the fight (%s, %d%%) but couldn't follow it up.", L, sl.best.name, math.floor(sl.best.amount))
    elseif lmove then
        local low = sl.low_since and (plan.n - sl.low_since) >= 2 and mmss((plan.n - sl.low_since) * beat) or nil
        lines[3] = string.format("%s's best answer, %s, did %d%% in all%s.", L, lmove, math.floor(lamount),
            low and string.format(", and it spent the last %s below 20%%", low) or "")
    else
        lines[3] = string.format("%s never found its signature moves when it mattered.", L)
    end
    return lines
end

-- ---------------------------------------------------------------------------- zone helpers

-- skip_announced: leave out whoever also gets the server-wide line for the same moment (arena_core announce),
-- so nobody in the arena reads it twice
local function tell_zone(msg, color, skip_announced)
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid and not (skip_announced and ab.open_to(c)) then c:Message(color or 15, ab.esc(msg)) end
    end
end

local function find_fighters()
    local out = {}
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and npc:GetNPCTypeID() == cfg.npc.fighter then out[#out + 1] = npc end
    end
    return out
end

local function depop_fighters()
    for _, npc in ipairs(find_fighters()) do npc:Depop(false) end
end

local function dress(npc, key)
    local b = cfg.bosses[key]
    if b.fly then npc:SetFlyMode(1); npc:SendPayload(1, "1") end   -- hovers (the payload tells the clients; quests/arena2/1220010.lua)
    npc:SendIllusionPacket({ race = b.race, gender = b.gender, texture = b.texture, helmtexture = b.helm or b.texture, size = b.size })
    -- a client still loading the zone gets the look before it knows the mob and drops it: send it again shortly
    -- (quests/arena2/1220010.lua / 1220011.lua, timer ab_redress)
    npc:SetEntityVariable("ab_look", key)
    eq.set_timer("ab_redress", 1500, npc)
    npc:TempName((string.gsub(b.name, " ", "_")))
    npc:SetHP(npc:GetMaxHP())
end

-- Melee reach between two bosses, as the server works it out (Mob::CombatRange in zone/aggro.cpp, HitBoxMod 1):
-- from the larger size, 60 for the fixed-size dragons and wurms, and extra against Velious dragons.
local function eff_size(b)
    if b.race == 49 or b.race == 158 or b.race == 196 then return 60 end
    return b.size < 6 and 8 or b.size
end
local function reach_of(att, def)
    local s = math.max(eff_size(att), eff_size(def))
    local sq = s > 29 and s * s or (s > 19 and 2 * s * s or 4 * s * s)
    if def.race == 184 then sq = sq * 1.75 elseif def.race == 122 then sq = sq * 2.25 end
    if sq > 10000 then sq = sq / 7 end
    return math.sqrt(sq)
end

-- Where a side stands for the fight: on the line between the two fight points in the config, at most as far out
-- as its point, and close enough to the middle that both can reach (40% of the reach each side: 80% between them)
local function fight_point(side, m)
    local fa, fb = cfg.corner_a.fight, cfg.corner_b.fight
    local mx, my = (fa[1] + fb[1]) / 2, (fa[2] + fb[2]) / 2
    local own = side == "a" and fa or fb
    local dx, dy = own[1] - mx, own[2] - my
    local len = math.sqrt(dx * dx + dy * dy)
    local A, B = cfg.bosses[m.a], cfg.bosses[m.b]
    local half = math.max(4, math.min(len, 0.4 * math.min(reach_of(A, B), reach_of(B, A))))
    return { mx + dx / len * half, my + dy / len * half, own[3], own[4] }
end

-- corner = { spawn = {x, y, z, h}, fight = {x, y, z, h} }
local function spawn_fighter(corner, key, side, m)
    local spot, dest = corner.spawn, fight_point(side, m)
    local b = cfg.bosses[key]
    local lift = b.lift or 0
    local mob = eq.spawn2(cfg.npc.fighter, 0, 0, spot[1], spot[2], spot[3] + lift, spot[4])
    if not (mob and mob.valid) then return nil end
    local npc = mob:CastToNPC()
    dress(npc, key)
    npc:SetEntityVariable("ab_side", side)
    if dest then
        npc:SetRunning(false)
        -- A hovering boss flies straight in only while it has a target (without one the server walks it along
        -- the floor path, which drags it into the floor). The invisible controller serves; it holds no hate.
        if lift > 0 then
            local ctl = eq.get_entity_list():GetNPCByNPCTypeID(cfg.npc.controller)
            if ctl and ctl.valid then npc:SetTarget(ctl) end
        end
        npc:MoveTo(dest[1], dest[2], dest[3] + lift, dest[4], true)   -- walks out and holds its fight point
    end
    if b.entrance then npc:Emote(ab.esc(b.entrance)) end
    return npc
end

-- Health as a percent of the huge pool, never below 1% (500,000 points), so a real blow can't kill a fighter
-- before the scripted finish
local function set_pct(npc, pct)
    if npc and npc.valid then npc:SetHP(math.floor(npc:GetMaxHP() * math.max(1, pct) / 100)) end
end

-- Hold a fighter on its fight point: rooted (it swings but doesn't chase). One that isn't there (the zone booted
-- or reloaded after the walk-out, or something pushed it) is moved there, a hovering boss to its height.
local function hold(side)
    local npc = F.npc[side]
    if not npc then return end
    npc:SetPseudoRoot(true)
    local dest = fight_point(side, F.m)
    local lift = cfg.bosses[F.m[side]].lift or 0
    local dx, dy = npc:GetX() - dest[1], npc:GetY() - dest[2]
    if dx * dx + dy * dy > 9 or (lift > 0 and math.abs(npc:GetZ() - (dest[3] + lift)) > 3) then
        npc:GMMove(dest[1], dest[2], dest[3] + lift, dest[4])
    end
end

-- 2026-12-08: the fight is all show. The fighters never go on each other's hate list (no real swings, no real
-- damage); they face each other and play attack and casting animations and spell effects every second, while
-- the plan sets their health as before.
local function engage()
    local a, b = F.npc.a, F.npc.b
    if not (a and a.valid and b and b.valid) then return end
    hold("a"); hold("b")
    a:WipeHateList(); b:WipeHateList()
    a:FaceTarget(b); b:FaceTarget(a)
end

local SWINGS = { 5, 8, 3, 4, 1, 6, 11 }   -- 1H weapon, hand to hand, 2H slash, 2H blunt, kick, dual wield, round kick
-- Spell effect per move kind (spells_new.spellanim) and who it shows on; a trait can set its own `effect`
local MOVE_FX = {
    burst  = { fx = 198, on = "target" },   -- Supernova's burst
    dot    = { fx = 129, on = "target" },   -- Venom Blast
    drain  = { fx = 101, on = "target" },   -- Sacrifice
    stun   = { fx = 202, on = "target" },   -- Jyll's Static Pulse
    enrage = { fx = 75,  on = "self" },     -- Vindictive Strike
    regen  = { fx = 278, on = "self" },     -- Complete Heal
}

-- One fighter plays a move: a casting animation, then the effect on itself or on the other fighter
local function show_move(side, trait)
    local npc, other = F.npc[side], F.npc[ab.loser_of(side)]
    if not (npc and npc.valid and other and other.valid) then return end
    local fx = MOVE_FX[trait.kind] or MOVE_FX.burst
    npc:FaceTarget(other)
    npc:DoAnim(math.random(43, 44))
    local on = fx.on == "self" and npc or other
    on:SendSpellEffect(trait.effect or fx.fx, 1000, 0, true, 3000)
    F.cast_until = F.cast_until or {}
    F.cast_until[side] = os.time() + 2   -- no weapon swings over the cast
end

-- Each second each fighter usually swings at the other (only animations)
local function swing_tick()
    for _, side in ipairs({ "a", "b" }) do
        local npc, other = F.npc[side], F.npc[ab.loser_of(side)]
        if npc and npc.valid and other and other.valid and os.time() >= ((F.cast_until or {})[side] or 0) then
            npc:FaceTarget(other)
            local b = cfg.bosses[F.m[side]]
            local list = (b and b.swings) or SWINGS   -- a boss whose model lacks the usual swings names its own
            if math.random(100) <= 75 then npc:DoAnim(list[math.random(#list)]) end
        end
    end
end

-- ---------------------------------------------------------------------------- the announcer

-- {A} attacker, {T} target, {M} move, {a}/{b} the fighters, {pa}/{pb} their health
local CALLS = {
    intro      = { "Introducing {a}, at {oa}%, and {b}, at {ob}%! Let the fight begin!" },
    countdown  = { "{n} seconds to the fight! Last bets with the Pit Bookie in The Void!",
                   "{n} seconds! {a} and {b} are pacing the pit!", "{n} seconds to go! Find your seats!" },
    final_ten  = { "Ten seconds! The crowd counts down: ten... nine... eight..." },
    first_lead = { "{A} draws first blood!", "{A} strikes first and takes the lead!" },
    lead       = { "{A} takes the lead!", "And now it's {A} in front!", "{A} surges ahead!", "The tide turns: {A} leads!" },
    big        = { "What a hit! {A} lands {M}!", "{M}! {T} felt that one!", "{A} connects with {M}, and the crowd is on its feet!" },
    stun       = { "{T} is reeling and can't answer!", "{T} is stunned! A free swing for {A}!" },
    heal       = { "{A} isn't done yet: {M} closes its wounds!", "{A} recovers with {M}!" },
    half_hp    = { "{T} is bloodied, under half health!", "{T} is hurting, below half!" },
    quarter_hp = { "{T} is in serious trouble, below a quarter!", "{T} is staggering, under 25%!" },
    tenth_hp   = { "{T} is barely standing!", "{T} hangs on by a thread!" },
    halftime   = { "Halfway! {a} at {pa}%, {b} at {pb}%." },
    minute     = { "One minute left! {a} at {pa}%, {b} at {pb}%.", "Sixty seconds to go! {a} {pa}%, {b} {pb}%." },
    close      = { "Neck and neck! {a} at {pa}%, {b} at {pb}%.", "Nothing between them: {a} {pa}%, {b} {pb}%." },
    filler     = { "The crowd roars as {a} and {b} trade blows!", "Neither {a} nor {b} gives an inch!",
                   "Bettors are on their feet!", "{a} and {b} circle each other, looking for an opening..." },
}

local sink   -- set by fight.commentary to collect calls instead of sending them

local function shout(kind, vars)
    local list = CALLS[kind]
    local text = list[math.random(#list)]:gsub("{(%w+)}", function(k) return tostring(vars[k] or "") end)
    if sink then sink[#sink + 1] = text return end
    tell_zone(string.format("%s shouts, '%s'", cfg.announcer_name, text), 262)
end

-- Before the fight, in the arena: a call at 90 and 45 seconds and a crowd count at 10 (each once; a late join
-- skips the ones it missed). The server-wide countdown (arena_core) covers 10, 5, 2 and 1 minutes, 30 and 10 s.
local COUNTDOWN = { 10, 45, 90 }

local function countdown(m, left)
    F.counted = F.counted or {}
    for _, s in ipairs(COUNTDOWN) do
        if left <= s and not F.counted[s] then
            for _, other in ipairs(COUNTDOWN) do if other >= s then F.counted[other] = true end end
            if left > s - 5 then shout(s == 10 and "final_ten" or "countdown", { n = s, a = m.name.a, b = m.name.b }) end
            return
        end
    end
end

local MILESTONES = { { 10, "tenth_hp", 5 }, { 25, "quarter_hp", 5 }, { 50, "half_hp", 3 } }

local function new_caller(k)
    local C = { ms = {}, last = k - 1, leader = nil, half = false, minute = false }
    if k > 1 and F then   -- resuming mid-fight: what has already been called stays called
        local p = F.plan
        for _, s in ipairs({ "a", "b" }) do
            for _, ms in ipairs(MILESTONES) do if p.hp[s][k - 1] < ms[1] then C.ms[s .. ms[1]] = true end end
        end
        local diff = p.hp.a[k - 1] - p.hp.b[k - 1]
        C.leader = diff > 3 and "a" or (diff < -3 and "b" or nil)
        local elapsed = (k - 1) * cfg.beat_seconds
        C.half, C.minute = elapsed >= cfg.fight_seconds / 2, cfg.fight_seconds - elapsed <= 60
    end
    return C
end

-- One call at the start of beat k, from the health reached so far (beat k-1) and the moves landing now.
-- Nothing about later beats is used, so the calls can't give the winner away.
local function announce_beat(k)
    local p, m, C = F.plan, F.m, F.caller
    if k >= p.n then return end   -- the last beat is the finishing blow: let it speak for itself
    local hp = { a = p.hp.a[k - 1], b = p.hp.b[k - 1] }
    local name = m.name
    local base = { a = name.a, b = name.b, pa = math.floor(hp.a + 0.5), pb = math.floor(hp.b + 0.5) }
    local best
    local function add(prio, kind, vars)
        if not best or prio > best.prio then
            local v = {}
            for key, val in pairs(base) do v[key] = val end
            for key, val in pairs(vars or {}) do v[key] = val end
            best = { prio = prio, kind = kind, vars = v }
        end
    end
    local elapsed = (k - 1) * cfg.beat_seconds
    if not C.minute and cfg.fight_seconds - elapsed <= 60 then C.minute = true; add(4, "minute") end
    if not C.half and elapsed >= cfg.fight_seconds / 2 then C.half = true; add(4, "halftime") end
    for _, s in ipairs({ "a", "b" }) do
        for _, ms in ipairs(MILESTONES) do
            if hp[s] < ms[1] and not C.ms[s .. ms[1]] then
                for _, other in ipairs(MILESTONES) do if other[1] >= ms[1] then C.ms[s .. other[1]] = true end end
                add(ms[3], ms[2], { T = name[s] })
                break
            end
        end
    end
    local diff = hp.a - hp.b
    local leader = diff > 3 and "a" or (diff < -3 and "b" or nil)
    if leader and leader ~= C.leader then
        add(C.leader and 4 or 3, C.leader and "lead" or "first_lead", { A = name[leader] })
        C.leader = leader
    end
    for _, e in ipairs(p.events[k] or {}) do
        local foe = ab.loser_of(e.by)
        if e.heal then add(2, "heal", { A = name[e.by], M = e.trait.name })
        elseif e.trait.kind == "stun" then add(3, "stun", { A = name[e.by], T = name[foe] })
        elseif e.dmg and e.dmg >= 7 then add(3, "big", { A = name[e.by], T = name[foe], M = e.trait.name }) end
    end
    local quiet = k - C.last
    if quiet >= 2 and math.abs(diff) <= 3 and k > 3 then add(1, "close") end
    if quiet >= cfg.announcer_quiet then add(1, "filler") end
    if best and (best.prio >= 3 or quiet >= 2) then
        shout(best.kind, best.vars)
        C.last = k
    end
end

-- ---------------------------------------------------------------------------- the pit fence

-- Anyone but a GM on the pit floor goes back to the stands (checked every second while fighters are out)
local function fence()
    local cx, cy, r2, s = cfg.pit_center[1], cfg.pit_center[2], cfg.pit_radius * cfg.pit_radius, cfg.spectate
    for c in eq.get_entity_list():GetClientList().entries do
        if c.valid and (cfg.fence_gms or not c:GetGM()) and c:GetZ() < cfg.pit_top_z then
            local dx, dy = c:GetX() - cx, c:GetY() - cy
            if dx * dx + dy * dy < r2 then
                c:MovePC(cfg.zone.zone_id, s[1], s[2], s[3], s[4])
                c:Message(15, ab.esc("[Pit Fights] The pit is closed while the champions fight. Back to the stands with you!"))
            end
        end
    end
end

-- ---------------------------------------------------------------------------- the stables

-- Bosses not in the current or next fight stand in the stables, a different set each day so every boss is seen.
-- Checked every 30 s; rebuilt only when the set changes (about once a day).
local stables_at = 0
local stables_out = false   -- true while a fight is on: the stable bosses stand back by the wall

-- A stable spot, or (out) the same spot pulled straight back from the pit toward the wall (heading: the way
-- it walks there, facing the wall)
local function stable_spot(i, out)
    local s = cfg.stables[i]
    local d = cfg.stables_retreat or 0
    if not out or d <= 0 then return s[1], s[2], s[3], s[4] end
    local dx, dy = s[1] - cfg.pit_center[1], s[2] - cfg.pit_center[2]
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 1 then return s[1], s[2], s[3], s[4] end
    return s[1] + dx / len * d, s[2] + dy / len * d, s[3], (s[4] + 256) % 512
end

local function walk_stable(npc, i, out)
    local key = npc:GetEntityVariable("ab_boss")
    local lift = (cfg.bosses[key] and cfg.bosses[key].lift) or 0
    local x, y, z, h = stable_spot(i, out)
    npc:SetHeading(h)   -- turn round first, then walk
    -- At the end of the walk it turns back to its spot's heading: facing the pit, to watch the fight
    npc:MoveTo(x, y, z + lift, cfg.stables[i][4], true)
end

local function stables(t)
    if t < stables_at or #cfg.stables == 0 then return end
    stables_at = t + 30
    local m = F and F.m
    if not m then
        local at = ab.next_fight_at(t)
        m = at and ab.match(at)
    end
    local pool, want = {}, {}
    for _, key in ipairs(ab.roster) do
        if not (m and (key == m.a or key == m.b)) then pool[#pool + 1] = key end
    end
    local start = #pool > 0 and (math.floor(t / 86400) * #cfg.stables) % #pool or 0
    for i = 1, math.min(#cfg.stables, #pool) do want[i] = pool[(start + i - 1) % #pool + 1] end
    local have = {}
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and npc:GetNPCTypeID() == cfg.npc.resident then have[#have + 1] = npc end
    end
    -- Same bosses in the same spots (spots can change in the config): nothing to do
    local same = #have == #want
    if same then
        local slot_of = {}
        for i, key in ipairs(want) do slot_of[key] = i end
        for _, npc in ipairs(have) do
            local i = slot_of[npc:GetEntityVariable("ab_boss")]
            if not i then
                same = false
            else
                -- at home, back by the wall, or anywhere on the walk between them
                local hx, hy = stable_spot(i, false)
                local ox, oy = stable_spot(i, true)
                local x, y = npc:GetX(), npc:GetY()
                local dh = math.sqrt((x - hx) ^ 2 + (y - hy) ^ 2)
                local dout = math.sqrt((x - ox) ^ 2 + (y - oy) ^ 2)
                local span = math.sqrt((ox - hx) ^ 2 + (oy - hy) ^ 2)
                if dh + dout > span + 15 then same = false end
            end
        end
    end
    if same then return end
    for _, npc in ipairs(have) do npc:Depop(false) end
    for i, key in ipairs(want) do
        local spot = cfg.stables[i]
        local mob = eq.spawn2(cfg.npc.resident, 0, 0, spot[1], spot[2], spot[3] + (cfg.bosses[key].lift or 0), spot[4])
        if mob and mob.valid then
            local npc = mob:CastToNPC()
            dress(npc, key)
            npc:SetEntityVariable("ab_boss", key)
            npc:SetEntityVariable("ab_stable", tostring(i))
            local lift = cfg.bosses[key].lift or 0
            if lift > 0 then npc:GMMove(spot[1], spot[2], spot[3] + lift, spot[4]) end
            if stables_out then walk_stable(npc, i, true) end   -- a fight is on: straight back to the wall
        else
            stables_at = t + 5   -- spawning can fail for a few seconds after zone boot: try again soon
        end
    end
end

-- ---------------------------------------------------------------------------- run

-- The fighters are looked up by entity id every time they're used, never held: a #repop or depop frees the
-- NPC, and touching a held reference after that crashes the zone. F.npc.a returns the live NPC or nil.
local function fighter_table()
    local ids = {}
    return setmetatable({}, {
        __index = function(_, side)
            local id = ids[side]
            if not id then return nil end
            local npc = eq.get_entity_list():GetNPCByID(id)
            if npc and npc.valid then return npc end
            return nil
        end,
        __newindex = function(_, side, npc) ids[side] = npc and npc:GetID() or nil end,
    })
end

local function begin(m, t)
    local w = ab.winner(m)
    if not w then return end   -- no salt: no fight
    F = { m = m, w = w, plan = make_plan(m, w), npc = fighter_table(), said = {}, fighting = false, over = false }
    F.caller = new_caller(1)
    -- Reuse fighters left from a reload, else walk them out
    local existing = find_fighters()
    if #existing == 2 then
        for _, npc in ipairs(existing) do
            local side = npc:GetEntityVariable("ab_side")
            if (side == "a" or side == "b") and npc:GetEntityVariable("ab_match") == tostring(m.id) then F.npc[side] = npc end
        end
    end
    if not (F.npc.a and F.npc.b) then
        depop_fighters()
        F.npc.a = spawn_fighter(cfg.corner_a, m.a, "a", m)
        F.npc.b = spawn_fighter(cfg.corner_b, m.b, "b", m)
        if not (F.npc.a and F.npc.b) then   -- spawning can fail for a few seconds after zone boot: retry
            depop_fighters()
            F = nil
            return
        end
        F.npc.a:SetEntityVariable("ab_match", tostring(m.id))
        F.npc.b:SetEntityVariable("ab_match", tostring(m.id))
        if t < m.at then
            tell_zone(string.format("[Pit Fights] %s and %s take the field. The fight begins in %s.", m.name.a, m.name.b, ab.duration(m.at - t)), nil, true)
        end
    end
    if t >= m.at then   -- joining a fight already under way (late boot or reload): no second opening call
        F.fighting = true
        local done = math.floor((t - m.at) / cfg.beat_seconds)
        for i = 1, done do F.said[i] = true end
        F.caller = new_caller(done + 1)
        engage()
    end
end

local function finish(t)
    local m, w = F.m, F.w
    local l = ab.loser_of(w)
    local winner, loser = F.npc[w], F.npc[l]
    if loser then
        loser:SetHP(1)
        if winner then loser:Damage(winner, 100, 0, 0) end
        loser = F.npc[l]   -- look it up again: the blow may have killed it
        if loser and loser:GetHP() > 0 then loser:Kill() end
    end
    winner = F.npc[w]
    if winner then
        winner:WipeHateList()
        local line = cfg.bosses[m[w]].victory or "roars in triumph over the fallen {L}!"
        winner:Emote(ab.esc((line:gsub("{L}", m.name[l]))))
    end
    local lines = make_report(m, w, F.plan)
    ab.save_report(m, lines)
    for i, line in ipairs(lines) do tell_zone("[Pit Fights] " .. line, nil, i == 1) end   -- line 1 = the server-wide result
    tell_zone("[Pit Fights] Bets settle shortly. Winners collect from the Pit Bookie in The Void (the Usher will take you).")
    F.over, F.clear_at = true, t + 60
end

-- One second of the fight
local function step(t)
    local m, p = F.m, F.plan
    fence()
    if F.over then
        if t >= F.clear_at then depop_fighters(); F = nil end
        return
    end
    if not (F.npc.a and F.npc.b) then   -- a fighter was removed (#repop or a GM): start over, the plan resumes
        depop_fighters()
        F = nil
        return
    end
    if t < m.at then
        set_pct(F.npc.a, 100); set_pct(F.npc.b, 100)
        countdown(m, m.at - t)
        return
    end
    if not F.fighting then
        F.fighting = true
        tell_zone(string.format("[Pit Fights] The gates crash open: %s!", ab.matchup_text(m)))
        shout("intro", { a = m.name.a, b = m.name.b, oa = m.odds.a, ob = m.odds.b })
        F.caller.last = 1
        engage()
    end
    local elapsed = t - m.at
    if elapsed >= cfg.fight_seconds then finish(t); return end
    swing_tick()
    local beat = math.floor(elapsed / cfg.beat_seconds)
    local frac = (elapsed % cfg.beat_seconds) / cfg.beat_seconds
    for _, side in ipairs({ "a", "b" }) do
        local from, to = p.hp[side][beat], p.hp[side][math.min(p.n, beat + 1)]
        set_pct(F.npc[side], from + (to - from) * frac)
    end
    -- Moves are announced as the beat they land in begins
    local next_beat = beat + 1
    if not F.said[next_beat] then
        F.said[next_beat] = true
        for _, e in ipairs(p.events[next_beat] or {}) do
            local npc = F.npc[e.by]
            if npc and npc.valid and e.trait then
                npc:Emote(ab.esc(emote_text(e.trait, m.name[ab.loser_of(e.by)])))
                show_move(e.by, e.trait)
            end
        end
        announce_beat(next_beat)
    end
    if t >= (F.upkeep_at or 0) then
        F.upkeep_at = t + 5
        for _, side in ipairs({ "a", "b" }) do
            local npc = F.npc[side]
            if npc and npc.valid then
                npc:BuffFadeAll()     -- no buffs or debuffs from players or pets
                npc:WipeHateList()    -- drop anything else that got on the hate list (e.g. a player's pet)
            end
        end
        engage()
    end
end

-- Called every second by the controller in the arena
local idle_check_at = 0

local function clear_stables()
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and npc:GetNPCTypeID() == cfg.npc.resident then npc:Depop(false) end
    end
    stables_at = 0
    stables_out = false
end

-- A fight starting (walk-out): the stable bosses turn and walk back to the wall. Fight over: back to their spots.
local function stables_follow_fight()
    local out = F ~= nil
    if out == stables_out then return end
    stables_out = out
    for npc in eq.get_entity_list():GetNPCList().entries do
        if npc.valid and npc:GetNPCTypeID() == cfg.npc.resident then
            local i = tonumber(npc:GetEntityVariable("ab_stable"))
            if not (i and cfg.stables[i]) then   -- spawned before a reload: the nearest stable spot is its own
                local best
                for j = 1, #cfg.stables do
                    local hx, hy = stable_spot(j, false)
                    local d = (npc:GetX() - hx) ^ 2 + (npc:GetY() - hy) ^ 2
                    if not best or d < best then best, i = d, j end
                end
                if i then npc:SetEntityVariable("ab_stable", tostring(i)) end
            end
            if i and cfg.stables[i] then walk_stable(npc, i, out) end
        end
    end
end

function fight.tick()
    local t = os.time()
    -- Off: nothing in the arena (a fight under way stops; its bets still settle at the Bookie)
    if ab.mode() == "off" then
        if t >= idle_check_at then
            idle_check_at = t + 30
            if F then F = nil end
            depop_fighters()
            clear_stables()
        end
        return
    end
    stables(t)
    if F and not F.over and not ab.is_scheduled(F.m.at) then   -- a newer GM test replaces a running GM test
        local ta = ab.test_at()
        if ta and ta ~= F.m.at and t >= ta - cfg.intro_seconds and t < ta + cfg.fight_seconds then
            depop_fighters()
            F = nil
        end
    end
    stables_follow_fight()
    if F then step(t); return end
    if ab.salt() then
        local at = ab.next_fight_at(t)
        local last = ab.past_fight_times(t)[1]
        local m
        if at and t >= at - cfg.intro_seconds then
            m = ab.match(at)                       -- walk-out before the next fight
        elseif last and t < last + cfg.fight_seconds then
            m = ab.match(last)                     -- a fight in progress (late boot or reload): join it where it is
        end
        if m and not m.void and not ab.report(m) then begin(m, t) end
    end
    -- Nothing running: clear any fighter left over (e.g. a reload during the minute after a fight)
    if not F and t >= idle_check_at then
        idle_check_at = t + 30
        depop_fighters()
    end
    stables_follow_fight()
end

-- For a GM to check the plan without running it: the hp curve and the report
function fight.preview(m)
    local w = ab.winner(m)
    local p = make_plan(m, w)
    return w, p, make_report(m, w, p)
end

-- For testing: where each side stands for a match
function fight.points(m) return fight_point("a", m), fight_point("b", m) end

-- For testing: the announcer's calls for a match, beat by beat, without running the fight
function fight.commentary(m)
    local saved = F
    local w = ab.winner(m)
    F = { m = m, w = w, plan = make_plan(m, w) }
    F.caller = new_caller(1)
    local out = {}
    for k = 1, F.plan.n do
        sink = {}
        announce_beat(k)
        if sink[1] then out[#out + 1] = string.format("%d:%02d %s", math.floor((k - 1) * cfg.beat_seconds / 60), (k - 1) * cfg.beat_seconds % 60, sink[1]) end
    end
    sink, F = nil, saved
    return out, w
end

return fight
