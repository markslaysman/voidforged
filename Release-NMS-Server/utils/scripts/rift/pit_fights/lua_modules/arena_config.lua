-- ============================================================================
-- PIT FIGHTS: every number and name in one place
-- Deploy to: lua_modules/arena_config.lua. After editing: #reload quest in BOTH The Void and The Arena Two (each zone
-- has its own copy of the config; reload is per zone), or restart the server.
-- A match keeps the matchup and odds it had when it was first shown, so edits apply to later matches.
-- ============================================================================

local cfg = {}

-- ON / TEST / OFF is not set here: a GM switches it in game (say "pitfights mode on|test|off" in The Void; see
-- the README). It starts OFF: nothing shows to players until a GM turns it on.

-- THE SCHEDULE. Times and days are written in the time zone below (a fixed offset from UTC: it doesn't follow
-- daylight saving, so a 7 PM Central standard-time fight is 8 PM in summer). One line per fight time:
--   days = "daily", or a list such as { "mon", "wed", "fri" } (sun mon tue wed thu fri sat)
--   hour (0-23), min (0-59)
-- Several lines = several fights (on different days, or more than one a day). Keep fights at least
-- fight_seconds + intro_seconds + settle_after apart (about 10 minutes). Editing the schedule reshuffles the
-- pairs of matches not yet posted; posted matches keep theirs.
cfg.tz_offset_hours = -6          -- US Central standard time
cfg.tz_label        = "Central"   -- shown to players after each time
cfg.schedule = {
    -- every 4 hours, lined up on the 7 PM evening fight (user 2026-12-14)
    { days = "daily", hour = 3,  min = 0 },
    { days = "daily", hour = 7,  min = 0 },
    { days = "daily", hour = 11, min = 0 },
    { days = "daily", hour = 15, min = 0 },
    { days = "daily", hour = 19, min = 0 },
    { days = "daily", hour = 23, min = 0 },
    -- { days = { "sat", "sun" }, hour = 14, min = 0 },     -- example: a weekend matinee as well
}

cfg.announce_before = 3600    -- server-wide announcement (seconds before the fight)
cfg.open_before     = 1800    -- the Bookie's [watch] link and "the arena is open" announcement
cfg.intro_seconds   = 120     -- the fighters walk out this long before the fight
cfg.fight_seconds   = 300     -- length of the fight; the winner is decided in the last minute
cfg.beat_seconds    = 12      -- one exchange of blows (the HP plan has a point every beat)
cfg.settle_after    = 60      -- bets settle this long after the fight's scheduled end
cfg.late_start      = 45      -- the "fighting now" announcement is only made this soon after the start

-- Pools: one per currency per side. The cut comes out of the losing side's money only, so a winning bet
-- never returns less than its stake. A currency with bets on only one side is refunded.
cfg.house_cut_pct = 10
cfg.currencies = {
    { key = "plat",   name = "platinum",       words = { "plat", "platinum", "pp" },
      kind = "money", min = 1000, cap = 5000000, presets = { 1000000, 5000000 } },
    { key = "shards", name = "Chronal Shards", words = { "shard", "shards", "chronal" },
      kind = "alt",   id = 2,   min = 10,   cap = 500,    presets = {} },   -- no buttons (user 2026-12-08: only 1M / 5M); typed shard bets still work
}

