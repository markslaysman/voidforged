-- ============================================================================
-- GREATER RIFT SETTINGS (rift_config.lua)
-- Deploy to: lua_modules/rift_config.lua
--
-- Every server-specific value the rift scripts use, in one place. rift_core.lua, champion_affixes.lua
-- and Rift_Guardian.lua read this; edit here, then #reloadquest (open rift instances keep what they
-- loaded when they booted). Values below are this server's (NMS).
-- ============================================================================

return {
    -- Where players return when a rift ends (the rift portal), and where the rift NPCs stand
    hub = { zone_id = 459, x = 25.33, y = 78.03, z = 1.21, h = 241.75 },  -- The Void (thevoida), same spot as its map waypoint

    -- spawn2/doors/zone version that holds the rift copy of each zone (gen_rift_zones.py)
    instance_version = 1,

    time_limit     = 900,     -- seconds to kill the Guardian
    guardian_min_time = 300,  -- the Guardian always gets at least this long (clock topped up when it spawns)
    instance_grace = 180,     -- extra instance life so players can walk out after a fail
    max_tier       = 500,     -- hard cap; below it each player's own progression is the ceiling
    announce_every = 25,      -- a new deepest clear at a multiple of this is announced to the whole server

    -- Character data bucket holding the deepest clear; tier gear vendor items are hidden until it reaches
    -- their unlock tier (merchantlist bucket_name / bucket_value, comparison 2 = >=)
    gear_unlock_bucket = "rift_deepest",

    -- Progress to a full rift (10000 = 100.00%) and what each kill is worth
    target_progress = 10000,
    progress        = { trash = 100, elite = 400 },                -- 1% / 4%
    progress_step   = 5,                                            -- announce every 5%
    pylon_at        = { 25, 50, 75 },                               -- % progress that spawns a pylon
    time_warnings   = { 720, 540, 360, 180, 60 },                   -- seconds left that get a warning

    -- Clear reward, paid in alternate currency: base + per_tier * tier, +speed_bonus% under speed_seconds
    reward = {
        currency_id   = 2,
        currency_name = "Chronal Shards",
        base          = 5,
        per_tier      = 2,
        speed_seconds = 600,
        speed_bonus   = 25,
        platinum_per_tier = 1000,  -- also paid on a clear: tier x this, to each player (no speed bonus)
        -- Chronal Fortune tribute: +pct_per_tier% shards per tribute tier (never platinum). The zone writes
        -- the character's active Chronal Tributes to the "chronal_tributes" bucket (zone/nms_chronal_tribute.cpp).
        fortune_tribute_id = 63,
        fortune_pct_per_tier = 5,
    },

    -- Rift NPC types (npc_types ids)
    npc = {
        controller = 1200000,     -- invisible, untargetable zone controller
        guardian   = 1200001,
        pylon      = 1200005,
        portal     = 1200009,
        vendor     = 1200010,     -- token vendor in the hub
        keeper     = 459000,      -- who opens rifts (here: Zebuxoruk; his script is quests/thevoida/459000.lua)
        melee      = 1200020,
        caster     = 1200021,
        disrupt    = 1200022,
        elite      = 1200023,
        defender   = 1200024,
    },

    -- Spell penetration: every rift NPC's spells are this much harder to resist (NPC special ability 43,
    -- Casting Resist Difficulty). The resist roll is 0-200 against resist + modifiers, so without this,
    -- players past ~200 resist shrug off everything. -(base + per_tier * tier), never past max.
    spell_penetration = { base = 500, per_tier = 5, max = 3000 },  -- 2026-12-05: T3-geared players have 1800-2000+ resist (was 400 / 2.8 / 1200)

    -- Melee penetration for every rift NPC, also from tier 1 (base + per_tier * tier, never past max):
    --   heroic_strikethrough: each point cancels 25 of the player's heroic DEX (riposte/parry/block) and
    --                         heroic AGI (dodge) from gear, i.e. 1% off each of those avoid rolls
    --   counter_avoid:        % cut to the player's whole riposte/parry/block/dodge chance (special ability 44)
    heroic_strikethrough = { base = 0, per_tier = 0.125, max = 62 },  -- +25% 2026-12-05 (was 0.1/50; 2026-11-30 was 0.05/25)
    counter_avoid        = { base = 0, per_tier = 0.125, max = 62 },  -- +25% 2026-12-05 (was 0.1/50; 2026-11-30 was 20)

    -- The mobs' own resists: a flat amount added per tier (AC still grows 3% per tier). Multiplying them
    -- made players' spells unlandable past ~tier 50; this adds +25 by tier 100, +100 at most (tier 400)
    resist_scaling       = { base = 0, per_tier = 0.25, max = 100 },

    -- Pylons (one picked at random per spawn). Existing spells only, so no client spell file change.
    --   nuke:   point-blank AoE cast by the activator, centred on them each pulse
    --   splash: applied to every group member each pulse (heal + cure)
    --   buff:   each group member casts it on themselves
    -- pulses/interval_ms: how many times it fires and how far apart; stops if the activator dies or leaves
    pylons = {
        { name = "Conduit Pylon",   kind = "nuke",   spell_id = 35779, pulses = 6, interval_ms = 3000,   -- Circle of Flame Rk. III: 5493 fire, radius 35
          emote = "surges with chronal fire, scorching every foe around them!" },
        { name = "Cleansing Pylon", kind = "splash", spell_id = 34412, pulses = 5, interval_ms = 6000,   -- Splash of Cleansing Rk. III: 2276 heal, cures poison/disease/curse
          emote = "washes over the group, mending wounds and purging afflictions!" },
        { name = "Shielding Pylon", kind = "buff",   spell_id = 38306,                                   -- Elemental Shield: absorbs 100% up to 40000, +2000 HP
          emote = "wraps the group in a shimmering elemental ward!" },
        { name = "Speed Pylon",     kind = "buff",   spell_id = 39243,                                   -- Expedited Delivery: +125 overhaste, +300 run, 25% faster casts
          emote = "accelerates time around the group to blinding speeds!" },
    },

    -- Champion affixes on rift trash
    champion = {
        chance   = 15,            -- percent of rift trash that becomes a champion
        pulse_ms = 4000,
        spells   = {
            molten_pulse = 1659,  -- Scintillation: fire PBAoE, 342 dmg
            molten_death = 733,   -- Supernova: fire PBAoE, 854 dmg
            arcane_bolts = 1653,  -- Jyll's Static Pulse: magic PBAoE, 495 dmg
        },
        -- 2026-12-07 trim: Molten/Arcane killed ~1 in 5 rifts at 18-23k a hit every 4s; now every 2nd pulse (~8s)
        molten_every = 2,
        arcane_every = 2,
        -- 2026-12-07: Supernova (Molten death) bursts from an invisible ember this long after the kill
        molten_death_delay_ms = 4500,   -- 3000 -> 4500 2026-12-13 (HTL report: melee ate Supernova)
        burst_max = 2, burst_window = 2,  -- zone-wide: max Molten/Arcane pulses per window (seconds)
        -- 2026-12-07: lasting nimbus per affix so players can spot the dangerous ones
        affix_nimbus = {
            Molten = 460,   -- Nimbus of the Molten Pyrilen
            Storm  = 448,   -- Nimbus of the Storm Lord (chain lightning)
        },
        npc_ember = 1200025,      -- Rift_Ember: invisible, untargetable (copy of the rift controller)
        vortex   = {
            every_pulses  = 3,    -- pulls once every 3rd pulse (~12s)
            min_distance  = 30,   -- only players farther than this get pulled, never the one in melee
            land_distance = 10,   -- pulled players land this far in front of the champion
        },
        warded   = {
            every_pulses = 5,     -- a new ward every 5th pulse (~20s), replacing any ward left
            absorb_pct   = 10,    -- each ward absorbs this percent of the champion's max HP
            off_from_tier = 0,    -- never rolled at this tier and up: 0 = Warded is off everywhere (user 2026-12-12; was 400)
        },
        summoner = {
            every_pulses = 5,     -- calls adds every 5th pulse (~20s)
            adds         = 2,     -- per call
            max_alive    = 4,     -- no new call while this many of its adds are still up
        },
        splitter = {
            at_pct = 50,          -- splits into two at this HP percent, sharing what is left
        },
        thorns   = {
            return_pct  = 10,     -- each melee hit on it deals this percent of the hit back to the attacker
            max_hp_pct  = 3,      -- capped per hit at this percent of the attacker's max HP
            spell       = 12720,  -- Thorns: only names the damage in chat
        },
        reflective = {
            chance      = 25,     -- percent of direct spell hits (not DoT ticks) it turns back on the caster
            max_hp_pct  = 15,     -- a reflected hit is capped at this percent of the caster's max HP
        },
        juggernaut = {
            hp_mult     = 1.25,   -- extra HP on top of the champion bonus
        },                        -- and immune to stun, snare, slow, mez, charm and fear
        blinker  = {
            every_pulses = 4,     -- teleports to the farthest player on its hate list every 4th pulse (~16s)
            min_distance = 30,    -- only if that player is farther than this
        },
        nullifier = {
            every_pulses = 4,     -- suppresses one beneficial buff on a random player on its hate list (~16s)
        },
        vampiric = {
            heal_pct    = 30,     -- heals itself for this percent of the damage it deals
            max_hp_pct  = 2,      -- capped per hit at this percent of its own max HP
        },
        phasing  = {
            every_pulses = 4,     -- fades every 4th pulse (~16s): a warning emote, then immune to damage
            warn_ms      = 2000,  -- time between the warning and the phase
            phase_ms     = 3000,  -- how long it is immune
        },
        enraged  = {
            at_pct       = 30,    -- enrages at this HP percent
            damage_mult  = 1.5,   -- min and max hit times this
            delay_mult   = 0.7,   -- attack delay times this (faster attacks)
        },
        storm    = {
            every_pulses = 3,     -- chain lightning every 3rd pulse (~12s)
            warn_ms      = 2500,  -- time between the warning emote and the strike
            damage_mult  = 2,     -- the first hit is this times its own max melee hit
            jumps        = 4,     -- extra players or pets it jumps to
            jump_range   = 40,
            falloff_pct  = 80,    -- each jump hits for this percent of the last
            spell        = 1045,  -- Chain Lightning: only names the damage in chat
        },
        per_tiers = 100,          -- one more affix every 100 tiers: 1-99 one, 100-199 two, 200-299 three
    },

    -- Extra HP over the top tiers (2026-12-10, too easy: tier 401-500 solo clears in 5 min, Guardian in 9 s).
    -- Multiplies the normal tier HP: 1.0 at from_tier, rising evenly to max_mult at to_tier and above.
    high_tier_hp = {
        trash    = { from_tier = 300, to_tier = 500, max_mult = 1.4 },  -- 1.8 -> 1.4 (increase halved 2026-12-12)
        guardian = { from_tier = 200, to_tier = 450, max_mult = 2.5 },  -- 8.0 -> 4.5 -> 2.5 (2026-12-12: less HP, more bite)
    },
    -- Extra damage (melee and spells) for high-tier Guardians, same ramp shape (2026-12-12)
    high_tier_dmg = {
        guardian = { from_tier = 200, to_tier = 450, max_mult = 1.3 },
    },

    -- Rift Guardian (boss)
    guardian = {
        enrage_ms       = 180000, -- 2 -> 3 min 2026-12-11 (fights now last about a minute)
        pulse_ms        = 8000,
        energy_wave_ms  = 12000,  -- mechanic 1's pulse (8 -> 12 s 2026-12-11)
        affix_count     = 3,      -- at most this many champion affixes (6 at tier 500 -> 2 on 12-11 -> 3 on 12-12)
        hate_wipe_every = 3,      -- the phase-shift mechanic wipes hate every Nth pulse
        affix_chance    = 50,     -- percent of Guardians that also roll a champion affix (no extra HP)
        affix_exclude   = { Splitter = true, Warded = true, Nullifier = true, Reflective = true },  -- a split Guardian would end the rift on the copy's death;
                                  -- Warded out 2026-12-11: with high-tier Guardian HP x8 its 10% ward (~10M) could not be broken
        -- mechanic 4, burns feed the boss: each discipline or activated AA buff fired by a player it is
        -- fighting gives it a damage stack; each stack fades on its own after stack_ms
        burn            = {
            scan_ms     = 2000,   -- how often the boss checks for new burns
            range       = 200,    -- players on its hate list within this range feed it
            stack_pct   = 8,      -- extra melee damage per stack, percent of its damage at the time
            max_stacks  = 5,      -- 10 -> 5 2026-12-11
            stack_ms    = 15000,  -- 30 -> 15 s 2026-12-11
        },
        spells          = {
            enrage      = 3761,   -- Blind Rage: self, +65% haste, +250 ATK, -600 AC
            energy_wave = 3473,   -- Catastrophe: magic PBAoE, 850 dmg
        },
    },

    -- Defender archetype: heals hurt allies and /shields them (the real shield ability: the ally takes
    -- shield_mitigation% less melee damage and the Defender takes the rest of that cut itself)
    defender = {
        heal_ms           = 8000,   -- how often it looks for an ally to heal while fighting
        heal_below        = 70,     -- allies (or itself) under this % HP get healed, the most hurt first
        heal_pct          = 15,     -- heal size, % of the target's max HP (so it scales with tier)
        heal_range        = 60,
        heal_spell        = 9,      -- Superior Healing: the cast bar and particles; stun or kill it to stop the heal
        heal_cast_ms      = 3000,
        shield_ms         = 20000,  -- how often it shields an ally
        shield_range      = 40,     -- shield starts within this range and breaks past it
        shield_duration   = 12000,
        shield_mitigation = 50,     -- % less melee damage the shielded ally takes
        shielder_mitigation = 50,   -- % of that redirected damage the Defender shrugs off
    },

    -- Event zones (by short name): season = the only dates (month-day, Central server clock, can wrap the
    -- new year) it can be picked for a new rift; reward_mult = shards and platinum multiplier for clears there;
    -- weight = how many times it counts in the random zone pick (default 1)
    zone_events = {
        vfyule = { season = { from = "12-01", to = "01-05" }, reward_mult = 3, weight = 10 },
    },
}
