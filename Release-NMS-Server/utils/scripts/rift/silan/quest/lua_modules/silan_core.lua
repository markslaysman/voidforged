-- ============================================================================
-- The Shifting Canopy | Silan Breach (rzsilan). Drafted by GPT, wired by Claude 2026-12-19.
-- Character buckets. Step is the active chapter. Step 7 plus the flag is complete.
-- Items 980200-980209, quest mobs 1230900-1230911 (utils/scripts/rift/silan/quest/silan_quest.sql).
-- ============================================================================
local S = {}
local journal = require("silan_journal")
S.items = {
    writ = 980200,       -- Triune Writ
    hide = 980201,       -- Rendor hide
    fang = 980202,       -- Ragus fang
    shell = 980203,      -- Cray shell
    talon = 980204,      -- Javing talon
    core = 980205,       -- Rogue Karavan scout drone core
    stone = 980206,      -- Echo of the High Syndic's quest echo-stone
    lens = 980207,       -- Surveyor's Lens
    gland = 980208,      -- Kipee pheromone gland
    key = 980209,        -- Seam Key
}
S.camp = { -1073.0, 80.0, 104.7, 0.0 } -- camp centre beside Chiang (user pick 2026-12-19)
S.desert = { 912, -2068.9, -1.2, 29.3, 0 } -- rzdesert safe point
S.walk_gate = false -- user 2026-12-19: Guilan translocator only, no walk-through gate
S.scar = nil   -- set below: require("silan_scar")
S.sites = { [1] = true, [2] = true, [3] = true, [4] = true } -- Goo seep spawn groups silan_quest_seep_1..4
S.chapters = {
    [0] = { "Across the Seam", "Seek the Herald of the Triune at the Breach Scar." },
    [1] = { "Across the Seam", "Hand your Triune Writ to Chiang the Strong." },
    [2] = { "Calibration", "Bring Chiang a rendor hide, ragus fang, cray shell and javing talon." },
    [3] = { "Two Camps", "Report to both envoys." },
    [4] = { "Echo in the Throne Room", "Bring the High Syndic's echo-stone to Aryu Ken." },
    [5] = { "Red Blades", "Bring me the Surveyor's Lens from Arken." },
    [6] = { "Scouts in the Jungle", "Take six kipee pheromone glands to Faecan Delared." },
    [7] = { "The Breach Warden", "Ask Chiang about the Breach Warden." },
}

local function link(text) return "[" .. eq.say_link(text, true, text) .. "]" end

function S.say(npc, lines, key, fields)
    local text = assert(lines[key], key)
    text = text:gsub("{(%w+)}", fields or {})
    npc:Say((text:gsub("%[([^%]]+)%]", link)))
end

function S.get(client, name)
    return client:GetBucket("silan_" .. name) or ""
end

function S.put(client, name, value)
    client:SetBucket("silan_" .. name, tostring(value))
end

function S.step(client)
    -- A run that ended while this character was away (logged out, zoned) leaves a stale token: clear it.
    if S.get(client, "encounter") ~= "" and S.scar and not S.scar.warden_up() then
        client:DeleteBucket("silan_encounter")
    end
    local raw = S.get(client, "step")
    if raw == "" then return 0 end
    local n = tonumber(raw)
    if n and S.chapters[n] then return n end
    return -1 -- never restart corrupted progress
end

function S.flagged(client) return S.get(client, "frontier_flag") == "1" end
function S.may_travel(client)
    return S.flagged(client) and client:GetBucket("nms_hailstone") == "1"
        and S.desert and #S.desert == 5
end
function S.sync(client, npc, loot_id)
    journal.sync(S, client, npc, loot_id)
end
function S.has(client, name) return S.get(client, name) == "1" end
function S.advance(client, step) S.put(client, "step", step) end
function S.count(client, key) return tonumber(S.get(client, key)) or 0 end
function S.valid(id) return type(id) == "number" and id > 0 end

function S.orders(client)
    local n = S.step(client)
    local row = S.chapters[n] or S.chapters[0]
    local hint = row[2]
    if n == 3 then
        if S.has(client, "kami") then hint = "The Karavan Envoy still needs your report."
        elseif S.has(client, "karavan") then hint = "The Kami Envoy still needs your report." end
    elseif n == 7 then
        if S.has(client, "victory") then hint = "Report your victory to Chiang the Strong."
        elseif S.get(client, "encounter") ~= "" then hint = "Defeat the Breach Warden at the Scar."
        elseif S.has(client, "key") then hint = "Take the Seam Key to the Herald at the Scar." end
    end
    return { step = "step " .. math.max(1, n) .. " of The Shifting Canopy, " .. row[1], hint = hint }
end

-- A nil ID must never turn a partial requirement into a successful trade.
function S.take(e, names)
    local check = {}
    for i, name in ipairs(names) do
        if not S.valid(S.items[name]) then return false end
        check["item" .. i] = S.items[name]
    end
    if #names == 0 or #names > 4 then return false end
    return require("items").check_turn_in(e.trade, check)
end

