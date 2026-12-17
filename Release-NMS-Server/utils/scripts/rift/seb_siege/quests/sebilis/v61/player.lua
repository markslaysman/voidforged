-- SEB: player script for the siege copy of Sebilis only (instance version 61).
-- Deploy to: quests/sebilis/v61/player.lua (versioned folder: never loads in normal Sebilis)
-- A landed hit from a Seb mob becomes a share of the player's max HP (seb_config.damage). A non-zero return
-- here replaces the damage.
local seb = require("seb_core")

function event_damage_taken(e) return seb.player_damage(e) end
