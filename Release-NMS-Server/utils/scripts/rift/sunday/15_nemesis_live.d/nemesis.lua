-- ============================================================================
-- NEMESIS (nemesis.lua)
-- Deploy to: lua_modules/nemesis.lua
--
-- When a rift archetype kills a player there is a small chance it escapes with a name. It then turns up in
-- other players' rifts, grows with every kill, and carries a house-funded bounty. Whoever kills it splits the
-- bounty (its own victims get nothing) and the server hears who it killed along the way.
--
-- State lives in global data buckets, which the server never caches (common/data_bucket.cpp CanCache), so
-- every rift instance reads the same values:
--   nem_index            "id,id,id"  the living nemeses
--   nem_<id>             "name=..;kills=..;total=..;shards=..;plat=..;born=..;last=..;affixes=..;lock=..;lockt=..;origin=..;otier=..;mtier=.."
--                        (id: os.time()*1000 + instance digits, so two zones never pick the same one)
--   nem_victims_<id>     "charid:name:tier;..."
--   nem_cd_<charid>      a character created one recently (expires)
--   nem_born_<instance>  this rift already created one (expires)
--   nem_test_odds / nem_force_host   GM test switches (expire)
-- Settings: nemesis_config.lua. Hooks: Rift_Anachronism.lua (slay, spawn, death), rift_core.lua (hosting),
-- Zebuxoruk 459000.lua (list and GM commands).
-- ============================================================================

local nemesis = {}
local cfg = require("nemesis_config")
local rift = require("rift_core")

local KEEP = tostring(cfg.fade_seconds + 86400)  -- bucket expiry backstop; fading is checked by nemesis.active()

-- Every player-visible string is printf-formatted by the server: escape %
local function esc(s) return (tostring(s):gsub("%%", "%%%%")) end
nemesis.esc = esc

local function world(msg) eq.world_wide_message(335, esc("[Nemesis] " .. msg)) end

