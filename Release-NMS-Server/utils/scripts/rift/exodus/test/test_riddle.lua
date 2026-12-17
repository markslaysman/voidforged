-- Unit test for exodus_riddle. Run: python test/run.py test/test_riddle.lua
local riddle = require("exodus_riddle")
local fails, checks = 0, 0
local function ok(cond, msg)
    checks = checks + 1
    if not cond then
        fails = fails + 1
        if fails <= 25 then print("FAIL: " .. tostring(msg)) end
    end
end

local seed = 12345
local function rand(a, b)
    seed = (seed * 16807) % 2147483647
    return a + math.floor(seed / 2147483647 * (b - a + 1))
end

local perms = { {1,2,3}, {1,3,2}, {2,1,3}, {2,3,1}, {3,1,2}, {3,2,1} }
local ROMAN_N = { I = 1, II = 2, III = 3 }
local VERB_G = { bows = "bow", kneels = "kneel", salutes = "salute" }

-- constraint evaluation: pos maps item name -> post
local function holds(c, pos)
    if c.kind == "before" then return pos[c.a] < pos[c.b]
    elseif c.kind == "at" then return pos[c.item] == c.post
    elseif c.kind == "not_at" then return pos[c.item] ~= c.post end
    error("bad kind " .. tostring(c.kind))
end
local function all_hold(list, pos)
    for _, c in ipairs(list) do if not holds(c, pos) then return false end end
    return true
end

-- independent parser for the clue templates -> sorted constraint key list
local function ckey(c)
    if c.kind == "before" then return "before:" .. c.a .. ":" .. c.b end
    return c.kind .. ":" .. c.item .. ":" .. c.post
