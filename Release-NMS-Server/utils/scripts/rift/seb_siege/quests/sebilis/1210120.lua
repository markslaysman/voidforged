-- SEB: Trakanon (npc_types 1210120, a copy of 89154, no loot).
-- His raid portal abilities (lua_modules/raid_portal.lua), without champion affixes: one random shared mechanic
-- (energy-wave pulses, two adds at 50%, or hate wipes), a leash back to his lair, and the 5-minute enrage.
-- Stats: raid-boss scaling at the siege's npc_level (75); his special abilities are kept.
local seb    = require("seb_core")
local portal = require("raid_portal")

function event_spawn(e)
    e.self:SetSpecialAbility(21, 1)   -- no fleeing
    seb.scale(e.self, true)           -- loot stripped (scaled below instead of the level-75 trash scaling)
    e.self:ScaleNPC(seb.cfg.npc_level, false)   -- raid target -> raid-boss scaling row; abilities untouched
    seb.hp_ac_tier(e.self, seb.cfg.trak_hp_ac_tier, true)   -- 0 = off (seb_config)
    seb.size_trak(e.self)   -- DPS-timed HP once the party's D is measured (seb_config dps_hp)
    portal.shared_spawn(e.self)
end

function event_combat(e)
    if e.joined then
        eq.set_timer("raid_leash", 2000)
        if not e.self:EntityVariableExists("raid_enrage_started") then
            e.self:SetEntityVariable("raid_enrage_started", "1")
            eq.set_timer("raid_enrage", portal.SHARED.enrage_ms)
        end
    else
        eq.stop_timer("raid_leash")
    end
end

function event_timer(e)
    if e.timer == "raid_enrage" then
        eq.stop_timer("raid_enrage")
        e.self:Emote(" ENRAGES! Its power reaches critical levels!")
        e.self:SpellFinished(portal.SHARED.enrage_spell, e.self)
    elseif e.timer == "raid_leash" then
        local l = seb.cfg.trak_lair.loc
        local dx, dy, dz = e.self:GetX() - l[1], e.self:GetY() - l[2], e.self:GetZ() - l[3]
        if dx * dx + dy * dy > portal.SHARED.leash ^ 2 or math.abs(dz) > portal.SHARED.leash_z then
            e.self:BuffFadeAll()
            e.self:WipeHateList()
            e.self:Heal()
            e.self:GMMove(l[1], l[2], l[3], l[4])
            e.self:DeleteEntityVariable("raid_adds")
            e.self:DeleteEntityVariable("raid_enrage_started")
            eq.stop_timer("raid_enrage")
            eq.stop_timer("raid_leash")
        end
    else
        portal.shared_timer(e.self, e.timer)
    end
end

function event_death_complete(e)
    seb.trak_dead()
end
