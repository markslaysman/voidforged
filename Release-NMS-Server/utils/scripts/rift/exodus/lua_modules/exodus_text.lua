-- Exodus: every player-facing mechanic line in one place.
--
-- Owner's rule (2026-12-14): learning the mechanics is the event. A line TELLS what is happening, in flavour
-- words (the mob acting or speaking where a mob is the source), never what to do about it, never a counter,
-- a percent or a countdown. cfg.text.hints = "vague" (default, live) uses `v`; "explicit" (GM/dev testing,
-- `exo gm hints explicit`) restores the instructive wording of before (`x`, kept word for word).
--
-- Each entry: { v = { channel, text }, x = { channel, text } } (or { s = { channel, text } } for both).
-- Channels:
--   all      zone-wide chat, colour 13 (bad news)       all15    zone-wide chat, colour 15 (info)
--   marquee  zone-wide on-screen notice + chat (only for raid-wide beats: Venril stirs/descends, enrage, ...)
--   me       to the member concerned, colour 13          me15     the same, colour 15
--   mequee   the member's own on-screen notice (+ chat)
--   emote    the source mob acts, zone-wide on the emote channel: "<Mob> <text>"
--   shout    the source mob shouts, zone-wide on the shout channel: "<Mob> shouts, '<text>'"
--   none     nothing is sent
-- Text: {name} placeholders filled from the call's fields (plain substitution: no printf, any % is literal;
-- core's message helpers escape it for the client).
local text = {}