end
local function keys(list)
    local t = {}
    for _, c in ipairs(list) do t[#t + 1] = ckey(c) end
    table.sort(t)
    return table.concat(t, "|")
end
local function parse_clue(text)
    local out = {}
    local function add(c) out[#out + 1] = c end
    local a, b, c = text:match("^From post I to post III: (%a+), (%a+), (%a+)$")
    if a then
        add({ kind = "before", a = a, b = b }); add({ kind = "before", a = b, b = c })
        return out
    end
    a, b, c = text:match("^(%a+) before (%a+) before (%a+)$")
    if a then
        add({ kind = "before", a = a, b = b }); add({ kind = "before", a = b, b = c })
        return out
    end
    for clause in (text .. "; "):gmatch("(.-); ") do
        local x, y = clause:match("^(%a+) is not first$")
        if x then add({ kind = "not_at", item = x, post = 1 })
        elseif clause:match("^(%a+) is not last$") then
            add({ kind = "not_at", item = clause:match("^(%a+)"), post = 3 })
        elseif clause:match("^(%a+) is first$") then
            add({ kind = "at", item = clause:match("^(%a+)"), post = 1 })
        elseif clause:match("^(%a+) in the middle$") then
            add({ kind = "at", item = clause:match("^(%a+)"), post = 2 })
        elseif clause:match("^(%a+) holds post (%a+)$") then
            local it, rn = clause:match("^(%a+) holds post (%a+)$")
            add({ kind = "at", item = it, post = ROMAN_N[rn] })
        elseif clause:match("^(%a+) stands after (%a+)$") then
            local p, q = clause:match("^(%a+) stands after (%a+)$")
            add({ kind = "before", a = q, b = p })
        elseif clause:match("^(%a+) stands earlier than (%a+)$") then
            local p, q = clause:match("^(%a+) stands earlier than (%a+)$")
            add({ kind = "before", a = p, b = q })
        elseif clause:match("^(%a+) before (%a+)$") then
            local p, q = clause:match("^(%a+) before (%a+)$")
            add({ kind = "before", a = p, b = q })
        else
            return nil, "unparsed clause: " .. clause
        end
    end
    return out
end

local function parse_oath(text)
    local gmap = {}
    local list, tail = text:match("^(.-)%. (.+)$")
    for crest, verb in list:gmatch("(%a+) (%a+)") do
        gmap[crest] = VERB_G[verb]
    end
    local ask = tail:match("^Tonight the watch asks for the (%a+)%.$") or tail:match("^The watch asks for the (%a+) tonight%.$")
    return gmap, ask
end

local function check_draw(r, label)
    -- texts have no percent sign
    for _, k in ipairs({ "clue_a", "clue_b", "oath", "hint", "guided" }) do
        ok(not r[k]:find("%", 1, true), label .. " percent in " .. k)
    end
    -- text matches constraints
    for _, which in ipairs({ "a", "b" }) do
        local parsed, err = parse_clue(r["clue_" .. which])
        ok(parsed ~= nil, label .. " parse " .. which .. ": " .. tostring(err) .. " / " .. r["clue_" .. which])
        if parsed then
            ok(keys(parsed) == keys(r["constraints_" .. which]),
                label .. " text/constraints mismatch " .. r["clue_" .. which])
        end
    end
    -- oath text matches gesture map and ask
    local gmap, ask = parse_oath(r.oath)
    ok(ask == r.ask, label .. " oath ask")
    for crest, g in pairs(r.gesture_of) do ok(gmap[crest] == g, label .. " oath gesture " .. crest) end
    -- brute-force worlds
    local matches, solved = 0, nil
    for _, op in ipairs(perms) do
        for _, cp in ipairs(perms) do
            local pos = {}
            for p = 1, 3 do
                pos[riddle.OFFICES[op[p]]] = p
                pos[riddle.CRESTS[cp[p]]] = p
            end
            if all_hold(r.constraints_a, pos) and all_hold(r.constraints_b, pos) then
                matches = matches + 1
                local p = pos[r.ask]
                solved = { post = p, gesture = r.gesture_of[riddle.CRESTS[cp[p]]] }
            end
        end
    end
    ok(matches == 1, label .. " worlds matching = " .. matches)
    if solved then
        ok(solved.post == r.answer.post and solved.gesture == r.answer.gesture, label .. " solved answer differs")
    end
    -- check accepts only the answer
    local accepted = 0
    for p = 1, 3 do
        for _, g in ipairs(riddle.GESTURES) do
            local res = riddle.check(r, p, g)
            if p == r.answer.post and g == r.answer.gesture then
                ok(res, label .. " check rejects answer")
                ok(riddle.check(r, p, string.upper(g)), label .. " check case-insensitive")
            else
                ok(not res, label .. " check accepts wrong " .. p .. g)
            end
            if res then accepted = accepted + 1 end
        end
    end
    ok(accepted == 1, label .. " accepted count " .. accepted)
    -- hint is true and does not reveal the answer
    ok(r.hint_post ~= r.answer.post, label .. " hint post")
    ok(r.posts[r.hint_post].office ~= r.ask, label .. " hint true")
end

local draws, nt = 0, riddle.template_count
for _, op in ipairs(perms) do
    for _, cp in ipairs(perms) do
        for _, gp in ipairs(perms) do
            for ask = 1, 3 do
                for t = 1, nt do
                    local r = riddle.build(op, cp, gp, ask, rand, t, t)
                    check_draw(r, string.format("[%d%d%d/%d%d%d/%d%d%d/%d t%d]",
                        op[1], op[2], op[3], cp[1], cp[2], cp[3], gp[1], gp[2], gp[3], ask, t))
                end
                draws = draws + 1
            end
        end
    end
end
-- mixed templates via build and generate
local used = {}
for _ = 1, 2000 do
    local r = riddle.generate(rand)
    check_draw(r, "[generate]")
    used[r.template_a] = true; used[r.template_b] = true
end
local nused = 0
for t = 1, nt do if used[t] then nused = nused + 1 end end
ok(nused == nt, "all templates used by generate")

-- Bell
local rules_seen, idx_seen = {}, {}
for n = 1, 1000 do
    local b = riddle.bell_generate(rand)
    local k = riddle.seq_key
    ok(#b.options == 4, "bell option count")
    local distinct = {}
    for i = 1, 4 do distinct[k(b.options[i])] = true end
    local nd = 0
    for _ in pairs(distinct) do nd = nd + 1 end
    ok(nd == 4, "bell options distinct")
    ok(k(b.options[b.answer_index]) == k(b.answer), "bell answer at answer_index")
    ok(k(b.answer) ~= k(b.beats), "bell answer differs from beats")
    ok(not (b.beats[1] == b.beats[2] and b.beats[2] == b.beats[3]), "bell beats not all equal")
    for i = 1, 4 do
        ok(riddle.bell_check(b, i) == (i == b.answer_index), "bell_check " .. i)
        for j = 1, 3 do ok(b.options[i][j] == "long" or b.options[i][j] == "short", "bell beat value") end
    end
    ok(not b.rule_text:find("%", 1, true) and not b.option_texts[1]:find("%", 1, true), "bell percent")
    ok(b.rule == "reverse" or b.rule == "invert" or b.rule == "rotate", "bell rule")
    -- recompute the answer independently
    local e = {}
    if b.rule == "reverse" then e = { b.beats[3], b.beats[2], b.beats[1] }
    elseif b.rule == "invert" then
        for i = 1, 3 do e[i] = b.beats[i] == "long" and "short" or "long" end
    else e = { b.beats[2], b.beats[3], b.beats[1] } end
    ok(k(e) == k(b.answer), "bell answer matches rule")
    rules_seen[b.rule] = true; idx_seen[b.answer_index] = true
end
ok(rules_seen.reverse and rules_seen.invert and rules_seen.rotate, "all bell rules drawn")
ok(idx_seen[1] and idx_seen[2] and idx_seen[3] and idx_seen[4], "answer index covers 1..4")

print(string.format("riddle: %d draws x %d templates + 2000 generated, 1000 bells, %d checks, %d failures",
    draws, nt, checks, fails))
if fails > 0 then print("RIDDLE TEST FAILED"); return false end
print("RIDDLE TEST OK")
