-- ============================================================================
-- SEB: reverse camp-hold (seb_config.lua)
-- Deploy to: lua_modules/seb_config.lua
-- Concept: TaurusEQ (credit at go-live).
--
-- A private copy of Sebilis, fully populated. A Battlefield flag appears at a random classic camp; the party
-- fights there, clears the camp, holds it through waves, and the flag moves on. After enough camps Trakanon
-- wakes. Kill him before the clock runs out. Every number is here; edit, then #reload quest.
-- ============================================================================

return {
    -- Sebilis at instance version 61 (rifts 1, raid portal 50, Hold the Line uses anguish 60)
    zone = { short_name = "sebilis", zone_id = 89, version = 61 },
    instance_seconds = 3600,        -- the instance outlives the run; the run itself is time_limit
    time_limit = 50 * 60,           -- seconds from the first player's arrival to kill Trakanon
    warn_at = { 30 * 60, 15 * 60, 5 * 60, 60 },   -- remaining-time warnings

    -- Players arrive at the zone-in (x, y, z, heading)
    start = { 0, 250, 44, 256 },
    -- Where players go when the run is over: The Void, beside the Herald
    hub = { zone_id = 459, x = 214.28, y = -72.35, z = -59.19, h = 240.75 },   -- the Herald of Events
    close_seconds = 30,             -- after [abandon] or a GM "seb close", the instance shuts in this many seconds
    gm_status = 100,                -- account status for the Herald's "seb close" GM command
    return_after = 180,             -- seconds after the end before everyone left is sent to the hub (the Way Home portal is the normal exit)
    remind_every = 120,             -- seconds between "the flag is up at..." reminders

    npc = {
        herald     = 1210100,  -- The Void: starts runs
        controller = 1210101,  -- invisible, runs the event (spawn2 at sebilis version 61)
        flag       = 1210102,  -- the Battlefield flag
        exit       = 1210103,  -- Way Home portal (copy of the rift exit portal), spawns when the run ends
        trakanon   = 1210120,  -- copy of Trakanon 89154 (no loot)
        raiders    = { 1210110, 1210111, 1210112, 1210113, 1210114 }, -- krup knight, krup shaman, ilis knight, bok shaman, dar knight
        -- the zone's own Trakanon spawns are removed from the instance
        zone_trak  = { 89154, 89181 },
    },
    raider_weights = { 45, 25, 15, 5, 10 },

    -- Classic camps (named spawn points). The flag never lands on the same camp twice in a row,
    -- and each camp is used at most once per run while unused ones remain.
    camps = {
        { name = "Emperor Chottal's crypt",   loc = { 225, -1913, -120, 0 } },
        { name = "Baron Yosig's tomb",        loc = { 27, -1425, -102, 0 } },
        { name = "Arch Duke Iatol's tomb",    loc = { 243, -1310, -102, 0 } },
        { name = "the Brogg camp",            loc = { -727, -1109, -112, 0 } },
        { name = "Gruplinort's shrine",       loc = { -386, -977, -100, 0 } },
        { name = "the golem bridge",          loc = { 169.35, -786.49, -48.12, 184 } },   -- in-game #loc 12-15
        { name = "the froglok commander",     loc = { -333, -1198, -104, 0 } },
        { name = "Froggy's hideout",          loc = { 873, -913, -50, 0 } },
    },
    trak_shake_ms = 3000, trak_shake_power = 6,   -- camera shake when Trakanon wakes (ms, 1-10)
    trak_lair = { name = "Trakanon's lair", loc = { -679, -2133, -131, 128 } },

    -- Capture: a living player within capture_radius of the flag, and no zone mob within clear_radius,
    -- for capture_seconds. Then the hold starts.
    capture_radius  = 40,
    clear_radius    = 70,
    clear_z         = 40,   -- mobs more than this far above/below the flag (another floor) do not hold the camp
    capture_seconds = 3,

    -- Hold: waves_per_camp waves; a wave is cleared when all its raiders are dead.
    waves_per_camp = 3,
    wave_base      = 4,     -- raiders per wave = wave_base + wave_per_player * players, capped
    wave_per_player = 1,
    wave_cap       = 20,
    spawn_spread   = 25,    -- raiders appear within this many units of the flag
    spawn_per_tick = 4,
    break_seconds  = 6,     -- between waves
    -- Leaving or wiping: nobody alive within hold_radius for leave_seconds = this camp's waves reset
    -- (raiders vanish, the flag waits to be captured again). Only the clock ends a run.
    hold_radius    = 100,
    leave_seconds  = 30,

    camps_to_win = 4,       -- camp wins before Trakanon wakes

    -- Difficulty: plain Sebilis mobs, no rift tiers or affixes. Zone mobs and raiders are rescaled to this level on spawn (npc:ScaleNPC, the server's level scaling table).
    min_status = 100,  -- account status needed to see and start Seb (100 = GMs only while testing; 0 = everyone)
    npc_level = 75,
    -- HP and AC only (no damage, resists, penetration or affixes) raised to what a rift mob has at this tier,
    -- applied on top of the level scaling with the rift's own formula (rift_core.apply_tier_scaling: HP x(1 + 0.15
    -- per tier) times the high-tier trash ramp, AC x(1 + 0.03 per tier)). 0 = off.
    hp_ac_tier      = 500,   -- zone mobs, raiders and Trakanon's adds
    -- Trakanon: HP like a Rift Guardian at this tier (Guardian base HP x boss formula x Guardian high-tier ramp),
    -- AC = his level 75 raid-boss AC x the tier's AC factor
    trak_hp_ac_tier = 500,
    trak_base_hp    = 100000, -- the Rift Guardian's base HP (npc_types 1200001)

    -- DPS-timed HP (Exodus's model, user 2026-12-16): the run measures the party's damage per second per living
    -- member (D) from the HP every non-pet NPC loses, then sizes raiders and Trakanon so a fight lasts a set time
    -- whatever the party's gear. Until D exists (the first sample_seconds of fighting, normally the first camp's
    -- clear) everything uses the hp_ac_tier HP above. Zone mobs keep the hp_ac_tier HP.
    -- Each spawn uses D x members alive now (a party that loses people gets smaller HP).
    -- After every wave: measured rate x share above D raises D (at most max_step x per wave, never more than
    -- the measure itself); a wave that ran over slow_mult x wave_seconds at a rate under D lowers D to that rate,
    -- never under floor_of_peak x the highest D. A mob losing more than gm_kill_pct of its max HP in one second
    -- (a GM #kill) counts nothing. 0 for enabled = off (back to fixed hp_ac_tier HP).
    dps_hp = {
        enabled        = 1,
        sample_seconds = 20,     -- seconds of fighting (any second the party did damage) before D is set
        wave_seconds   = 45,     -- a whole wave's raiders, at D, die in this many seconds of fighting
        trak_seconds   = 180,    -- Trakanon at D (his enrage is at 5:00)
        share          = 0.9, max_step = 2, min_seconds = 10,
        slow_mult      = 1.25, floor_of_peak = 0.75,
        gm_kill_pct    = 60,
        min_hp         = 20000,  -- no sized mob goes under this
        zone_seconds   = 8,      -- each zone mob (resized when D is set, and every new spawn after)
    },

    -- The sample (Exodus's Captain Veyr): before the first flag, Captain Cuddles (Toybox teddy) stands at the zone-in. He can't
    -- die (huge HP, healed every second) and never swings. The run's D is taken from window seconds of the
    -- party's damage on him, starting at the first hit: each member's own damage in bins bins, middle two averaged.
    -- Anti-cheat: a member who did under idle_pct percent of the best member's rate (holding back, or not hitting
    -- at all) counts at the best member's rate. Nobody hits him for no_hit_seconds after he appears -> D is
    -- floor_dps per member. During the sample, a member more than leash_radius from the zone-in is sent back.
    -- The ratchet (dps_hp) keeps correcting D after every wave either way.
    sample = {
        npc            = 1210104,
        loc            = { 4.10, 212.44, 37, 271 },  -- the entrance (in-game /loc 12-16); also the leash centre
        window         = 20, bins = 4,
        sample_hp      = 1000000000000000,
        idle_pct       = 25,
        floor_dps      = 250000,             -- per member (the low end of live parses, 12-16)
        no_hit_seconds = 120,
        leash_radius   = 150,
    },

    -- Mob damage (Exodus's model, user 2026-12-16): H = the party's median max HP, taken when Captain Cuddles's
    -- parse ends. Every hit a Seb mob LANDS on a player becomes a share of that player's own max HP (rolled in the
    -- band, percent): melee by trash (zone mobs, raiders) or boss (Trakanon), spell for a direct spell, dot per
    -- DoT tick. Misses, dodges, parries, blocks and fully absorbed hits stay avoided (the engine never reports them).
    -- No single hit takes more than ceiling percent. The mobs' own hit stats are set from the same bands x H (what
    -- pets and mercs take), and spellscale is raised so a nuke is about the spell band of H before runes
    -- (ref_nuke: a typical level-65 nuke's base damage). 0 for enabled = off.
    damage = {
        enabled  = 1,
        melee    = { trash = { 4, 7 }, boss = { 10, 15 } },
        spell    = { 8, 12 },
        dot      = { 1, 2 },
        ceiling  = 60,
        ref_nuke = 2000,
        -- Spell penetration for every Seb mob (12-16: Sunstrike and debuffs were resisted nearly every time):
        -- their spells are this much harder to resist, as a tier-500 rift mob's (rift_config spell_penetration
        -- caps at 3000; geared players have 1800-2000+ resists). 0 = off.
        spell_penetration = 3000,
    },

    -- Caster pressure (user 12-16): Seb's casters were melee-interrupted out of almost every cast. Every engaged
    -- caster (zone mob or raider of a class below) also lands a nuke of its class on its target every
    -- every_min..every_max seconds, once H is measured. The spell goes off instantly (no cast bar, so no
    -- interrupt); resists and spell reflect still apply, and a landed hit becomes the damage.spell share.
    -- range: the target must be this close. 0 for enabled = off.
    caster_nukes = {
        enabled = 1, every_min = 8, every_max = 12, range = 200,
        -- resist_adjust: added to the resist check (negative = harder to resist; 12-16 Sunstrike was resisted
        -- nearly every time). Rift casters use -500 at tier 1 up to -3000 (rift_config spell_penetration).
        resist_adjust = 0,   -- extra on top of spell_penetration (below), which every Seb mob already has
        by_class = {
            [2]  = { 329 },          -- cleric: Wrath
            [6]  = { 1658 },         -- druid: Sunstrike
            [10] = { 510 },          -- shaman: Blizzard Blast
            [11] = { 7994 },         -- necromancer: Dread Pyre
            [12] = { 1426, 1658 },   -- wizard: Ice Spear of Solist, Sunstrike
            [13] = { 2540 },         -- magician: Shock of Fiery Blades
            [14] = { 350 },          -- enchanter: Chaos Flux
        },
    },

    party_range = 150,      -- members this close to the Herald go in with the leader

    -- Rewards, Chronal Marks (Hold the Line's currency) to every player in the instance. Nothing in Seb drops loot.
    -- per_flag on each camp taken (4 x 200), trakanon + in_time when Trakanon dies before the clock runs out
    -- (a full clear = 1500), then speed_per_step for every full speed_step seconds left on the clock.
    marks = {
        currency_id    = 4,
        currency_name  = "Chronal Marks",
        per_flag       = 200,
        trakanon       = 200,
        in_time        = 500,
        speed_step     = 300,   -- 5 minutes
        speed_per_step = 100,
    },
    announce = true,        -- server-wide message on a clear
}