-- Allow multiple trades for glands and cores. Bound the loop even on a bad hand-in adapter.
function S.collect(e, name, bucket, needed)
    local old = S.count(e.other, bucket)
    local n = old
    while n < needed and S.take(e, {name}) do n = n + 1 end
    if n == old then return nil end
    S.put(e.other, bucket, n)
    return n
end

function S.report(client, side)
    if S.step(client) ~= 3 or S.has(client, side) then return end
    S.put(client, side, 1)
    -- No faction yet: Rangers of Silan / Kami / Karavan factions arrive with the Sap Shard layer.
    if S.has(client, "kami") and S.has(client, "karavan") then
        S.advance(client, 4)
        return "next_aryu"
    end
    return side == "kami" and "next_karavan" or "next_kami"
end

-- Only a trusted object/encounter callback may grant site credit. Never a spoken keyword.
-- Called by the Goo seep (1230907) once both of its Goo-touched slaveni die, for each party member near the seep.
function S.cleanse(client, site)
    if not S.sites[site] or S.step(client) ~= 3 or not S.has(client, "kami_started") or S.has(client, "kami") then return false end
    local key = "site_" .. tostring(site)
    if S.has(client, key) or S.count(client, "cleansed") >= 4 then return false end
    S.put(client, key, 1)
    S.put(client, "cleansed", S.count(client, "cleansed") + 1)
    S.sync(client)
    return true
end

function S.proofs(client)
    -- Chiang keeps the turned-in proofs (user 2026-12-19); buckets record them.
    return S.has(client, "writ") and S.has(client, "kami") and S.has(client, "karavan")
        and S.count(client, "cores") == 3 and S.has(client, "stone") and S.has(client, "lens")
        and S.count(client, "glands") == 6
end

-- Scar adapter contract: reserve(e) validates group, lockouts and availability.
-- start(e, token) spawns the Breach Warden, records eligible members via enroll
-- and starts lockouts. cancel(token) releases a reservation. No adapter = return key.
-- Adapter: lua_modules/silan_scar.lua. Warden 1230910, Fabric Shard 1230911. 18 hour per-character lockout.
-- After a wipe the key is gone; Chiang forges a new one ([forge]) since the proofs stay on file.
function S.enroll(client, token)
    if not token or tostring(token) == "" or S.step(client) ~= 7 or S.flagged(client)
        or not S.proofs(client) or S.has(client, "victory") or S.get(client, "encounter") ~= "" then return false end
    S.put(client, "encounter", token)
    S.put(client, "called", 1)
    S.sync(client)
    return true
end

-- Called once per credited participant by the encounter, never by event_say.
function S.resolve(client, token, killed)
    if not token or tostring(token) == "" or S.step(client) ~= 7 or S.get(client, "encounter") ~= tostring(token) then return false end
    if killed then S.put(client, "victory", 1) end
    client:DeleteBucket("silan_encounter")
    S.sync(client)
    return true
end

-- Optional objective. Invoke only from a verified Kirosta Brood-Scout kill callback.
function S.brood_scout(client)
    if S.step(client) ~= 7 or S.flagged(client) or S.has(client, "brood_scout") then return false end
    S.put(client, "brood_scout", 1)
    -- Bonus item comes with the Silan named-item layer; the kill is recorded now.
    S.sync(client)
    return true
end
-- Group credit (user 2026-12-19: kills credit the whole group). Returns the killer plus every group or raid
-- member who is a client in this zone within range of the spot.
function S.party(client, x, y, z, range)
    local out, seen = {}, {}
    local function add(m)
        if m and m.valid and m:IsClient() and not seen[m:GetID()] then
            local c = m:CastToClient()
            if not x or c:CalculateDistance(x, y, z) <= (range or 300) then
                seen[c:GetID()] = true
                out[#out + 1] = c
            end
        end
    end
    if not client or not client.valid then return out end
    add(client)
    local raid = client:GetRaid()
    if raid and raid.valid then
        for i = 0, 71 do add(raid:GetMember(i)) end
    else
        local g = client:GetGroup()
        if g and g.valid then for i = 0, 5 do add(g:GetMember(i)) end end
    end
    return out
end

-- Kill credit for the step-4 and step-5 nameds: each eligible member gets their own no-trade proof.
function S.kill_proof(e, step, item, bucket, msg)
    local killer = e.other
    if not killer or not killer.valid then return end
    if not killer:IsClient() then
        local owner = killer:GetOwner()
        if not (owner and owner.valid and owner:IsClient()) then return end
        killer = owner
    end
    for _, c in ipairs(S.party(killer:CastToClient(), e.self:GetX(), e.self:GetY(), e.self:GetZ(), 300)) do
        if S.step(c) == step and not S.has(c, bucket) and c:CountItem(item) == 0 then
            c:SummonItem(item)
            c:Message(15, msg)
            S.sync(c)
        end
    end
end

-- Lost quest items (user 2026-12-19): the camp re-issues a Writ or Seam Key that is no longer carried.
function S.reissue(client, name)
    local id = S.items[name]
    if S.valid(id) and client:CountItem(id) == 0 then client:SummonItem(id); return true end
    return false
end

S.scar = require("silan_scar")
return S
