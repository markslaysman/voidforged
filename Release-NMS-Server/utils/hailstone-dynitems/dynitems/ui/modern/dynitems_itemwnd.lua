-- Dynamic Items in the item windows (Modern pack). The pack's own item display windows, loaded from the pack (not
-- copied, so they stay whatever this Hailstone version draws), with a "Dynamic" part added for an item the server's
-- #dyninfo data lists: every rolled affix with its value, the range it could roll in (low-high; from a server that
-- does not send ranges, where it landed as a %), and the reforged mark. That covers the lines the stock window cannot show (skill %, crit chance and damage, spell type %, heal %,
-- instrument mods: it has one Skill Mod line), and the roll quality of the ones it can.
--
-- How it is added: this folder's globals get their own `ui` (the real one underneath; it only acts while an item
-- window draws), and it puts the part in the window's scrolling body (BeginChild "##idbody"), just before the Description heading (or
-- at the end when there is none).
--
-- Items are matched by name (the window's first line against #dyninfo's), so only your own items are known (your bags,
-- bank and worn gear, as #dyninfo data lists them) and only as of the script's last request. Of copies with the same
-- name, the one whose stats match the window's stat grid is shown (ties: the worn one, else the first), with a note.
local realUi = ui
local W = dofile("lib/widgets.lua")
local hud = dofile("lib/hud.lua")
local T = hud.T
local C = T.color

local GOLD = C.gold or { 0.95, 0.80, 0.40, 1 }
local MUTED = C.muted or { 0.70, 0.70, 0.70, 1 }
local FAINT = C.faint or { 0.50, 0.50, 0.50, 1 }
local MAGIC = C.magic or { 0.50, 0.75, 1.00, 1 }
local TEXT = C.text or { 1, 1, 1, 1 }

-- ---------------------------------------------------------------- the script's data

local P
local seen = -1
local affix = {}
local byName = {} -- item name -> { entries }

local function trim(s) return (s or ""):match("^%s*(.-)%s*$") end

local function sameRolls(a, b)
  if #a.rolls ~= #b.rolls then return false end
  for i, r in ipairs(a.rolls) do
    local o = b.rolls[i]
    if r.affix ~= o.affix or r.value ~= o.value then return false end
  end
  return true
end

local function refresh()
  P = eq.Plugin("dynitems")
  if not P then byName, seen = {}, -1 return end
  local st = P.state() or {}
  if st.rev == seen then return end
  seen = st.rev
  local d = P.data() or {}
  affix = d.affix or {}
  byName = {}
  for _, e in ipairs(d.items or {}) do
    -- not the other gear #dyninfo lists to compare with (dynamic false; nil from a server that does not say)
    if e.dynamic ~= false then
      -- the server writes a '|' in a name as '/'
      local key = trim(e.name)
      local list = byName[key]
      if not list then list = {} byName[key] = list end
      if e.worn then table.insert(list, 1, e) else list[#list + 1] = e end
    end
  end
end

-- ---------------------------------------------------------------- the part

local function text(c, s) realUi.TextColored(c[1], c[2], c[3], c[4] or 1, s) end

local function label(id)
  local a = affix[id]
  return a and a.label or ("Affix " .. tostring(id))
end

local function unit(id)
  local a = affix[id]
  return (a and a.pct) and "%" or ""
end

local function part(list)
  local e = list[1]
  local differ = 0
  for i = 2, #list do if not sameRolls(e, list[i]) then differ = differ + 1 end end
  W.Heading("Dynamic")
  local cw = realUi.GetContentRegionAvail()
  local flags = realUi.TableFlags.SizingFixedFit
  if realUi.BeginTable("##dynroll", 3, flags) then
    realUi.TableSetupColumn("##stat", realUi.TableColumnFlags.WidthStretch, 1.0)
    realUi.TableSetupColumn("##value", realUi.TableColumnFlags.WidthFixed, math.min(70, cw * 0.25))
    realUi.TableSetupColumn("##roll", realUi.TableColumnFlags.WidthFixed, math.min(100, cw * 0.32))
    for _, r in ipairs(e.rolls) do
      realUi.TableNextRow()
      realUi.TableNextColumn()
      text(r.guaranteed and TEXT or MAGIC, (r.guaranteed and "" or "* ") .. label(r.affix))
      realUi.TableNextColumn()
      text(GOLD, string.format("%+d%s", r.value, unit(r.affix)))
      realUi.TableNextColumn()
      local u = unit(r.affix)
      local R = r.reforged and "  R" or ""
      if r.high and (r.low ~= 0 or r.high ~= 0) then
        -- the range it could roll in (a server that sends ranges)
        text(FAINT, string.format("%d-%d%s%s", r.low, r.high, u, R))
        if realUi.IsItemHovered() then
          realUi.SetTooltip(string.format("Could roll %d to %d%s; this one rolled %d%s%s", r.low, r.high, u, r.value, u,
            r.reforged and "\nR: reforged" or ""))
        end
      elseif r.high or (r.guaranteed and r.position == 100) then
        text(FAINT, "fixed")
        if realUi.IsItemHovered() then realUi.SetTooltip("The base item's own stat: it does not roll") end
      else
        -- a server without ranges: where it landed in its range
        text(FAINT, r.position .. "% roll" .. R)
        if realUi.IsItemHovered() then
          realUi.SetTooltip(string.format("Rolled at %d%% of its range%s", r.position,
            r.reforged and "\nR: reforged" or ""))
        end
      end
    end
    realUi.EndTable()
  end
  local note = "* random affix.  " .. (e.worn and "Worn" or e.where)
  text(FAINT, note)
  if differ > 0 then
    text(MUTED, string.format("%d other cop%s of yours with this name roll%s differently: /dyninfo to compare.",
      differ, differ == 1 and "y" or "ies", differ == 1 and "s" or ""))
  end
end

-- ---------------------------------------------------------------- the hook

local drawing = nil -- the item window being drawn: { win, depth, body, done }

-- The numbers the window's stat grid shows (its value cells and heroic values), as a count per number
local VALUE_IDS = {}
for c = 1, 3 do for r = 1, 26 do VALUE_IDS[#VALUE_IDS + 1] = "IDW_Row" .. r .. "Col" .. c .. "Value" end end
for n = 1, 13 do VALUE_IDS[#VALUE_IDS + 1] = "IDW_Heroic" .. n end

local function shownNumbers(win)
  local parts, counts = {}, {}
  for _, id in ipairs(VALUE_IDS) do
    local s = eq.WindowText(win, id)
    if s and s ~= "" then
      parts[#parts + 1] = s
      for d in s:gmatch("%-?%d+") do
        local n = tonumber(d)
        counts[n] = (counts[n] or 0) + 1
      end
    end
  end
  return table.concat(parts, "|"), counts
end

-- Of the copies with the window's name, the one whose flat stats match the grid best (copies share a name but
-- not their rolls). Ties keep the list's order: worn first.
local picked = {} -- win -> { key, list }
local function pick(win, name, list)
  if #list == 1 then return list end
  local sig, counts = shownNumbers(win)
  local key = name .. "#" .. seen .. "#" .. sig
  local p = picked[win]
  if p and p.key == key then return p.list end
  local best, bestScore = 1, -1
  for i, e in ipairs(list) do
    local left, score = {}, 0
    for n, k in pairs(counts) do left[n] = k end
    for _, r in ipairs(e.rolls) do
      if not (affix[r.affix] and affix[r.affix].pct) and r.value ~= 0 and (left[r.value] or 0) > 0 then
        left[r.value] = left[r.value] - 1
        score = score + 1
      end
    end
    if score > bestScore then best, bestScore = i, score end
  end
  local out = { list[best] }
  for i, e in ipairs(list) do if i ~= best then out[#out + 1] = e end end
  picked[win] = { key = key, list = out }
  return out
end

local function addPart()
  local d = drawing
  d.done = true
  local name = trim(eq.WindowText(d.win, "IDW_ItemInfo1"))
  if name == "" then name = trim(eq.WindowTitle(d.win)) end
  local list = byName[name]
  if list and list[1] then part(pick(d.win, name, list)) end
end

local hooked = setmetatable({}, { __index = realUi })

function hooked.BeginChild(id, ...)
  local d = drawing
  if d then
    d.depth = d.depth + 1
    if id == "##idbody" and not d.body then d.body = d.depth end
  end
  return realUi.BeginChild(id, ...)
end

function hooked.EndChild(...)
  local d = drawing
  if d then
    if d.body == d.depth and not d.done then addPart() end
    d.depth = d.depth - 1
  end
  return realUi.EndChild(...)
end

function hooked.TextColored(r, g, b, a, s, ...)
  local d = drawing
  if d and s == "Description" and d.body == d.depth and not d.done then addPart() end
  return realUi.TextColored(r, g, b, a, s, ...)
end

-- the pack's windows, registered through this folder's ui.window so they cover the pack's own
local function windowOf(title)
  local n = title:match("^Item Display (%d+)$")
  return n and ("ItemDisplayWindow#" .. n) or "ItemDisplayWindow"
end

function hooked.window(title, draw)
  if not title:match("^Item Display") then return realUi.window(title, draw) end
  local win = windowOf(title)
  return realUi.window(title, function()
    refresh()
    if not next(byName) then return draw() end
    drawing = { win = win, depth = 0, body = nil, done = false }
    local ok, err = pcall(draw)
    drawing = nil
    if not ok then error(err, 0) end
  end)
end

-- Stays set: the pack's code reads `ui` when it draws, not only when it loads. Outside an item window every call
-- goes straight to the real one.
ui = hooked
dofile("itemdisplay.lua")
