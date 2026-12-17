-- ============================================================================
-- LAST STAND SETTINGS (laststand_config.lua)
-- Deploy to: lua_modules/laststand_config.lua
--
-- Waves charge across the courtyard of a private Anguish instance until everyone is dead. Every number the
-- mode uses is here; edit, then #reload quest. A run in progress picks up the new values: its own progress
-- (wave, pots, bonus) is saved in a data bucket and restored, and the wave it was on restarts.
-- ============================================================================

return {
    -- The arena: an empty copy of Anguish (zone row + controller spawn only, see the SQL). The Arena Two was tried
    -- (2026-12-05) and dropped: its server map is a copy of The Arena's, so mobs there can't path.
    -- Version 60: rifts use version 1, the raid portal version 50.
    zone = { short_name = "anguish", zone_id = 317, version = 60 },
    -- Creature looks from rift_appearances for this zone (nil = the archetypes' own look). Anguish looks need
    -- Anguish's models, which the client only loads in Anguish.
    look_zone = "anguish",
    instance_seconds = 4 * 3600,    -- instance life; a run ends itself end_margin seconds before it
    end_margin = 120,

    -- Players arrive at `start`; waves appear around `gate` and run at them. x, y, z, heading.
    -- (From #loc, which prints x, y, z; the client's own /loc prints y, x.)
    start = { -26.71, -2262.29, -83.60, 130.5 },   -- Anguish courtyard, west end
    gate  = { 135.02, -2272.53, -83.60, 383.75 },  -- east end, ~160 units away
    gate_spread = 30,                  -- spawns land within this many units of the gate

    -- Where players return when the run ends: The Void, beside the Warden
    hub = { zone_id = 459, x = 257.51, y = -195.95, z = -62.03, h = 457.75 },

    -- npc_types ids (all in the Last Stand range 1210000-1210099)
    npc = {
        warden     = 1210000,  -- The Void: starts runs, shows records
        controller = 1210001,  -- invisible, runs the waves (spawn2 at instance version 60)
        boss       = 1210010,  -- every boss_every waves
        archetypes = { 1210020, 1210021, 1210022, 1210023, 1210024 }, -- melee, caster, disruptor, elite, defender
        elite      = 1210023,
    },
    archetype_weights = { 40, 25, 15, 10, 10 },  -- spawn odds per archetype (elite only from elite_from)

    -- Brackets by party size at the start (locked for the run)
    -- Starting a stand: only the group or raid leader can say "begin" for a party, and only members within
    -- party_range of the Warden go in (so nobody AFK across The Void is pulled in).
    party_range = 150,
    brackets = {
        { name = "solo",  max_players = 1 },
        { name = "group", max_players = 6 },
        { name = "raid",  max_players = 72 },
    },

    -- Wave size: base + floor(wave / per_waves), capped. Per bracket.
    wave_base  = { solo = 6,  group = 10, raid = 24 },
    wave_cap   = { solo = 15, group = 25, raid = 50 },
    per_waves  = 3,
    spawn_per_tick = 4,        -- spawns per second while a wave is arriving (keeps the zone smooth)
    elite_from = 5,            -- first wave that can roll elites

    -- Extra HP at high wave tiers (2026-12-11), in place of the rift's Guardian ramp (x8, sized for one boss per
    -- rift). 1.0 at from_tier, rising evenly to max_mult at to_tier. Raiders use the rift's trash ramp (x1.8).
    high_tier_hp = {
        elite    = { from_tier = 300, to_tier = 500, max_mult = 1.4 },  -- same as rift trash (halved 2026-12-12)
        champion = { from_tier = 200, to_tier = 450, max_mult = 1.75 }, -- 4.0 -> 2.5 -> 1.75 (2026-12-12: less HP, more bite)
    },
    high_tier_dmg = {
        champion = { from_tier = 200, to_tier = 450, max_mult = 1.3 },  -- same as the rift Guardian
    },

    -- Difficulty: each wave is a rift tier (rift_core.apply_tier_scaling), so rift gear maps across.
    -- tier = start + step * (wave - 1). The start follows the party's WEAKEST rift record (gr_deepest):
    -- start_pct of it, rounded down to start_step, at least start_min. Rift best 300 -> starts at tier 150.
    -- Records rank by the highest tier cleared, so starting higher earns no head start on the board.
    start_pct     = 50,
    start_step    = 10,
    start_min     = 10,            -- also the start for a party member with no rift clears
    -- Whose record sets the start: "weakest" (the original rule) or "average" (mean of the party's records)
    start_from    = "average",
    -- step = step_pct of the start tier (at least step_min), so wave 10 lands near 95% of the rift best for
    -- everyone: best 100 -> 50, +5/wave, wave 10 = 95; best 500 -> 250, +25/wave, wave 10 = 475.
    step_pct      = 10,
    step_min      = 2,
    boss_every    = 10,        -- wave 10, 20, 30... is a boss wave
    boss_adds     = 0.5,       -- a boss wave also brings this share of a normal wave

    -- Pacing (seconds)
    prep_seconds  = 15,        -- before wave 1, counted from the first player's arrival
    break_seconds = 8,         -- between waves
    -- No living player inside for this long = the run is over. Short on purpose: with allow_rez off a rez can't bring anyone back,
    -- and a player who dies in a stand can't come back (only one who left alive can "return").
    wipe_seconds  = 5,
    -- false: once a player dies in a stand they're out for good. If they get rezzed back in, they're moved
    -- straight to the Warden. Either way the fallen share what the team banks (marks, plat, weekly chest
    -- depth), but not records or titles. true: a rezzed player fights on.
    allow_rez     = false,
    regroup_ms    = 5000,      -- idle wave mobs get pointed at a player this often

    -- Rewards: every cleared wave adds to the pot of each player alive at the clear; clearing a champion wave
    -- pays each living player their own pot. Dying loses whatever you hadn't banked. Per wave, at its tier:
    --   shards   = shards_base + shards_per_tier * tier
    --   platinum = platinum_per_tier * tier
    reward = {
        -- Chronal Marks: Hold the Line's own currency (alternate_currency 4, item 810000), spent at the Warden
        currency_id = 4, currency_name = "Chronal Marks",
        shards_base = 1, shards_per_tier = 0.1,   -- marks per wave = 1 + tier / 10 (tier 250 -> 26, tier 500 -> 51)
        platinum_per_tier = 0,                    -- no platinum: marks only (user 2026-12-05)
        daily_bonus_mult    = 2,      -- the run of a character's first bank in a rolling 24 h pays this many times on every bank (1 = off)
        daily_bonus_seconds = 86400,
    },

    -- Titles (title_set ids from the SQL). Solo runs only. Steps are kept; record and weekly move to the holder.
    titles = {
        steps  = { { tier = 50,  set = 300200, name = "the Holdout" },
                   { tier = 100, set = 300201, name = "the Bulwark" },
                   { tier = 200, set = 300202, name = "the Unbroken" },
                   { tier = 300, set = 300203, name = "the Immovable" } },
        record = 300204,   -- "the Unyielding": the solo record holder
        weekly = 300205,   -- "Champion of the Stand": last week's best solo run
    },

    -- Best Line of the Week: last week's best tier (any bracket, capped at cap_tier) sets the chest. No run
    -- last week = no chest; unclaimed chests don't carry over. Claimed from the Warden.
    chest = {
        cap_tier       = 500,
        marks_per_tier = 1,      -- guaranteed marks: capped tier x this
        rolls_per      = 50,     -- one roll on the pool per this many tiers (tier 500 -> 10 rolls), at least 1
        -- item id = weight (items from the SQL, 810010-810029)
        pool = {
            { item = 810010, weight = 20, name = "Potion of Chronal Insight" },     -- bonus XP
            { item = 810011, weight = 20, name = "Potion of Chronal Fortune" },     -- rift reward bonus
            { item = 810012, weight = 20, name = "Feast of the Line" },             -- super stat food
            { item = 810013, weight = 15, name = "Potion of Chronal Momentum" },    -- rift progress bonus
            { item = 810014, weight = 10, name = "Tribute Token" },                 -- 50,000 favor
            { item = 810015, weight = 6,  name = "Rift Skip Ticket" },              -- next rift +25 tiers
            { item = 810016, weight = 5,  name = "Lockout Reset Token" },
            { item = 810017, weight = 4,  name = "Rift Reroll Token" },
        },
    },

    announce_server_best = true,   -- a run that set a new bracket record is announced server-wide once, when it ends

    -- Anti-exploit rules (no kiting forever, no hiding, no resets)
    -- 1. Arena: a band of this radius around the line from start to gate. Outside it: a warning, then
    --    damage_pct of max HP each second after grace_seconds, then a teleport back to the start at
    --    return_seconds. Time outside only resets after forgive_seconds back inside, so stepping in and
    --    out doesn't dodge it.
    arena = { radius = 150, grace_seconds = 3, damage_pct = 5, return_seconds = 6, forgive_seconds = 5 },
    -- 2. Blink: a wave mob further than reach_distance from its target that hasn't closed in by
    --    progress_units within stuck_seconds teleports beside its target (ledges, levitation, bad paths, kiting).
    blink = { reach_distance = 30, progress_units = 10, stuck_seconds = 8 },
    -- 3. Enrage: survivors of a wave older than after_seconds (boss waves: boss_after_seconds) gain
    --    damage_pct more damage every step_seconds.
    enrage = { after_seconds = 90, boss_after_seconds = 180, step_seconds = 15, damage_pct = 10 },
    -- 4. Wave mobs see invisibility (and invis vs undead); idle mobs are re-pointed at a living player every
    --    regroup_ms (above), so feign death and memory blurs buy seconds, not resets.
    see_invisible = true,
}