-- Weekly ladder (weeks start Monday 00:00 UTC): points for a correct pick, extra for an upset
-- (the winner's posted odds were under 50%). A pick counts only if the match had bets on both sides.
cfg.points_correct = 1
cfg.points_upset   = 1
cfg.week_shift_hours = 6   -- a Sunday-evening (US) fight is Monday in UTC; this keeps it in Sunday's week
cfg.ladder_show    = 5
cfg.ladder_min_picks = 5   -- the ladder ranks by hit rate (correct / picks, user 2026-12-14); fewer picks than
                           -- this ranks below everyone with enough. Points above are still kept but not ranked on.

-- Where things are (server x, y, z, heading; heading 0 = north, 128 = east, 256 = south, 384 = west).
-- The Hailstone client's #loc prints x, y, z. The Arena Two (arena2): a round arena floor with a raised fight
-- circle in the middle (centre 3.8, 79.5); spectators stand around its edge.
cfg.zone      = { short_name = "arena2", zone_id = 180 }
cfg.spectate  = { -112, 57, -5.8, 113 }               -- [watch] and the fence put players here: beside the Usher, just outside the fight circle, facing it.
                                                      -- No stands: spectators watch from anywhere around the circle.
-- The fighters appear at their gate (spawn) and walk to their fight point (fight) during the walk-out.
-- Gates set in game (2026-12-05; the Hailstone client's #loc prints x, y, z): A comes from the south gate,
-- B from the north gate. Both walk to the middle (-0.4, 81.6, halfway between the two fight points) and face
-- off at most 17 either side of it, closer when their sizes give them a shorter reach, then fight rooted in
-- place, so the fight happens in the true middle every time.
cfg.corner_a  = { spawn = { -2.50, -458.83, -5.83, 511.5 }, fight = { -0.4,  64.6, 4.87, 0 } }
cfg.corner_b  = { spawn = {  4.32,  482.01, -6.08, 257.5 }, fight = { -0.4,  98.6, 4.85, 256 } }
cfg.hub       = { zone_id = 459, x = 146.36, y = -194.09, z = -57.69, h = 86.2 }   -- the Usher sends players here

-- The pit fence: from the walk-out until the fighters leave, anyone (not GMs) inside the fight circle is moved
-- to the spectator spot. The circle was walked in game (2026-12-05) and fitted: centre 3.8, 79.5, radius 85;
-- the fighters' fight points are inside it. Only checked below pit_top_z (nothing above the floor is fenced).
cfg.pit_center = { 3.8, 79.5 }
cfg.pit_radius = 86
cfg.pit_top_z  = 30
cfg.fence_gms  = false   -- true: the fence moves GMs too (for testing it)

-- The stables: bosses not fighting tonight stand in a ring around the fight circle (radius 200 from its centre,
-- behind the spectators who stand at its edge), evenly spaced and facing in. The spots sit 45 degrees apart,
-- offset so the two gate walkways (north and south) pass between them: the walking fighters go down a
-- corridor of the resting champions. One boss per spot; the first bosses in name order fill the spots.
-- Empty the list to turn them off.
cfg.stables = {
    {  188.6, 156.0, -5.8, 352 }, {  80.3,  264.3, -5.8, 288 }, { -72.7,  264.3, -5.8, 224 }, { -181.0, 156.0, -5.8, 160 },
    { -181.0,   3.0, -5.8,  96 }, { -72.7, -105.3, -5.8,  32 }, {  80.3, -105.3, -5.8, 480 }, {  188.6,   3.0, -5.8, 416 },
}
-- When a fight's bosses are announced and walk out, the bosses in the stables turn around and walk this far
-- straight back toward the arena wall, then come back to their spots once the fight is over. 0 = they stay put.
cfg.stables_retreat = 45

-- The announcer: calls the fight in the arena at most once a beat, and fills a quiet spell after this many
-- beats. Calls use only what has already happened, so they never give the winner away.
cfg.announcer_name  = "The Pit Announcer"
cfg.announcer_quiet = 3

cfg.npc = { bookie = 1220000, arena_bookie = 1220003, controller = 1220001, usher = 1220002, fighter = 1220010, resident = 1220011 }

-- THE BOSSES. To add one: a new entry below (key: lowercase letters and digits only; at least one damage trait;
-- a rating), then #reload quest in both zones. Nothing else: the daily pairs, the odds and the stables pick it up by themselves.
-- Never delete a boss while a posted match still names it (posted matches are kept 30 days); a missing boss calls
-- its match off and refunds every bet. To retire one, set retired = true (out of new pairs, still known to old ones).
--
-- Sizes match each boss's home-zone npc_types size (2026-12-08); the classic race-49 dragons draw at a fixed size.
-- Looks: race, gender, texture (helm = its helmtexture when it differs from texture), size. The client draws a
-- model only if the zone loads it: player races and the arena's own list (arena2_chr.txt in the game folder,
-- "code,archive" lines) always work; anything else shows as a plain human. All the models here are on that list.
-- Size changes melee reach (the fight points close in for small bosses), so keep sizes about 8-20.
-- rating: strength for the odds. A pair's odds are rating A / (A + B), rounded to 5 and kept within cfg.odds.
-- victory: the winner's emote over the fallen ({L} = the loser's name). entrance: an emote when it appears.
-- swings = { ... }: DoAnim ids for its idle swings, when the model lacks the usual ones (default 5,8,3,4,1,6,11).
-- fly = true: the model has no walk animation, so it hovers lift units above the floor (walk-out, fight, stables);
-- keep lift under about 15 + its size or it can't reach a walking boss.
-- Traits: burst (one big blow), dot (stacks, then ticks), drain (damages and heals), regen (heals), enrage (hits
-- harder below 30%), stun (the other loses a beat). Fighters are scaled to equal strength; traits only shape how
-- the fight looks and the report reads.
cfg.bosses = {
    -- Classic
    nagafen  = { name = "Lord Nagafen",     race = 49,  gender = 2, texture = 0, size = 16, rating = 100,
                 traits = { { kind = "burst",  name = "Searing Breath" }, { kind = "enrage", name = "Wrath of Solusek" } },
                 victory = "spreads his wings over the smouldering {L} and bellows, 'The fires of Solusek Ro answer to ME!'" },
    vox      = { name = "Lady Vox",         race = 49,  gender = 2, texture = 1, size = 16, rating = 100,
                 traits = { { kind = "burst",  name = "Frost Breath" },   { kind = "stun",   name = "Glacial Grip" } },
                 victory = "breathes a final frost over {L}, leaving a statue of ice, and purrs, 'Permafrost welcomes you.'" },
    gorenaire = { name = "Gorenaire",       race = 49,  gender = 2, texture = 1, size = 16, rating = 100,
                 traits = { { kind = "burst",  name = "Ice Breath" },     { kind = "dot",    name = "Frostbite" } },
                 victory = "settles her frozen bulk over {L} and hisses, 'The Dreadlands keep what they kill.'" },
    severilous = { name = "Severilous",     race = 49,  gender = 2, texture = 4, size = 16, rating = 100,
                 traits = { { kind = "dot",    name = "Venom Breath" },   { kind = "burst",  name = "Jungle Fury" } },
                 victory = "coils over {L} in the steaming heat and rumbles, 'The jungle swallows all.'" },
    trakanon = { name = "Trakanon",         race = 19,  gender = 2, texture = 0, size = 20,  rating = 105,
                 traits = { { kind = "dot",    name = "Trakanon's Poison" }, { kind = "burst", name = "Tail Sweep" } },
                 victory = "coils around the still form of {L} and hisses, 'Sebilis endures. You rot.'" },
    venril   = { name = "Venril Sathir",    race = 20,  gender = 2, texture = 0, helm = 1, size = 9, rating = 95,
                 traits = { { kind = "drain",  name = "Soul Drain" },     { kind = "regen",  name = "Undying Will" } },
                 victory = "draws the last of {L}'s life into his bones and laughs, 'Death is only the beginning.'" },
    innoruuk = { name = "Innoruuk",         race = 123, gender = 2, texture = 0, size = 30, rating = 125,
                 traits = { { kind = "drain",  name = "Hate's Embrace" }, { kind = "dot",    name = "Spite" } },
                 victory = "smiles coldly over {L}. 'Hate always wins. Remember that when you place your next bet.'" },
    cazic    = { name = "Cazic-Thule",      race = 95,  gender = 2, texture = 0, size = 40, rating = 125,
                 traits = { { kind = "stun",   name = "Terror" },         { kind = "dot",    name = "Dread" } },
                 victory = "feeds on the terror in the stands as {L} falls. 'Fear me. All of you.'" },
    -- Velious
    tormax   = { name = "King Tormax",      race = 189, gender = 2, texture = 1, size = 26, rating = 110,
                 traits = { { kind = "stun",   name = "Thunderous Stomp" }, { kind = "enrage", name = "Storm Fury" } },
                 victory = "slams both fists into the ground beside {L} and roars, 'Kael bows to no one!'" },
    avatar   = { name = "Avatar of War",    race = 66,  gender = 2, texture = 0, size = 37, rating = 115,
                 traits = { { kind = "enrage", name = "Rallos Zek's Fury" }, { kind = "burst", name = "Warlord's Cleave" } },
                 victory = "raises his blade over {L} and thunders, 'Glory to Rallos Zek! Who is next?'" },
    yelinak  = { name = "Lord Yelinak",     race = 195, gender = 2, texture = 0, size = 30, rating = 115,
                 traits = { { kind = "dot",    name = "Hoarfrost" },      { kind = "stun",   name = "Wing Buffet" } },
                 victory = "folds his great wings and looks down on {L} with cold disdain. 'Know your place, little wyrm.'" },
    zlandicar = { name = "Zlandicar",       race = 195, gender = 2, texture = 1, size = 30, rating = 115,
                 traits = { { kind = "burst",  name = "Necrotic Breath" }, { kind = "drain", name = "Grave Hunger" } },
                 victory = "rattles a dry laugh over {L}. 'Another bone for the Necropolis.'" },
    phara    = { name = "Phara Dar",        race = 49,  gender = 2, texture = 6, size = 16, rating = 115,
                 traits = { { kind = "burst",  name = "Sky Fire" },       { kind = "stun",   name = "Talon Strike" } },
                 victory = "screams in triumph over {L}, and the arena shakes. 'Veeshan's brood does not kneel.'" },
    sontalak = { name = "Sontalak",         race = 184, gender = 2, texture = 2, size = 22, rating = 120,
                 traits = { { kind = "burst",  name = "Wyrm Fire" },      { kind = "enrage", name = "Ancient Rage" } },
                 victory = "lowers his ancient head to {L} and rumbles, 'I was old when your gods were young.'" },
    kerafyrm = { name = "Kerafyrm",         race = 198, gender = 2, texture = 0, size = 35, rating = 140,
                 fly = true, lift = 12, entrance = "glides into the arena on prismatic wings, never touching the ground.",
                 traits = { { kind = "burst",  name = "Prismatic Breath" }, { kind = "regen", name = "The Sleeper's Hunger" } },
                 victory = "rises over {L}, prismatic light blazing, and whispers, 'I have slept long enough.'" },
    -- Planes of Power
    saryrn   = { name = "Saryrn",           race = 283, gender = 2, texture = 1, helm = 1, size = 18, rating = 130,
                 traits = { { kind = "dot",    name = "Torment" },        { kind = "drain",  name = "Agony's Feast" } },
                 victory = "trails a claw along {L} and sighs, 'Such lovely screams. Again tomorrow?'" },
    terris   = { name = "Terris Thule",     race = 257, gender = 2, texture = 0, size = 30, rating = 130,
                 traits = { { kind = "stun",   name = "Waking Nightmare" }, { kind = "dot",  name = "Night Terrors" } },
                 victory = "bends over {L} and whispers, 'Sleep now. I will be in every dream you have left.'" },
    bertox   = { name = "Bertoxxulous",     race = 255, gender = 2, texture = 0, size = 25, rating = 130,
                 traits = { { kind = "dot",    name = "Plague" },         { kind = "regen",  name = "Rot's Embrace" } },
                 victory = "breathes the plague into {L}'s still lungs. 'All flesh rots. Yours sooner.'" },
    solro    = { name = "Solusek Ro",       race = 247, gender = 2, texture = 0, size = 30, rating = 140,
                 traits = { { kind = "burst",  name = "Sunfire" },        { kind = "enrage", name = "Burning Wrath" } },
                 victory = "lets the flames die around the ashes of {L}. 'The sun does not lose.'" },
    fennin   = { name = "Fennin Ro",        race = 284, gender = 2, texture = 0, size = 45, rating = 140,
                 traits = { { kind = "burst",  name = "Tyrant's Flame" }, { kind = "dot",    name = "Smouldering" } },
                 victory = "towers over the charred {L}. 'The Plane of Fire bows to its tyrant. So will you.'" },
    coirnav  = { name = "Coirnav",          race = 246, gender = 2, texture = 0, size = 28, rating = 135,
                 traits = { { kind = "stun",   name = "Crushing Tide" },  { kind = "regen",  name = "Deep Currents" } },
                 victory = "washes over {L} like the tide over sand. 'Water always wins.'" },
    agnarr   = { name = "Agnarr",           race = 278, gender = 2, texture = 1, helm = 0, size = 25, rating = 135,
                 traits = { { kind = "burst",  name = "Thunderclap" },    { kind = "stun",   name = "Storm Hammer" } },
                 victory = "raises a fist to the sky over {L}, and thunder answers. 'The storm lord stands!'" },
    marr     = { name = "Mithaniel Marr",   race = 296, gender = 2, texture = 0, size = 35, rating = 140,
                 traits = { { kind = "burst",  name = "Valor's Light" },  { kind = "regen",  name = "Truth's Shield" } },
                 victory = "lowers his blade before the fallen {L}. 'Valor endures. Rest, and be redeemed.'" },
    behemoth = { name = "Manaetic Behemoth", race = 275, gender = 2, texture = 0, size = 20, rating = 125,
                 traits = { { kind = "burst",  name = "Overload" },       { kind = "stun",   name = "Gear Grind" } },
                 victory = "grinds to a halt over {L}, gears whirring, and vents a cloud of steam in triumph." },
    -- Plane of Time
    rallos   = { name = "Rallos Zek",       race = 288, gender = 2, texture = 0, size = 30, rating = 145,
                 traits = { { kind = "enrage", name = "Warlord's Fury" }, { kind = "burst",  name = "Godslayer" } },
                 victory = "plants his axe beside {L} and roars, 'WAR! Bring me another!'" },
    -- swings: the model (taz) has only bash (7) and archery (9) attack animations, none of the usual ones
    tallon   = { name = "Tallon Zek",       race = 290, gender = 2, texture = 0, size = 25, rating = 135, swings = { 7 },
                 traits = { { kind = "burst",  name = "Tactical Strike" }, { kind = "stun",  name = "Shield Bash" } },
                 victory = "salutes {L} with his blade. 'Strategy beats strength. Every time.'" },
    vallon   = { name = "Vallon Zek",       race = 289, gender = 2, texture = 0, size = 25, rating = 135,
                 traits = { { kind = "dot",    name = "Bleeding Edge" },  { kind = "enrage", name = "Battle Lust" } },
                 victory = "wipes his blade clean over {L}. 'Tactics are for my brother. I simply win.'" },
    quarm    = { name = "Quarm",            race = 304, gender = 2, texture = 0, size = 70, rating = 160,
                 traits = { { kind = "burst",  name = "Breath of the Four" }, { kind = "drain", name = "Unmaking" } },
                 victory = "turns all four heads on {L}, and the arena falls silent. 'Time ends for all things.'" },
}

-- Daily pairs: every pair of bosses fights once per cycle, in a shuffled order (seeded by the secret, so it
-- can't be worked out ahead), with no boss two days running. Adding a boss starts a new order for matches not
-- yet posted. odds: a pair's posted odds are kept within min-max and rounded to step.
cfg.odds = { min = 30, max = 70, step = 5 }

cfg.gm_status = 100   -- minimum account status for the Bookie's gm commands

return cfg
