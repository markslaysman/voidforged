-- Dynamic Items for Hailstone: the Voidforged server's #dyninfo in a window instead of popups.
--   /dyninfo (or the EQ menu's Plugins > Dynamic Items) shows or hides it. Opening it, and its Refresh button, ask the
--   server for "#dyninfo data" and "#dyninfo data worn", which answer in DYNDATA| lines (the server's
--   zone/gm_commands/dynamic_items.cpp lists them); this script reads them, hides them, and keeps the result for the
--   window (ui/modern/dynitems.lua, through eq.Plugin("dynitems"): state, data, command).
--   The item windows show the same data (ui/modern/dynitems_itemwnd.lua): an item's rolls under its stats. For that
--   the script also asks once a few seconds after it starts, and again shortly after the server's "You receive ...
--   (Tier ...)" line for a new dynamic item.
--
-- /dyninfo [show | refresh]
local mq = require('mq')
local hs = require('hailstone')

local TICK_MS = 50
local ANSWER_MS = 8000 -- a request not answered by then is given up

local open = false
local rev = 0          -- bumped when new data has come (the window reads it again)
local data = { items = {}, groups = {}, affix = {}, worn = nil, at = nil, reforge = nil }
local loading = { items = false, worn = false, reforge = false, since = nil, quiet = false }
local START_MS, RECEIVE_MS = 5000, 1500
local askAt = mq.gettime() + START_MS -- a request of the script's own (not the player's) is due then
local pending_items, pending_worn, pending_reforge

local function say(text) hs.chat('[Dynamic Items] ' .. text, 15) end

