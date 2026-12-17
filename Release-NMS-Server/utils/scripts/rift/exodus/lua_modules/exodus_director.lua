-- ============================================================================
-- EXODUS DIRECTOR (exodus_director.lua)
-- Deploy to: lua_modules/exodus_director.lua
-- Pressure on the raid: per-run picks, the three Signal Heralds, alarm thresholds (patrol, Huntmaster Iven,
-- Oathguard, Venril's hurry), Venril Sathir (watching, then hunting sections) and his hound waves, herald
-- reinforcements, and the scripted specials (writs, judgment,
-- iron call, Thane's call). Never requires core: every function takes `exo` (core) and `R` (run state) first.
-- All state lives in R.director as plain data (entity ids, char ids, numbers, strings), so it survives a
-- save/load round trip.
--
-- Reload rules (core re-enters the saved stage and calls director.on_stage again; entity ids are stale):
--   * A herald that was running (started, no outcome) is re-run from its lane start with a fresh clock:
--     the raid did not get to fight it, so neither an escape nor a kill is assumed.
--   * Alarm thresholds already in R.alarm_fired are not re-fired and their mobs are not respawned; a
--     reaction that was deferred or queued (never spawned) is still owed and fires as usual.
--   * Venril is respawned where he stood (his stage's vantage, or the section he hunts), keeping his schedule.
--   * Specials restart their schedule on the mob's next engagement (the mob is a new entity); what they left
--     on members (burns, bleeds, brands, snares, fixates) was ended by core before the resume.
-- "Stale" is decided by the process-local set `here` below: the entity ids this Lua state spawned or saw.
-- A quest reload or zone restart rebuilds the module, so anything saved before it is not in `here`.
-- ============================================================================

local director = {}

local scale = require("exodus_scale")   -- pure helpers only (share, roll)
local text = require("exodus_text")     -- every player-facing mechanic line

local SKILL_EVOCATION = 24     -- EQ::skills::SkillEvocation (common/skills.h): a spell hit, not melee
local HERALD_ARRIVE = 10       -- a herald this close to its lane end has reached the signal post
local HERALD_STUCK = 6         -- seconds without getting closer before a herald counts as stuck (spec)
local HERALD_PROGRESS = 1      -- units closer that count as progress (ignores pathing jitter)
local SENTRY_OFFSET = 6        -- called sentries appear this far beside their caller

-- Stage entry that starts each herald (runner index -> stage)
local HERALD_STAGE = { towers = 1, winch = 2, gate = 3 }

-- Kinds that never get aggro'd on spawn: heralds flee, props and the marker don't fight, and hounds are
-- aggro'd only on the members of their section by the wave code.
local NO_AGGRO = { herald = true, venril = true, seal = true, post = true, standard = true,
                   winch = true, lever = true, controller = true, hub = true, hound = true }

-- Entity ids spawned or seen by this Lua state for this R (not saved; see the header). A load that builds a new
-- R in the same Lua state (exo gm load) starts a new set too: every saved id is stale after core's resume.
local here, here_for = {}, nil
local thane_enraged   -- (defined with Thane's enrage below)
local label_of, commas   -- (with strike)

-- ---------------------------------------------------------------------------- small helpers
local function state(R)
    if here_for ~= R then here, here_for = {}, R end
    R.director = R.director or {}
    local d = R.director
    d.heralds = d.heralds or {}
    d.specials = d.specials or {}
    d.picks = d.picks or {}
    d.queue = d.queue or {}
    d.deferred = d.deferred or {}
    d.effects = d.effects or {}
    for _, k in ipairs({ "burn", "bleed", "charm", "snare", "fixate" }) do d.effects[k] = d.effects[k] or {} end
    d.rescues_n = d.rescues_n or {}   -- char id -> rescues so far (an ability notices one inside its own hit)
    R.alarm_fired = R.alarm_fired or {}
    R.flags = R.flags or {}
    return d
end

-- Wake Hound's Fixate (special 6): this hound is fixed on member c (set by its wave, re-picked by tick_fixate)
local function fixate_on(exo, R, npc, c)
    state(R).effects.fixate[npc:GetID()] = c:CharacterID()
    text.send(exo, "fixate", { npc = npc:GetCleanName() }, { to = c })
    director.mark(exo, R, "fixate", c, -1)
    exo.log("special", { name = "fixate", target = c:GetCleanName() })
end

local function mmss(s)
    s = math.max(0, math.floor(s))
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end

local function dist3(a, b)
    return math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2 + (a[3] - b[3]) ^ 2)
end

local function kind_of_type(cfg, type_id)
    for kind, id in pairs(cfg.npc) do
        if id == type_id then return kind end
    end
    return nil
end

local function beside(npc)
    return { npc:GetX() + SENTRY_OFFSET, npc:GetY(), npc:GetZ(), npc:GetHeading() }
end

-- Pure: index into cfg.sections of the last section whose min_x the position has passed
function director.section_of(cfg, x)
    local idx = 1
    for i, s in ipairs(cfg.sections) do
        if x >= s.min_x then idx = i end
    end
    return idx
end

-- Living members grouped by section: { [section] = { clients } }, plus the rear-most section (nil if none)
local function by_section(exo)
    local cfg, out, rear = exo.cfg, {}, nil
    for _, c in ipairs(exo.living_clients()) do
        local s = director.section_of(cfg, c:GetX())
        out[s] = out[s] or {}
        table.insert(out[s], c)
        if not rear or s < rear then rear = s end
    end
    return out, rear
end

-- The raid's current section: where most living members are (ties to the rear); section 1 if nobody lives
local function raid_section(exo)
    local groups = by_section(exo)
    local best, best_n = 1, 0
    for i = 1, #exo.cfg.sections do
        local n = groups[i] and #groups[i] or 0
        if n > best_n then best, best_n = i, n end
    end
    return best
end

-- ---------------------------------------------------------------------------- picks
local function lane_name(cfg, runner, lane)
    local lanes = cfg.spots.herald_lanes[runner]
    local other = lanes[3 - lane]
    if not other then return "lane " .. lane end
    return lanes[lane][1][2] >= other[1][2] and "north" or "south"
end

local function ensure_picks(exo, R)
    local d, cfg = state(R), exo.cfg
    if d.picks.lanes then return end
    local lanes = {}
    for i, l in ipairs(cfg.spots.herald_lanes) do lanes[i] = exo.rand(1, #l) end
    d.picks.lanes = lanes
    d.picks.cantor = exo.rand(1, #cfg.spots.cantor_pads)
    exo.log("picks", { lane1 = lanes[1] or 0, lane2 = lanes[2] or 0, lane3 = lanes[3] or 0, cantor = d.picks.cantor })
end

-- ---------------------------------------------------------------------------- heralds
local function herald_tag(i) return "herald" .. i end

local function move_herald(npc, to)
    npc:SetRunning(true)
    npc:MoveTo(to[1], to[2], to[3], to[4], true)
end

local function start_herald(exo, R, i)
    local d, cfg, now = state(R), exo.cfg, exo.now()
    ensure_picks(exo, R)
    local lane = d.picks.lanes[i]
    local from, to = cfg.spots.herald_lanes[i][lane][1], cfg.spots.herald_lanes[i][lane][2]
    local npc = exo.spawn("herald", from, herald_tag(i))
    if not npc then
        exo.log("herald_spawn_failed", { runner = i })
        return
    end
    local id = npc:GetID()
    here[id] = true
    d.heralds[i] = { id = id, lane = lane, started = now, best = dist3(from, to), best_at = now, stuck = false }
    move_herald(npc, to)
    text.send(exo, "herald_start", { lane = lane_name(cfg, i, lane), secs = cfg.herald.seconds }, { npc = npc })
    exo.log("herald_start", { runner = i, lane = lane })
end

local function resolve_herald(exo, R, i, outcome)
    local h = state(R).heralds[i]
    h.outcome = outcome
    exo.log("herald_" .. outcome, { runner = i, seconds = exo.now() - h.started })
    if outcome == "escaped" then
        exo.depop(herald_tag(i))
        R.flags.runner_escaped = true
        text.send(exo, "herald_escaped")
        R.flags.heralds_escaped = (R.flags.heralds_escaped or 0) + 1
        exo.add_alarm(exo.cfg.herald.alarm, "herald")
        if not R.over then director.reinforce(exo, R) end
    elseif outcome == "killed" then
        text.send(exo, "herald_killed")
    end
end

local function tick_herald(exo, R, i, now)
    local h, cfg = state(R).heralds[i], exo.cfg
    if not here[h.id] then start_herald(exo, R, i) return end   -- from before a reload: re-run it
    local npc = exo.mob(h.id)
    if not npc then resolve_herald(exo, R, i, "killed") return end   -- gone without a death event
    local to = cfg.spots.herald_lanes[i][h.lane][2]
    local d = npc:CalculateDistance(to[1], to[2], to[3])
    if now - h.started >= cfg.herald.seconds then
        resolve_herald(exo, R, i, "escaped")
        return
    end
    -- Reaching the signal post is not the escape (a herald covers its lane in a few seconds): it stands there
    -- and signals until the same clock runs out, so the raid always gets the full time to kill it
    if d <= HERALD_ARRIVE and not h.stuck then
        h.stuck, h.at_post = true, true
        text.send(exo, "herald_post", { secs = math.max(0, cfg.herald.seconds - (now - h.started)) }, { npc = npc })
        exo.log("herald_at_post", { runner = i })
    end
    -- It never fights: drop whoever it is angry at, then keep it running
    if npc:IsEngaged() then npc:WipeHateList() end
    if d < h.best - HERALD_PROGRESS then
        h.best, h.best_at = d, now
    elseif not h.stuck and now - h.best_at >= HERALD_STUCK then
        h.stuck = true
        text.send(exo, "herald_stuck", { secs = math.max(0, cfg.herald.seconds - (now - h.started)) }, { npc = npc })
        exo.log("herald_stuck", { runner = i })
    end
    if not h.stuck then move_herald(npc, to) end
    -- (live 12-16: the gate herald reached its post and ran on past it, to a point off the map's floor by a wall)
    -- at its post it stays there: one that has run on past it is put back on it and stopped
    if h.at_post and d > HERALD_ARRIVE then
        npc:GMMove(to[1], to[2], to[3], to[4])
        npc:StopNavigation()
        exo.log("herald_held", { runner = i, from = string.format("%.0f", d) })
    end
end

-- ---------------------------------------------------------------------------- alarm reactions
local function spawn_reaction(exo, R, kind)
    local cfg = exo.cfg
    local pad = director.approach_pad(exo, R)
    if exo.spawn(kind, pad, "alarm") then
        if kind == "patrol" then
            text.send(exo, "patrol_answers")
        else
            text.send(exo, "iven_hunts")
        end
        exo.log("alarm_spawn", { kind = kind })
    end
end

-- Patrol or Iven: at most one of each alive; extra calls wait in R.director.queue
function director.summon(exo, R, kind)
    local d = state(R)
    if #exo.mobs_of(kind) > 0 then
        table.insert(d.queue, kind)
        exo.log("alarm_queue", { kind = kind })
    else
        spawn_reaction(exo, R, kind)
    end
end

local function react(exo, R, kind)
    local d = state(R)
    if R.stage == "lock" or not R.D then
        table.insert(d.deferred, kind)   -- fires when the lock ends (and only once mobs can be scaled)
        exo.log("alarm_deferred", { kind = kind })
    else
        director.summon(exo, R, kind)
    end
end

local function flush_deferred(exo, R)
    local d = state(R)
    if R.stage == "lock" or not R.D or #d.deferred == 0 then return end
    local list = d.deferred
    d.deferred = {}
    for _, kind in ipairs(list) do director.summon(exo, R, kind) end
end

local function drain_queue(exo, R)
    local d = state(R)
    if R.stage == "lock" then return end
    local keep = {}
    for _, kind in ipairs(d.queue) do
        -- one spawned here counts as alive for the next entry of the same kind
        if #exo.mobs_of(kind) == 0 then spawn_reaction(exo, R, kind) else table.insert(keep, kind) end
    end
    d.queue = keep
end

-- Add waves (hounds, reinforcements) come from one of two pads per section, picked at random per wave
function director.add_pad(exo, R, section)
    local pads = exo.cfg.add_pads[exo.cfg.sections[section].name]
    return pads[exo.rand(1, #pads)]
end

-- Build 11 correction: where reinforcements and the alarm's patrol / Iven come from: the current stage's
-- approach (cfg.adds.approach), else a pad of the raid's section
function director.approach_pad(exo, R)
    local a = exo.cfg.adds and exo.cfg.adds.approach
    local p = a and R and a[R.stage]
    if p then return p end
    return director.add_pad(exo, R, raid_section(exo))
end

-- An escaped herald also brings a reinforcement wave sized to the raid: per_living living members per patrol,
-- min..max, times the difficulty dial, at one of the raid's section's add pads
function director.reinforce(exo, R)
    local cfg = exo.cfg
    local rf = cfg.herald.reinforce
    local living = #exo.living_clients()
    if exo.eff_living then living = exo.eff_living(living) end   -- (exo gm size)
    local n = math.floor(living / rf.per_living * (cfg.difficulty_dial or 1))
    n = math.max(rf.min, math.min(rf.max, n))
    local section = raid_section(exo)
    local pad = director.approach_pad(exo, R)
    local made = 0
    for _ = 1, n do
        if exo.spawn("patrol", pad, "reinforce") then made = made + 1 end
    end
    text.send(exo, "reinforce", { n = made, plural = made == 1 and "" or "s" })
    exo.log("reinforce", { count = made, section = cfg.sections[section].name,
        at = string.format("%.0f,%.0f", pad[1], pad[2]) })
end

local function spawn_guard(exo, R)
    local d = state(R)
    d.guard_pending, d.guard_done = false, true
    if exo.spawn("oathguard", exo.cfg.spots.oathguard, "alarm") then
        text.send(exo, "oathguard")
        exo.log("alarm_spawn", { kind = "oathguard" })
    end
end

-- ---------------------------------------------------------------------------- specials
-- Every number is in cfg.specials (see exodus_config.lua). Two kinds of state, both plain data in R.director:
--   specials[npc entity id] = { kind, engaged_at, casts = { [name] = { next, target, skipped, warned } }, ... }
--       the per-mob schedule. Not saved (core strips it): a resumed mob is a new entity and starts over.
--   effects = { burn = { [char id] = { src, next, ends } }, bleed = { [char id] = { src, next } },
--               charm = { [char id] = { src, ends, next, ticks, hits, told = { [char id] = true } } },
--               snare = { [char id] = { src, ends } },
--               fixate = { [hound entity id] = char id } }
--       what is on members right now. Saved, but core ends all of it on a resume (every source mob is depopped)
--       and at the run's end; each also ends when its source dies or leaves, when the member is rescued, falls
--       or leaves, and when its time is up. Lethal ticks are ordinary hits: they reach event_death and a rescue.
--   last_stand = true once Thane has entered his last stand (kept across a resume).
-- Damage: strike() marks R.special_hit[npc id] (transient) with the exact amount, then calls target:Damage();
-- scale.on_player_damage returns that amount whatever runes and resists made of it.

-- kind -> list of timed special names; iron-call kinds; Thane's call
local function timed_for(cfg, kind)
    local out = {}
    for name, sp in pairs(cfg.specials) do
        if sp.npc == kind and sp.every then table.insert(out, name) end
    end
    table.sort(out)
    return out
end

local function has_iron_call(cfg, kind)
    for _, k in ipairs(cfg.specials.iron_call.npcs) do
        if k == kind then return true end
    end
    return false
end

local function special_kinds(cfg)
    local set = { thane = true, veyr = true }
    for _, sp in pairs(cfg.specials) do
        if sp.npc then set[sp.npc] = true end
    end
    for _, k in ipairs(cfg.specials.iron_call.npcs) do set[k] = true end
    local list = {}
    for k in pairs(set) do table.insert(list, k) end
    table.sort(list)
    return list
end

local function disabled(npc) return npc:IsStunned() or npc:IsMezzed() end

local function keys(t)
    local out = {}
    for k in pairs(t) do out[#out + 1] = k end
    table.sort(out)
    return out
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- Members currently channelling a standard or turning the winch (stages' holds: R.towers.ch[side], R.winch.seg)
local function operators(R)
    local set = {}
    if R.towers and R.towers.ch then
        for _, ch in pairs(R.towers.ch) do
            if type(ch) == "table" and ch.char_id then set[ch.char_id] = true end
        end
    end
    if R.winch and R.winch.seg and R.winch.seg.char_id then set[R.winch.seg.char_id] = true end
    return set
end

-- One living, active member by character id (core's O(1) lookup; the scan is for test fakes without it)
local function living_by_char(exo, char_id)
    if exo.living_client then return exo.living_client(char_id) end
    for _, c in ipairs(exo.living_clients()) do
        if c:CharacterID() == char_id then return c end
    end
    return nil
end

-- The member's client in the zone (alive or not, active or not), for fading a buff
local function member_client(exo, char_id)
    if exo.client_by_char then return exo.client_by_char(char_id) end
    for _, c in ipairs(exo.active_clients()) do
        if c:CharacterID() == char_id then return c end
    end
    return nil
end

local function top_hate_client(exo, npc)
    local t = npc:GetHateTop()
    if not (t.valid and t:IsClient()) then return nil end   -- pets never count
    return living_by_char(exo, t:CastToClient():CharacterID())
end

local function pick_target(exo, R, npc, how)
    if how == "top_hate" then return top_hate_client(exo, npc) end
    local d, list = state(R), {}
    local skip = {}
    if how == "non_operator" then
        skip = operators(R)
    elseif how == "random_unmarked" then
        if count(d.effects.bleed) >= exo.cfg.specials.hunters_mark.max_marked then return nil end
        skip = d.effects.bleed
    end
    for _, c in ipairs(exo.living_clients()) do
        if not skip[c:CharacterID()] then table.insert(list, c) end
    end
    if #list == 0 then return nil end
    return list[exo.rand(1, #list)]
end

local LABEL = { cinder_writ = "Cinder Writ", frost_writ = "Frost Writ", charm = "Turncoat's Brand",
                hunters_mark = "Hunter's Mark", judgment = "Judgment", shockwave = "Gate Shockwave" }
local TIC_LABEL = { cinder_writ = "Cinder Writ's burn", hunters_mark = "Hunter's Mark bleed" }

label_of = function(cfg, sp, tic)
    if cfg.venril and sp == cfg.venril.dominion then return "Venril's Dominion" end
    for name, x in pairs(cfg.specials) do
        if x == sp then return (tic and TIC_LABEL[name]) or LABEL[name] or name end
    end
    return "The castle"
end

commas = function(n)
    local s = string.format("%d", math.floor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

-- Lands pct of the target's own max HP from npc as a hit carrying sp.spell_id (exact: this many HP instead). tic: a damage-over-time tick
-- (Damage's buff_tic flag: no root break, attack.cpp:4801). Returns the HP it took (0 if the engine avoided it,
-- e.g. an invulnerable member) and whether the member was rescued during it.
local function strike(exo, R, npc, target, pct, class, sp, tic, exact)
    local d = state(R)
    local char_id = target:CharacterID()
    local amount = exact or scale.share(exo.cfg, R.difficulty, target:GetMaxHP(), pct)
    local mark = { char_id = char_id, amount = amount, class = class }
    local id = npc:GetID()
    local rescues = d.rescues_n[char_id] or 0
    R.special_hit = R.special_hit or {}
    R.special_hit[id] = mark
    local ok, err = pcall(function()
        if tic then
            target:Damage(npc, amount, sp.spell_id, SKILL_EVOCATION, false, -1, true)
        else
            target:Damage(npc, amount, sp.spell_id, SKILL_EVOCATION, false)
        end
    end)
    R.special_hit[id] = nil
    if not ok then error(err, 0) end
    -- the engine's combat text showed the number before the replacement: tell the victim the true one
    if (mark.landed or 0) > 0 and exo.cfg.true_damage_text then
        local c = member_client(exo, char_id)
        if c then exo.msg(c, 13, string.format("%s hits you for %s.", label_of(exo.cfg, sp, tic), commas(mark.landed))) end
    end
    return mark.landed or 0, (d.rescues_n[char_id] or 0) ~= rescues
end

local function fx(target, sp)
    if sp.fx then target:SendSpellEffect(sp.fx, 1000, 0, true, 3000) end
end

local function spell_pct(exo)
    local dm = exo.cfg.damage
    return math.min(scale.roll(exo, dm.spell), dm.spell_max)
end

-- Ends one effect on a member; buffs come off the member if they are still here
local function end_effect(exo, R, kind, char_id, why)
    local d = state(R)
    local e = d.effects[kind][char_id]
    if not e then return end
    d.effects[kind][char_id] = nil
    local c = member_client(exo, char_id)
    if kind == "snare" and c then c:BuffFadeBySpellID(exo.cfg.specials.frost_writ.snare.spell_id) end
    if kind == "charm" then
        if c then text.send(exo, "brand_fades", nil, { to = c }) end
        exo.log("special_end", { name = kind, char = char_id, why = why, hits = e.hits })
        return
    end
    exo.log("special_end", { name = kind, char = char_id, why = why })
end

local function apply_buff(exo, R, kind, c, buff, src, now)
    c:ApplySpellBuff(buff.spell_id, buff.ticks)
    state(R).effects[kind][c:CharacterID()] = { src = src, ends = now + buff.seconds }
end

-- ---------------------------------------------------------------------------- Venril Sathir
-- He is always somewhere the raid can see him: watching the current stage from its vantage spot
-- (cfg.venril.watch[stage]), or hunting a section. Plain data in R.director.venril:
--   due = { [section index] = absolute time }   the raid must have LEFT that section by then (set at the seal:
--                                               cfg budget, jittered, x heroic, / dial); alarm 100 hurries them once
--   mode = "watch" | "warn" | "hunt"; section = the section warned of or hunted; floor = highest section hunted
--   (he never goes back below it); descend_at; tick_at (Dominion); waves = { [section] = true } (hounds);
--   taunted = { [section] = { [pct] = true } }; spot_stage = the stage whose vantage he stands at
-- The NPC (kind "venril") is relocated with GMMove (no pathing to fail); it cannot be damaged or aggroed
-- (special abilities 19, 20, 24, 25, 35 in the SQL row) and is never aggro'd by the script.
local function sec_name(cfg, i) return cfg.sections[i] and cfg.sections[i].name or "-" end

local function V_of(R)
    local d = state(R)
    d.venril = d.venril or { mode = "watch", floor = 0, waves = {}, taunted = {} }
    return d.venril
end

-- Build 11 (raid test b10 try 3: the towers stage's herald posts and the yard west of x -330 lie in section B,
-- due 780 s at full length against the towers' own 1080; Venril hunted the whole raid in B while it fought Vor on
-- pace). A section never comes due before the section of the LAST stage with required work inside it
-- (venril.stage_work: spots where the raid must be, resolved by x through director.section_of).
local STAGE_ORDER = { "captains", "lock", "towers", "winch", "gate", "exit" }
local function stage_index(st)
    for i, s in ipairs(STAGE_ORDER) do if s == st then return i end end
end

-- Pure: the x of every required-work point of `stage` (venril.stage_work names: a spot, a list of spots, or
-- herald_from:<n> = the start posts of herald lane n)
function director.stage_work_x(cfg, stage)
    local out = {}
    local names = cfg.venril.stage_work and cfg.venril.stage_work[stage] or {}
    local function add(p) if type(p) == "table" and type(p[1]) == "number" then out[#out + 1] = p[1] end end
    for _, name in ipairs(names) do
        local lane = name:match("^herald_from:(%d+)$")
        if lane then
            for _, l in ipairs(cfg.spots.herald_lanes[tonumber(lane)] or {}) do add(l[1]) end
        else
            local v = cfg.spots[name]
            if type(v) == "table" and type(v[1]) == "number" then add(v)
            elseif type(v) == "table" then for _, p in pairs(v) do add(p) end end
        end
    end
    return out
end

-- Pure: the sections (by index) holding required work of `stage`
function director.stage_sections(cfg, stage)
    local set = {}
    for _, x in ipairs(director.stage_work_x(cfg, stage)) do set[director.section_of(cfg, x)] = true end
    return set
end

-- Pure: the section (index) whose due time stands for `stage`'s own budget: the first whose `through` stage is
-- that stage or a later one
function director.stage_section(cfg, stage)
    local si = stage_index(stage) or 1
    for i, s in ipairs(cfg.sections) do
        local sp = cfg.venril.sections[s.name]
        if sp and (stage_index(sp.through) or 99) >= si then return i end
    end
    return #cfg.sections
end

-- Pure: for each section index, the section indices it may not come due before (its stages' own sections)
function director.due_floors(cfg)
    local floors = {}
    for _, st in ipairs(STAGE_ORDER) do
        local own = director.stage_section(cfg, st)
        for s in pairs(director.stage_sections(cfg, st)) do
            if own > s then floors[s] = floors[s] or {}; floors[s][own] = true end
        end
    end
    return floors
end

-- Pure: seconds after the seal by which the raid must have left `section` (venril.enter overrides; else the
-- stage budgets through venril.sections[section].through, + plus, x slack; build 11: never before the section of
-- the last stage working inside it)
function director.venril_enter(cfg, section)
    local t = director.venril_enter_raw(cfg, section)
    local idx
    for i, s in ipairs(cfg.sections) do if s.name == section then idx = i end end
    for later in pairs((idx and director.due_floors(cfg)[idx]) or {}) do
        t = math.max(t, director.venril_enter_raw(cfg, cfg.sections[later].name))
    end
    return t
end

function director.venril_enter_raw(cfg, section)
    local vc = cfg.venril
    if vc.enter and vc.enter[section] then return vc.enter[section] end
    local sp = vc.sections[section]
    local t = 0
    for _, st in ipairs({ "captains", "lock", "towers", "winch", "gate", "exit" }) do
        t = t + (cfg.stage_budgets[st] or 0)
        if st == sp.through then break end
    end
    return math.floor((t + (sp.plus or 0)) * sp.slack + 0.5)
end

-- The schedule for this run (called at the seal): budgets jittered by +-jitter_pct (seeded exo.rand),
-- Heroic heroic_earlier_pct earlier, divided by the difficulty dial (higher dial = earlier)
-- Pure: how much earlier (percent) Venril comes on Heroic for n members: heroic_earlier_pct, plus
-- heroic_earlier_per12_pct for every 12 members above heroic_earlier_from (a big drilled raid crosses faster)
function director.heroic_earlier(cfg, n)
    local vc = cfg.venril
    local extra = math.max(0, (n or 0) - (vc.heroic_earlier_from or 18)) / 12 * (vc.heroic_earlier_per12_pct or 0)
    return vc.heroic_earlier_pct + extra
end

function director.venril_schedule(exo, R)
    local cfg, V = exo.cfg, V_of(R)
    local vc = cfg.venril
    local dial = cfg.difficulty_dial or 1
    local stretch = exo.time_scale and exo.time_scale() or (R.time_scale or 1)
    V.due, V.base = {}, {}
    for i, s in ipairs(cfg.sections) do
        -- (x R.venril_slack: test runs start with cfg.test.venril_slack; exo gm venril slack sets it in any run,
        -- before the seal, and flags the run assisted; an unassisted live run never has it)
        local t = director.venril_enter_raw(cfg, s.name) * stretch * (R.venril_slack or 1)   -- (build 11: floored below)
        local j = vc.jitter_pct > 0 and exo.rand(-vc.jitter_pct * 10, vc.jitter_pct * 10) / 1000 or 0
        t = t * (1 + j)
        if R.difficulty == "heroic" then t = t * (1 - director.heroic_earlier(cfg, exo.n()) / 100) end
        t = math.floor(t / dial + 0.5)
        V.base[i] = t
        V.due[i] = (R.started_at or exo.now()) + t
    end
    -- (build 11: after the jitter, a section is never due before the section of a later stage working in it: it
    -- takes that section's due time)
    for s, later in pairs(director.due_floors(cfg)) do
        for l in pairs(later) do
            if V.due[l] and V.due[s] and V.due[l] > V.due[s] then V.due[s], V.base[s] = V.due[l], V.base[l] end
        end
    end
    local parts = {}
    for i = 1, #cfg.sections do parts[#parts + 1] = sec_name(cfg, i) .. "=" .. V.base[i] end
    exo.log("venril_schedule", { due = table.concat(parts, ",") })
end

-- A vantage, turned to face the stage's working spot (build 8: cfg.visit.work[stage]; live: at the winch vantage
-- he turned to a member at the ring, his back to the pikes, and the captains heading put his back to the chamber)
local function facing_work(exo, stage, spot)
    local work = exo.cfg.visit and exo.cfg.visit.work and exo.cfg.visit.work[stage]
    if not work then return spot end
    local h = math.atan2(work[1] - spot[1], work[2] - spot[2]) / (2 * math.pi) * 512
    return { spot[1], spot[2], spot[3], math.floor(h % 512 + 0.5) % 512 }
end
director.facing_work = facing_work

-- The NPC, spawned (or respawned after a reload) where he should stand
local function venril_spot(exo, R)
    local cfg, V = exo.cfg, V_of(R)
    if V.mode == "hunt" then return cfg.sections[V.section].pad end
    local st = cfg.venril.watch[V.spot_stage or R.stage] and (V.spot_stage or R.stage) or "staging"
    return facing_work(exo, st, cfg.venril.watch[st])
end

local function ensure_venril(exo, R)
    local V = V_of(R)
    local npc = V.id and here[V.id] and exo.mob(V.id)
    if npc then return npc end
    npc = exo.spawn("venril", venril_spot(exo, R), "venril")
    if npc then
        V.id = npc:GetID()
        here[V.id] = true
    end
    return npc
end

local function place_venril(exo, R, spot)
    local npc = ensure_venril(exo, R)
    if npc then npc:GMMove(spot[1], spot[2], spot[3], spot[4]) end
    return npc
end


-- He faces the raid: someone in its majority section (hunting)
local function face_raid(exo, R, npc)
    local groups = by_section(exo)
    local list = groups[raid_section(exo)]
    if npc and list and list[1] then npc:FaceTarget(list[1]) end
end

-- Stage changed (or the run was sealed / resumed): he takes up the stage's vantage unless hunting
local function venril_watch_stage(exo, R)
    local cfg, V = exo.cfg, V_of(R)
    ensure_venril(exo, R)   -- (after a reload: back where he stood)
    if V.mode == "hunt" or V.spot_stage == R.stage then return end
    if V.shown_until and exo.now() < V.shown_until then return end   -- (exo gm visit venril <stage>)
    V.spot_stage = R.stage
    local spot = cfg.venril.watch[R.stage]
    if not spot then return end
    place_venril(exo, R, facing_work(exo, R.stage, spot))
    V.face_at = nil   -- (build 9: turned to the raid on the next tick)
    if R.started_at then
        text.send(exo, "venril_watches", { place = cfg.venril.place[R.stage] or "the shadows" })
        local line = cfg.venril.watch_lines and cfg.venril.watch_lines[R.stage]
        if line then exo.tell_all(13, line) end
        exo.log("venril_watch", { stage = R.stage })
    end
end

local function hound_wave(exo, R, section, members)
    local cfg = exo.cfg
    local h = cfg.venril.hounds
    local count = h.base + math.floor(exo.n() / h.per_chars)
    local pad = director.add_pad(exo, R, section)
    local name = sec_name(cfg, section)
    for _ = 1, count do
        local npc = exo.spawn("hound", pad, "hounds_" .. name)
        if npc then
            for _, c in ipairs(members) do npc:AddToHateList(c, 1) end
            local t = members[exo.rand(1, #members)]
            npc:AddToHateList(t, 100)
            npc:SetTarget(t)
            fixate_on(exo, R, npc, t)
        end
    end
    text.send(exo, "venril_hounds", { section = name }, { npc = "Venril Sathir" })
    exo.log("hound_wave", { section = name, count = count })
end

-- The move grace (build 8; raid test try 4: towers done at 450 on pace, C due at 487 after a -10 percent jitter,
-- hunted at 503 with all 18 still there): a section whose stage (venril.sections[S].through, its checkpoint) was
-- completed by its due time is never descended on before move_grace seconds (x time scale) after that completion.
-- A stage still open at the due time: no grace (a slow raid is hunted as before). Returns the earliest descent.
-- by: a later limit than the due time (live 12-16: the stage completed during the section's warning, before its
-- descent, gets the same grace: director tick, warn mode)
function director.grace_until(exo, R, section, by)
    local cfg, V = exo.cfg, V_of(R)
    local vc = cfg.venril
    local name = sec_name(cfg, section)
    local sp = vc.sections and vc.sections[name]
    local tc = sp and R.checkpoint_at and R.checkpoint_at[sp.through]
    if not tc or not V.due or not V.due[section] or tc > math.max(V.due[section], by or 0) then return nil end
    local stretch = exo.time_scale and exo.time_scale() or (R.time_scale or 1)
    return tc + math.floor((vc.move_grace or 0) * stretch + 0.5)
end

-- (live 12-16) The checkpoint that spares a section (venril.sections[S].spared_by: D by Thane's death), when it is
-- banked; nil while the section can still be hunted
function director.spared_by(exo, R, section)
    local cfg = exo.cfg
    local sp = cfg.venril.sections and cfg.venril.sections[sec_name(cfg, section)]
    if sp and sp.spared_by and R.checkpoints and R.checkpoints[sp.spared_by] then return sp.spared_by end
    return nil
end

-- A warning, then he descends on `section` (never below his floor; a "time" warning keeps the move grace)
local function venril_warn(exo, R, section, why)
    local cfg, V, now = exo.cfg, V_of(R), exo.now()
    if section < V.floor then return end
    local spared = why ~= "gm" and director.spared_by(exo, R, section)
    if spared then
        V.spared_logged = V.spared_logged or {}
        if not V.spared_logged[section] then
            V.spared_logged[section] = true
            exo.log("venril_skip", { __order = { "section", "why" }, section = sec_name(cfg, section), why = spared .. "_dead" })
        end
        return
    end
    -- (build 13, live b12 try 3: `venril_warn section=C why=time` twice while the raid worked the pikes in D, each
    -- withdrawn 20 s later: a zone-wide marquee for a section nobody stood in. No living member there: no warning,
    -- `venril_skip section= why=empty` logged once per section until a warning there goes out)
    if why ~= "gm" then
        local there = by_section(exo)[section]
        if not there or #there == 0 then
            V.skipped = V.skipped or {}
            if not V.skipped[section] then
                V.skipped[section] = true
                exo.log("venril_skip", { __order = { "section", "why" }, section = sec_name(cfg, section), why = "empty" })
            end
            return
        end
        if V.skipped then V.skipped[section] = nil end
    end
    local at = now + cfg.venril.warn_seconds
    -- (live 12-16: a stragglers' warning 25 s after the towers were done, C not due for 70 s more: the raid wiped)
    -- stragglers keep the move grace too
    local grace = (why == "time" or why == "stragglers") and director.grace_until(exo, R, section)
    if grace and grace > at then at = grace end
    V.mode, V.section, V.descend_at, V.warn_why = "warn", section, at, why
    text.send(exo, "venril_warn", { section = sec_name(cfg, section), secs = at - now })
    exo.log("venril_warn", { __order = { "section", "why" }, section = sec_name(cfg, section), why = why, descend_in = at - now,
        grace = (grace and grace > now + cfg.venril.warn_seconds) and "yes" or nil })
end

local function venril_descend(exo, R, now)
    local cfg, V = exo.cfg, V_of(R)
    local groups = by_section(exo)
    local there = groups[V.section]
    local forced = V.forced_until and now < V.forced_until
    if (not there or #there == 0) and not forced then
        -- nobody left to catch there: back to watching (the schedule decides again next tick)
        V.mode, V.spot_stage = "watch", nil
        text.send(exo, "venril_empty")
        exo.log("venril_withdraw", { section = sec_name(cfg, V.section) })
        venril_watch_stage(exo, R)
        return
    end
    V.mode, V.floor, V.tick_at = "hunt", math.max(V.floor, V.section), now + cfg.venril.dominion.every
    V.spot_stage = nil
    -- (live 12-16: a stragglers' hunt of C for one member; the raid, chasing adds, stepped into C and all 17 took
    -- Dominion) A stragglers' hunt is for the stragglers: only the members in the section at his descent (V.prey)
    -- take Dominion, count for it and die to him there; its hounds know only them (none left: they stand idle)
    V.prey = nil
    if V.warn_why == "stragglers" and not forced and there then
        V.prey = {}
        for _, c in ipairs(there) do V.prey[tostring(c:CharacterID())] = true end
    end
    local npc = place_venril(exo, R, cfg.sections[V.section].pad)
    face_raid(exo, R, npc)
    text.send(exo, "venril_descend", { section = sec_name(cfg, V.section) })
    exo.log("venril_hunt", { section = sec_name(cfg, V.section), members = there and #there or 0, forced = forced or nil,
        why = V.prey and "stragglers" or nil })
    if not there or #there == 0 then return end   -- (a forced hunt of an empty section: him, no hounds)
    R.flags.caught_by_venril = true
    if not V.waves[V.section] then
        V.waves[V.section] = true
        hound_wave(exo, R, V.section, there)
    end
end

-- The living members his hunt holds: everyone in his section (the same section test that counted them), or on a
-- stragglers' hunt only the stragglers (V.prey) still in it
local function hunted(exo, V)
    local out = {}
    for _, c in ipairs(by_section(exo)[V.section] or {}) do
        if not V.prey or V.prey[tostring(c:CharacterID())] then out[#out + 1] = c end
    end
    return out
end

-- Venril's Dominion: every living member in his section takes dominion.pct of their own max HP
local function dominion(exo, R, now)
    local cfg, V = exo.cfg, V_of(R)
    local sp = cfg.venril.dominion
    local npc = ensure_venril(exo, R)
    if not npc then return end
    local ids = {}
    for _, c in ipairs(hunted(exo, V)) do ids[#ids + 1] = c:CharacterID() end
    -- the ramp: each consecutive tick a member takes adds ramp_pct to their share (capped at max_pct); it resets
    -- only after reset_seconds without a tick (outside his section). Above the usual spell cap the share is exact.
    V.dom = V.dom or {}
    local hit, top = 0, 0
    local mult = (R.difficulty == "heroic" and cfg.heroic.hit_mult or 1) * (cfg.difficulty_dial or 1)
    for _, id in ipairs(ids) do
        local c = living_by_char(exo, id)
        if c then
            local key = tostring(id)
            local e = V.dom[key]
            if not e or now - e.last > (sp.reset_seconds or 20) then e = { n = 0 } end
            local pct = math.min(sp.max_pct or 100, sp.pct + (sp.ramp_pct or 0) * e.n)
            e.n, e.last = e.n + 1, now
            V.dom[key] = e
            fx(c, sp)
            V.dom_at = V.dom_at or {}
            V.dom_at[key] = now   -- (a death this second is his: core's on_death asks venril_death)
            local exact = nil
            if pct > sp.pct then
                exact = math.max(1, math.floor(c:GetMaxHP() * math.min(100, pct * mult) / 100))
                text.send(exo, "dominion", { pct = math.floor(pct * mult + 0.5) }, { to = c })
            end
            if strike(exo, R, npc, c, sp.pct, "dominion", sp, false, exact) > 0 then hit = hit + 1 end
            if pct > top then top = pct end
        end
    end
    exo.log("special", { name = "dominion", section = sec_name(cfg, V.section), hit = hit, top_pct = top })
end

-- Taunts while watching: at each taunt_at percent of the current section's time budget, once
local function venril_taunt(exo, R, s, now)
    local cfg, V = exo.cfg, V_of(R)
    if not V.due or not R.started_at then return end
    local from = s > 1 and V.due[s - 1] or R.started_at
    local span = V.due[s] - from
    if span <= 0 then return end
    V.taunted[s] = V.taunted[s] or {}
    for i, pct in ipairs(cfg.venril.taunt_at) do
        if not V.taunted[s][pct] and now >= from + span * pct / 100 then
            V.taunted[s][pct] = true
            local lines = cfg.venril.taunts
            text.send(exo, "venril_taunt", { line = lines[(i - 1) % #lines + 1] })
        end
    end
end

-- (build 11) The current stage's working sections are never hunted while the stage is within its own budget
-- (its own section's due time: budgets x slack, jittered, Heroic, dial): the raid on pace is doing its work there
function director.stage_protects(exo, R, section, now)
    local cfg, V = exo.cfg, V_of(R)
    if not (R.stage and V.due) or not director.stage_sections(cfg, R.stage)[section] then return false end
    local own = director.stage_section(cfg, R.stage)
    return V.due[own] ~= nil and now < V.due[own]
end

local function tick_venril_inner(exo, R, now)
    local cfg, V = exo.cfg, V_of(R)
    ensure_venril(exo, R)
    -- exo gm venril off: he only watches
    if R.venril_off then
        if V.mode ~= "watch" then V.mode, V.spot_stage = "watch", nil end
        venril_watch_stage(exo, R)
        return
    end
    if not R.started_at or not V.due then
        venril_watch_stage(exo, R)
        return
    end
    local s = raid_section(exo)
    local _, rear = by_section(exo)
    -- stragglers: someone behind the raid's section for straggler_seconds in a row
    if rear and rear < s then
        if not V.behind_since or V.behind_section ~= rear then V.behind_since, V.behind_section = now, rear end
    else
        V.behind_since, V.behind_section = nil, nil
    end
    -- (build 13) the raid's section must hold for venril.warn_settle s before a "time" warning on it: a moment's
    -- majority there (members pulled back for a fight, a step-out) is not the raid moving
    if V.cur_s == nil then V.cur_s, V.cur_s_since = s, now - (cfg.venril.warn_settle or 0)   -- (first sight: settled)
    elseif V.cur_s ~= s then V.cur_s, V.cur_s_since = s, now end
    local settled = now - (V.cur_s_since or now) >= (cfg.venril.warn_settle or 0)
    if V.mode == "watch" then
        venril_watch_stage(exo, R)
        venril_taunt(exo, R, s, now)
        if now >= V.due[s] and s >= V.floor and settled and not director.stage_protects(exo, R, s, now) then
            venril_warn(exo, R, s, "time")
        elseif V.behind_since and now - V.behind_since >= cfg.venril.straggler_seconds and rear >= V.floor then
            -- stragglers are prey: members behind the raid, within one section of him
            -- (live 12-16) never before the stragglers' own section is due: a member lingering behind in a section
            -- that still has time is not prey
            local his = director.section_of(cfg, venril_spot(exo, R)[1])
            if math.abs(his - rear) <= 1 and now >= (V.due[rear] or math.huge)
                and not director.stage_protects(exo, R, rear, now) then
                venril_warn(exo, R, rear, "stragglers")
            end
        end
    elseif V.mode == "warn" then
        local spared = not (V.forced_until and now < V.forced_until) and director.spared_by(exo, R, V.section)
        if spared then
            -- (live 12-16) the section's win came during the warning: the warning is called off
            V.mode, V.spot_stage = "watch", nil
            text.send(exo, "venril_withdraw")
            exo.log("venril_skip", { __order = { "section", "why" }, section = sec_name(cfg, V.section), why = spared .. "_dead" })
            V.spared_logged = V.spared_logged or {}
            V.spared_logged[V.section] = true
            venril_watch_stage(exo, R)
            return
        end
        -- (live 12-16) the section's stage completed during a "time" warning, before the descent: the move grace
        -- as if it had been done by the due time
        if V.warn_why == "time" or V.warn_why == "stragglers" then
            local g = director.grace_until(exo, R, V.section, V.descend_at)
            if g and g > V.descend_at then
                V.descend_at = g
                text.send(exo, "venril_warn", { section = sec_name(cfg, V.section), secs = g - now })
                exo.log("venril_warn", { __order = { "section", "why" }, section = sec_name(cfg, V.section), why = "time",
                    descend_in = g - now, grace = "yes" })
            end
        end
        if now >= V.descend_at then venril_descend(exo, R, now) end
    elseif V.mode == "hunt" then
        local spared = not V.forced_until and director.spared_by(exo, R, V.section)
        if spared then
            -- (live 12-16) the section's win came while he hunted it: he breaks off, his hounds go, and he takes up
            -- the stage's vantage; the ramp starts afresh
            local name = sec_name(cfg, V.section)
            local hounds = #exo.mobs_of("hounds_" .. name)
            exo.depop("hounds_" .. name)
            V.mode, V.spot_stage, V.dom = "watch", nil, nil
            text.send(exo, "venril_withdraw")
            exo.log("venril_recall", { __order = { "section", "why" }, section = name, why = spared .. "_dead", hounds = hounds })
            V.spared_logged = V.spared_logged or {}
            V.spared_logged[V.section] = true
            venril_watch_stage(exo, R)
            return
        end
        if now >= V.tick_at then
            V.tick_at = now + cfg.venril.dominion.every
            dominion(exo, R, now)
        end
        if R.over then return end
        local empty = #hunted(exo, V) == 0
        if V.forced_until and now >= V.forced_until then
            -- a forced hunt's hold is over: on an empty section he goes back to watching (his floor as before it)
            V.forced_until = nil
            if empty then
                V.mode, V.spot_stage, V.floor = "watch", nil, V.forced_floor or V.floor
                V.forced_floor = nil
                text.send(exo, "venril_withdraw")
                exo.log("venril_withdraw", { section = sec_name(cfg, V.section), forced = true })
                venril_watch_stage(exo, R)
                return
            end
            V.forced_floor = nil
        end
        if empty and not V.forced_until then
            -- the section is empty: follow the raid; watch if its section still has time, else come again
            local next_s = raid_section(exo)
            if next_s > V.section and now < V.due[next_s] then
                V.mode, V.spot_stage = "watch", nil
                text.send(exo, "venril_withdraw")
                exo.log("venril_withdraw", { section = sec_name(cfg, V.section) })
                venril_watch_stage(exo, R)
            elseif next_s > V.section then
                venril_warn(exo, R, next_s, "time")
            end
        end
    end
end

-- (build 9) While watching or warning he faces the centre of the raid: the mean position of the living, in-zone
-- active members, never one member. Re-aimed every venril.face_every s, and only when the bearing moved more than
-- venril.face_min_deg (no jitter). With nobody living in the zone he keeps the vantage's configured heading.
-- (second tour: at the captains the stage's fixed working spot was the arrival pad 9 units off while the
-- fights were at Veyr, then Orra)
local function heading_between(from, to)
    local h = math.atan2(to[1] - from[1], to[2] - from[2]) / (2 * math.pi) * 512
    return math.floor(h % 512 + 0.5) % 512
end
director.heading_between = heading_between

function director.raid_centre(exo)
    local n, sx, sy, sz = 0, 0, 0, 0
    for _, c in ipairs(exo.living_clients()) do
        if c.GetY then   -- (the unit tests' bare clients carry only x)
            n, sx, sy, sz = n + 1, sx + c:GetX(), sy + c:GetY(), sz + (c.GetZ and c:GetZ() or 0)
        end
    end
    if n == 0 then return nil end
    return { sx / n, sy / n, sz / n }, n
end

local function venril_face(exo, R, now, force)
    local cfg, V = exo.cfg, V_of(R)
    if V.mode ~= "watch" and V.mode ~= "warn" then return end
    if not force and V.face_at and now < V.face_at then return end
    V.face_at = now + (cfg.venril.face_every or 3)
    local npc = V.id and here[V.id] and exo.mob(V.id)
    if not npc or not npc.GetY or not npc.GetHeading then return end
    local at = { npc:GetX(), npc:GetY(), npc:GetZ() }
    local centre = director.raid_centre(exo)
    local h
    if centre then
        local dx, dy = centre[1] - at[1], centre[2] - at[2]
        if dx * dx + dy * dy < 1 then return end   -- (the raid stands on him: no bearing to take)
        h = heading_between(at, centre)
    else
        local st = cfg.venril.watch[V.spot_stage or R.stage] and (V.spot_stage or R.stage) or "staging"
        h = facing_work(exo, st, cfg.venril.watch[st])[4]
    end
    local cur = npc:GetHeading() or 0
    local d = math.abs(h - cur) % 512
    if d > 256 then d = 512 - d end
    if not force and d * 360 / 512 <= (cfg.venril.face_min_deg or 5) then return end
    npc:GMMove(at[1], at[2], at[3], h)
end
director.venril_face = venril_face

local function tick_venril(exo, R, now)
    tick_venril_inner(exo, R, now)
    if not R.over then venril_face(exo, R, now) end
end

-- Alarm 100: every budget not yet passed comes alarm_hurry seconds sooner (once)
local function venril_hurry(exo, R)
    local cfg, V = exo.cfg, V_of(R)
    if not V.due then return end
    local now = exo.now()
    for i, t in ipairs(V.due) do
        -- (the hurry is a share of his schedule: x time_scale like the schedule)
        local hurry = cfg.venril.alarm_hurry * (exo.time_scale and exo.time_scale() or (R.time_scale or 1))
        if t > now then V.due[i] = math.max(now + cfg.venril.warn_seconds, t - hurry) end
    end
    text.send(exo, "venril_hurry")
    exo.log("venril_hurry", {})
end

-- For core: the rally pad index to use (skips a pad in the section he is hunting; nil = none ahead)
function director.rally_index(exo, R, current)
    local cfg, V = exo.cfg, V_of(R)
    if V.mode ~= "hunt" then return current end
    for i = current, #cfg.rally do
        local pad = cfg.rally[i].spot
        if director.section_of(cfg, pad[1]) ~= V.section then return i end
    end
    return nil
end

-- For core: a member's death happened in the section Venril hunts
function director.in_venril_section(exo, R, client)
    local V = V_of(R)
    return V.mode == "hunt" and director.section_of(exo.cfg, client:GetX()) == V.section
        and (not V.prey or V.prey[tostring(client:CharacterID())] == true)
end

-- A member's death (core's on_death, where they fell) is Venril's: Dominion struck them this second, or they
-- fell in the section he hunts
function director.venril_death(exo, R, client)
    local V = V_of(R)
    local key = tostring(client:CharacterID())
    if V.dom_at and V.dom_at[key] == exo.now() then return true end
    return director.in_venril_section(exo, R, client)
end

-- The run ends while he hunts the raid's section (or nobody is left standing while he hunts)
function director.hunting_raid(exo, R)
    local V = V_of(R)
    if V.mode ~= "hunt" then return false end
    return #exo.living_clients() == 0 or raid_section(exo) == V.section
end

-- For exo gm state: this run's jittered schedule, seconds after the seal
function director.venril_due_text(exo, R)
    local cfg, V = exo.cfg, V_of(R)
    if not V.base then return "due=- (the seal is not broken)" end
    local parts = {}
    for i = 1, #cfg.sections do parts[#parts + 1] = sec_name(cfg, i) .. ":" .. V.base[i] end
    return string.format("due=%s mode=%s floor=%s", table.concat(parts, ","), V.mode, V.floor > 0 and sec_name(cfg, V.floor) or "-")
end

-- For core: STATE fields and status (watch|warn|hunt, section letter, seconds until he comes)
function director.venril_state(exo, R)
    local cfg, V, now = exo.cfg, V_of(R), exo.now()
    if not V.due then return "watch:" .. sec_name(cfg, 1), "-" end
    if V.mode == "hunt" then return "hunt:" .. sec_name(cfg, V.section), "-" end
    if V.mode == "warn" then return "warn:" .. sec_name(cfg, V.section), tostring(math.max(0, V.descend_at - now)) end
    local s = raid_section(exo)
    return "watch:" .. sec_name(cfg, s), tostring(math.max(0, (V.due[s] or now) - now))
end

-- ---------------------------------------------------------------------------- the nine abilities
-- warn(exo, R, npc, sp, target): the notice before it lands (only for specials with `warn`)
-- land(exo, R, npc, name, sp, target, now): target is the member picked (nil for area abilities)
-- pick(exo, R, npc, sp): for several targets (the brand): the list, picked at the warning; land gets their ids
local ABILITY = {}

local function warn_mark(what)
    return function(exo, R, npc, sp, t)
        local f = { npc = npc:GetCleanName(), who = t:GetCleanName(), what = what, secs = sp.warn }
        text.send(exo, "writ_mark_all", f, { npc = npc })
        text.send(exo, "writ_mark_me", f, { to = t })
        if sp == exo.cfg.specials.cinder_writ then director.mark(exo, R, "cinder_writ", t, sp.warn + 1) end
    end
end

-- 1. Orra's Cinder Writ: a spell hit, then a burn that refreshes on each writ
ABILITY.cinder_writ = {
    warn = warn_mark("with a cinder writ"),
    land = function(exo, R, npc, name, sp, t, now)
        local who, char_id = t:GetCleanName(), t:CharacterID()
        fx(t, sp)
        local pct = spell_pct(exo)
        local list = { t }
        -- below half_at percent of her HP the writ strikes half_targets members (her mark and random others)
        if sp.half_at and npc:GetHPRatio() <= sp.half_at then
            local others = {}
            for _, c in ipairs(exo.living_clients()) do if c:CharacterID() ~= char_id then others[#others + 1] = c end end
            while #list < (sp.half_targets or 1) and #others > 0 do list[#list + 1] = table.remove(others, exo.rand(1, #others)) end
            if #list > 1 and not state(R).orra_split then
                state(R).orra_split = true
                text.send(exo, "writ_split", { npc = npc:GetCleanName() }, { npc = npc })
            end
        end
        local total = 0
        for i, c in ipairs(list) do
            local id = c:CharacterID()
            if i > 1 then fx(c, sp) end
            local took, rescued = strike(exo, R, npc, c, pct, "spell", sp)
            total = total + took
            if took > 0 and not rescued and living_by_char(exo, id) then
                state(R).effects.burn[id] = { src = npc:GetID(), next = now + sp.burn.every, ends = now + sp.burn.seconds }
                text.send(exo, "cinder_burn", nil, { to = c })
                director.mark(exo, R, "cinder_writ", c, sp.burn.seconds)
            end
        end
        exo.log("special", { name = name, target = who, pct = pct, amount = total, targets = #list })
    end,
}

-- 2. Ash Cantor's Mending Chant: every living event fighter in range regains a share of its own max HP
ABILITY.mending_chant = {
    land = function(exo, R, npc, name, sp, _, now)
        local healed = 0
        for _, kind in ipairs(keys(exo.cfg.mobs)) do
            local m = exo.cfg.mobs[kind]
            if m.melee ~= false and not (kind == "veyr" and R.sample) then
                for _, n in ipairs(exo.mobs_of(kind)) do
                    if n:CalculateDistance(npc) <= sp.range then
                        local max = n:GetMaxHP()
                        n:SetHP(math.min(max, n:GetHP() + math.floor(max * sp.heal_pct / 100)))
                        fx(n, sp)
                        healed = healed + 1
                    end
                end
            end
        end
        npc:SendBeginCast(sp.spell_id, 1000)
        text.send(exo, "chant", { npc = npc:GetCleanName(), n = healed }, { npc = npc })
        exo.log("special", { name = name, healed = healed })
    end,
}

-- 3. Ash Cantor's Frost Writ: a spell hit and a snare (a real buff, faded by the script)
ABILITY.frost_writ = {
    warn = warn_mark("with a frost writ"),
    land = function(exo, R, npc, name, sp, t, now)
        local who, char_id = t:GetCleanName(), t:CharacterID()
        fx(t, sp)
        local pct = spell_pct(exo)
        local took, rescued = strike(exo, R, npc, t, pct, "spell", sp)
        local c = not rescued and took > 0 and living_by_char(exo, char_id)
        if c then
            apply_buff(exo, R, "snare", c, sp.snare, npc:GetID(), now)
            text.send(exo, "frost_grip", nil, { to = c })
        end
        exo.log("special", { name = name, target = who, pct = pct, amount = took, snare = c and 1 or 0 })
    end,
}

-- 4. Jailer Vor's Turncoat's Brand (see cfg.specials.charm for why it is scripted, not a real charm).
-- How many: 1 per per_members living, rounded up, 1..max, and never every living member; 0 below min_living.
function director.charm_count(cfg, living)
    local sp = cfg.specials.charm
    if living < sp.min_living then return 0 end
    return math.min(sp.max, math.ceil(living / sp.per_members), living - 1)
end

ABILITY.charm = {
    -- the victims, picked at the warning: living, not branded already, not Vor's top-hate member if enough others
    pick = function(exo, R, npc, sp)
        local d = state(R)
        local living = exo.living_clients()
        local n = director.charm_count(exo.cfg, exo.eff_living and exo.eff_living(#living) or #living)
        n = math.min(n, math.max(0, #living - 1))   -- (a pretended size still needs real victims and a free member)
        if n == 0 then
            exo.log("special", { name = "charm", skipped = "solo" })
            return nil
        end
        local top = top_hate_client(exo, npc)
        local list, top_c = {}, nil
        for _, c in ipairs(living) do
            if not d.effects.charm[c:CharacterID()] then
                if top and c:CharacterID() == top:CharacterID() then top_c = c else table.insert(list, c) end
            end
        end
        if #list < n and top_c then table.insert(list, top_c) end
        local out = {}
        while #out < n and #list > 0 do table.insert(out, table.remove(list, exo.rand(1, #list))) end
        if #out == 0 then return nil end
        return out
    end,
    warn = function(exo, R, npc, sp, list)
        local names = {}
        for _, c in ipairs(list) do
            names[#names + 1] = c:GetCleanName()
            text.send(exo, "brand_me", nil, { to = c })
            director.mark(exo, R, "charm", c, sp.warn + sp.seconds)
        end
        text.send(exo, "brand_all", { npc = npc:GetCleanName(), names = exo.names and exo.names(names) or table.concat(names, ", "),
            s = #names == 1 and "s" or "", secs = sp.warn }, { npc = npc })
    end,
    land = function(exo, R, npc, name, sp, ids, now)
        local d, names = state(R), {}
        for _, char_id in ipairs(ids or {}) do
            local c = living_by_char(exo, char_id)
            if c and not d.effects.charm[char_id] then
                d.effects.charm[char_id] = { src = npc:GetID(), ends = now + sp.seconds, next = now + sp.lash.every,
                                             hits = 0, ticks = 0, told = {} }
                fx(c, sp)
                names[#names + 1] = c:GetCleanName()
                text.send(exo, "brand_takes", { secs = sp.seconds, radius = sp.lash.radius }, { to = c })
            end
        end
        if #names > 0 then
            text.send(exo, "brand_turn", { names = exo.names and exo.names(names) or table.concat(names, ", "),
                s = #names == 1 and "s" or "" })
        end
        exo.log("special", { name = name, targets = table.concat(names, ","), count = #names, seconds = sp.seconds })
    end,
}

-- One tick of a branded member's aura: every living, unbranded member within lash.radius of them takes
-- lash.pct of their own max HP (told once per brand). Logged with the number hit.
local function charm_lash(exo, R, char_id, e, src, now)
    local sp = exo.cfg.specials.charm
    local d = state(R)
    local from = living_by_char(exo, char_id)
    if not from then return end
    local who = from:GetCleanName()
    local near = {}
    for _, c in ipairs(exo.living_clients()) do
        local id = c:CharacterID()
        if id ~= char_id and not d.effects.charm[id] and c:CalculateDistance(from) <= sp.lash.radius then
            near[#near + 1] = id
        end
    end
    e.ticks = (e.ticks or 0) + 1
    local hit = 0
    -- (build 7) one victim's damage from every brand ticking this second together is held under lash.tick_cap_pct
    -- of their max HP (live raid test: two brands on a stacked raid; the cap keeps a few ticks to spread out)
    local capp = sp.lash.tick_cap_pct
    capp = type(capp) == "table" and capp[R.difficulty or "normal"] or capp
    if capp and (not d.lash_tick or d.lash_tick.at ~= now) then d.lash_tick = { at = now, taken = {} } end
    for _, id in ipairs(near) do
        -- (an earlier hit this tick can end in a rescue or a death: only members still standing take theirs)
        local t = living_by_char(exo, id)
        if t then
            fx(t, sp)
            if not e.told[id] then
                e.told[id] = true
                text.send(exo, "brand_burns", { who = who }, { to = t })
            end
            local amount = scale.share(exo.cfg, R.difficulty, t:GetMaxHP(), sp.lash.pct)
            if capp then
                local room = math.floor(t:GetMaxHP() * capp / 100) - (d.lash_tick.taken[id] or 0)
                amount = math.min(amount, room)
            end
            if amount > 0 then
                local landed = strike(exo, R, src, t, sp.lash.pct, "charm", sp, nil, amount)
                if landed > 0 then
                    hit = hit + 1
                    if capp then d.lash_tick.taken[id] = (d.lash_tick.taken[id] or 0) + amount end
                end
            end
        end
    end
    e.hits = e.hits + hit
    exo.log("special", { name = "charm_tick", branded = who, tick = e.ticks, hit = hit })
end

-- 5. Huntmaster Iven's Hunter's Mark: a bleed on one more member (max_marked at once) until he dies
ABILITY.hunters_mark = {
    land = function(exo, R, npc, name, sp, t, now)
        state(R).effects.bleed[t:CharacterID()] = { src = npc:GetID(), next = now + sp.bleed.every }
        fx(t, sp)
        text.send(exo, "mark_all", { npc = npc:GetCleanName(), who = t:GetCleanName() }, { npc = npc })
        text.send(exo, "mark_me", nil, { to = t })
        director.mark(exo, R, "hunters_mark", t, -1)
        exo.log("special", { name = name, target = t:GetCleanName() })
    end,
}

-- 7. Marshal Thane's Judgment: pct split equally among the marked member and every living member near them
ABILITY.judgment = {
    warn = function(exo, R, npc, sp, t)
        local f = { npc = npc:GetCleanName(), who = t:GetCleanName(), radius = sp.radius, secs = sp.warn }
        text.send(exo, "judgment_all", f, { npc = npc })
        text.send(exo, "judgment_mequee", f, { to = t })
        text.send(exo, "judgment_me", f, { to = t })
        director.mark(exo, R, "judgment", t, sp.warn + 1)
    end,
    land = function(exo, R, npc, name, sp, t, now)
        local group = { t }
        for _, c in ipairs(exo.living_clients()) do
            if c:CharacterID() ~= t:CharacterID() and c:CalculateDistance(t) <= sp.radius then table.insert(group, c) end
        end
        -- alone: the deliberate one-shot (alone_pct of max HP, past the ceiling and the dial; Heroic x hit_mult)
        -- (a raid of one has nobody to stand with: the ordinary share)
        if #group == 1 and sp.alone_pct and #exo.living_clients() > 1 then
            local mult = R.difficulty == "heroic" and exo.cfg.heroic.hit_mult or 1
            local amount = math.max(1, math.floor(t:GetMaxHP() * sp.alone_pct * mult / 100))
            local who = t:GetCleanName()
            fx(t, sp)
            local took = strike(exo, R, npc, t, sp.alone_pct, "judgment", sp, false, amount)
            text.send(exo, "judgment_alone", { who = who })
            exo.log("special", { name = name, target = who, shared = 1, pct = sp.alone_pct, amount = took, alone = true })
            return
        end
        local share = math.max(sp.pct / #group, sp.min_share or 0)
        local names, total = {}, 0
        for _, c in ipairs(group) do
            names[#names + 1] = c:GetCleanName()
            fx(c, sp)
        end
        for _, c in ipairs(group) do
            -- (an earlier share can end in a real death or a rescue: only members still standing take theirs)
            local id = c.valid and c:CharacterID()
            local live = id and living_by_char(exo, id)
            if live then total = total + strike(exo, R, npc, live, share, "judgment", sp) end
        end
        text.send(exo, "judgment_falls", { names = exo.names and exo.names(names) or table.concat(names, ", ") })
        exo.log("special", { name = name, target = names[1], shared = #group, pct = share, amount = total })
    end,
}

-- 8. Marshal Thane's Gate Shockwave: pct to every living member within radius of him, and a push
ABILITY.shockwave = {
    warn = function(exo, R, npc, sp)
        text.send(exo, "shockwave_warn", { npc = npc:GetCleanName(), radius = sp.radius }, { npc = npc })
    end,
    land = function(exo, R, npc, name, sp, _, now)
        local hit, total = 0, 0
        for _, c in ipairs(exo.living_clients()) do
            if c:CalculateDistance(npc) <= sp.radius then
                local id = c:CharacterID()
                fx(c, sp)
                local took, rescued = strike(exo, R, npc, c, sp.pct, "shockwave", sp)
                hit, total = hit + 1, total + took
                local still = not rescued and living_by_char(exo, id)
                if still then still:DoKnockback(npc, sp.push_back, sp.push_up) end
            end
        end
        text.send(exo, "shockwave_hit", { npc = npc:GetCleanName(), n = hit }, { npc = npc })
        exo.log("special", { name = name, hit = hit, amount = total })
    end,
}

-- ---------------------------------------------------------------------------- effects over time
local function tick_effects(exo, R, now)
    local d, S = state(R), exo.cfg.specials
    -- burns (Orra) and bleeds (Iven): a tick every `every` seconds while the source lives
    for _, kind in ipairs({ "burn", "bleed" }) do
        local sp = kind == "burn" and S.cinder_writ or S.hunters_mark
        local p = sp[kind]
        for _, char_id in ipairs(keys(d.effects[kind])) do
            local e = d.effects[kind][char_id]
            if e then   -- (a rescue inside an earlier tick can remove it)
                local src = exo.mob(e.src)
                local c = living_by_char(exo, char_id)
                if not src then
                    end_effect(exo, R, kind, char_id, "source gone")
                elseif not c then
                    end_effect(exo, R, kind, char_id, "member down")
                elseif e.ends and now > e.ends then
                    end_effect(exo, R, kind, char_id, "expired")
                elseif p.range and (not src:IsEngaged() or src:CalculateDistance(c) > p.range) then
                    -- (a bleed needs its hunter in the fight)
                    end_effect(exo, R, kind, char_id, "out of range")
                elseif now >= e.next then
                    e.next = e.next + p.every
                    strike(exo, R, src, c, p.pct, kind, sp, true)
                    e.total = (e.total or 0) + p.pct
                    if e.ends and e.next > e.ends then end_effect(exo, R, kind, char_id, "expired")
                    elseif p.max_total_pct and e.total >= p.max_total_pct and d.effects[kind][char_id] then
                        end_effect(exo, R, kind, char_id, "spent")
                    end
                end
            end
        end
    end
    -- snares: kept on (a cure can take one off) until their time is up
    local buff = S.frost_writ.snare
    for _, char_id in ipairs(keys(d.effects.snare)) do
        local e = d.effects.snare[char_id]
        local c = living_by_char(exo, char_id)
        if not exo.mob(e.src) then
            end_effect(exo, R, "snare", char_id, "source gone")
        elseif not c then
            end_effect(exo, R, "snare", char_id, "member down")
        elseif now >= e.ends then
            end_effect(exo, R, "snare", char_id, "expired")
        elseif not c:FindBuff(buff.spell_id) then
            c:ApplySpellBuff(buff.spell_id, buff.ticks)
        end
    end
    -- brands: a lash every lash.every seconds until their time is up
    for _, char_id in ipairs(keys(d.effects.charm)) do
        local e = d.effects.charm[char_id]
        if e then   -- (a lash's rescue cannot end another brand, but stay safe)
            local src = exo.mob(e.src)
            if not src then
                end_effect(exo, R, "charm", char_id, "source gone")
            elseif not living_by_char(exo, char_id) then
                end_effect(exo, R, "charm", char_id, "member down")
            else
                -- ticks at +every .. +seconds (15 s / 3 s = 5 ticks), then it ends
                if now >= e.next and e.next <= e.ends then
                    e.next = e.next + S.charm.lash.every
                    charm_lash(exo, R, char_id, e, src, now)
                end
                if d.effects.charm[char_id] and now >= e.ends then end_effect(exo, R, "charm", char_id, "expired") end
            end
        end
    end
    -- fixates whose hound is gone
    for _, id in ipairs(keys(d.effects.fixate)) do
        if not exo.mob(id) then d.effects.fixate[id] = nil end
    end
end

-- 6. Wake Hound's Fixate (fixate_on is up with the small helpers): held on top of the hound's hate every second

local function tick_fixate(exo, R, npc)
    local d = state(R)
    local id = npc:GetID()
    local c = d.effects.fixate[id] and living_by_char(exo, d.effects.fixate[id])
    if not c then
        local alive = exo.living_clients()
        -- (live 12-16) a stragglers' hunt's hound turns only to another straggler; none left: it stands idle
        local V = V_of(R)
        if V.prey then
            alive = {}
            for _, m in ipairs(exo.living_clients()) do
                if V.prey[tostring(m:CharacterID())] then alive[#alive + 1] = m end
            end
            if #alive == 0 then
                d.effects.fixate[id] = nil
                if npc:IsEngaged() then npc:WipeHateList() end
                return
            end
        end
        if #alive == 0 then d.effects.fixate[id] = nil return end
        c = alive[exo.rand(1, #alive)]
        fixate_on(exo, R, npc, c)
    end
    -- a taunt moves it for under a second: it is put back on top here
    local top = npc:GetHateTop()
    if not (top.valid and top:IsClient() and top:CastToClient():CharacterID() == c:CharacterID()) then
        local above = top.valid and npc:GetHateAmount(top) or 0
        npc:AddToHateList(c, above + 1000)
    end
    npc:SetTarget(c)
end

-- 9. Marshal Thane's Last Stand: below at_pct his attack delay drops (announced once; re-applied after a resume)
local function tick_last_stand(exo, R, npc, st)
    local d, ls = state(R), exo.cfg.specials.last_stand
    if st.last_stand then return end
    local due = d.last_stand or npc:GetHPRatio() <= ls.at_pct
    if not due then return end
    st.last_stand = true
    local delay = exo.cfg.mobs.thane.delay
    npc:ModifyNPCStat("attack_delay", tostring(math.max(1, math.floor(delay * (100 - ls.delay_cut) / 100 + 0.5))))
    if not d.last_stand then
        d.last_stand = true
        if ls.fx then npc:SendSpellEffect(ls.fx, 1000, 0, true, 3000) end
        text.send(exo, "last_stand", { npc = npc:GetCleanName() }, { npc = npc })
        exo.log("special", { name = "last_stand" })
    end
end

-- Marshal Thane's enrage: enrage.at seconds after he was first engaged (R.director.thane, kept on a resume)
thane_enraged = function(R)
    local th = R.director and R.director.thane
    return th ~= nil and th.enraged == true
end

local function tick_enrage(exo, R, npc, st, now)
    local d, en = state(R), exo.cfg.specials.enrage
    d.thane = d.thane or {}
    local th = d.thane
    if not th.engaged_at and st.engaged_at then th.engaged_at = st.engaged_at end
    if not th.engaged_at then return end
    -- (en.at is 1.5 x his focus fight: x time_scale like the focus)
    local at = en.at * (exo.time_scale and exo.time_scale() or (R.time_scale or 1))
    if not th.enraged and now - th.engaged_at >= at then
        th.enraged = true
        if en.fx then npc:SendSpellEffect(en.fx, 1000, 0, true, 3000) end
        text.send(exo, "enrage", { npc = npc:GetCleanName() }, { npc = npc })
        exo.log("special", { name = "enrage", after = now - th.engaged_at })
    end
end

local function tick_timed(exo, R, npc, st, name, now)
    local sp = exo.cfg.specials[name]
    local A = ABILITY[name]
    local c = st.casts[name]
    -- a phase ability (below_pct): its schedule starts `first` seconds after the mob's HP falls below it
    if sp.below_pct and npc:GetHPRatio() > sp.below_pct then
        c.next, c.warned = now + sp.first, nil
        return
    end
    local warn = sp.warn or 0
    if warn > 0 and not c.warned and now >= c.next - warn then
        c.warned = true
        local shown   -- what the warning names: a member, a list (A.pick), or true for an area ability
        if A.pick then
            shown = not disabled(npc) and A.pick(exo, R, npc, sp) or nil
            if shown then
                c.targets = {}
                for i, m in ipairs(shown) do c.targets[i] = m:CharacterID() end
            end
        else
            local how = (sp.first_target and not c.n) and sp.first_target or sp.target   -- the first mark: random
            shown = not disabled(npc) and (not sp.target or pick_target(exo, R, npc, how)) or nil
            if shown and sp.target then c.target = shown:CharacterID() end
        end
        if shown then
            A.warn(exo, R, npc, sp, shown ~= true and shown or nil)
            if sp.spell_id then npc:SendBeginCast(sp.spell_id, warn * 1000) end
        else
            c.skipped = true
        end
    end
    if now >= c.next then
        if not c.skipped and not disabled(npc) then
            local t
            if A.pick then
                A.land(exo, R, npc, name, sp, c.targets, now)
            elseif not sp.target then
                A.land(exo, R, npc, name, sp, nil, now)
            elseif warn > 0 then
                -- the member marked at the warning, if still standing (a rescue clears the mark); a non-operator
                -- writ spares a member who started channelling or winching since it was marked
                t = c.target and living_by_char(exo, c.target)
                if t and not (sp.target == "non_operator" and operators(R)[c.target]) then
                    A.land(exo, R, npc, name, sp, t, now)
                end
            else
                t = pick_target(exo, R, npc, sp.target)
                if t then A.land(exo, R, npc, name, sp, t, now) end
            end
        end
        local every = sp.every
        if name == "shockwave" and thane_enraged(R) then
            every = math.max(1, math.floor(every * exo.cfg.specials.enrage.shockwave_every_mult + 0.5))
        end
        c.n = (c.n or 0) + 1
        c.next, c.target, c.targets, c.skipped, c.warned = c.next + every, nil, nil, nil, nil
    end
end

local function tick_iron_call(exo, R, npc, st, now)
    local ic = exo.cfg.specials.iron_call
    if st.iron_done or now - st.engaged_at < ic.at then return end
    if not st.rally_at then
        st.rally_at, st.rally_broken = now, false
        text.send(exo, "iron_call", { npc = npc:GetCleanName(), secs = ic.rally }, { npc = npc })
    end
    if npc:IsStunned() then st.rally_broken = true end
    if now - st.rally_at < ic.rally then return end
    st.iron_done = true
    if st.rally_broken then
        text.send(exo, "iron_cut")
    elseif exo.spawn("sentry", beside(npc), "call") then
        text.send(exo, "iron_answered")
    end
    exo.log("iron_call", { npc = npc:GetCleanName(), broken = st.rally_broken and 1 or 0 })
end

local function tick_specials(exo, R, now)
    local d, cfg = state(R), exo.cfg
    local seen = {}
    for _, kind in ipairs(special_kinds(cfg)) do
        for _, npc in ipairs(exo.mobs_of(kind)) do
            local id = npc:GetID()
            seen[id] = true
            local st = d.specials[id]
            if st and (not here[id] or st.kind ~= kind) then st = nil end   -- stale (before a reload)
            if not st then
                st = { kind = kind }
                d.specials[id] = st
                here[id] = true
            end
            if not st.engaged_at and npc:IsEngaged() then
                st.engaged_at, st.casts = now, {}
                for _, name in ipairs(timed_for(cfg, kind)) do
                    st.casts[name] = { next = now + cfg.specials[name].first }
                end
            end
            if kind == "thane" then
                if not st.called and npc:GetHPRatio() <= cfg.specials.thane_call.at_pct then
                    st.called = true
                    local made = 0
                    for k = 1, cfg.specials.thane_call.count or 1 do
                        local b = beside(npc)
                        if exo.spawn("sentry", { b[1], b[2] + (k - 1) * 4, b[3], b[4] }, "call") then made = made + 1 end
                    end
                    text.send(exo, "thane_call", { n = made }, { npc = npc })
                    exo.log("thane_call", { count = made })
                end
                tick_last_stand(exo, R, npc, st)
                tick_enrage(exo, R, npc, st, now)
            end
            if kind == "hound" then tick_fixate(exo, R, npc) end
            -- Captain Veyr, measured, calls two sentries at half HP (once per run)
            local vc = cfg.specials.veyr_call
            if kind == "veyr" and vc and R.D and not d.veyr_called and npc:GetHPRatio() <= vc.at_pct then
                d.veyr_called = true
                local made = 0
                for k = 1, vc.count do
                    local b = beside(npc)
                    if exo.spawn("sentry", { b[1], b[2] + (k - 1) * 4, b[3], b[4] }, "call") then made = made + 1 end
                end
                text.send(exo, "veyr_call", { n = made }, { npc = npc })
                exo.log("veyr_call", { count = made })
            end
            if st.engaged_at then
                for _, name in ipairs(timed_for(cfg, kind)) do
                    -- (a rescue or a death inside an earlier ability can end the run or this mob)
                    if not R.over and exo.mob(id) then tick_timed(exo, R, npc, st, name, now) end
                end
                if not R.over and exo.mob(id) and has_iron_call(cfg, kind) then tick_iron_call(exo, R, npc, st, now) end
            end
        end
    end
    for id in pairs(d.specials) do
        if not seen[id] then d.specials[id] = nil end
    end
    if not R.over then tick_effects(exo, R, now) end
end

-- A member was rescued (core's event_death, after the rescue): what was on them ends, marks on them lapse,
-- hounds fixed on them pick again
function director.on_rescue(exo, R, client)
    local d = state(R)
    local char_id = client:CharacterID()
    d.rescues_n[char_id] = (d.rescues_n[char_id] or 0) + 1
    for _, kind in ipairs({ "burn", "bleed", "charm", "snare" }) do
        end_effect(exo, R, kind, char_id, "rescued")
    end
    director.unmark_member(exo, R, char_id)
    for id, c in pairs(d.effects.fixate) do
        if c == char_id then d.effects.fixate[id] = nil end
    end
    for _, st in pairs(d.specials) do
        for _, cast in pairs(st.casts or {}) do
            if cast.target == char_id then cast.target = nil end
            for i = #(cast.targets or {}), 1, -1 do
                if cast.targets[i] == char_id then table.remove(cast.targets, i) end
            end
        end
    end
end

-- ---------------------------------------------------------------------------- visible marks
-- A member marked by a mechanic carries a harmless spell's icon (cfg.marks[kind]) for its duration:
-- R.director.marks["<kind>:<char id>"] = { kind, char, ends } (ends nil: while the mechanic lasts: a fixed
-- hound alive, the Huntmaster's bleed on). Faded when it ends, on a rescue and at the run's end.
local TIED_TICKS = 3   -- 18 s, refreshed every 6 s while the mechanic lasts
local function unmark(exo, R, key)
    local d = state(R)
    local m = d.marks and d.marks[key]
    if not m then return end
    d.marks[key] = nil
    local spell = exo.cfg.marks and exo.cfg.marks[m.kind]
    local c = spell and member_client(exo, m.char)
    if c and c.valid ~= false then c:BuffFadeBySpellID(spell) end
end

function director.mark(exo, R, kind, c, seconds)
    local spell = exo.cfg.marks and exo.cfg.marks[kind]
    if not spell or not c then return end
    local d = state(R)
    d.marks = d.marks or {}
    local char = c:CharacterID()
    -- never a permanent buff: a member who leaves mid-mark would keep it. A mark tied to its mechanic gets
    -- TIED_TICKS and is refreshed every 6 s while it lasts (tick_marks), so a stray icon fades by itself.
    -- (timed marks too: TIED_TICKS, refreshed until they end, then faded; a member who zones out mid-mark keeps
    -- at most TIED_TICKS of icon)
    c:ApplySpellBuff(spell, TIED_TICKS)
    d.marks[kind .. ":" .. char] = { kind = kind, char = char, ends = seconds >= 0 and (exo.now() + seconds) or nil,
        refresh = exo.now() + 6 }
end

-- A member entering the zone (a return, a reconnect) loses any mark icon they no longer have
function director.fade_stale_marks(exo, R, c)
    local marks, d = exo.cfg.marks or {}, state(R)
    local char = c:CharacterID()
    for kind, spell in pairs(marks) do
        if not (d.marks and d.marks[kind .. ":" .. char]) then c:BuffFadeBySpellID(spell) end
    end
end

function director.unmark_member(exo, R, char_id)
    local d = state(R)
    for _, key in ipairs(keys(d.marks or {})) do
        if d.marks[key].char == char_id then unmark(exo, R, key) end
    end
end

local function tick_marks(exo, R, now)
    local d = state(R)
    if not d.marks then return end
    for _, key in ipairs(keys(d.marks)) do
        local m = d.marks[key]
        local live
        if m.ends then
            live = now < m.ends
        elseif m.kind == "fixate" then
            live = false
            for id, c in pairs(d.effects.fixate) do if c == m.char and exo.mob(id) then live = true end end
        elseif m.kind == "hunters_mark" then
            live = d.effects.bleed[m.char] ~= nil
        else
            live = false
        end
        if not live then
            unmark(exo, R, key)
        elseif m.refresh and now >= m.refresh then
            m.refresh = now + 6
            local c = member_client(exo, m.char)
            if c then c:ApplySpellBuff(exo.cfg.marks[m.kind], TIED_TICKS) end
        end
    end
end

-- Everything on members ends (core: the run is over, or a resume is about to depop every source mob)
function director.end_effects(exo, R, why)
    local d = state(R)
    for _, key in ipairs(keys(d.marks or {})) do unmark(exo, R, key) end
    for _, kind in ipairs({ "burn", "bleed", "charm", "snare" }) do
        for _, char_id in ipairs(keys(d.effects[kind])) do end_effect(exo, R, kind, char_id, why) end
    end
    d.effects.fixate = {}
    d.specials = {}
    R.special_hit = {}
end

-- Test helper and status: how many effects of each kind are on members
function director.effect_counts(R)
    local d = state(R)
    local out = {}
    for kind, t in pairs(d.effects) do out[kind] = count(t) end
    return out
end

-- ---------------------------------------------------------------------------- GM tools
-- exo gm cast <ability> [member]: one ability now, from its own mob if one is up, else from Venril (always
-- present). Warned abilities warn now and land after their warning (R.director.gm_casts, plain data).
-- Returns ok, why.
function director.gm_cast(exo, R, name, target)
    local d, cfg, now = state(R), exo.cfg, exo.now()
    local living = exo.living_clients()
    if #living == 0 then return false, "Nobody is standing." end
    local t = target or living[exo.rand(1, #living)]
    if name == "dominion" then
        local V = V_of(R)
        local keep = V.section
        if V.mode ~= "hunt" then V.section = director.section_of(cfg, t:GetX()) end
        dominion(exo, R, now)
        if V.mode ~= "hunt" then V.section = keep end
        return true
    end
    if name == "enrage" or name == "last_stand" then
        local thane = exo.mobs_of("thane")[1]
        if not thane then return false, "Marshal Thane must be up." end
        if name == "enrage" then
            d.thane = d.thane or {}
            d.thane.engaged_at = now - math.ceil(cfg.specials.enrage.at * (exo.time_scale and exo.time_scale() or 1)) - 1
        else
            local st = d.specials[thane:GetID()] or {}
            d.specials[thane:GetID()] = st
            st.last_stand = nil
            d.last_stand = nil
            thane:SetHP(math.min(thane:GetHP(), math.floor(thane:GetMaxHP() * (cfg.specials.last_stand.at_pct - 1) / 100)))
            tick_last_stand(exo, R, thane, st)
        end
        return true
    end
    local sp = name == "fixate" and nil or cfg.specials[name]
    if sp and sp.npc == "thane" and not exo.mobs_of("thane")[1] then return false, "Marshal Thane must be up." end
    local src = (sp and exo.mobs_of(sp.npc)[1]) or (name == "fixate" and exo.mobs_of("hound")[1]) or ensure_venril(exo, R)
    if not src then return false, "No source mob." end
    if name == "fixate" then
        if src:GetNPCTypeID() == cfg.npc.hound then
            fixate_on(exo, R, src, t)
        else
            text.send(exo, "fixate", { npc = src:GetCleanName() }, { to = t })
            director.mark(exo, R, "fixate", t, 15)
        end
        return true
    end
    local A = ABILITY[name]
    if not (A and sp) then return false, "Unknown ability." end
    local shown = t
    if A.pick then shown = { t } end
    if A.warn and (sp.warn or 0) > 0 then
        A.warn(exo, R, src, sp, sp.target == nil and not A.pick and nil or shown)
        if sp.spell_id then src:SendBeginCast(sp.spell_id, sp.warn * 1000) end
        d.gm_casts = d.gm_casts or {}
        d.gm_casts[#d.gm_casts + 1] = { name = name, src = src:GetID(), char = t:CharacterID(), at = now + sp.warn }
    else
        A.land(exo, R, src, name, sp, (A.pick and { t:CharacterID() }) or ((sp.target or name == "hunters_mark") and t) or nil, now)
    end
    exo.log("gm_cast", { name = name, target = t:GetCleanName() })
    return true
end

local function tick_gm_casts(exo, R, now)
    local d = state(R)
    if not d.gm_casts or #d.gm_casts == 0 then return end
    local keep = {}
    for _, g in ipairs(d.gm_casts) do
        if now >= g.at then
            local src = exo.mob(g.src)
            local sp, A = exo.cfg.specials[g.name], ABILITY[g.name]
            local t = living_by_char(exo, g.char)
            if src and t then
                A.land(exo, R, src, g.name, sp, A.pick and { g.char } or (sp.target and t or nil), now)
            end
        else
            keep[#keep + 1] = g
        end
    end
    d.gm_casts = keep
end

-- exo gm venril watch | warn [section] | hunt [section]: his state forced (section: A-D, default the raid's)
function director.gm_venril(exo, R, mode, section)
    local cfg, V, now = exo.cfg, V_of(R), exo.now()
    if not R.started_at then return false, "Break the seal first." end
    local s = raid_section(exo)
    if section then
        s = nil
        for i, x in ipairs(cfg.sections) do if x.name:lower() == section:lower() then s = i end end
        if not s then return false, "Sections: A B C D." end
    end
    V.forced_until, V.forced_floor, V.shown_until = nil, nil, nil
    if mode == "watch" then
        V.mode, V.spot_stage = "watch", nil
        venril_watch_stage(exo, R)
    elseif mode == "warn" then
        V.floor = math.min(V.floor, s)
        venril_warn(exo, R, s, "gm")
    else
        V.floor = math.min(V.floor, s)
        V.section = s
        -- a forced hunt holds force_hold seconds even on an empty section
        V.forced_until, V.forced_floor = now + (cfg.venril.force_hold or 60), V.floor
        venril_descend(exo, R, now)
    end
    return true
end

-- exo gm visit venril <stage>: he takes up that stage's vantage now (watching; not while he hunts)
function director.gm_show_venril(exo, R, stage)
    local cfg, V = exo.cfg, V_of(R)
    local spot = cfg.venril.watch[stage]
    if not spot then return false, "No vantage for " .. tostring(stage) .. "." end
    if V.mode == "hunt" then return false, "He is hunting: say exo gm venril watch first." end
    V.spot_stage = stage
    V.shown_until = exo.now() + (cfg.venril.force_hold or 60)   -- then back to the current stage's vantage
    place_venril(exo, R, facing_work(exo, stage, spot))
    V.face_at = nil   -- (build 9: then he turns to the raid, the GM standing at the working spot)
    exo.log("gm_venril_show", { stage = stage })
    return true
end

-- ---------------------------------------------------------------------------- entry points
function director.on_stage(exo, R, stage)
    local d = state(R)
    if stage == "captains" then ensure_picks(exo, R) end
    -- brands do not outlive the stage they were cast in
    for _, char_id in ipairs(keys(d.effects.charm)) do end_effect(exo, R, "charm", char_id, "stage") end
    -- Heralds running before a reload are re-run; the stage's own herald starts if it never did
    for i = 1, #exo.cfg.spots.herald_lanes do
        local h = d.heralds[i]
        if h and not h.outcome and not here[h.id] then
            start_herald(exo, R, i)
        elseif not h and HERALD_STAGE[stage] == i then
            start_herald(exo, R, i)
        end
    end
    flush_deferred(exo, R)
    if not R.over then venril_watch_stage(exo, R) end
end

function director.on_alarm(exo, R, old, new)
    local d, a = state(R), exo.cfg.alarm
    if new >= a.patrol_at and not R.alarm_fired[a.patrol_at] then
        R.alarm_fired[a.patrol_at] = true
        text.send(exo, "alarm_patrol")
        react(exo, R, "patrol")
    end
    if new >= a.elite_at and not R.alarm_fired[a.elite_at] then
        R.alarm_fired[a.elite_at] = true
        text.send(exo, "alarm_iven")
        react(exo, R, "iven")
    end
    if new >= a.guard_at and not R.alarm_fired[a.guard_at] then
        R.alarm_fired[a.guard_at] = true
        text.send(exo, "alarm_guard")
        if #exo.mobs_of("thane") > 0 and #exo.mobs_of("oathguard") == 0 then
            spawn_guard(exo, R)
        elseif not d.guard_done then
            d.guard_pending = true
        end
    end
    if new >= a.venril_at and not R.alarm_fired[a.venril_at] then
        R.alarm_fired[a.venril_at] = true
        venril_hurry(exo, R)
    end
end

function director.on_npc_spawn(exo, R, info, npc)
    local d = state(R)
    local kind = info and info.kind or kind_of_type(exo.cfg, npc:GetNPCTypeID())
    if kind == "oathguard" then d.guard_done, d.guard_pending = true, false end   -- stages may spawn it too
    if kind == "cantor" and d.picks.cantor then
        local pads = exo.cfg.spots.cantor_pads
        local y = npc:GetY()
        local south = math.abs(y - pads[1][2]) <= math.abs(y - pads[2][2])
        text.send(exo, "cantor_pad", { side = south and "south" or "north" })
    end
    -- A stage's placed elite (cfg.adds.wait_kinds: Vor, Thane) gets no hate at spawn: it waits on its spot until a
    -- member engages it (live 2026-12-15: the raid-wide hate at towers start sent Vor after a member 470 units
    -- off; he walked into the yard's blocks and stopped on top of one). Everything else that fights starts with
    -- the raid on its hate: adds of bring_kinds the nearest on top, Veyr (the seal's sample), Orra and the
    -- cantors one at random.
    local a = exo.cfg.adds or {}
    if kind and not NO_AGGRO[kind] and not (a.wait_kinds and a.wait_kinds[kind]) then
        exo.aggro(npc, a.bring_kinds and a.bring_kinds[kind])
    end
end

function director.on_npc_death(exo, R, info, npc)
    local d = state(R)
    local id = info.id or npc:GetID()   -- the dead npc's own GetID() is already 0 (core passes the event's id)
    for i = 1, #exo.cfg.spots.herald_lanes do
        local h = d.heralds[i]
        if h and h.id == id and not h.outcome and here[id] then resolve_herald(exo, R, i, "killed") end
    end
    d.specials[id] = nil
    -- what it left on members ends with it
    for _, kind in ipairs({ "burn", "bleed", "charm", "snare" }) do
        for _, char_id in ipairs(keys(d.effects[kind])) do
            if d.effects[kind][char_id].src == id then end_effect(exo, R, kind, char_id, "source died") end
        end
    end
    d.effects.fixate[id] = nil
end

function director.tick(exo, R, now)
    local d = state(R)
    for i = 1, #exo.cfg.spots.herald_lanes do
        local h = d.heralds[i]
        if h and not h.outcome then tick_herald(exo, R, i, now) end
    end
    flush_deferred(exo, R)
    drain_queue(exo, R)
    if d.guard_pending and not d.guard_done and #exo.mobs_of("thane") > 0 then
        if #exo.mobs_of("oathguard") == 0 then spawn_guard(exo, R) else d.guard_pending, d.guard_done = false, true end
    end
    tick_venril(exo, R, now)
    tick_marks(exo, R, now)
    tick_gm_casts(exo, R, now)
    if R.over then return end
    tick_specials(exo, R, now)
end

function director.status_lines(exo, R)
    local d, cfg, now = state(R), exo.cfg, exo.now()
    local lines = {}
    local V = d.venril
    if V and V.due then
        local where, next_s = director.venril_state(exo, R)
        local mode, sec = where:match("^(%a+):(.*)$")
        local f = { section = sec, time = mmss(tonumber(next_s) or 0), place = cfg.venril.place[V.spot_stage or R.stage] or "the shadows" }
        if V.mode == "hunt" then
            table.insert(lines, text.line(cfg, "st_venril_hunt", f))
        elseif V.mode == "warn" then
            table.insert(lines, text.line(cfg, "st_venril_warn", f))
        else
            table.insert(lines, text.line(cfg, "st_venril_watch", f))
        end
    end
    for i = 1, #cfg.spots.herald_lanes do
        local h = d.heralds[i]
        if h and not h.outcome then
            table.insert(lines, text.line(cfg, "st_herald", { lane = lane_name(cfg, i, h.lane),
                secs = math.max(0, cfg.herald.seconds - (now - h.started)) }))
        end
    end
    return lines
end

return director
