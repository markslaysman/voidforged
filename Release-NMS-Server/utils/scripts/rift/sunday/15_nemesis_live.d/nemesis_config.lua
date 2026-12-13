-- ============================================================================
-- NEMESIS SETTINGS (nemesis_config.lua)
-- Deploy to: lua_modules/nemesis_config.lua
--
-- A rift mob that kills a player may escape as a named Nemesis, turn up in other players' rifts, grow with
-- every kill and carry a growing bounty. Edit here, then #reload quest in each zone (open rifts keep what
-- they loaded when they booted).
-- ============================================================================

return {
    npc_type      = 1200026,  -- the Nemesis body (1200025 is Rift_Ember) (copy of the Executioner row, name Rift_Anachronism; see the SQL)

    -- Birth: rolled once per player killed by a rift archetype (never per mob spawned)
    birth_pct     = 1,        -- percent (live 2026-12-13; Bonehead design value 1)
    max_active    = 3,        -- no births while this many are alive
    victim_cooldown = 86400,  -- seconds: a character can create at most one Nemesis per day
    one_per_rift  = true,     -- at most one birth per rift instance

    -- Appearing in other rifts: rolled once when a fresh rift starts, if a Nemesis is free
    host_pct      = 20,       -- percent of rifts that host one
    spawn_at      = { 30, 60 }, -- it arrives when the rift's progress reaches a random percent in this range
    min_host_pct  = 50,       -- only rifts at least this percent of the deepest tier its bounty was fed at
                              -- (fed at Tier 400 -> hunts Tier 200+), so a deep bounty can't be cashed in at Tier 1

    -- Strength, on top of the host rift's own tier scaling (boss curve). "kills" = kills that counted for growth.
    max_growth_kills = 10,    -- kills past this still go on the victim list but add no strength or bounty
    growth_per_rift  = 2,     -- at most this many kills per rift count for growth and bounty (stops wipe-feeding)
    -- Set as a percent of the Rift Guardian of the same tier: base + per_kill x kills. A new Nemesis already has
    -- 1 kill (its first victim). Its body is an Executioner on the Guardian's tier curve; guardian_hp_ratio and
    -- guardian_hit_ratio convert (npc_types 1200001 hp 100000 / 1200023 hp 22125; max hit 320 / 176).
    guardian_hp_ratio  = 100000 / 22125,
    guardian_hit_ratio = 320 / 176,
    hp_pct_base       = 290,  -- HP: 3x the Guardian at 1 kill, 3.2x at 3, 3.9x at 10 (user 2026-12-08: "pretty rough", was 80)
    hp_pct_per_kill   = 10,
    hit_pct_base      = 80,   -- hits: 85% of the Guardian's at 1 kill, 95% at 3, 130% at 10
    hit_pct_per_kill  = 5,
    affix_bonus   = 1,        -- always this many more champion affixes than a champion of the tier
    affix_every   = 3,        -- one extra champion affix per this many kills ...
    affix_max_extra = 3,      -- ... up to this many extra
    -- Affixes a Nemesis may roll (Splitter is left out: a copy would muddle the kill)
    affix_pool    = { "Molten", "Vortex", "Arcane", "Warded", "Summoner", "Thorns", "Reflective", "Juggernaut",
                      "Blinker", "Nullifier", "Vampiric", "Phasing", "Enraged", "Storm" },

    -- Bounty: house-funded, fixed at each kill. Each counted kill adds this percent of one rift clear's
    -- Chronal Shards (rift_core reward_amount at the victim's tier, no speed bonus) and platinum (1000 x tier).
    bounty_pct    = 15,

    -- A Nemesis that hasn't killed anyone for this long fades away (bounty lost)
    fade_seconds  = 7 * 86400,

    -- Victim list kept per Nemesis (the announcement names up to announce_names of them)
    max_victims   = 100,
    announce_names = 10,

    gm_status     = 80,       -- account status for the "gm nemesis ..." commands at Zebuxoruk
    test_seconds  = 3600,     -- how long a GM test switch (odds / host) stays on

    -- Names are a title over its first victim: "<title> of <victim>", e.g. "Bane of Menagerie". The victim's
    -- name is kept whole (never merged into another word). A test birth (no real victim) uses the generated
    -- syllable names further down instead.
    victim_names = true,
    victim_titles = {
        "Bane", "Scourge", "Doom", "Ruin", "Shadow", "Nightmare", "Terror", "Torment", "Butcher",
        "Hunter", "Slayer", "Eater", "Ghost", "Grave", "Last Breath", "Unmaker", "Curse", "Sorrow",
    },

    -- Generated names: first + second syllable, then an epithet
    name_first  = { "Vor", "Kael", "Mor", "Thal", "Zar", "Gor", "Xi", "Ul", "Dra", "Sev", "Ny", "Brak", "Ish", "Vel", "Kor", "Az" },
    name_second = { "thak", "ix", "grim", "ozz", "ruun", "ath", "esh", "morn", "vex", "ul", "drek", "ira", "goth", "an" },
    epithets    = { "the Hollow", "the Unbound", "the Patient", "the Hungry", "the Unseen", "the Undying",
                    "the Grim", "the Pale", "the Restless", "the Cruel", "the Lost", "the Hunter" },
}
