-- SEB: every Sebilis mob in the siege copy (instance version 61) that has no script of its own.
-- Deploy to: quests/sebilis/v61/default.lua
-- Scales the mob on spawn, before its spawn packet goes out, so clients see (and con) level 75 straight away.
-- The controller's once-a-second sweep still catches anything this misses (mobs with their own .pl scripts).
local seb = require("seb_core")

function event_spawn(e)
    seb.scale(e.self)
end
