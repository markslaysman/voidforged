-- ============================================================================
-- EXODUS: player script for the Exodus instance only (Karnor's Castle, instance version 62)
-- Deploy to: quests/karnor/v62/player.lua (versioned folder: never loads in normal Karnor)
-- Thin: every event goes to exodus_core, whose return value the engine gets (a non-zero return here wins
-- over global_player's). death: 1 cancels it (a rescue); zone: -1 keeps members in; click_door: 1 blocks.
-- ============================================================================

local exo = require("exodus_core")

function event_say(e)            return exo.player_event("say", e) end
function event_death(e)          return exo.player_event("death", e) end
function event_death_complete(e) return exo.player_event("death_complete", e) end
function event_damage_taken(e)   return exo.player_event("damage_taken", e) end
function event_zone(e)           return exo.player_event("zone", e) end
function event_click_door(e)     return exo.player_event("click_door", e) end
function event_enter_zone(e)     return exo.player_event("enter_zone", e) end
function event_disconnect(e)     return exo.player_event("disconnect", e) end
