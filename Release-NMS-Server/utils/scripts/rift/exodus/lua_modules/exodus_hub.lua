-- ============================================================================
-- EXODUS HUB (exodus_hub.lua)
-- Deploy to: lua_modules/exodus_hub.lua
-- VF 2026-12-16: Exodus has no NPC of its own. The Herald of Events (npc 1210100, The Void; its script is
-- seb_siege/quests/thevoida/1210100.lua) is the hub for every event and hands Exodus's part to this module:
-- hub.on_spawn / hub.on_enter (claim greeting box), hub.claim (paid on any hail), hub.menu_link (the [Exodus]
-- entry of the Herald's hail menu) and hub.on_say (the "exo ..." GM commands and the "exodus ..." links).
-- Pitches the escape, previews the roster, launches a private Karnor instance for the hailer's raid or group,
-- sends players back in, retires them, and shows the records.
-- ============================================================================

local cfg = require("exodus_config")
local hub = {}

-- Pay and core load lazily: the hub must work while they are still being written, and pay needs core as `exo`.
local function exo() return require("exodus_core") end
local function pay() return require("exodus_pay") end

-- Every Exodus link says "exodus <word>" (the Herald hosts other events whose words, "return" and "records",
-- would otherwise clash); it shows only the word
local function link(word) return "[" .. eq.say_link("exodus " .. word, true, word) .. "]" end

-- Player-visible text is printf-formatted by the client: double any % that dynamic text might carry.
local function tell(client, text) client:Message(15, (tostring(text):gsub("%%", "%%%%"))) end
-- VF rule (Void NPCs): Exodus's lines come as tells to the one player, so previews and records do not spam The Void
local function say(npc, client, text)
    client:Message(257, (string.format("%s tells you, '%s'", npc:GetCleanName(), tostring(text)):gsub("%%", "percent")))
end

-- GM switch (data bucket exo_mode): unset or "gm" = only a GM launches, and anyone in the GM's raid or group
-- comes (at least cfg.gm_min_roster); "on" = everyone, public rules; "test" = GM only with test rules.
local function mode()
    local m = eq.get_data("exo_mode")
    if m == "on" or m == "test" then return m end
    return "gm"
end
local function is_gm(client) return client:Admin() >= cfg.gm_status end
local function active_instance(client)
    return tonumber(eq.get_data("exo_active_" .. client:CharacterID()))
end
-- Hailing, launching: everyone when open, else GMs; a member of a run (a GM-launched one) may still return,
-- retire and claim
-- Heroic launches: open to everyone once cfg.pay.heroic_enabled; before that, test mode, or a GM leading in gm mode
-- (so GMs can trial Heroic with ordinary members while the public still cannot; it pays no Heroic multiplier
-- until heroic_enabled)
local function may_heroic(client)
    return cfg.pay.heroic_enabled or mode() == "test" or (mode() == "gm" and is_gm(client))
end
local function may_use(client) return mode() == "on" or is_gm(client) or active_instance(client) ~= nil end
local function min_roster()
    local m = mode()
    if m == "test" then return cfg.test.min_roster end
    if m == "gm" then return cfg.gm_min_roster or 1 end
    return cfg.min_roster
end

-- Solo, or the group/raid leader
local function may_begin(client)
    if client:IsRaidGrouped() then
        local raid = client:GetRaid()
        if raid.valid and not raid:IsLeader(client) then return false end
    elseif client:IsGrouped() then
        local group = client:GetGroup()
        if group.valid and not group:IsLeader(client) then return false end
    end
    return true
end

-- The speaker plus raid/group members within party_range of the NPC. Members who already have a run or may
-- not use the NPC stay behind (`skipped`); members out of range are only counted (`far`).
local function party_of(npc, client)
    -- gm mode: the GM's raid or group comes whatever their status; test and open: as may_use says
    local gm_party = mode() == "gm" and is_gm(client)
    local party, skipped, seen, far = { client }, {}, { [client:CharacterID()] = true }, 0
    local function add(m)
        if not (m and m.valid) or seen[m:CharacterID()] then return end
        seen[m:CharacterID()] = true
        if m:CalculateDistance(npc) > cfg.party_range then far = far + 1; return end
        if not (gm_party or may_use(m)) or active_instance(m) then skipped[#skipped + 1] = m:GetCleanName(); return end
        party[#party + 1] = m
    end
    if client:IsRaidGrouped() then
        local raid = client:GetRaid()
        if raid.valid then
            for i = 0, 71 do add(raid:GetMember(i)) end
        end
    elseif client:IsGrouped() then
        local group = client:GetGroup()
        if group.valid then
            for i = 0, 5 do
                local m = group:GetMember(i)
                if m.valid and m:IsClient() then add(m:CastToClient()) end
            end
        end
    end
    return party, skipped, far
end

-- (core's exo.rescue_pool: base + floor(n / per_chars), at least min; test mode at least test.min_rescues)
local function rescue_pool(n)
    local rc = cfg.rescue
    local pool = math.max(rc.min or 0, rc.base + math.floor(n / rc.per_chars))
    if (eq.get_data("exo_mode") or "") == "test" and cfg.test.min_rescues then pool = math.max(pool, cfg.test.min_rescues) end
    return pool
end

local function mmss(seconds)
    seconds = math.floor(tonumber(seconds) or 0)
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function cap(s) return s:sub(1, 1):upper() .. s:sub(2) end

local function show_records(client)
    local id = client:CharacterID()
    for _, difficulty in ipairs({ "normal", "heroic" }) do
        for _, b in ipairs(cfg.size_brackets) do
            local best = eq.get_data("exo_best_" .. difficulty .. "_" .. b.name) or ""
            local mine = eq.get_data("exo_mybest_" .. difficulty .. "_" .. b.name .. "_" .. id) or ""
            local label = cap(difficulty) .. " " .. b.name
            local rating, secs, names = best:match("^([^|]*)%|([^|]*)%|(.-)%|[^|]*$")
            local line = rating and string.format("%s record: %s in %s, %s.", label, cap(rating), mmss(secs), names)
                or (label .. " record: none yet.")
            -- (pay.record stores rating|seconds|names|epoch; was matched as two fields, so it always read "none")
            local mr, ms = mine:match("^([^|]*)%|([^|]*)")
            line = line .. (mr and string.format(" Your best: %s in %s.", cap(mr), mmss(ms)) or " Your best: none.")
            tell(client, line)
        end
    end
    local last = eq.get_data("exo_last_" .. id) or ""
    if last ~= "" then tell(client, "Your last run: " .. last) end
end

local function preview(npc, client)
    local party, skipped, far = party_of(npc, client)
    local n, lo, hi = #party, min_roster(), cfg.max_roster
    local verdict = n < lo and string.format("too few: you need at least %d", lo)
        or n > hi and string.format("too many: at most %d can go", hi) or "within the limits"
    say(npc, client, string.format("%d would go (minimum %d, maximum %d): %s. Rescue pool: %d.", n, lo, hi, verdict, rescue_pool(n)))
    if #skipped > 0 then
        say(npc, client, table.concat(skipped, ", ") .. " stay" .. (#skipped == 1 and "s" or "") .. " behind: a run already going, or not yet allowed in.")
    end
    if far > 0 then say(npc, client, string.format("%d more stand too far from me to be taken.", far)) end
    client:Message(15, "The rules:")
    tell(client, "1. The clock starts when the leader touches the seal, after the first captain measures your strength.")
    tell(client, string.format("2. One clock for everyone: %d minutes, never paused.", math.floor(cfg.run_seconds / 60)))
    tell(client, "3. Rescues are shared: a fallen member is dragged back until the pool runs dry.")
    tell(client, string.format("4. Chronal Marks are banked at %d checkpoints; fall short and you keep what was banked.", #cfg.pay.checkpoints))
    tell(client, "5. To clear it, everyone still in the run must stand alive in the exit circle together.")
    local heroic = require("exodus_text").line(cfg, "heroic_rule", { pct = math.floor((cfg.heroic.hit_mult - 1) * 100 + 0.5) })
    if cfg.pay.heroic_enabled or mode() == "test" then
        heroic = heroic .. string.format(" It pays %s times as much.", tostring(cfg.heroic.pay_mult))
    elseif may_heroic(client) then
        heroic = heroic .. " Not open to the public yet: a GM may launch it to test (no Heroic pay bonus)."
    else
        heroic = heroic .. " It is not open yet."
    end
    tell(client, heroic)
end

local function launch(npc, client, difficulty)
    if mode() ~= "on" and not is_gm(client) then
        say(npc, client, "Only a GM can begin the escape now.")
        return
    end
    if difficulty == "heroic" and not may_heroic(client) then
        say(npc, client, "Heroic is not open yet.")
        return
    end
    if active_instance(client) then
        say(npc, client, "Your escape is still going. " .. link("return") .. " to it, or " .. link("retire") .. " from it.")
        return
    end
    if not may_begin(client) then
        say(npc, client, "Only your leader can begin the escape for your party.")
        return
    end
    local party, skipped = party_of(npc, client)
    local n, lo, hi = #party, min_roster(), cfg.max_roster
    if n < lo then
        say(npc, client, string.format("The castle will not wake for so few. You need at least %d, and %d would go.", lo, n))
        return
    elseif n > hi then
        say(npc, client, string.format("Too many. At most %d can go, and %d would.", hi, n))
        return
    end
    local z = cfg.zone
    local instance_id = eq.create_instance(z.short_name, z.version, cfg.instance_seconds)
    if instance_id <= 0 then
        say(npc, client, "The castle will not open. Try again in a moment.")
        return
    end
    local parts = {}
    for _, m in ipairs(party) do
        parts[#parts + 1] = m:CharacterID() .. ":" .. m:GetCleanName() .. ":" .. m:AccountID()
    end
    local ttl = tostring(cfg.instance_seconds)
    eq.delete_data("exo_state_" .. instance_id)   -- (instance ids are reused: never a previous run's state)
    eq.set_data("exo_run_" .. instance_id,
        difficulty .. "|" .. mode() .. "|" .. client:CharacterID() .. "|" .. table.concat(parts, ","), ttl)
    say(npc, client, string.format("%s escape: %d of you, %d rescues in the pool. Go, and be quick.", cap(difficulty), n, rescue_pool(n)))
    if #skipped > 0 then
        say(npc, client, table.concat(skipped, ", ") .. " stay" .. (#skipped == 1 and "s" or "") .. " behind.")
    end
    local s = cfg.spots.arrive
    for _, m in ipairs(party) do
        eq.assign_to_instance_by_char_id(instance_id, m:CharacterID())
        eq.set_data("exo_active_" .. m:CharacterID(), tostring(instance_id), ttl)
        m:MovePCInstance(z.zone_id, instance_id, s[1], s[2], s[3], s[4])
    end
end

local function return_to_run(npc, client)
    local id, char_id = active_instance(client), client:CharacterID()
    if id and eq.check_instance_by_char_id(id, char_id) then
        local s, z = cfg.spots.arrive, cfg.zone
        client:MovePCInstance(z.zone_id, id, s[1], s[2], s[3], s[4])
    else
        eq.delete_data("exo_active_" .. char_id)
        say(npc, client, "You have nothing to return to.")
    end
end

local function retire(npc, client)
    local id = active_instance(client)
    if id then
        eq.delete_data("exo_active_" .. client:CharacterID())
        eq.remove_from_instance_by_char_id(id, client:CharacterID())
        say(npc, client, "Then your escape ends here. The marks you banked will be paid when the run ends.")
    else
        say(npc, client, "You have no escape to retire from.")
    end
end

-- Build 14: a member with a pending claim (paid while away from an Exodus that ended) is greeted by name and
-- paid when they come near the hub NPC (an NPC proximity box: event_enter), as well as on any hail.
-- (The Herald must be repopped once after this is first deployed to pick up the box.)
function hub.on_spawn(npc)
    local r = cfg.keeper_greet_radius or 40
    eq.set_proximity(npc:GetX() - r, npc:GetX() + r, npc:GetY() - r, npc:GetY() + r)
end

function hub.on_enter(npc, client)
    if not client then return end
    local amount, titles = pay().pending(client:CharacterID())
    if amount <= 0 and not titles then return end
    say(npc, client, client:GetCleanName() .. ", your raid's escape is settled. I hold your share: take it.")
    pay().claim(exo(), client)
end

-- Any hail at the hub pays a pending claim (and its titles), whatever the mode: a member of a GM's gm-mode run
-- collects even while they may not start a run themselves
function hub.claim(client)
    return pay().claim(exo(), client)
end

-- The [Exodus] entry for the Herald's hail menu, or nil when Exodus is not open to this client
function hub.menu_link(client)
    if may_use(client) then return "[" .. eq.say_link("exodus", true, "Exodus") .. "]" end
    return nil
end

-- Returns true when the words were Exodus's (the Herald then stops), false to let the Herald go on
function hub.on_say(npc, client, message)
    local msg = message:lower()
    local cmd = msg:match("^%s*(.-)%s*$")

    if is_gm(client) and cmd:find("^exo ") then
        -- the mode switch is an exact command only (exo gm stats and other exo gm ... commands never flip it)
        if cmd == "exo gm help" then
            for _, line in ipairs(require("exodus_text").GM_HELP) do tell(client, line) end
            return true
        end
        if cmd:find("^exo gm stats") then
            local report = require("exodus_report")
            local key = report.stats_key(os.time())
            for _, line in ipairs(report.stats_lines(eq.get_data(key) or "", key)) do tell(client, line) end
            return true
        end
        local m = mode()
        local set = ({ ["exo open"] = "on", ["exo gm"] = "gm", ["exo test"] = "test" })[cmd]
        if set then m = set; eq.set_data("exo_mode", m) end
        if set or cmd == "exo status" then
            tell(client, "Exodus is " .. (m == "on" and "OPEN to everyone" or m == "test" and "in TEST mode (GM only)"
                or "GM ONLY (a GM launches; the GM's group or raid comes, 1 or more)")
                .. ". Say exo open, exo gm, exo test, exo status or exo gm help.")
        end
        return true
    end

    local sub = cmd:match("^exodus%s*(.*)$")
    if not sub then return false end
    if not may_use(client) then
        say(npc, client, "The seal is not yet mine to give. Return another day.")
        return true
    end

    if sub == "" then
        say(npc, client, string.format("%s. The Seal of Sathir was stolen back from Venril's chamber, and Karnor's castle wakes around it. "
            .. "You have %d minutes to get out.", client:GetCleanName(), math.floor(cfg.run_seconds / 60)))
        pay().claim(exo(), client)
        local links = link("preview") .. " " .. link("launch normal") .. " " .. link("launch heroic") .. " " .. link("records")
        if active_instance(client) then links = links .. " " .. link("return") .. " " .. link("retire") end
        say(npc, client, "Choose: " .. links)
    elseif sub:find("^preview") then
        preview(npc, client)
    elseif sub:find("^launch normal") then
        launch(npc, client, "normal")
    elseif sub:find("^launch heroic") then
        launch(npc, client, "heroic")
    elseif sub:find("^records") then
        show_records(client)
    elseif sub:find("^return") then
        return_to_run(npc, client)
    elseif sub:find("^retire") then
        retire(npc, client)
    end
    return true
end

return hub
