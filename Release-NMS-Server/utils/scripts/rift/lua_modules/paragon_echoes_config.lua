-- ============================================================================
-- PARAGON ECHOES SETTINGS (paragon_echoes_config.lua)
-- Deploy to: lua_modules/paragon_echoes_config.lua
--
-- Design doc "Paragon pet echoes" (2026-12-17). Four Paragon AA lines (BST/NEC/MAG/ENC). On a killing blow by
-- the character, its pet or one of its echoes (experience kills only), each line rolls proc_chance_pct and may
-- spawn one echo: a stat copy of that line's summoned pet, wearing the line class's pet bag, in a random model.
-- Echoes are swarm pets (like the SK/Necro on-kill swarm AAs) with no timer: they last until the owner dies,
-- zones, camps, or uses Dismiss Echoes. No pet-window commands: they attack what the owner / pet attacks.
-- Edit here, then #reloadquest. The AA rank (slots) lives in the DB (aa_rank_effects SPA 9008).
-- ============================================================================

return {
    enabled           = true,
    gm_status         = 100,    -- GM-only until go-live: below this status nothing rolls (0 = everyone)
                                -- (the AAs are also hidden by aa_ability.status = 100 until go-live)

    -- spawning
    proc_chance_pct   = 20,     -- per line, per killing blow
    proc_chance_by_rank = nil,  -- optional, e.g. { 20, 20, 20, 25, 25 } (rank = the line's slot count)
    echo_kills_roll   = true,   -- kills by echoes roll for more echoes
    spawn_cooldown_sec = 0,     -- per character, per line; 0 = none

    -- limits
    max_echoes_total  = 15,     -- per character, all lines; each line also caps at its rank (max 5)
    max_echoes_per_zone = 60,
    blocked_zones     = {       -- zone short names; add Homestead and Duel of Echoes once their short names are set
        bazaar = true, poknowledge = true, guildlobby = true,
    },

    -- the echo itself
    name_format       = "%s`s_Echo",  -- %s = owner name (underscores show as spaces)
    spawn_message     = "An echo of your pet tears free of the Void.",

    -- class_id = EQ class id; models = race ids (texture optional: { race, texture }).
    -- All race ids checked in game by the user 2026-12-17: all draw fine except 206 owlbear, which needs
    -- paludal_chr in GlobalLoad (Sunday step 31_owlbear_global).
    lines = {
        { class_id = 15, name = "Echoes of the Pack",   models = { 171, 119, 43, 206, 163 } },  -- Beastlord (206 owlbear needs paludal_chr global: Sunday step 31_owlbear_global)
        { class_id = 11, name = "Echoes of the Grave",  models = { 60, 70, 33, 85, 224 } },     -- Necromancer
        { class_id = 13, name = "Echoes of the Planes", models = { 209, 210, 211, 212, 126 } }, -- Magician
        { class_id = 14, name = "Echoes of the Mind",   models = { 127, 214, 69, 29, 21 } },    -- Enchanter
    },

    model_scale = { [126] = 0.6, [43] = 0.9 },  -- per-race size multiplier on the pet's size
}