text.T = {
    -- ------------------------------------------------------------------ heralds and alarm
    herald_start   = { x = { "marquee", "A Signal Herald breaks for the {lane} lane! Kill it within {secs} seconds." },
                       v = { "all", "A herald breaks for the signal post!" } },
    herald_escaped = { s = { "all", "The herald escapes and raises the alarm!" } },
    herald_killed  = { s = { "all15", "The herald falls before it can raise the alarm." } },
    herald_post    = { x = { "all", "The herald reaches the signal post: kill it in {secs} seconds!" },
                       v = { "emote", "reaches the signal post and raises its horn." } },
    herald_stuck   = { x = { "all", "The herald is cornered and signals for help: kill it in {secs} seconds!" },
                       v = { "emote", "is cornered and raises its horn." } },
    patrol_answers = { x = { "marquee", "A Hollow Patrol answers the alarm!" }, v = { "all", "A Hollow Patrol answers the alarm!" } },
    iven_hunts     = { x = { "marquee", "Huntmaster Iven takes up the hunt!" }, v = { "all", "Huntmaster Iven takes up the hunt!" } },
    reinforce      = { x = { "marquee", "The herald's signal brings {n} Hollow Patrol{plural}!" },
                       v = { "all", "The herald's signal is answered: Hollow Patrols come running!" } },
    oathguard      = { x = { "marquee", "An Oathguard takes its place beside Marshal Thane!" }, v = { "all", "An Oathguard takes its place beside Marshal Thane!" } },
    alarm_rises    = { x = { "all", "The castle's alarm rises to {n}{reason}." },
                       v = { "all", "The castle grows more alert." } },
    alarm_patrol   = { s = { "all", "The castle stirs: a patrol is sent after you." } },
    alarm_iven     = { s = { "all", "The castle is roused: Huntmaster Iven is sent after you." } },
    alarm_guard    = { s = { "all", "The castle is alert: an Oathguard joins Marshal Thane." } },
    cantor_pad     = { x = { "all15", "An Ash Cantor takes up the {side} pad." },
                       v = { "all15", "An Ash Cantor takes up a pad by the gate pikes." } },

    -- ------------------------------------------------------------------ specials
    fixate         = { x = { "me", "{npc} fixes its eyes on YOU!" },
                       v = { "me", "{npc} fixes its eyes on you." } },
    writ_mark_all  = { x = { "all", "{npc} marks {who} {what}!" },
                       v = { "emote", "marks {who} {what}." } },
    writ_mark_me   = { x = { "me", "{npc} marks YOU {what}! It lands in {secs} seconds." },
                       v = { "none", "" } },
    writ_split     = { x = { "all", "{npc}'s writs split: they strike two of you now!" },
                       v = { "emote", "looses her writs in pairs." } },
    cinder_burn    = { x = { "me", "The cinder writ burns into you!" },
                       v = { "me", "The cinder writ burns into you." } },
    chant          = { x = { "all", "{npc} chants a mending hymn: {n} of the castle's fighters are healed!" },
                       v = { "emote", "begins a low chant." } },
    frost_grip     = { x = { "me", "Frost grips your legs!" },
                       v = { "me", "Frost grips your legs." } },
    brand_me       = { x = { "mequee", "You are branded: get away from your friends!" },
                       v = { "me", "You are seared with the turncoat's brand." } },
    brand_all      = { x = { "marquee", "{names} bear{s} Vor's brand! In {secs} seconds it burns anyone close to them: stay clear." },
                       v = { "emote", "sears {names} with the turncoat's brand." } },
    brand_takes    = { x = { "me", "The brand takes you for {secs} seconds: everyone within {radius} of you burns." },
                       v = { "me", "The brand takes hold of you." } },
    brand_turn     = { x = { "all", "{names} turn{s} on the raid!" },
                       v = { "all", "{names} turn{s} on the raid." } },
    brand_burns    = { x = { "me", "{who}'s brand burns you: move away!" },
                       v = { "me", "{who}'s brand burns you." } },
    brand_fades    = { x = { "me15", "The turncoat's brand fades: you are yourself again." },
                       v = { "me15", "The turncoat's brand fades." } },
    mark_all       = { x = { "all", "{npc} marks {who} as his quarry!" },
                       v = { "emote", "marks {who} as his quarry." } },
    mark_me        = { x = { "me", "You are marked: you bleed until the Huntmaster falls!" },
                       v = { "me", "You are marked as the Huntmaster's quarry." } },
    judgment_all   = { x = { "marquee", "{npc} marks {who} for judgment! Share the blow: stand within {radius} of them. Alone, it kills." },
                       v = { "emote", "levels his blade at {who}." } },
    judgment_mequee = { x = { "mequee", "Stand with your friends!" }, v = { "none", "" } },
    judgment_me    = { x = { "me", "Judgment falls on YOU in {secs} seconds! Alone it kills: stand within {radius} of a friend." },
                       v = { "me", "Marshal Thane's judgment is upon you." } },
    judgment_alone = { s = { "all", "Judgment falls on {who}, alone!" } },
    judgment_falls = { s = { "all", "Judgment falls on {names}!" } },
    shockwave_warn = { x = { "marquee", "{npc} raises the gate's iron: get {radius} paces from him!" },
                       v = { "emote", "raises the gate's iron." } },
    shockwave_hit  = { x = { "all", "{npc}'s shockwave strikes {n} of you!" },
                       v = { "emote", "brings the iron down: the shockwave rolls out." } },
    last_stand     = { x = { "marquee", "{npc} makes his last stand: his blows come faster!" },
                       v = { "emote", "makes his last stand." } },
    enrage         = { x = { "marquee", "{npc} is enraged: his blows double and his shockwaves come twice as often!" },
                       v = { "marquee", "Marshal Thane's patience ends." } },
    iron_call      = { x = { "marquee", "{npc} sounds an iron call! Stun it within {secs} seconds or a sentry answers." },
                       v = { "shout", "To me! To me!" } },
    iron_cut       = { x = { "all15", "The iron call is cut short." },
                       v = { "all15", "The iron call is cut short." } },
    iron_answered  = { s = { "all", "An Ashen Sentry answers the iron call!" } },
    thane_call     = { x = { "marquee", "Marshal Thane calls for aid: {n} Ashen Sentries answer!" },
                       v = { "shout", "Sentries! To the gate!" } },
    veyr_call      = { x = { "marquee", "Captain Veyr calls his guard: {n} Ashen Sentries answer!" },
                       v = { "shout", "Guard! To me!" } },

    -- ------------------------------------------------------------------ Venril Sathir
    venril_watches = { x = { "all", "Venril Sathir watches from {place}." },
                       v = { "all", "Venril Sathir watches from {place}." } },
    venril_hounds  = { x = { "marquee", "Venril Sathir looses his Wake Hounds in section {section}!" },
                       v = { "emote", "looses his Wake Hounds." } },
    venril_warn    = { x = { "marquee", "Venril Sathir stirs: he comes for section {section} in {secs} seconds!" },
                       v = { "marquee", "Venril Sathir stirs." } },
    venril_empty   = { x = { "all15", "Venril Sathir finds the section empty and withdraws to watch." },
                       v = { "all15", "Venril Sathir withdraws." } },
    venril_descend = { x = { "marquee", "Venril Sathir descends on section {section}: leave it or die!" },
                       v = { "marquee", "Venril Sathir descends." } },
    venril_withdraw = { x = { "all15", "Venril Sathir withdraws to watch you." },
                       v = { "all15", "Venril Sathir withdraws." } },
    venril_hurry   = { x = { "marquee", "The castle's alarm reaches Venril Sathir: he will come sooner!" },
                       v = { "all", "The castle's alarm reaches Venril Sathir." } },
    venril_taunt   = { s = { "all", "Venril Sathir: {line}" } },
    dominion       = { x = { "me", "Venril's Dominion tightens: {pct} percent." },
                       v = { "me", "Venril's Dominion tightens." } },
    -- status lines (exo status)
    st_venril_hunt = { x = { "line", "Venril Sathir hunts section {section}: leave it!" },
                       v = { "line", "Venril Sathir is hunting." } },
    st_venril_warn = { x = { "line", "Venril Sathir descends on section {section} in {time}!" },
                       v = { "line", "Venril Sathir is stirring." } },
    st_venril_watch = { x = { "line", "Venril Sathir watches from {place}; he comes for section {section} in {time}." },
                       v = { "line", "Venril Sathir is watching from {place}." } },
    st_herald      = { x = { "line", "Herald on the {lane} lane: {secs} seconds to stop it" },
                       v = { "line", "A herald is running for the signal post." } },
    st_time        = { x = { "line", "Time left: {left}.{pace}" }, v = { "line", "Time left: {left}." } },
    st_alarm       = { x = { "line", "Alarm: {alarm} / {max}. Rescues left: {rescues}." },
                       v = { "line", "The castle is {mood}. Rescues left: {rescues}." } },

    -- ------------------------------------------------------------------ stages
    oath_wake      = { s = { "all15", "The oath posts wake. The oath: {oath}" } },
    oath_readers   = { x = { "all15", "Readers, share your torn orders; one other member answers at a post (exo status)." },
                       v = { "none", "" } },
    towers_enter   = { x = { "all15", "Hold both tower standards together: one member at each (exo channel west / east), {secs} seconds of holding each, and bring down Jailer Vor." },
                       v = { "all15", "Two cold standards stand on the tower floor. Jailer Vor keeps the yard." } },
    towers_wave    = { s = { "all", "Sentries pour onto the tower floor!" } },
    channel_break  = { x = { "all", "The {side} channel breaks: {who} {why} (held {pct} percent)." },
                       v = { "all", "The {side} standard's flame gutters." } },
    channel_start  = { s = { "all15", "{who} begins channelling the {side} standard." } },
    channel_me     = { x = { "me15", "Hold still and unharmed: the {side} standard fills while both are held ({pct} percent now)." },
                       v = { "me15", "The {side} standard's flame answers you." } },
    standard_done  = { s = { "all15", "The {side} standard blazes, lit by {who}; it burns on its own now." } },
    towers_need_vor = { x = { "all", "Both standards blaze and stay lit without their holders: bring down Jailer Vor to open the way." },
                       v = { "all", "Both standards blaze, steady now without a hand on them; only Jailer Vor still keeps the yard." } },
    bell_tolls     = { x = { "all15", "A bell tolls: {beats}. {rule} Answer by a standard within {secs} seconds:" },
                       v = { "all15", "A bell tolls: {beats}. {rule}" } },
    -- the gate pikes (internal stage "winch") and the warding ring (internal kind "lever"), build 8: twelve pikes
    -- bar the gate chain and are worked loose one at a time; Venril's ward holds the last one until someone at
    -- the far end of the bridge breaks the Warding Ring as the last pike is drawn
    winch_wave     = { s = { "all", "The rattle of the pikes brings sentries running!" } },
    winch_wound    = { x = { "all15", "Every pike is loose but the last, held by Venril's ward: break the Warding Ring at the far end of the bridge, then draw the last pike." },
                       v = { "all15", "Every pike is loose but the last. At the far end of the bridge, a red ring hums." } },
    winch_enter    = { x = { "all15", "Work the gate pikes loose: {n}/{max}. Stand by them and say exo pikes." },
                       v = { "all15", "Twelve pikes bar the gate chain; {n} are loose." } },
    winch_slips    = { x = { "all", "The pike slips back: {who} {why}. That pike is lost." },
                       v = { "all", "A pike slips back into its socket." } },
    winch_turns    = { s = { "all15", "A pike comes loose: {n}/{max}." } },
    lever_back     = { x = { "all", "The ring knits whole again: nobody drew the last pike. Break it again." },
                       v = { "all", "The Warding Ring knits whole again." } },
    winch_jammed   = { x = { "me", "The pikes are jammed: clear the sentries off the pikes first." },
                       v = { "me", "The pikes will not move." } },
    winch_me       = { x = { "me15", "Hold still and unharmed for {secs} seconds." },
                       v = { "me15", "You set your weight to a pike." } },
    lever_pulled   = { x = { "all15", "{who} breaks the Warding Ring! Someone at the pikes draw the last one within {secs} seconds: {link}" },
                       v = { "all15", "{who} breaks the Warding Ring. The last pike shudders." } },
    -- the way out (build 8)
    way_open       = { x = { "all15", "The Way Out opens beyond the gate: hail it (or say exo leave beside it) to escape. It closes in {secs} seconds." },
                       v = { "emote", "opens beyond the Dreadlands gate." } },
    way_escaped    = { s = { "all15", "{who} steps through the Way Out." } },
    way_closing    = { x = { "all", "The Way Out closes in {secs} seconds!" },
                       v = { "all", "The Way Out wavers." } },
    way_left       = { s = { "all", "The Way Out closes. Left behind: {names}." } },
    -- the objective line of exo status
    obj_captains   = { x = { "line", "Defeat Captain Veyr (he takes the raid's measure), then Captain Orra." },
                       v = { "line", "Captains Veyr and Orra hold the chamber." } },
    obj_orra       = { x = { "line", "Defeat Captain Orra." }, v = { "line", "Captain Orra holds the chamber." } },
    obj_lock       = { x = { "line", "Answer the oath at a post: the readers share their torn orders, another member answers." },
                       v = { "line", "The oath posts wait for an answer." } },
    obj_towers     = { x = { "line", "Hold both standards together (west {west} percent, east {east} percent): one member at each, still and unharmed; a standard fills only while both are held.{vor}" },
                       v = { "line", "The tower standards: west {west_word}, east {east_word}." } },
    obj_winch      = { x = { "line", "Work the gate pikes loose: {n}/{max}, {secs} s each, holding still and unharmed." },
                       v = { "line", "The gate pikes: {n} of {max} loose." } },
    obj_lever      = { x = { "line", "Break the Warding Ring at the far end of the bridge; another member draws the last pike within {secs} s." },
                       v = { "line", "The last pike is held by Venril's ward." } },
    obj_gate       = { x = { "line", "Defeat Marshal Thane at the gate." }, v = { "line", "Marshal Thane bars the gate." } },
    obj_exit       = { x = { "line", "Hail the Way Out beyond the gate (or say exo leave beside it): {left} s before it closes. {out} out." },
                       v = { "line", "The Way Out is open." } },
    obj_exit_hold  = { x = { "line", "Everyone alive into the exit circle and hold for {secs} s (held {held}), or take the Way Out." },
                       v = { "line", "The Way Out is open." } },
    thane_bars     = { x = { "all15", "Marshal Thane bars the gate. Bring him down." },
                       v = { "all15", "Marshal Thane bars the gate." } },
    to_the_gate    = { x = { "all15", "To the Dreadlands gate! The Way Out waits beyond it." },
                       v = { "all15", "The Dreadlands gate stands open." } },
    thane_falls    = { x = { "all15", "Marshal Thane falls. The gate is yours: get everyone out!" },
                       v = { "all15", "Marshal Thane falls. The gate is yours." } },
    -- the Keeper's preview (the five rules stay: they are the contract)
    heroic_rule    = { x = { "line", "Heroic: enemies hit {pct} percent harder and a bell riddle waits at the standards." },
                       v = { "line", "Heroic: enemies hit {pct} percent harder, and the castle keeps more secrets." } },
}