-- 1234567 -> "1,234,567"
local function num(n)
    local s = tostring(math.floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end
nemesis.num = num

local function bounty_text(r)
    return string.format("%s Chronal Shards and %s platinum", num(r.shards), num(r.plat))
end

-- ----------------------------------------------------------------------------
-- Records
-- ----------------------------------------------------------------------------
local NUMBERS = { "kills", "total", "shards", "plat", "born", "last", "lock", "lockt", "otier", "mtier" }
local ORDER   = { "name", "kills", "total", "shards", "plat", "born", "last", "affixes", "lock", "lockt", "origin", "otier", "mtier" }

local function key(id)  return "nem_" .. id end
local function vkey(id) return "nem_victims_" .. id end

function nemesis.load(id)
    local raw = eq.get_data(key(id))
    if raw == nil or raw == "" then return nil end
    local r = { id = id }
    for k, v in raw:gmatch("(%w+)=([^;]*)") do r[k] = v end
    for _, f in ipairs(NUMBERS) do r[f] = tonumber(r[f]) or 0 end
    if r.mtier == 0 then r.mtier = r.otier end
    r.name, r.affixes, r.origin = r.name or "Nemesis", r.affixes or "", r.origin or ""
    return r
end

local function clean(v) return (tostring(v):gsub("[;=]", "")) end

function nemesis.save(r)
    local parts = {}
    for _, f in ipairs(ORDER) do parts[#parts + 1] = f .. "=" .. clean(r[f] or "") end
    eq.set_data(key(r.id), table.concat(parts, ";"), KEEP)
end

local function load_index()
    local ids = {}
    for id in (eq.get_data("nem_index") or ""):gmatch("%d+") do ids[#ids + 1] = tonumber(id) end
    return ids
end

local function save_index(ids)
    if #ids == 0 then eq.delete_data("nem_index") else eq.set_data("nem_index", table.concat(ids, ",")) end
end

local function add_to_index(id)
    local ids = load_index()
    ids[#ids + 1] = id
    save_index(ids)
end

local function remove_from_index(id)
    local keep = {}
    for _, other in ipairs(load_index()) do
        if other ~= id then keep[#keep + 1] = other end
    end
    save_index(keep)
end

local function forget(id)
    eq.delete_data(key(id))
    eq.delete_data(vkey(id))
    remove_from_index(id)
end

-- Victims, oldest first: { { char_id, name, tier }, ... }
function nemesis.victims(id)
    local list = {}
    for c, n, t in (eq.get_data(vkey(id)) or ""):gmatch("(%d+):([^:;]*):(%d+)") do
        list[#list + 1] = { char_id = tonumber(c), name = n, tier = tonumber(t) }
    end
    return list
end

local function add_victim(id, char_id, name, tier)
    local list = nemesis.victims(id)
    list[#list + 1] = { char_id = char_id, name = clean(name):gsub(":", ""), tier = tier }
    while #list > cfg.max_victims do table.remove(list, 1) end
    local parts = {}
    for _, v in ipairs(list) do parts[#parts + 1] = string.format("%d:%s:%d", v.char_id, v.name, v.tier) end
    eq.set_data(vkey(id), table.concat(parts, ";"), KEEP)
end

-- Living nemeses. Also fades the ones idle too long (announced once, by whichever zone notices first)
-- and drops index entries whose record is gone.
function nemesis.active()
    local list = {}
    local now = os.time()
    for _, id in ipairs(load_index()) do
        local r = nemesis.load(id)
        if r and now - r.last > cfg.fade_seconds and r.lockt < now then
            world(string.format("%s has faded back into the Fabric. Its bounty of %s is lost.", r.name, bounty_text(r)))
            forget(id)
        elseif r then
            list[#list + 1] = r
        else
            remove_from_index(id)  -- record expired on its own
        end
    end
    return list
end

-- ----------------------------------------------------------------------------
-- Helpers
-- ----------------------------------------------------------------------------
-- victim_name: the first victim's name (letters only for player names), or nil for a generated name
local function gen_name(taken, victim_name)
    local base = victim_name and victim_name:gsub("[^%a]", "")
    local use_victim = cfg.victim_names and base and #base > 0
    local name
    for _ = 1, 30 do
        if use_victim then
            name = cfg.victim_titles[math.random(1, #cfg.victim_titles)] .. " of " .. base
        else
            name = cfg.name_first[math.random(1, #cfg.name_first)] .. cfg.name_second[math.random(1, #cfg.name_second)]
                .. " " .. cfg.epithets[math.random(1, #cfg.epithets)]
        end
        if not taken[name] then return name end
    end
    return name
end

-- What one counted kill at this tier adds to the bounty
local function bounty_for(tier)
    local shards = math.floor(rift.reward_amount(tier, 1e9) * cfg.bounty_pct / 100)  -- 1e9: no speed bonus
    local plat   = math.floor(rift.REWARD.PLATINUM_PER_TIER * tier * cfg.bounty_pct / 100)
    return shards, plat
end

local function in_pool(name)
    for _, a in ipairs(cfg.affix_pool) do if a == name then return true end end
    return false
end

-- Only affixes a Nemesis may keep (drops Splitter and anything unknown)
local function filter_affixes(list)
    local out = {}
    for a in (list or ""):gmatch("[^,]+") do
        if in_pool(a) then out[#out + 1] = a end
    end
    return table.concat(out, ",")
end

local function surname(r)
    return string.format("Nemesis, %d slain", r.total)
end

function nemesis.is_nemesis(npc)
    return npc:EntityVariableExists("nemesis_id")
end

local function id_of(npc) return tonumber(npc:GetEntityVariable("nemesis_id")) end

local function zone_name()
    local ok, name = pcall(eq.get_zone_long_name)
    return (ok and name and name ~= "") and name or eq.get_zone_short_name()
end

-- ----------------------------------------------------------------------------
-- Birth
-- ----------------------------------------------------------------------------
-- victim = { char_id, name }; npc may be nil (GM test birth)
local function create(npc, victim, tier, affix_list)
    local taken = {}
    for _, r in ipairs(nemesis.active()) do taken[r.name] = true end

    -- Time-based id: two zones creating one in the same moment can't get the same number
    local id = os.time() * 1000 + (eq.get_zone_instance_id() % 100) * 10 + math.random(0, 9)
    while eq.get_data(key(id)) ~= "" do id = id + 1 end

    local shards, plat = bounty_for(tier)
    local now = os.time()
    local r = {
        id = id, name = gen_name(taken, victim.char_id > 0 and victim.name or nil), kills = 1, total = 1, shards = shards, plat = plat,
        born = now, last = now, affixes = filter_affixes(affix_list), lock = 0, lockt = 0,
        origin = zone_name(), otier = tier, mtier = tier,
    }
    nemesis.save(r)
    add_victim(id, victim.char_id, victim.name, tier)
    add_to_index(id)

    world(string.format("A Nemesis is born: %s slew %s in %s (Tier %d) and escaped. Bounty: %s.",
        r.name, victim.name, r.origin, tier, bounty_text(r)))
    return r
end

-- The GM test birth (no mob, no victim in the zone): a made-up victim nobody plays, so anyone can collect
function nemesis.create_test(tier)
    return create(nil, { char_id = 0, name = "a test victim" }, tier, "")
end

local function birth_odds()
    local o = tonumber(eq.get_data("nem_test_odds"))
    if o then return o, true end
    return cfg.birth_pct, false
end

-- Rift_Anachronism event_slay: npc killed `other`
function nemesis.on_slay(npc, other)
    if not rift.in_rift() then return end
    if other == nil or not other.valid or not other:IsClient() then return end
    local client = other:CastToClient()

    if nemesis.is_nemesis(npc) then
        nemesis.on_kill(npc, client)
        return
    end
    if npc:EntityVariableExists("nemesis_escaping") then return end
    local affixes = require("champion_affixes")
    if affixes.is_summoned(npc) then return end

    local odds, test = birth_odds()
    if math.random() * 100 >= odds then return end

    local char_id = client:CharacterID()
    local instance_id = eq.get_zone_instance_id()
    if not test then
        if eq.get_data("nem_cd_" .. char_id) ~= "" then return end
        if cfg.one_per_rift and eq.get_data("nem_born_" .. instance_id) ~= "" then return end
    end
    if #nemesis.active() >= cfg.max_active then return end

    local r = create(npc, { char_id = char_id, name = client:GetCleanName() }, rift.get_tier(), affixes.get(npc) or "")
    eq.set_data("nem_cd_" .. char_id, "1", tostring(cfg.victim_cooldown))
    eq.set_data("nem_born_" .. instance_id, "1", "3600")

    -- It leaves a moment later (removing it inside the kill itself isn't safe)
    npc:SetEntityVariable("nemesis_escaping", "1")
    npc:WipeHateList()
    rift.announce(13, esc(string.format("%s laughs over %s's body and tears free of the Fracture. It has a name now: %s.",
        npc:GetCleanName(), client:GetCleanName(), r.name)))
    eq.set_timer("nemesis_escape", 1500, npc)
end

-- ----------------------------------------------------------------------------
-- Growth: a Nemesis kills a player in the rift it is visiting
-- ----------------------------------------------------------------------------
function nemesis.on_kill(npc, client)
    local id = id_of(npc)
    local r = id and nemesis.load(id)
    if not r then return end

    local tier = rift.get_tier()
    r.total = r.total + 1
    r.last  = os.time()
    add_victim(id, client:CharacterID(), client:GetCleanName(), tier)

    local grew = false
    if rift.nemesis_rift_kills() < cfg.growth_per_rift and r.kills < cfg.max_growth_kills then
        rift.nemesis_count_kill()
        local shards, plat = bounty_for(tier)
        r.kills, r.shards, r.plat = r.kills + 1, r.shards + shards, r.plat + plat
        r.mtier = math.max(r.mtier, tier)
        grew = true
    end
    nemesis.save(r)
    npc:ChangeLastName(surname(r))

    if grew then
        rift.announce(13, esc(string.format("%s claims %s and grows stronger. Slain: %d. Bounty: %s.",
            r.name, client:GetCleanName(), r.total, bounty_text(r))))
    else
        rift.announce(13, esc(string.format("%s claims %s. Slain: %d.", r.name, client:GetCleanName(), r.total)))
    end
end

-- ----------------------------------------------------------------------------
-- Hosting: rift_core asks when a fresh rift starts
-- ----------------------------------------------------------------------------
-- Picks and locks a free Nemesis for this rift. Returns id and the progress percent it arrives at, or nil.
function nemesis.claim_for_rift(instance_id, lock_until, tier)
    local forced = eq.get_data("nem_force_host") ~= ""
    if not forced and math.random(1, 100) > cfg.host_pct then return nil end

    -- Only rifts at least min_host_pct of the deepest tier that fed its bounty, so a bounty fed at
    -- Tier 500 can't be collected cheaply in a Tier 1 rift
    local now, free = os.time(), {}
    for _, r in ipairs(nemesis.active()) do
        if r.lockt < now and tier >= math.floor(r.mtier * cfg.min_host_pct / 100) then free[#free + 1] = r end
    end
    if #free == 0 then return nil end

    local r = free[math.random(1, #free)]
    r.lock, r.lockt = instance_id, lock_until
    nemesis.save(r)
    if forced then
        eq.delete_data("nem_force_host")
        return r.id, 1
    end
    return r.id, math.random(cfg.spawn_at[1], cfg.spawn_at[2])
end

-- Still alive and locked to this rift? Another rift may have claimed it in the same moment (last write
-- wins; the loser sees this as false when its turn comes), or it may have died or faded meanwhile.
function nemesis.still_ours(id, instance_id)
    local r = nemesis.load(id)
    return r ~= nil and r.lock == instance_id
end

-- event_spawn reads this to know which Nemesis it is
nemesis.pending = nil

-- Rift_Anachronism event_spawn for the Nemesis body. Returns the id it should become, or nil to depop.
-- A zone that shut down cleanly restores its quest-spawned NPCs with their entity variables, so a restored
-- body carries nemesis_id but nemesis.pending is not set.
function nemesis.body_id(npc)
    if nemesis.pending then return nemesis.pending end
    local id = tonumber(npc:GetEntityVariable("nemesis_id"))
    if not id or not nemesis.still_ours(id, eq.get_zone_instance_id()) then return nil end
    for other in eq.get_entity_list():GetNPCList().entries do
        if other.valid and other:GetID() ~= npc:GetID() and other:GetEntityVariable("nemesis_id") == tostring(id) then
            return nil  -- already here
        end
    end
    return id
end

function nemesis.spawn(id, x, y, z, h)
    nemesis.pending = id
    local ok, npc = pcall(eq.spawn2, cfg.npc_type, 0, 0, x, y, z, h)
    nemesis.pending = nil
    -- spawn2 returns an invalid mob (not nil) when it can't spawn: no npc_types row, or a zone resuming from
    -- its saved state (the restored body then comes back on its own)
    if not ok or not npc or not npc.valid then
        pcall(eq.debug, esc("[Nemesis] spawn of " .. tostring(id) .. " did not happen: " .. tostring(npc)))
        return nil
    end
    local r = nemesis.load(id)
    if r then
        rift.announce(13, esc(string.format("The air turns cold. %s, a Nemesis that has slain %d, has found your Fracture! Bounty: %s.",
            r.name, r.total, bounty_text(r))))
        rift.announce(15, "Killing it is optional; it gives no extra time.")
    end
    return npc
end

-- Rift_Anachronism event_spawn, for the Nemesis body (after the random look is applied)
function nemesis.init(npc, id)
    local r = nemesis.load(id)
    if not r then
        eq.set_timer("rift_depop", 100, npc)
        return
    end
    npc:SetEntityVariable("nemesis_id", tostring(id))
    npc:TempName((string.gsub(r.name, " ", "_")))

    local tier = rift.get_tier()
    rift.apply_tier_scaling(npc, tier, true)

    local k = math.min(r.kills, cfg.max_growth_kills)
    -- Percent of the same-tier Guardian, converted from the Executioner body it starts as
    local hp_factor  = cfg.guardian_hp_ratio  * (cfg.hp_pct_base  + cfg.hp_pct_per_kill  * k) / 100
    local dmg_factor = cfg.guardian_hit_ratio * (cfg.hit_pct_base + cfg.hit_pct_per_kill * k) / 100
    npc:ModifyNPCStat("max_hp",  tostring(math.floor(npc:GetMaxHP() * hp_factor)))
    npc:ModifyNPCStat("min_hit", tostring(math.floor(npc:GetMinDMG() * dmg_factor)))
    npc:ModifyNPCStat("max_hit", tostring(math.floor(npc:GetMaxDMG() * dmg_factor)))

    -- Affixes: the ones it was born with (always), topped up to a champion's count for this tier plus
    -- cfg.affix_bonus, plus one per
    -- cfg.affix_every kills. Only the born ones are kept between visits.
    local affixes = require("champion_affixes")
    local list, have = {}, {}
    for a in r.affixes:gmatch("[^,]+") do
        if not have[a] then list[#list + 1], have[a] = a, true end
    end
    local want = math.max(#list, affixes.count_for_tier(tier) + (cfg.affix_bonus or 0))
        + math.min(math.floor(k / cfg.affix_every), cfg.affix_max_extra)
    local pool = {}
    for _, a in ipairs(cfg.affix_pool) do if not have[a] then pool[#pool + 1] = a end end
    while #list < want and #pool > 0 do
        local a = table.remove(pool, math.random(1, #pool))
        list[#list + 1], have[a] = a, true
    end
    local joined = table.concat(list, ",")
    if #list > 0 then
        npc:SetEntityVariable("champion_affix", joined)
        if have.Juggernaut then
            for _, ability in ipairs({ SpecialAbility.unstunable, SpecialAbility.unsnareable, SpecialAbility.unslowable,
                                       SpecialAbility.unmezable, SpecialAbility.uncharmable, SpecialAbility.unfearable }) do
                npc:SetSpecialAbility(ability, 1)
            end
            local mult = require("rift_config").champion.juggernaut.hp_mult or 1
            npc:ModifyNPCStat("max_hp", tostring(math.floor(npc:GetMaxHP() * mult)))
        end
        eq.set_timer("affix_pulse", require("rift_config").champion.pulse_ms, npc)
    end

    npc:ChangeLastName(surname(r))
    npc:Heal()
end

-- ----------------------------------------------------------------------------
-- Death: pay the bounty and tell the server
-- ----------------------------------------------------------------------------
function nemesis.on_death(npc)
    local id = id_of(npc)
    local r = id and nemesis.load(id)
    if not r then
        -- Faded or cleared while it was here: nothing left to pay
        rift.nemesis_gone()
        rift.announce(13, "The Nemesis comes apart, but its bounty is already gone.")
        return
    end
    local victims = nemesis.victims(id)
    forget(id)  -- before paying, so nothing can pay it twice
    rift.nemesis_gone()
    local was_victim = {}
    for _, v in ipairs(victims) do was_victim[v.char_id] = true end

    local present, eligible = {}, {}
    for client in eq.get_entity_list():GetClientList().entries do
        if client.valid then
            present[#present + 1] = client:GetCleanName()
            if not was_victim[client:CharacterID()] then eligible[#eligible + 1] = client end
        end
    end

    -- Victims named once each, in the order they fell
    local names, seen = {}, {}
    for _, v in ipairs(victims) do
        if v.char_id == 0 or not seen[v.char_id] then
            seen[v.char_id] = true
            names[#names + 1] = v.name
        end
    end
    local where = string.format("%s (Tier %d)", zone_name(), rift.get_tier())
    local slayer_names = {}
    for i = 1, math.min(#present, 8) do slayer_names[i] = present[i] end
    local slayers = table.concat(slayer_names, ", ")
    if #present > 8 then slayers = slayers .. string.format(" and %d more", #present - 8) end

    -- World messages stop at 512 characters: name as many victims as fit
    local function victims_text(count)
        local shown = {}
        for i = 1, count do shown[i] = names[i] end
        local text = table.concat(shown, ", ")
        if #names > count then text = text .. string.format(" and %d more", #names - count) end
        return text
    end
    local shown_count = math.min(#names, cfg.announce_names)
    local function fit(build)
        local count = shown_count
        local msg = build(victims_text(count))
        while #msg > 480 and count > 1 do
            count = count - 1
            msg = build(victims_text(count))
        end
        return msg
    end

    if #eligible == 0 then
        rift.announce(13, esc(string.format("%s is destroyed, but everyone here fell to it once. Nobody can claim its bounty.", r.name)))
        world(fit(function(v) return string.format("%s, a Nemesis that slew %d, was destroyed by %s in %s. Nobody could claim its bounty. Its victims: %s.",
            r.name, r.total, slayers, where, v) end))
        return
    end

    local shards = math.floor(r.shards / #eligible)
    local plat   = math.floor(r.plat / #eligible)
    local currency_id, currency_name = rift.REWARD.CURRENCY_ID, rift.REWARD.CURRENCY_NAME
    for _, client in ipairs(eligible) do
        if shards > 0 then client:AddAlternateCurrencyValue(currency_id, shards) end
        if plat > 0 then client:AddMoneyToPP(0, 0, 0, plat, true) end
        client:Message(15, esc(string.format("Your share of %s's bounty: %s %s and %s platinum.",
            r.name, num(shards), currency_name, num(plat))))
    end
    if #eligible < #present then
        rift.announce(15, "Those it had slain before take no share of its bounty.")
    end

    world(fit(function(v) return string.format("%s, a Nemesis that slew %d, was destroyed by %s in %s! Bounty paid: %s. Its victims: %s.",
        r.name, r.total, slayers, where, bounty_text(r), v) end))
end

-- ----------------------------------------------------------------------------
-- Zebuxoruk: the bounty list and GM commands
-- ----------------------------------------------------------------------------
local function ago(seconds)
    if seconds < 3600 then return string.format("%d minutes", math.max(1, math.floor(seconds / 60))) end
    if seconds < 86400 then return string.format("%d hours", math.floor(seconds / 3600)) end
    return string.format("%d days", math.floor(seconds / 86400))
end

function nemesis.list(client)
    local list = nemesis.active()
    if #list == 0 then
        client:Message(15, "No Nemesis hunts the Fractures right now.")
        return
    end
    local now = os.time()
    client:Message(15, string.format("Nemeses hunting the Fractures (%d):", #list))
    for _, r in ipairs(list) do
        local hunting = r.lockt > now and " It is inside a Fracture right now." or ""
        client:Message(15, esc(string.format("  %s: slain %d, last kill %s ago. Bounty: %s.%s",
            r.name, r.total, ago(now - r.last), bounty_text(r), hunting)))
    end
    client:Message(15, "A Nemesis may find any Fracture, at any tier, and grows to match it. Those it has slain cannot claim its bounty.")
end

local function gm_help(client)
    client:Message(15, "GM: gm nemesis birth [tier] | gm nemesis host | gm nemesis odds <percent> | gm nemesis list | gm nemesis clear")
end

-- Returns true when the message was a GM nemesis command
function nemesis.gm(client, msg)
    if not msg:lower():find("^gm nemesis") then return false end
    if client:Admin() < cfg.gm_status then return false end
    local m = msg:lower()

    if m:find("^gm nemesis birth") then
        local tier = tonumber(m:match("birth (%d+)")) or math.max(1, rift.get_deepest(client:CharacterID()))
        tier = math.min(math.max(tier, 1), rift.MAX_TIER)
        local r = nemesis.create_test(tier)
        client:Message(15, esc(string.format("GM: created Nemesis %d, %s (Tier %d, bounty %s). Its victim is made up, so you can collect.",
            r.id, r.name, tier, bounty_text(r))))
    elseif m:find("^gm nemesis host") then
        eq.set_data("nem_force_host", "1", tostring(cfg.test_seconds))
        client:Message(15, "GM: the next rift anyone opens hosts a free Nemesis; it arrives after the first kill (progress 1%%). Expires in 1 hour.")
    elseif m:find("^gm nemesis odds") then
        local pct = tonumber(m:match("odds (%d+)"))
        if pct == nil then gm_help(client) return true end
        if pct <= 0 then
            eq.delete_data("nem_test_odds")
            client:Message(15, "GM: birth odds back to normal.")
        else
            eq.set_data("nem_test_odds", tostring(pct), tostring(cfg.test_seconds))
            client:Message(15, string.format("GM: birth odds %d%%%% for 1 hour (also skips the per-character and per-rift limits).", pct))
        end
    elseif m:find("^gm nemesis list") then
        local now = os.time()
        local list = nemesis.active()
        client:Message(15, string.format("GM: %d alive (max %d). Odds override: %s. Host switch: %s.", #list, cfg.max_active,
            eq.get_data("nem_test_odds") ~= "" and eq.get_data("nem_test_odds") .. "%%" or "off",
            eq.get_data("nem_force_host") ~= "" and "on" or "off"))
        for _, r in ipairs(list) do
            client:Message(15, esc(string.format("  #%d %s: kills %d (counted %d), bounty %s, affixes [%s], born %s Tier %d, lock %s",
                r.id, r.name, r.total, r.kills, bounty_text(r), r.affixes, r.origin, r.otier,
                r.lockt > now and string.format("instance %d for %ds", r.lock, r.lockt - now) or "none")))
        end
    elseif m:find("^gm nemesis clear") then
        local n = 0
        for _, id in ipairs(load_index()) do
            eq.delete_data(key(id))
            eq.delete_data(vkey(id))
            n = n + 1
        end
        eq.delete_data("nem_index")
        eq.delete_data("nem_test_odds")
        eq.delete_data("nem_force_host")
        client:Message(15, string.format("GM: removed %d Nemesis records and the test switches.", n))
    else
        gm_help(client)
    end
    return true
end

return nemesis
