-- ============================================================================
-- EXODUS RUN LOG (exodus_report.lua)
-- Deploy to: lua_modules/exodus_report.lua
--
-- One line per event: "<seconds since launch> <event> k=v k=v", kept in R.report (at most CAP lines; when
-- full, the oldest line after the launch line is dropped and counted). flush() writes the whole log to the
-- data bucket exo_report_<run key> (the runtime folder is read-only, so reports live in buckets) and points
-- exo_report_last at it. Core flushes on every save, so the bucket is also how the log survives a reload.
-- No engine calls except eq.get_data / eq.set_data.
-- ============================================================================

local report = {}

-- Build 12 (live b11 try 2 lost the whole pikes stage: 400 lines, flushed only at stage changes): CAP 2000 lines
-- and BYTES 60000 (data_buckets.value is a TEXT column, 65535 bytes). Over either, lines are trimmed oldest
-- first, the per-hit / special spam first (counted by event, named in the header); the KEEP events are never
-- dropped: if they alone overflow, the oldest of them move to a page bucket exo_report_<run key>_p<n> (written
-- once, kept for TTL) and the header names the pages. Core flushes every report_flush_seconds while a run is live.
report.CAP = 2000
report.BYTES = 60000
report.LOW = 0.9                   -- a trim goes down to LOW x the cap (one rebuild per ~200 lines, not per line)
report.TTL = tostring(7 * 86400)   -- reports are kept for a week
-- events (the line's second word) never dropped; a trailing * is a prefix
report.KEEP = { "launch", "seal", "stage", "kill", "correction", "d_confirmed", "ratchet*", "floor*", "venril_*",
    "wave*", "add_*", "winch_*", "lever*", "reinforce", "checkpoint", "error", "towers_blocked",
    "ground_invalid", "regrounded", "unstuck", "leashed", "channel_*", "herald_*", "alarm*", "death", "retire",
    "result", "stats", "bank", "pay*" }

local function kept(event)
    for _, k in ipairs(report.KEEP) do
        if k:sub(-1) == "*" then
            if event:sub(1, #k - 1) == k:sub(1, -2) then return true end
        elseif event == k then return true end
    end
    return false
end
report.kept = kept

local function event_of(line) return line:match("^%-?%d+ (%S+)") or "?" end

local function bytes_of(lines)
    local b = 0
    for _, l in ipairs(lines) do b = b + #l + 1 end
    return b
end

-- Trims R.report down to LOW x the caps: droppable lines (oldest first) go first, counted in
-- R.report_dropped_by; then, if still over, the oldest kept lines move to a page bucket
local function trim(R)
    local lines = R.report
    local cap_n, cap_b = math.floor(report.CAP * report.LOW), math.floor(report.BYTES * report.LOW)
    local n, b = #lines, R.report_bytes or bytes_of(lines)
    R.report_dropped_by = R.report_dropped_by or {}
    local drop = {}
    -- 1: spam, oldest first (line 1, the launch line, stays)
    for i = 2, #lines do
        if n <= cap_n and b <= cap_b then break end
        local ev = event_of(lines[i])
        if not kept(ev) then
            drop[i] = true
            n, b = n - 1, b - #lines[i] - 1
            R.report_dropped = (R.report_dropped or 0) + 1
            R.report_dropped_by[ev] = (R.report_dropped_by[ev] or 0) + 1
        end
    end
    -- 2: the oldest kept lines to a page
    local page = {}
    for i = 2, #lines do
        if n <= cap_n and b <= cap_b then break end
        if not drop[i] then
            drop[i] = true
            page[#page + 1] = lines[i]
            n, b = n - 1, b - #lines[i] - 1
        end
    end
    local out = {}
    for i, l in ipairs(lines) do if not drop[i] then out[#out + 1] = l end end
    R.report = out
    R.report_bytes = bytes_of(out)
    if #page > 0 then
        R.report_pages = (R.report_pages or 0) + 1
        if R.run_key and eq and eq.set_data then
            eq.set_data(report.key(R.run_key) .. "_p" .. R.report_pages, table.concat(page, "\n"):sub(1, report.BYTES), report.TTL)
        end
    end
end
report.trim = trim

function report.key(run_key) return "exo_report_" .. run_key end
report.KEY_LAST = "exo_report_last"

-- One value for a k=v pair: no whitespace (it separates pairs), whole numbers without decimals
local function fmt_value(v)
    local t = type(v)
    if t == "number" then
        if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
        return (string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", ""))
    elseif t == "boolean" then
        return v and "yes" or "no"
    elseif t == "table" then
        -- a list of plain values: joined with commas
        local out = {}
        for _, x in ipairs(v) do out[#out + 1] = fmt_value(x) end
        return table.concat(out, ",")
    end
    return (tostring(v):gsub("%s+", "_"))
end

-- "k=v k=v", keys sorted so lines read the same every run
-- Fields sorted by name; fields.__order (a list of names) puts those first, in that order
function report.format_fields(fields)
    if not fields then return "" end
    local keys, first = {}, {}
    for _, k in ipairs(fields.__order or {}) do first[k] = true end
    for k in pairs(fields) do
        if k ~= "__order" and not first[k] then keys[#keys + 1] = tostring(k) end
    end
    table.sort(keys)
    for i = #(fields.__order or {}), 1, -1 do table.insert(keys, 1, fields.__order[i]) end
    local out = {}
    for _, k in ipairs(keys) do
        local v = fields[k]
        if v == nil then v = fields[tonumber(k)] end
        out[#out + 1] = k .. "=" .. fmt_value(v)
    end
    return table.concat(out, " ")
end

-- Appends one line. t = seconds since launch (whole seconds).
function report.log(R, t, event, fields)
    R.report = R.report or {}
    local line = string.format("%d %s", math.floor(t or 0), (tostring(event):gsub("%s+", "_")))
    local rest = report.format_fields(fields)
    if rest ~= "" then line = line .. " " .. rest end
    R.report[#R.report + 1] = line
    R.report_bytes = (R.report_bytes or bytes_of(R.report) - #line - 1) + #line + 1
    if #R.report > report.CAP or R.report_bytes > report.BYTES - 400 then trim(R) end
end

-- The log as one text (a note first when lines were dropped)
function report.text(R)
    local lines = R.report or {}
    local head = {}
    if (R.report_dropped or 0) > 0 then
        head[#head + 1] = string.format("(%d older lines dropped)", R.report_dropped)
        local by = {}
        for ev, c in pairs(R.report_dropped_by or {}) do by[#by + 1] = ev .. "=" .. c end
        table.sort(by)
        if #by > 0 then head[#head + 1] = "(dropped by event: " .. table.concat(by, " ") .. ")" end
    end
    if (R.report_pages or 0) > 0 then
        head[#head + 1] = string.format("(older pages: %d, %s_p1..p%d)", R.report_pages, report.key(R.run_key or "?"), R.report_pages)
    end
    if #head > 0 then return table.concat(head, "\n") .. "\n" .. table.concat(lines, "\n") end
    return table.concat(lines, "\n")
end

function report.flush(R)
    if not R or not R.run_key then return end
    eq.set_data(report.key(R.run_key), report.text(R), report.TTL)
    eq.set_data(report.KEY_LAST, R.run_key, report.TTL)
end

-- Rebuilds R.report from the bucket (after a reload: the log is not part of exo_state)
function report.restore(R)
    R.report, R.report_dropped, R.report_dropped_by = {}, 0, {}
    local text = eq.get_data(report.key(R.run_key)) or ""
    for line in text:gmatch("[^\n]+") do
        local dropped = line:match("^%((%d+) older lines dropped%)$")
        local by = line:match("^%(dropped by event: (.*)%)$")
        local pages = line:match("^%(older pages: (%d+),")
        if dropped then R.report_dropped = tonumber(dropped)
        elseif by then for ev, c in by:gmatch("(%S+)=(%d+)") do R.report_dropped_by[ev] = tonumber(c) end
        elseif pages then R.report_pages = tonumber(pages)
        else R.report[#R.report + 1] = line end
    end
    R.report_bytes = bytes_of(R.report)
end

-- ---------------------------------------------------------------------------- scoreboard
-- Data bucket exo_stats_<yyyymmdd> (UTC day of the run's end): records separated by ";", each one
-- comma-separated in STATS_FIELDS order, e.g.
--   1234-1765700000,36,normal,1,failed,gate,1612,5,3,75,1,yes,no,venril,2,no,on
-- run key, starting size, difficulty, dial, escaped|failed, stage reached, seconds from the seal, deaths (every lethal hit,
-- rescued or not), rescues used, alarm, heralds escaped, caught by Venril (yes/no), Thane enraged (yes/no),
-- cause (escaped | clock | gm_end | venril | wipe | too_few | withdrawn | void), ratchets (times D was raised after the sample),
-- assisted (yes: a GM command other than state/riddle/report/stats/help/pay was used), mode (on | gm | test;
-- test also for any run with exo gm pay off).
report.STATS_FIELDS = { "run", "size", "difficulty", "dial", "result", "stage", "seconds", "deaths", "rescues",
                        "alarm", "heralds", "venril", "enrage", "cause", "ratchets", "assisted", "mode" }

function report.stats_key(t) return "exo_stats_" .. os.date("!%Y%m%d", t) end

function report.stats_record(f)
    local out = {}
    for i, k in ipairs(report.STATS_FIELDS) do out[i] = (fmt_value(f[k] == nil and "-" or f[k]):gsub("[,;]", "_")) end
    return table.concat(out, ",")
end

function report.stats_parse(value)
    local list = {}
    for rec in (value or ""):gmatch("[^;]+") do
        local r, i = {}, 0
        for v in (rec .. ","):gmatch("([^,]*),") do
            i = i + 1
            if report.STATS_FIELDS[i] then r[report.STATS_FIELDS[i]] = v end
        end
        list[#list + 1] = r
    end
    return list
end

-- The lines `exo gm stats` prints: totals, then counts by cause and by stage reached (sorted by name)
function report.stats_lines(value, key)
    local list = report.stats_parse(value)
    if #list == 0 then return { "STATS " .. key .. " runs=0" } end
    local cause, stage, clear, venril, enrage = {}, {}, 0, 0, 0
    for _, r in ipairs(list) do
        cause[r.cause or "?"] = (cause[r.cause or "?"] or 0) + 1
        stage[r.stage or "?"] = (stage[r.stage or "?"] or 0) + 1
        if r.result == "escaped" then clear = clear + 1 end
        if r.venril == "yes" then venril = venril + 1 end
        if r.enrage == "yes" then enrage = enrage + 1 end
    end
    local function tally(t)
        local ks, out = {}, {}
        for k in pairs(t) do ks[#ks + 1] = k end
        table.sort(ks)
        for _, k in ipairs(ks) do out[#out + 1] = k .. "=" .. t[k] end
        return table.concat(out, " ")
    end
    return {
        string.format("STATS %s runs=%d escaped=%d caught_by_venril=%d enraged=%d", key, #list, clear, venril, enrage),
        "STATS cause " .. tally(cause),
        "STATS stage " .. tally(stage),
    }
end

return report
