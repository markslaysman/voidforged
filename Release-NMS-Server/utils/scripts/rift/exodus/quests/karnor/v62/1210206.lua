-- ============================================================================
-- EXODUS: event npc 1210206 (the_Warding_Ring; internal kind lever)
-- Deploy to: quests/karnor/v62/1210206.lua
-- Thin: forwards to exodus_core (registration, scaling and behaviour live in the modules).
-- ============================================================================

local exo = require("exodus_core")

function event_spawn(e)          return exo.npc_event("spawn", e) end
function event_death_complete(e) return exo.npc_event("death_complete", e) end
function event_damage_taken(e)   return exo.npc_event("damage_taken", e) end
function event_combat(e)         return exo.npc_event("combat", e) end
function event_say(e)            return exo.npc_event("say", e) end
