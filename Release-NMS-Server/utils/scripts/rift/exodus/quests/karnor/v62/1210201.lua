-- ============================================================================
-- EXODUS: instance controller (npc_types 1210201)
-- Deploy to: quests/karnor/v62/1210201.lua
-- Invisible, untargetable; one spawn2 row in karnor at instance version 62. Loads the run (saved state or the
-- hub's launch record) and ticks it once a second.
-- ============================================================================

local exo = require("exodus_core")

function event_spawn(e) exo.controller_spawn(e) end
function event_timer(e) exo.controller_timer(e) end