-- "a|b||c" -> { "a", "b", "", "c" } (the empty fields kept)
local function split(s, sep)
  local out, from = {}, 1
  while true do
    local at = s:find(sep, from, true)
    if not at then out[#out + 1] = s:sub(from) return out end
    out[#out + 1] = s:sub(from, at - 1)
    from = at + 1
  end
end

local function num(v) return tonumber(v) or 0 end

-- <affix>:<value>:<guaranteed>:<position>:<reforged>[:<low>:<high>], comma separated (low and high: the range it
-- could roll in, both 0 for a fixed stat; a server without them leaves them nil)
local function rolls(field)
  local out = {}
  if field == nil or field == "" then return out end
  for _, r in ipairs(split(field, ",")) do
    local p = split(r, ":")
    out[#out + 1] = { affix = num(p[1]), value = num(p[2]), guaranteed = p[3] == "1", position = num(p[4]),
      reforged = p[5] == "1", low = tonumber(p[6]), high = tonumber(p[7]) }
  end
  return out
end

-- "a:b:c,d:e:f" -> { { a, b, c }, { d, e, f } } with the fields named by `names`, as numbers
local function records(field, names)
  local out = {}
  if field == nil or field == "" then return out end
  for _, r in ipairs(split(field, ",")) do
    local p, rec = split(r, ":"), {}
    for i, n in ipairs(names) do rec[n] = num(p[i]) end
    out[#out + 1] = rec
  end
  return out
end

local function request(quiet)
  loading.items, loading.worn, loading.reforge, loading.since, loading.quiet = true, true, true, mq.gettime(),
    quiet == true
  mq.cmd('/say #dyninfo data')
  mq.cmd('/say #dyninfo data worn')
  mq.cmd('/say #reforge data')
end

-- After a reforge (the server answers a quiet one with #reforge data): the items' new rolls too
local function requestItems()
  loading.items, loading.worn, loading.since, loading.quiet = true, true, mq.gettime(), true
  mq.cmd('/say #dyninfo data')
  mq.cmd('/say #dyninfo data worn')
end

-- One DYNDATA| line. Returns true (the line is hidden).
local function line(text)
  local f = split(text, "|")
  local kind = f[2]
  if kind == "items" then
    if f[3] == "begin" then
      pending_items = { items = {}, groups = {}, affix = {} }
    elseif f[3] == "end" and pending_items then
      data.items, data.groups, data.affix = pending_items.items, pending_items.groups, pending_items.affix
      pending_items = nil
      loading.items = false
      data.at = os.time()
      rev = rev + 1
    end
  elseif kind == "group" and pending_items then
    pending_items.groups[#pending_items.groups + 1] = { id = num(f[3]), name = f[4] or "" }
  elseif kind == "affix" and pending_items then
    pending_items.affix[num(f[3])] = { label = f[4] or "", pct = f[5] == "1" }
  elseif kind == "item" and pending_items then
    pending_items.items[#pending_items.items + 1] = {
      number = num(f[3]), id = num(f[4]), icon = num(f[5]), group = num(f[6]), worn = f[7] == "1",
      where = f[8] or "", name = f[9] or "", rolls = rolls(f[10]), baseline = num(f[11]), better = num(f[12]),
      worse = num(f[13]), standout = f[14] or "",
      -- false for other gear #dyninfo lists to compare with (a server that does not say: true)
      dynamic = f[15] ~= "0",
    }
  elseif kind == "reforge" then
    if f[3] == "begin" then
      pending_reforge = { here = f[4] == "1", shards = num(f[5]), platinum = num(f[6]), artificer = f[7] or "",
        affix = {}, items = {} }
    elseif f[3] == "end" and pending_reforge then
      data.reforge = pending_reforge
      pending_reforge = nil
      loading.reforge = false
      rev = rev + 1
    end
  elseif kind == "raffix" and pending_reforge then
    pending_reforge.affix[num(f[3])] = { label = f[4] or "", pct = f[5] == "1" }
  elseif kind == "ritem" and pending_reforge then
    pending_reforge.items[#pending_reforge.items + 1] = {
      slot = num(f[3]), id = num(f[4]), icon = num(f[5]), name = f[6] or "", worn = f[7] == "1", tier = num(f[8]),
      count = num(f[9]), platinum = num(f[10]), shards = num(f[11]), locked = num(f[12]),
      lines = records(f[13], { "affix", "value", "guaranteed", "reforged", "low", "high" }),
      offer = num(f[14]),
      options = records(f[15], { "affix", "value", "low", "high" }),
      pool = records(f[16], { "affix", "weight", "low", "high" }),
    }
    local it = pending_reforge.items[#pending_reforge.items]
    for _, l in ipairs(it.lines) do l.guaranteed, l.reforged = l.guaranteed == 1, l.reforged == 1 end
  elseif kind == "worn" then
    if f[3] == "begin" then
      pending_worn = { dynamic = num(f[4]), items = num(f[5]), augs = num(f[6]), stats = {}, sets = {}, effects = {} }
    elseif f[3] == "end" and pending_worn then
      data.worn = pending_worn
      pending_worn = nil
      loading.worn = false
      data.at = os.time()
      rev = rev + 1
    end
  elseif kind == "wstat" and pending_worn then
    pending_worn.stats[#pending_worn.stats + 1] = { label = f[3] or "", pct = f[4] == "1", dynamic = num(f[5]),
      items = num(f[6]), sets = num(f[7]), cap = num(f[8]) }
  elseif kind == "set" and pending_worn then
    pending_worn.sets[#pending_worn.sets + 1] = { kind = f[3] or "", name = f[4] or "", pieces = num(f[5]),
      thresholds = f[6] or "", active = f[7] or "", spells = {} }
  elseif kind == "setspell" and pending_worn then
    local last = pending_worn.sets[#pending_worn.sets]
    if last then last.spells[#last.spells + 1] = f[4] or "" end
  elseif kind == "effect" and pending_worn then
    pending_worn.effects[#pending_worn.effects + 1] = { kind = f[3] or "", spell = f[4] or "", source = f[5] or "" }
  end
  return true
end

-- ---------------------------------------------------------------- what the window sees

-- Paying and choosing work at the Chronal Artificer: targeted, and within the server's 30. Checked here each tick
-- (the server's answer is only as of its last #reforge data).
local REFORGE_RANGE = 30
local here = false
local function tlo(f) local ok, v = pcall(f) if ok then return v end end
local function checkHere()
  local r = data.reforge
  if not r then here = false return end
  if r.artificer == "" then here = r.here return end -- no Artificer needed, or it is not in this zone
  local name = tlo(function() return mq.TLO.Target.CleanName() end)
  local dist = tlo(function() return mq.TLO.Target.Distance() end)
  here = name == r.artificer and (dist or 9999) <= REFORGE_RANGE
end

hs.ui_function("state", function()
  return { open = open, rev = rev, loading = loading.items or loading.worn or loading.reforge,
    at = data.at and os.date("%H:%M", data.at), here = here }
end)

hs.ui_function("data", function() return data end)

-- what: "close", "refresh", "target" (the Artificer), or a reforge: "pay <slot> <line>", "take <slot> <n>",
-- "keep <slot>"
hs.ui_function("command", function(what)
  what = tostring(what or "")
  if what == "close" then open = false
  elseif what == "refresh" then request()
  elseif what == "target" then
    if data.reforge and data.reforge.artificer ~= "" then mq.cmd('/target ' .. data.reforge.artificer) end
  else
    local verb, slot, n = what:match("^(%a+) (%d+) ?(%d*)$")
    if verb == "pay" and n ~= "" then mq.cmd(string.format('/say #reforge %s %s quiet', slot, n))
    elseif verb == "take" and n ~= "" then mq.cmd(string.format('/say #reforge %s take %s quiet', slot, n))
    elseif verb == "keep" then mq.cmd(string.format('/say #reforge %s keep quiet', slot))
    else return false end
    loading.reforge, loading.since, loading.quiet = true, mq.gettime(), true
    if verb ~= "pay" then askAt = mq.gettime() + RECEIVE_MS end -- the item's stats changed (or may have)
  end
  return true
end)

hs.menu("Dynamic Items", "/dyninfo show")

mq.bind('/dyninfo', function(a)
  a = (a or ""):lower()
  if a == "" or a == "show" then
    open = not open
    if open then request() end
  elseif a == "refresh" then
    request()
  else
    say("/dyninfo [show | refresh]. The server's #dyninfo still works as before.")
  end
end)

-- ---------------------------------------------------------------- the lines

-- The server sends them as OP_SpecialMesg (RoF2 0x0083). A chat event sees a line but cannot hide it, so the
-- packet is read here and dropped before it reaches chat. That needs the 'packets' capability; without it the
-- chat event reads the lines instead, and they show.
local OP_SPECIAL_MESG = 0x0083
local hooked = pcall(hs.on_packet, 'zone', 'in', OP_SPECIAL_MESG, function(_, data)
  local at = data:find('DYNDATA|', 1, true)
  if not at then return nil end
  local stop = data:find('\0', at, true)
  line(data:sub(at, stop and stop - 1 or nil))
  return true
end)
if not hooked then
  mq.event('dynitems_data', 'DYNDATA|#*#', function(text) return line(text) end)
end
-- a new dynamic item ("You receive <name> (Tier <n> <class>):"): ask again shortly, for the item windows
mq.event('dynitems_receive', 'You receive #*# (Tier #*#', function() askAt = mq.gettime() + RECEIVE_MS end)
-- the echo of the requests
mq.event('dynitems_echo', "You say, '#dyninfo data#*#", function() return true end)
mq.event('dynitems_echo2', "You say, '#reforge data#*#", function() return true end)
mq.event('dynitems_echo3', "You say, '#reforge #*# quiet'", function() return true end)

-- ---------------------------------------------------------------- the loop

while true do
  mq.doevents()
  if askAt and mq.gettime() >= askAt and not (loading.items or loading.worn) then
    askAt = nil
    requestItems()
  end
  checkHere()
  if loading.since and (loading.items or loading.worn or loading.reforge) and mq.gettime() - loading.since > ANSWER_MS then
    loading.items, loading.worn, loading.reforge, loading.since = false, false, false, nil
    if not loading.quiet then say("the server did not answer. Is this Voidforged, with #dyninfo data?") end
  end
  mq.delay(TICK_MS)
end
