-- ============================================================================
-- EXODUS SETTINGS (exodus_config.lua)
-- Deploy to: lua_modules/exodus_config.lua
--
-- Exodus: Escape from Karnor's Castle. A raid fights from Venril Sathir's chamber to the Dreadlands
-- entrance of a private Karnor copy (instance version 62) against a 40-minute clock (a drilled raid needs ~30), with Venril Sathir watching
-- from a vantage at every stage and descending on any section the raid is too slow to leave.
-- Every number and coordinate the event uses is here; edit, then #reload quest.
-- Coordinates are server x, y, z, heading (what #loc prints). The first set was taken from Karnor's own
-- spawn points in the database (so they are real floor positions); confirm in game and adjust.
-- ============================================================================

return {
    zone = { short_name = "karnor", zone_id = 102, version = 62 },
    instance_seconds = 2 * 3600,      -- instance life (covers staging, the run and reading results)
    hub = { zone_id = 459, x = 215.2, y = -76.6, z = -61.28, h = 292.75 },   -- The Void: where members land, beside the Herald of Events
    keeper_greet_radius = 40,   -- the Herald of Events (hub NPC) greets and pays a member with a pending claim inside this box
    gm_min_roster = 1,                -- exo gm mode (hub): a GM's test group of any size launches
    party_range = 150,                -- members farther than this from the hub NPC are left behind

    -- GM switch (data bucket exo_mode): unset or "gm" = GM only (status >= gm_status); "on" = everyone;
    -- "test" = GM only, plus the test rules below (roster minimum 1, GM commands, wider windows).
    gm_status = 100,
    min_roster = 6,                   -- raid content: the Raid Portal rule
    max_roster = 72,

    test = {
        min_roster = 1,
        tower_sync_seconds = 30,      -- (a wider partner window)
        solo_channels = true,         -- one character may hold both standards (each side fills on its own)
        lever_confirm_seconds = 60,   -- one character can break the ring and then draw the last pike
        exit_hold_seconds = 5,
        solo_rescue = true,           -- the last living member is still rescued, so one character can test the death hook
        -- Test runs are shortened: fight focus, standard hold and winch segment times, wave intervals, the stage
        -- budgets and Venril's schedule are all x time_scale, so an automated solo run takes ~8 minutes.
        -- exo gm scale <x> (before the seal) changes it for one run (1.0 = the real length, for a raid test).
        -- The test clock is run_seconds x time_scale, at least min_run_seconds.
        time_scale = 0.25,
        min_run_seconds = 15 * 60,
        min_rescues = 2,              -- test mode never has fewer rescues than this
        -- Venril's schedule x venril_slack in test mode only (a solo character's sustained dps is 1.4-1.6x below
        -- its sample, so solo fights run long); exo gm venril slack <x> before the seal, exo gm venril off|on
        venril_slack = 2.0,
    },

    -- Difficulty dial (1.0 = as designed). Multiplies every guaranteed damage share (melee bands, writs, burns,
    -- brand, shockwave, judgment shares, Venril's Dominion; NOT the lone judgment's 100 percent and never past
    -- damage.ceiling), divides Venril's due times (higher = harder: at 1.2 every section is due at 1/1.2 = 83
    -- percent of its time, i.e. he comes sooner) and multiplies reinforcement waves.
    difficulty_dial = 1.0,

    -- ------------------------------------------------------------------ clock
    -- A drilled raid's clean Normal clear takes ~30 minutes: 75 percent of the 40-minute clock.
    -- stage_budgets: the clean pace of each stage in seconds (sum 1800). They are shown in status ("this stage
    -- done by") and drive Venril's schedule (venril.sections). Test mode: x test.time_scale.
    run_seconds = 40 * 60,            -- hard deadline, from touching the seal; never paused
    warn_at = { 300, 120, 60 },       -- seconds left: on-screen notice and chat
    -- (captains: Veyr 120 + the chamber wave 135 + Orra 120 = 375 s of fighting; the lab's drilled raids took
    -- ~408 s there and ~120 at the lock)
    stage_budgets = { captains = 420, lock = 120, towers = 360, winch = 420, gate = 420, exit = 60 },

    -- ------------------------------------------------------------------ npc_types (range 1210200-1210299)
    npc = {
        hub        = 1210100,   -- The Void: the Herald of Events (Seb siege's npc; VF has no separate Exodus NPC, 1210200 unused)
        controller = 1210201,   -- invisible, ticks the run (spawn2 at karnor version 62)
        seal       = 1210202,   -- prop: touching it starts the clock
        post       = 1210203,   -- prop: oath posts I, II, III
        standard   = 1210204,   -- prop: tower standards
        winch      = 1210205,   -- prop: the_Gate_Pikes (a spear rack; the internal kind is "winch")
        lever      = 1210206,   -- prop: the_Warding_Ring (red spiked ring; the internal kind is "lever")
        way_out    = 1210207,   -- prop: the_Way_Out: the exit portal, spawned when Thane falls
        veyr       = 1210210,   -- Captain Veyr (measures the raid)
        orra       = 1210211,   -- Captain Orra
        sentry     = 1210212,   -- Ashen Sentry
        vor        = 1210213,   -- Jailer Vor
        cantor     = 1210214,   -- Ash Cantor
        herald     = 1210215,   -- Signal Herald (runner)
        patrol     = 1210216,   -- Hollow Patrol (alarm 25)
        iven       = 1210217,   -- Huntmaster Iven (alarm 50)
        oathguard  = 1210218,   -- Oathguard (alarm 75)
        hound      = 1210219,   -- Wake Hound (Venril's wave)
        thane      = 1210220,   -- Marshal Thane
        venril     = 1210221,   -- Venril Sathir: watches, then hunts sections (cannot be damaged, tanked or controlled)
    },

    -- ------------------------------------------------------------------ enemies
    -- focus = seconds of the whole raid's measured damage (HP = D x focus).
    -- class = which melee band of damage.melee applies (trash / elite / thane); melee = false: never attacks.
    -- Waves (sentries tagged by wave) override focus per spawn: see waves. Test mode: every focus x time_scale.
    mobs = {
        veyr      = { focus = 120, delay = 30, class = "elite", hard_cc_immune = true },   -- after the 20 s sample
        orra      = { focus = 120, delay = 30, class = "elite", hard_cc_immune = true },
        sentry    = { focus = 12, delay = 30, class = "trash" },
        vor       = { focus = 150, delay = 32, class = "elite" },
        cantor    = { focus = 12, delay = 34, class = "trash" },
        herald    = { focus = 6,  delay = 30, class = "trash", melee = false },   -- a runner: never attacks
        patrol    = { focus = 30, delay = 30, class = "trash" },    -- alarm reactions: x3 for the 30-minute run
        iven      = { focus = 90, delay = 32, class = "elite" },
        oathguard = { focus = 36, delay = 30, class = "trash" },
        hound     = { focus = 12, delay = 30, class = "trash" },
        thane     = { focus = 360, delay = 32, class = "thane", hard_cc_immune = true },
    },
    -- Sentry waves sized to the raid. count = ceil(living / per_living), 1..max; each sentry gets
    -- max(min_focus, focus_total / count) seconds of focus, so a wave costs about focus_total seconds of the
    -- raid's damage at any size (more bodies for a bigger raid, not a longer fight). From one of the two add
    -- pads of the raid's section (add_pads), picked per wave.
    waves = {
        chamber = { focus_total = 135, per_living = 3, max = 12, min_focus = 6 },              -- after Veyr, before Orra
        lock    = { every = 30, focus_total = 18, per_living = 9, max = 4, min_focus = 4, cap = 4 },   -- until the oath is answered
        towers  = { every = 45, focus_total = 18, per_living = 9, max = 4, min_focus = 4, cap = 4 },   -- until the standards burn
        -- (jams: no segment can start while a winch wave is up, so each wave adds its kill time to the stage)
        winch   = { every_segments = 2, focus_total = 40, per_living = 9, max = 4, min_focus = 4, jams = true, cap = 4 },
        -- cap (without it a raid test had ~20 tower sentries alive by the winch): at most cap of a
        -- repeating wave's sentries alive; a wave due while cap are alive waits (retried each tick; a partial
        -- wave fills up to cap). clear_on_bank: a stage's leftover wave sentries depop when its checkpoint banks
        -- (logged wave_cleared). nil / false: off.
        clear_on_bank = true,
        -- Tower and winch waves are sized for the members free to fight them (living - 2 holders, - 1 turner);
        -- with nobody free no tower wave comes while a standard is held. Each add starts with lure_hate on the
        -- nearest member who is not holding or turning.
        lure_hate = 1000,
    },

    -- Adds come to the raid (otherwise a herald's reinforcements spawned at a section B pad while the raid
    -- fought Vor, stood there, and the raid had to walk back into B to kill them, which made B overdue). approach: where a herald's reinforcements and the alarm's patrol / Iven spawn, per
    -- current stage (the way into that stage's working area); a stage without one: a pad of the raid's section.
    -- Every add of bring_kinds starts with all living members on its hate list, the nearest on top. wait_kinds:
    -- placed stage elites that get no hate at spawn and wait on their spot until a member engages them. One that has
    -- had no living member within reach for bring_seconds (x time scale), and took no member damage in
    -- ground.hit_seconds, is moved to bring_dist from the nearest living member, on the side it came from, with
    -- its hate kept (re-aggroed if the engine dropped it); logged add_brought. (Wave sentries, patrols, hounds,
    -- Iven, the Oathguard; never Veyr, Orra, Vor, Thane, cantors, heralds, props.)
    -- report_flush_seconds: the run log is written to its bucket this often while a run is live;
    -- blocked_log_seconds: winch_blocked / towers_blocked lines at most this often while blocked
    report_flush_seconds = 30,
    blocked_log_seconds = 20,

    adds = {
        approach = {
            captains = { -675, -72, 12.6, 384 },   -- Orra's spot (the chamber)
            lock     = { -675, -72, 12.6, 384 },
            towers   = { -315, -21, 3.8, 256 },    -- add pad C2, the way in to the standards and Vor
            winch    = { -108, 42, 6.9, 128 },     -- add pad D1 (north cantor pad)
            gate     = { 179, 41, 3.8, 384 },      -- the Oathguard's spot
            exit     = { 179, 41, 3.8, 384 },
        },
        bring_kinds = { sentry = true, patrol = true, hound = true, iven = true, oathguard = true },
        reach = 40, bring_seconds = 12, bring_dist = 15,
        wait_kinds = { vor = true, thane = true },
    },

    -- Guaranteed damage. Players here carry huge runes, resists and heals, so the engine's own numbers are
    -- swallowed: every hit an event mob lands on a member is replaced in the player's damage event by a roll
    -- within its band x the VICTIM's own max HP (x heroic.hit_mult on Heroic). A hit the engine avoided
    -- (miss, dodge, parry, block, riposte, invulnerable) never reaches that event and stays avoided.
    -- All numbers are percent of the victim's max HP; bands are { min, max } (rolled to 0.01).
    damage = {
        melee = { trash = { 4, 7 }, elite = { 8, 12 }, thane = { 10, 15 } },
        spell = { 15, 20 },     -- the writs (spell specials)
        spell_max = 25,         -- nothing from a spell special above this (judgment has its own total, below)
        ceiling = 60,           -- no single event hit takes more than this (judgment share included). With the
                                -- heroic factor it stays below 100: a member at full HP never dies to one hit.
        -- The NPC's own min/max hit stats (what pets and other non-members take) come from the same melee band
        -- x H, the raid's median max HP, so the engine produces ordinary hits at all.
    },
    heroic = { hit_mult = 1.15, pay_mult = 1.5 },   -- hit_mult: every event damage number (may pass the caps by it)

    -- Scripted specials (all percent of the victim's own max HP; every second counts from the mob's engagement).
    -- spell_id: the id the hit carries (the client's damage message; the engine applies none of that spell's
    -- effects through Damage()); fx: the particle effect (spells_new.spellanim of that spell) shown on landing;
    -- buff spells are applied for real (ApplySpellBuff) and faded by the script.
    specials = {
        -- 1. Orra: a writ on her top-hate member, then a burn (script-ticked, refreshed, never stacked)
        --    Below half_at percent HP her writ strikes half_targets members (her top hate and random others).
        cinder_writ = { npc = "orra", first = 6, every = 10, warn = 2, target = "top_hate",
                        half_at = 50, half_targets = 2,
                        spell_id = 334, fx = 276,                    -- Shock of Flame
                        burn = { pct = 4, every = 3, seconds = 12 } },
        -- 2. Ash Cantor: heals every living event fighter within range by a share of ITS max HP (first = 4: a
        --    cantor has focus 12, so a raid that kills it at once would otherwise never see a chant)
        --    An unanswered chant (the cantor alive and neither stunned nor mezzed when it is due) heals 25 percent.
        mending_chant = { npc = "cantor", first = 4, every = 8, range = 60, heal_pct = 25,
                          spell_id = 7, fx = 223 },                  -- Hymn of Restoration (cast bar + glow only)
        -- 3. Ash Cantor: a writ on a member who is not channelling a standard or turning the winch, plus a snare
        frost_writ = { npc = "cantor", first = 3, every = 8, warn = 2, target = "non_operator",
                       spell_id = 656, fx = 179,                     -- Shock of Ice
                       -- 22717 "Beritoza's Pollen Doom Effect Slow": SE_MovementSpeed -40 only, resist type
                       -- none (never resisted). Applied for 2 buff ticks, faded by the script after `seconds`.
                       snare = { spell_id = 22717, ticks = 2, seconds = 8 } },
        -- 4. Jailer Vor's Turncoat's Brand: for `seconds` each branded member is a hazard to stand near. A real
        --    charm of a player is impossible on this server (SE_Charm does nothing to a client,
        --    zone/spell_effects.cpp:811-923, and Lua has no AI_Start for clients), so it is scripted as an aura:
        --    every lash.every seconds (the first tick lash.every after the brand lands: time to move) EVERY
        --    living, unbranded member within lash.radius of a branded member takes lash.pct of their OWN max HP
        --    (a hit from Vor: same death and rescue path, ceiling and Heroic multiplier as every special); near
        --    two branded members, a hit from each. The branded member keeps their own controls.
        --    Count: 1 per per_members living members, rounded up, 1..max, never all of the living (min_living 2:
        --    alone, it is skipped). Not Vor's top-hate member if enough others.
        charm = { npc = "vor", first = 10, every = 30, warn = 2, seconds = 15, per_members = 12, max = 6,
                  min_living = 2, spell_id = 300, fx = 236,          -- Charm (cast bar + particles only)
                  -- tick_cap_pct: one victim takes at most this percent of max HP per lash tick from all
                  -- brands together (Heroic's own cap; the share's Heroic multiplier is inside it)
                  lash = { pct = 10, every = 3, radius = 20, tick_cap_pct = { normal = 35, heroic = 50 } } },
        -- 5. Huntmaster Iven: on spawn and every 20 s a mark that bleeds until he dies
        hunters_mark = { npc = "iven", first = 0, every = 20, target = "random_unmarked", max_marked = 3,
                         spell_id = 19247, fx = 351,                 -- Bleed
                         -- (one mark bleeds at most max_total_pct of max HP in all, and only while Iven is in the
                         -- fight within range: uncapped, one mark bled a solo for 85 percent)
                         bleed = { pct = 5, every = 3, max_total_pct = 40, range = 250 } },
        -- 6. Wake Hound: fixed on one member; hits on that member are worth bonus_pct more
        fixate = { npc = "hound", bonus_pct = 50 },
        -- 7. Marshal Thane: the marked member and every living member within radius of them share pct: each takes
        --    max(pct / N, min_share) of their OWN max HP. ALONE (nobody else within radius) the marked member takes
        --    alone_pct (100: the one deliberate one-shot, past the ceiling and the dial; Heroic still x hit_mult),
        --    told by a personal marquee "Stand with your friends!" and a raid line at the warning. (A single living
        --    member, e.g. a solo test run, takes the ordinary pct.)
        --    The first mark of each Thane goes to a random living member (first_target), later marks to his top hate.
        judgment = { npc = "thane", first = 12, every = 18, warn = 3, target = "top_hate", first_target = "random",
                     pct = 40, min_share = 6, alone_pct = 100, radius = 15,
                     spell_id = 2508, fx = 206 },                    -- Judgment
        -- 8. Marshal Thane: pct to every living member within radius of him, and a push (Mob::DoKnockback).
        --    Phase 2 and 3 only (below below_pct of his HP: 100-66 melee + judgment; 66-33 + shockwave + his call;
        --    33-0 + last stand).
        shockwave = { npc = "thane", first = 25, every = 25, warn = 2, pct = 12, radius = 20, below_pct = 66,
                      push_back = 15, push_up = 4,
                      spell_id = 471, fx = 202 },                    -- Thunderclap
        -- 9. Marshal Thane: below at_pct HP his attack delay drops by delay_cut percent (once; kept on a resume)
        last_stand = { npc = "thane", at_pct = 33, delay_cut = 30, fx = 75 },
        -- Marshal Thane's enrage: `at` seconds after he is first engaged (1.5 x his 360 s design fight) his melee band
        -- is multiplied by melee_mult and his shockwave comes every shockwave_every_mult x as often. Announced; the
        -- engage time and the enrage are kept across a resume (R.director.thane).
        enrage = { npc = "thane", at = 540, melee_mult = 2, shockwave_every_mult = 0.5, fx = 75 },
        iron_call   = { npcs = { "vor", "iven" }, at = 12, rally = 5 },   -- calls one sentry unless stunned in the rally
        thane_call  = { at_pct = 66, count = 2 },                         -- Thane calls sentries as phase 2 opens
        veyr_call   = { at_pct = 50, count = 2 },                         -- Veyr (after the sample) calls two sentries
    },

    -- ------------------------------------------------------------------ scaling (Captain Veyr's sample)
    sample = {
        seconds = 20, bins = 4,       -- four 5 s bins, the middle two are averaged
        -- Veyr's HP while he is being measured (HP is 64-bit on this server). He is also healed to full every
        -- second of the window, so the sample can never kill him; afterwards his HP becomes D x his focus
        -- (mobs.veyr.focus, 120 s; x the time scale).
        veyr_sample_hp = 1000000000000000,
        clamp_low = 75, clamp_high = 125,   -- percent of the reference DPS for the raid size
        -- Reference DPS per character by raid size bracket, from clean pilot runs. nil = no reference yet:
        -- the sample is used unclamped and the run is marked "calibration" (pays only when exo_mode is test).
        reference_dps_per_char = { ["6-11"] = nil, ["12-23"] = nil, ["24+"] = nil },
        floor_dps = 1000,             -- a sample below this per character is invalid (the run is void)
        -- The sample is a measurement, not a fight: a guaranteed hit on a member while it runs leaves them at
        -- least min_hp_pct of their max HP (so nobody is rescued and nothing voids it)
        min_hp_pct = 10,
        -- Nobody on Veyr's hate list after the window opened: void only after this many seconds in a row
        -- (a missing Veyr still voids at once)
        grace_seconds = 6,
        -- A sample (D_raw) under min_share percent of the raid's rate in the first check_seconds after the lock is
        -- logged as sandbag_suspected (no penalty: the catch-up and ratchet correct D within seconds)
        min_share = 25, check_seconds = 5,
    },
    -- The measure is self-correcting (exodus_scale "the ratchet and catch-up"): every elite fight after the lock and
    -- the summed trash waves measure the raid's dps (damage dealt / seconds engaged); D = max(D, measured x share)
    -- after each fight of at least min_seconds. D goes down only by the downward correction (correction, below),
    -- never under correction.floor_of_peak x the highest D, and pay keeps the highest D. Holding back during the
    -- sample gains nothing.
    -- Trash counts at trash_share: per second only its most-hit mob counts, but short fights are where openers
    -- and burst cooldowns land (the lab's burst profiles measured trash 1.6x their sustained elite dps).
    -- per_living: D is kept per member living at the lock; each spawn uses D x living now / living at the lock,
    -- and a measure is taken per member living during the fight (a raid that loses a third would otherwise face
    -- HP sized for the whole raid: the lab's 36 that lost 12 at the towers fell to Venril).
    -- (min_seconds, x time_scale, is for the trash pool only: an elite's fight counts however short)
    -- window_seconds / window_pct: after a fight in which a floor or catch-up fired, the ratchet measures the best
    -- max(window_seconds, window_pct of the scaled focus) seconds (live: the cumulative rate over a sandbagged
    -- Veyr's engaged seconds gave 46 percent of the real dps); only when the fight's own rate was missize_mult x
    -- its design rate or more (an honest opener runs 3x D for a few seconds and stays cumulative)
    -- max_step / evidence_seconds: one ratchet raises D at most max_step x, unless the per-second evidence
    -- carries it further: the sustained rate (below), only with at least evidence_seconds engaged seconds of it
    -- (one giant hit or one burst second is a bounded step). clip_k: every per-second series is held at its
    -- clip_k-th highest second (2: one giant second is not a rate, but an uneven fighter's real big seconds
    -- count); the mis-sized (peak) path also reads the raid's offered damage held the same way. Credited damage is only HP really taken off, from active
    -- members and their pets; a GM kill never ratchets.
    -- window_seconds: the SUSTAINED rate (best average over max(window_seconds, window_pct of
    -- the scaled focus) engaged seconds; shorter fights: dealt / engaged) is the peak path, the support that may
    -- carry one ratchet past max_step, and the floor's raise rate. confirm_mult: an elite that died within this x its design (engaged) confirms the D it was spawned
    -- at; the correction's floor is floor_of_peak x the highest confirmed D (or the sample's), and pay follows
    -- confirmed D (exodus_scale.pay_d)
    ratchet = { share = 0.9, trash_share = 0.6, min_seconds = 15, per_living = true, window_seconds = 10, window_pct = 25,
                missize_mult = 3, skip_seconds = 8, peak_share = 1.0, max_step = 2, evidence_seconds = 5,
                confirm_mult = 1.25, clip_k = 2 },
    -- (peak_share: the peak path stands in for a sandbagged sample, which carries no share; 0.9 put a sandbagger
    -- at 0.82x the honest D in the mock lab, 0.67x live)   -- skip_seconds: a fight's opener, left out as the sample's first bin is
    -- Catch-up and floor (an elite dying too fast), on cumulative evidence only (exodus_scale.lua): from
    -- max(start_pct of its scaled focus, min_seconds) into a fight, at most once per `every` s: if its own damage per
    -- engaged second (over at least min_engaged s) projects a death before fast_pct of focus, HP rises so it lasts
    -- to target_pct at min(that rate, its design rate); at most max_mult x its spawn HP; never below max_hp_pct of
    -- its HP or past fast_pct of its focus (too late to matter). The floor: before
    -- min_fight_pct of focus, a hit that would kill it (or leave it under floor_pct of max HP) first adds its
    -- average rate x the seconds to that point. (Live honest openers run 3x D for ~8 s; a sandbagged sample 55x.)
    catchup = { start_pct = 20, min_seconds = 5, min_active = 5, every = 5, fast_pct = 75, target_pct = 90,
                max_mult = 200, min_fight_pct = 50, floor_pct = 3, min_engaged = 3, max_hp_pct = 35, raise_cap = 4,
                opener_pct = 15, clip_k = 2, slow_pct = 125 },
    -- (clip_k: the projection's seconds after the opener are each held at the clip_k-th highest of them; holding
    -- them at the evidence_seconds-th highest read an uneven solo who held back for the sample at about 40
    -- percent of his real rate, and Orra died in about 0.6x her design time)
    -- (the early projection: from start_pct of its focus on its clock and min_active active seconds, every
    -- `every` s, while above max_hp_pct of its HP: if clock + HP / its sustained rate (own damage per active second
    -- after the opener (ratchet.skip_seconds, at most opener_pct of its focus) and min_active seconds past it, x the
    -- share of its clock it is fought) < fast_pct of its focus, HP rises to land at
    -- target_pct at that rate. It has no "not under 50 percent HP" or "not past 60 percent of focus" guard: such
    -- guards blocked it exactly when needed, and Orra died at 0.58-0.67x design.)
    -- (raise_cap: one floor or catch-up never sets max HP above raise_cap x the current max; every raise is
    -- sized as damage already dealt + the HP it should have left, never the current max multiplied)
    -- Engaged time (every fight measure: design ratio, floor, catch-up, ratchet, correction): from an
    -- elite's first active second (the raid dealt it active_rate_pct of its design rate), minus every whole quiet
    -- gap of gap_seconds or more (a bursty raid's pauses between hits are fighting; a real stop is not).
    -- Downward correction (exodus_scale.correct_down), at an elite's death: its engaged time ran over slow_mult x
    -- its design seconds, nothing raised it, and its damage per engaged second (per member standing) is under D
    -- -> D = max(that rate, floor_of_peak x the highest CONFIRMED D, or the
    -- sample's D). Pay: exodus_scale.pay_d (confirmed, sample, or the untested D in force).
    -- Elites kept on their floor (exo.keep_grounded, on first engage and every tick): its floor (the
    -- engine's ground query, FindGroundZ; no answer, nothing done) more than max_dz off its spawn floor and off
    -- the floor of every living member within `near` -> back on its spawn point; at most once per `cooldown` s;
    -- nothing (no reground, unstick or leash) while any member's damage reached it in the last hit_seconds; the
    -- leash never lowers a member within `melee`
    -- leash: a second reground within leash_seconds of the last one means it climbs back after someone
    -- it cannot reach: every member on its hate list whose floor is off its spawn floor by more than max_dz drops
    -- to 1 hate, and with nobody on its floor its hate list is wiped (it re-aggros on whoever is down there)
    -- stuck_seconds / stuck_dz: an elite holding a member as its target that long without taking any
    -- member's damage, its floor more than stuck_dz off that member's, goes onto the member (if on its spawn floor)
    -- or back on its spawn point, then the leash (`unstuck`)
    ground = { max_dz = 6, cooldown = 10, near = 60, melee = 25, hit_seconds = 3, leash_seconds = 30,
               stuck_seconds = 12, stuck_dz = 3,
               -- engine_adjust: the server's Map:FindBestZHeightAdjust rule (1), taken off each ray's start
               -- (every ray starts at the asker's own z)
               engine_adjust = 1,
               -- home_radius: an elite within this of its spawn point is never moved; max_plausible: a
               -- floor answer further than this from the asker's z is invalid (nothing done, ground_invalid)
               home_radius = 10, max_plausible = 25,
               -- perch_dz / perch_seconds: any fighter whose floor is more than perch_dz above the floor of the
               -- nearest member on its hate list within `near`, nobody of its hate on its own floor, for
               -- perch_seconds, goes onto that member's floor (exo.unperch, logged regrounded why=perched);
               -- damage taken does not hold it up there. return_seconds: a placed fighter (not of
               -- adds.bring_kinds) whose hate list is empty, off its spawn point by more than home_radius that
               -- long, is put back on it (returned_home). Member damage counts as "fought" (hit_seconds) only
               -- from a hitter within `melee` of it across the ground.
               perch_dz = 4, perch_seconds = 3, return_seconds = 6,
               -- tether (exo.tether, live 12-16: Vor in the basement under his yard, then on the upper walk): an
               -- elite of `kinds` whose floor is more than dz off its spawn floor (either way), or farther than its
               -- radius (0: no range limit) from its spot, for `seconds`, goes back on its spot (logged tethered).
               -- Vor's yard is small (48); Thane's gate court 60; Veyr and Orra fight anywhere in their chamber
               -- (Orra comes 100 units to the raid at Veyr's spot) and Iven goes to the raid: floor only.
               tether = { dz = 5, seconds = 3, kinds = { vor = 48, thane = 60, veyr = 0, orra = 0, iven = 0 } } },
    -- reset_quiet / reset_dealt_pct: an elite's fight clock (active time, see scale.fight_second) goes back to zero
    -- after reset_quiet seconds without an active second if under reset_dealt_pct of its max HP was dealt.
    correction = { slow_mult = 1.25, gap_seconds = 3, active_rate_pct = 10, floor_of_peak = 0.75,
                   reset_quiet = 10, reset_dealt_pct = 5 },
    size_brackets = { { name = "6-11", max = 11 }, { name = "12-23", max = 23 }, { name = "24+", max = 72 } },

    -- ------------------------------------------------------------------ the route (x, y, z, heading)
    spots = {
        arrive    = { -739, -111, 12.6, 0 },     -- Venril's chamber
        seal      = { -745, -100, 12.6, 0 },
        veyr      = { -778, -91, 11.6, 128 },
        orra      = { -675, -72, 12.6, 384 },
        posts     = { { -778, -68, 11.6, 128 }, { -768, -112, 12.6, 511 }, { -754, -70, 12.6, 278 } },   -- I, II, III
        lock_door = 26,               -- door id: stays shut until the oath is answered
        standards = { west = { -256, 73, 3.8, 384 }, east = { -255, -19, 3.8, 256 } },
        tower_sentries = { { -305, 75, 3.8, 128 }, { -315, -21, 3.8, 256 } },
        vor       = { -238, 20, 3.8, 128 },
        winch     = { -108, 20, 6.9, 128 },
        winch_rear = { -238, 12, 3.8, 128 },      -- rear sentries come from here
        cantor_pads = { { -107, 1, 6.9, 128 }, { -108, 42, 6.9, 128 } },
        lever     = { 20, 20, 3.8, 384 },
        far_sentry = { 19, -15, 3.8, 384 },
        thane     = { 180, 20, 3.8, 384 },
        oathguard = { 179, 41, 3.8, 384 },
        exit      = { 302, 18, 6.0, 384 },
        -- Runner lanes: { from, to }. One of the two is picked per run for each runner.
        herald_lanes = {
            { { { -436, 35, 3.8, 128 },  { -351, 126, 3.8, 128 } }, { { -433, -61, 3.8, 128 }, { -330, -92, 3.8, 128 } } },   -- after the lock
            { { { -107, 1, 6.9, 384 },   { -238, 28, 3.8, 384 } },  { { -108, 42, 6.9, 384 },  { -238, 12, 3.8, 384 } } },    -- at the winch
            { { { 19, -15, 3.8, 128 },   { 164, 2, 3.8, 128 } },   { { 21, 58, 3.8, 128 },    { 179, 41, 3.8, 128 } } },     -- before Thane
        },
        patrol_pads = { { -514, -22, 3.8, 128 }, { -436, 35, 3.8, 128 }, { -238, 28, 3.8, 128 }, { -108, 42, 6.9, 128 } },
    },
    -- exo gm visit: the GM stands `distance` from a prop, stepped back along the line toward `toward` (the stage's
    -- working spot or rally pad; open floor), facing it. work[stage]: where the raid works in that stage (exo gm
    -- visit venril [stage] stands there facing his vantage).
    -- from[prop]: an explicit, known-open viewing spot { x, y, z } used instead of the stepped-back
    -- one (the step-back put the GM inside walls at the lock door and against a wall at the west standard).
    -- Keys: seal post1 post2 post3 west east pikes ring door exit (pikes = the winch prop, ring = the lever).
    -- (the old step-back maths remains for a prop with no entry)
    visit = {
        distance = 18,
        -- (probed open floor, 2026-12-15. exit: the_Way_Out spawns at spots.exit 302, 18, 6.0; viewed from
        -- 272, 18, 30 west on the bridge line, the side the raid comes from: at 20 the ring filled the view)
        from = {
            seal  = { -725.7, -105.2, 12.6 },
            post1 = { -763.9, -82.1, 11.6 },
            post2 = { -750.7, -102.0, 12.6 },
            post3 = { -748.8, -89.3, 12.6 },
            door  = { -600.2, -48.3, 12.6 },
            west  = { -271.9, 60.8, 3.8 },
            east  = { -273.5, -11.3, 3.8 },
            pikes = { -128.0, 20.0, 5.3 },
            ring  = { 0.0, 20.0, 3.8 },
            exit  = { 272.0, 18.0, 6.0 },
        },
        -- aim[prop]: the point faced instead of the prop's own spot (the door's position is its hinge; the leaf's
        -- centre is 7 units east)
        aim = { door = { -592.5, -29.8, 14.0 } },
        -- lift: added on top of a visit's z. z is the zone map's floor (FindGroundZ) + the player's standing
        -- offset, the configured z only without a map. (A constant lift of 4 left the GM floating at 17.8 at the
        -- door: the client does not settle after a move.)
        lift = 0,
        -- ray_above: the floor is asked from the spot's z + this (+ 10 met the door's frame); max_off: a standing z further than this from the spot's z is not used (the configured z)
        ray_above = 3, max_off = 4,
        toward = {
            seal = { -739, -111, 12.6 }, posts = { -748, -100, 12.6 }, door = { -739, -111, 12.6 },
            standards = { -238, 20, 3.8 }, winch = { -238, 20, 3.8 }, lever = { -108, 20, 6.9 },
            exit = { 180, 20, 3.8 },
        },
        work = {
            staging = { -739, -111, 12.6 }, captains = { -739, -111, 12.6 }, lock = { -748, -100, 12.6 },
            towers = { -250, 27, 3.8 }, winch = { -108, 20, 6.9 }, gate = { 150, 20, 3.8 }, exit = { 302, 18, 6.0 },
        },
    },

    -- Rally pads (rescues and returns land here). The last one unlocked is used.
    rally = {
        { after = "start",  spot = { -739, -111, 12.6, 0 } },
        { after = "lock",   spot = { -514, -22, 3.8, 128 } },
        -- (live 12-16: after the towers the pad was Vor's yard, section C, behind the winch's D: a rescued
        -- member landed a straggler; every pad lies in a working section of the stage it serves)
        { after = "towers", spot = { -108, 20, 6.9, 128 } },
        { after = "winch",  spot = { 20, 20, 3.8, 128 } },
    },
    -- Route sections for Venril's hunt, from the chamber to the gate. A character is in the last section
    -- whose min_x they have passed (the route runs west to east, x rising).
    sections = {
        { name = "A", min_x = -9999, pad = { -739, -111, 12.6, 128 } },
        { name = "B", min_x = -560,  pad = { -514, -22, 3.8, 128 } },
        { name = "C", min_x = -330,  pad = { -238, 20, 3.8, 128 } },
        { name = "D", min_x = -150,  pad = { -108, 20, 6.9, 128 } },
    },

    -- ------------------------------------------------------------------ objectives
    interact_range = 25,              -- a character must be this close to a prop to use it (and within 10 z)
    interact_z = 10,
    lock = {
        wrong_alarm = 25, lockout_seconds = 10,
        hint_seconds = 30,            -- a free hint is offered this long after the lock opens for answers
        guided_seconds = 75,          -- then an explicit guided answer (caps the rating at Silver)
    },
    -- Each standard must be HELD: a member channels it (exo channel west / east) and its fill rises one second
    -- per second while BOTH standards are being channelled (the partner's channel may lapse for up to
    -- sync_seconds); a hit or a step breaks a channel (the fill is kept); an unattended standard loses
    -- decay_per_second. Both full (hold_seconds each) and Jailer Vor dead (need_vor) = the stage is done.
    towers = {
        hold_seconds = 90,
        sync_seconds = 5,
        decay_per_second = 0.2,
        need_vor = true,
    },
    winch = {
        segments = 12, segment_seconds = 10,
        spawn_at = { [0] = "sentry" },   -- seconds of winch progress (more come as waves.winch every 2 segments)
        -- Ash Cantors: count = 1 + floor(starting roster / per_chars), at most max; they come at
        -- max(min_at, at - earlier_per_12 x floor(roster / 12)) seconds of winch progress (6: 1 at 40 s; 12: 1 at
        -- 30 s; 18: 2 at 30 s; 24: 2 at 20 s; 36: 3 at 10 s). The first takes the run's picked pad, the next the other.
        cantors = { at = 40, earlier_per_12 = 10, min_at = 10, per_chars = 18, max = 3 },
        far_at = 120,                 -- (fully wound) the far sentry and the lever activate
        lever_confirm_seconds = 10,
    },
    -- An escaped herald adds `alarm` and brings a reinforcement wave: floor(living / per_living x dial) Hollow
    -- Patrols, min..max, at one of the two add pads of the raid's section
    herald = { seconds = 20, alarm = 25, reinforce = { per_living = 6, min = 1, max = 6 } },
    bell = { beats = 3, seconds = 30, alarm = 25 },   -- Heroic only
    -- Exit: Thane's death opens the_Way_Out at spots.exit for open_seconds (x time_scale in test runs,
    -- never past the run's deadline). A member alive and active beside it (radius, z) hails it or says exo leave:
    -- escaped, and sent to the hub. The run settles (success) once nobody living and active is left in the
    -- castle (linkdead members are waited for until it closes), or when it closes: whoever has not left is left
    -- behind (their escape ends; banked marks kept), and with nobody out the run fails ("time ran out").
    -- proximity_counts = true adds the proximity rule: everyone active or linkdead alive in the circle for
    -- hold_seconds finishes the run (the Way Out still works).
    -- (open_seconds: at 60 the skill lab's learning raids, which regroup 60 s after each stage, reached the Way
    -- Out after it had closed: 0/30 per row)
    exit = { radius = 35, z = 8, hold_seconds = 5, open_seconds = 120, proximity_counts = false },

    -- ------------------------------------------------------------------ pressure
    alarm = { patrol_at = 25, elite_at = 50, guard_at = 75, venril_at = 100, max = 100 },
    -- Add waves (alarm patrols and Iven, reinforcements, hounds) come from one of two pads of a section, picked
    -- at random per wave. All are existing verified spots.
    add_pads = {
        A = { { -739, -111, 12.6, 128 }, { -675, -72, 12.6, 384 } },   -- the chamber; Orra's spot
        B = { { -514, -22, 3.8, 128 },   { -436, 35, 3.8, 128 } },     -- patrol pads 1 and 2
        C = { { -238, 28, 3.8, 128 },    { -315, -21, 3.8, 256 } },    -- patrol pad 3; south tower sentry
        D = { { -108, 42, 6.9, 128 },    { 19, -15, 3.8, 384 } },      -- patrol pad 4; far sentry
    },

    -- Venril Sathir (npc venril). Always visible: at the seal he stands in his chamber; at each stage he watches
    -- from watch[stage], facing the raid, taunting at taunt_at percent of the current section's time; he cannot be
    -- damaged, tanked or controlled. enter[S] = seconds after the seal by which the raid must have LEFT section S
    -- (cumulative). When the raid's section is due (or stragglers behind the raid are within one section of
    -- him) he warns zone-wide warn_seconds ahead, then descends on that section's pad (relocated with GMMove: no
    -- pathing to fail) and hunts it: Venril's Dominion every dominion.every seconds hits every living member in
    -- that section for its ramped share of their own max HP (guaranteed, spell class: dominion.pct 25, +ramp_pct
    -- 15 per consecutive tick, at most max_pct; 25 + 40 + 55: three ticks kill from full HP), plus one hound wave
    -- per section. When the section empties he follows the raid: back to watching if
    -- its section is not yet due, else he descends there too. He never goes back to a section behind one he hunted.
    -- The schedule comes from stage_budgets: section S is due at (the budgets through sections[S].through
    -- + plus) x slack (A: captains + lock = 540 -> 702; B: + 60 to cross the corridor -> 780; C: + towers =
    -- 900 -> 1080; D: everything = 1800 -> 2016). enter = { A = .., ... } overrides it (seconds).
    -- Per run: every time is jittered by +-jitter_pct (seeded, shown by exo gm state), Heroic is
    -- heroic_earlier_pct earlier, then divided by difficulty_dial and x the time scale (test mode). Alarm 100
    -- brings every pending time alarm_hurry seconds closer (once).
    venril = {
        sections = {
            A = { through = "lock", slack = 1.3 },
            B = { through = "lock", plus = 60, slack = 1.3 },
            C = { through = "towers", slack = 1.2 },
            -- spared_by: once this checkpoint is banked the section is never warned on or hunted again (a pending
            -- warning is cancelled, a hunt there breaks off): D's win is Thane's death, the Way Out's close timer
            -- and the main clock are the only pressure at the exit (live 12-16: Thane down with 464 s left, D
            -- hunted 3 s later on a warning from before his death, 14 of 16 lost at the Way Out)
            D = { through = "exit", slack = 1.12, spared_by = "thane" },
        },
        enter = nil,
        -- stage_work: where each stage's required work is (spot names; a list of spots; herald_from:n =
        -- the start posts of herald lane n, where the herald must be stopped). A section is never due before the
        -- section of the last stage working in it, and the current stage's working sections are not hunted
        -- while that stage is within its own budget (the towers' herald posts at x -436 / -433 are in B, due
        -- 780 s at full length; otherwise Venril hunted the raid there while it fought Vor on pace).
        -- Rally pads, patrol pads and where runners escape to are not work.
        stage_work = {
            captains = { "arrive", "seal", "veyr", "orra" },
            lock     = { "posts" },
            towers   = { "standards", "vor", "tower_sentries", "herald_from:1" },
            winch    = { "winch", "lever", "cantor_pads", "herald_from:2" },
            gate     = { "thane", "oathguard", "herald_from:3" },
            exit     = { "exit" },
        },
        -- (heroic_earlier_pct, from the skill lab: at 10 drilled Heroic cleared 80-90 percent; at 25 it cleared
        -- 0/30 (D due ~1510 s, drilled clears ~1600); at 18 drilled Heroic 18 cleared 60 percent, 36 73 percent
        -- (20: 40 / 57))
        -- (move_grace: a section whose stage was done by its due time is not descended on before move_grace s
        -- (x time scale) after that stage's checkpoint; the warning still comes at the due time)
        jitter_pct = 5, heroic_earlier_pct = 18, warn_seconds = 20, alarm_hurry = 120, move_grace = 60,
        -- warn_settle: a "time" warning needs the raid's section (where most living members are) to have
        -- held this many seconds; a warning on a section with no living member is skipped (venril_skip)
        warn_settle = 10,
        -- Heroic, big raids: a further heroic_earlier_per12_pct for every 12 members above heroic_earlier_from
        -- (skill lab: drilled Heroic 36 cleared 26/30 at 0, 19/30 at 2, 17/30 at 3, 11/30 at 4; Heroic 18 unchanged 15/30)
        heroic_earlier_from = 18, heroic_earlier_per12_pct = 2,
        force_hold = 60,              -- exo gm venril hunt <section>: he holds it this long, empty or not
        -- watching or warning, he faces the centre of the living, in-zone raid, re-aimed every face_every
        -- s and only when the bearing moved more than face_min_deg degrees; nobody in zone: the vantage heading
        face_every = 3, face_min_deg = 5,
        straggler_seconds = 10,   -- members behind the raid's section this long in a row count as stragglers
        -- Dominion ramps per member: each consecutive tick +ramp_pct (25, 40, 55, 70, 85, 100: dead within 15 s
        -- at any healing), reset after reset_seconds outside his section
        dominion = { pct = 25, ramp_pct = 15, max_pct = 100, reset_seconds = 20, every = 3, spell_id = 2508, fx = 206 },
        hounds = { base = 2, per_chars = 6 },   -- wave size = base + floor(roster / per_chars)
        taunt_at = { 50, 80 },
        taunts = { "Run, little thieves. My halls are long.", "I am losing patience." },
        -- Vantage spots { x, y, z, heading }: one line per stage, edit freely. Each needs an in-game line-of-sight
        -- check from where the raid works (a spot inside geometry reads false even 9 units away). These come from
        -- the live collision-mesh probe (2026-12-14); none sits on a spawn, wave, add or rally pad. He turns to face
        -- the raid on arrival, so the heading only matters for the first frame.
        -- (post III stands at -754,-70: -733,-118 is inside the south wall)
        -- (he first faces the stage's working spot, visit.work[stage]; director computes the heading from the two
        -- points, so the 4th value is only what that computes. That is only his first frame and the heading with
        -- nobody in the zone: watching, he turns to the centre of the living raid, face_every / face_min_deg above)
        watch = {
            staging  = { -752.4, -42.7, 10.8, 250 },   -- the chamber's north end (the owner's chosen spot, 2026-12-15)
            captains = { -752.4, -42.7, 10.8, 240 },   -- same spot: he watches both captains' fights from the north end
            lock     = { -731, -97, 12.6, 370 },   -- sees oath posts I and II
            towers   = { -290, 23, 3.8, 120 },     -- sees the west standard and Vor; open floor 15 units round (live clearance probe 2026-12-14)
            winch    = { -44, 20, 5.3, 384 },      -- facing the pikes (64 from them and from the ring)
            gate     = { 226, 19, 4.6, 385 },      -- facing Thane (46 from him)
            exit     = { 180, 20, 3.8, 129 },      -- Thane's spot (he is dead), facing the Way Out
        },
        -- said once when he takes up a stage's vantage (after "Venril Sathir watches from ...")
        watch_lines = {
            towers = "Venril Sathir's voice carries over the walls to the east: \"Walls hide nothing from me, thieves.\"",
        },
        place = { staging = "the chamber's far end", captains = "beside the seal", lock = "beside the oath posts",
                  towers = "the west yard", winch = "the bridge road", gate = "before the Dreadlands gate",
                  exit = "Marshal Thane's place" },
    },

    -- ------------------------------------------------------------------ player-facing text (exodus_text.lua)
    -- hints: "vague" (live: lines tell what happens, never what to do) | "explicit" (the instructive wording,
    -- for GM/dev testing; exo gm hints <vague|explicit> per run)
    text = { hints = "vague" },
    -- Visible marks: a harmless spell's icon on a marked member for the mechanic's duration (ApplySpellBuff,
    -- faded by the script at its end and at the run's end). Each is detrimental, resist type none, no effect
    -- (all slots blank, or CHA +0), no cast text, no recourse, no nimbus (checked in spells_new, 2026-12-14).
    -- Applying a detrimental buff breaks invisibility (Mob::SpellOnTarget): harmless here.
    marks = {
        cinder_writ  = 5413,    -- Shroud of Erana Parry (icon 55): the writ's mark, then its burn
        charm        = 24193,   -- Banish Dreams (icon 32): the turncoat's brand
        hunters_mark = 5386,    -- Omen-Bard-PH (icon 148): the Huntmaster's quarry, until he falls
        judgment     = 24194,   -- Banish Dreams (icon 32, a second id: never alongside the brand's): judgment
        fixate       = 42072,   -- (icon 5) a Wake Hound's fixed prey, while that hound lives (director.mark "fixate")
    },

    -- ------------------------------------------------------------------ recovery
    -- pool = base + floor(starting roster / per_chars), at least min (6: 4, 12: 5, 18: 6, 24: 7, 36: 9); test.min_rescues.
    -- base 3 (asked: 2): with 2 the skill lab's learning 18 cleared 17 percent (5/30, mostly "too few left" after
    -- the pool ran dry); with 3, 27 percent; novice, drilled and Heroic unchanged.
    rescue = { base = 3, per_chars = 6, min = 1, hp_pct = 30 },
    disconnect_seconds = 90,
    -- After the launch, a member not yet seen in the instance is "arriving" for this long: no linkdead sweep, no
    -- leadership change, no messages (members finish zoning in over several seconds)
    arrival_grace = 45,
    wipe_ticks = 2,
    wipe_dying_ticks = 15,            -- the wipe waits this long for a member lying unconscious (HP <= 0, not dead)

    -- ------------------------------------------------------------------ pay (Chronal Marks)
    pay = {
        currency_id = 4, currency_name = "Chronal Marks",
        -- The checkpoints, in order (the one list: core banks only these, the hub counts them). checkpoint_stage:
        -- leaving that stage completes it (thane: the gate is left when Thane falls); exit has none (the exit
        -- circle's hold completes it).
        checkpoints = { "lock", "towers", "winch", "thane", "exit" },
        last_seconds = 2592000,   -- exo_last_<char> (the hub's last-run line) is kept 30 days (pay.set_last)
        checkpoint_stage = { lock = "lock", towers = "towers", winch = "winch", thane = "gate" },
        rating_mult = { bronze = 1.0, silver = 1.25, gold = 1.5 },
        gold_max_rescues = 2,
        daily_mult = 2, daily_seconds = 86400,
        -- Pilot: the daily and Heroic bonuses stay off until earnings are measured
        daily_enabled = false, heroic_enabled = false,
        -- Equivalent tier E: the highest rift tier whose trash one character kills in kill_seconds.
        -- Rift trash HP = base_hp x (1 + hp_step x (tier - 1)) x high-tier ramp (copied from rift_core / rift_config)
        tier = { max = 500, kill_seconds = 10, base_hp = 14750, hp_step = 0.15,
                 ramp = { from_tier = 300, to_tier = 500, max_mult = 1.4 } },
    },

    -- ------------------------------------------------------------------ titles and records
    titles = { escapee = 300206, unseen = 300207 },   -- first clear; Heroic Gold
    announce_records = true,
    -- Scoreboard: every run end appends one record to data bucket exo_stats_<yyyymmdd> (UTC), kept keep_days
    stats = { keep_days = 14 },
    -- The engine's combat text shows the hit before the script replaces it: each scripted special, damage over
    -- time tick and Dominion also tells its victim the true amount ("Cinder Writ hits you for 16,152.").
    -- Melee swings are not echoed (no per-swing spam).
    true_damage_text = true,
}