-- The mode: a run's own (exo gm hints) when core sets text.run_mode, else the config's
text.run_mode = nil
function text.mode(cfg)
    local m = text.run_mode or (cfg and cfg.text and cfg.text.hints) or "vague"
    return m == "explicit" and "explicit" or "vague"
end

local function fill(s, f)
    return (s:gsub("{(%w+)}", function(k)
        local v = f and f[k]
        if v == nil then return "" end
        return tostring(v)
    end))
end
text.fill = fill

-- channel, text for key (nil, nil for an unknown key)
function text.get(cfg, key, f)
    local e = text.T[key]
    if not e then return nil, nil end
    local pick = e.s or (text.mode(cfg) == "explicit" and e.x or e.v)
    return pick[1], fill(pick[2], f)
end

-- Just the text (status lines, preview lines)
function text.line(cfg, key, f)
    local _, s = text.get(cfg, key, f)
    return s
end

-- Send key's line on its channel. o: { to = member client (me/me15/mequee), npc = source mob or its name
-- (emote/shout) }; f: the fields. Returns the text sent (nil for none).
function text.send(exo, key, f, o)
    local chan, s = text.get(exo.cfg, key, f)
    if not chan or chan == "none" or s == "" then return nil end
    o = o or {}
    local who = o.npc and (type(o.npc) == "string" and o.npc or o.npc:GetCleanName()) or nil
    if chan == "all" then exo.tell_all(13, s)
    elseif chan == "all15" then exo.tell_all(15, s)
    elseif chan == "marquee" then exo.marquee_all(s)
    elseif chan == "me" then exo.msg(o.to, 13, s)
    elseif chan == "me15" then exo.msg(o.to, 15, s)
    elseif chan == "mequee" then
        if exo.marquee then exo.marquee(o.to, s) else exo.msg(o.to, 13, s) end
    elseif chan == "emote" then
        if exo.emote then exo.emote(who or "Something", s) else exo.tell_all(13, (who or "Something") .. " " .. s) end
    elseif chan == "shout" then
        if exo.shout then exo.shout(who or "Someone", s) else exo.tell_all(13, (who or "Someone") .. " shouts, '" .. s .. "'") end
    else
        exo.tell_all(15, s)
    end
    return s
end

-- exo gm help (in the run and at the hub). Quiet commands (no assisted flag): state riddle report stats help pay.
text.GM_HELP = {
    "Hub (exact): exo open | exo gm | exo test | exo status  -- public (6+) / a GM launches with any group (1+) / GM-only test rules",
    "exo gm help -- this list. exo gm state -- VENRIL, KNOBS and STATE lines. exo gm stats -- today's scoreboard",
    "exo gm riddle -- the riddle's answer. exo gm report -- flush the report bucket",
    "Before the seal: exo gm size <n> -- pretend n members for adds/brands/cantors/rescues (HP follows dps)",
    "  exo gm scale <x> -- time scale. exo gm dial <x> -- difficulty dial. exo gm venril slack <x> -- his schedule x",
    "  exo gm hints vague|explicit -- the mechanic wording (any time)",
    "  exo gm pay on|off -- off: no marks, titles, records, claims (report + test stats row only)",
    "Any time: exo gm rescues <n> | clock <seconds left> | alarm <n> | dps <n> | members <n> | dc <name> | kill",
    "  exo gm skip -- finish this stage (checkpoint banks). exo gm goto <stage> (= stage) -- jump forward",
    "  exo gm cast cinder|frost|chant|brand|mark|fixate|judgment|shockwave|laststand|dominion|enrage [name]",
    "  exo gm venril off|on | watch | warn [A-D] | hunt [A-D]",
    "  exo gm end escaped|failed -- end the run now. exo gm reset -- despawn, release members, clear the run",
    "  exo gm visit seal|post1|post2|post3|west|east|pikes|ring|door|exit|keeper -- view it, facing it (visit.from or ~18 off)",
    "  exo gm visit venril [stage] -- the stage's working spot facing his vantage; a stage name shows him there",
    "  exo gm save | load -- save and reload the run state",
    "Every exo gm command is logged (gm who= cmd=); all but state/riddle/report/stats/help/pay mark the run assisted=yes.",
}

-- The castle's mood (vague status) from the alarm
function text.mood(cfg, alarm)
    local a = cfg.alarm
    if alarm >= a.guard_at then return "alert" end
    if alarm >= a.elite_at then return "roused" end
    if alarm >= a.patrol_at then return "stirring" end
    return "quiet"
end

-- A standard's state in words (vague status)
function text.fill_word(f, need)
    local p = need > 0 and f / need or 0
    if p >= 1 then return "blazing" end
    if p >= 0.5 then return "burning" end
    if p > 0 then return "flickering" end
    return "cold"
end

return text
