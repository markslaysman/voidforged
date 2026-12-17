-- exodus_riddle.lua: pure logic for the Exodus lock riddle and the bell sequence. No engine calls.
-- Lua 5.1. rand(a, b) is an injected integer RNG (inclusive); math.random is never used.
local riddle = {}

local OFFICES = { "Captain", "Scribe", "Warden" }
local CRESTS = { "Wolf", "Moon", "Thorn" }
local GESTURES = { "bow", "kneel", "salute" }
local GESTURE_VERB = { bow = "bows", kneel = "kneels", salute = "salutes" }
local ROMAN = { "I", "II", "III" }

riddle.OFFICES, riddle.CRESTS, riddle.GESTURES = OFFICES, CRESTS, GESTURES

local function before(a, b) return { kind = "before", a = a, b = b } end
local function at(item, post) return { kind = "at", item = item, post = post } end
local function not_at(item, post) return { kind = "not_at", item = item, post = post } end

-- Clue templates. Each takes the three items in post order (a = post I, b = post II, c = post III) and returns
-- the text plus the structured constraints; each pins down the full order on its own.
local TEMPLATES = {
    { name = "chain", fn = function(a, b, c)
        return a .. " before " .. b .. " before " .. c, { before(a, b), before(b, c) } end },
    { name = "listing", fn = function(a, b, c)
        return "From post I to post III: " .. a .. ", " .. b .. ", " .. c, { before(a, b), before(b, c) } end },
    { name = "not_first", fn = function(a, b, c)
        return b .. " is not first; " .. c .. " stands after " .. b, { not_at(b, 1), before(b, c) } end },
    { name = "not_last", fn = function(a, b, c)
        return b .. " is not last; " .. a .. " stands earlier than " .. b, { not_at(b, 3), before(a, b) } end },
    { name = "middle", fn = function(a, b, c)
        return b .. " in the middle; " .. a .. " before " .. c, { at(b, 2), before(a, c) } end },
    { name = "holds_middle", fn = function(a, b, c)
        return b .. " holds post II; " .. a .. " stands earlier than " .. c, { at(b, 2), before(a, c) } end },
    { name = "holds_first", fn = function(a, b, c)
        return a .. " holds post I; " .. b .. " stands earlier than " .. c, { at(a, 1), before(b, c) } end },
    { name = "holds_last", fn = function(a, b, c)
        return c .. " holds post III; " .. a .. " stands earlier than " .. b, { at(c, 3), before(a, b) } end },
    { name = "first_not_last", fn = function(a, b, c)
        return a .. " is first; " .. b .. " is not last", { at(a, 1), not_at(b, 3) } end },
}
riddle.template_count = #TEMPLATES

function riddle.template_name(i) return TEMPLATES[i].name end

-- items = { item at post 1, item at post 2, item at post 3 }
function riddle.clue(items, template)
    return TEMPLATES[template].fn(items[1], items[2], items[3])
end

local function shuffle(list, rand)
    local t = {}
    for i = 1, #list do t[i] = list[i] end
    for i = #t, 2, -1 do
        local j = rand(1, i)
        t[i], t[j] = t[j], t[i]
    end
    return t
end

local function index_of(list, v)
    for i = 1, #list do if list[i] == v then return i end end
end

-- office_perm[post] = office index; crest_perm[post] = crest index; gesture_perm[crest index] = gesture index;
-- ask = office index (or name). force_a / force_b optionally force the clue templates.
function riddle.build(office_perm, crest_perm, gesture_perm, ask, rand, force_a, force_b)
    if type(ask) == "string" then ask = index_of(OFFICES, ask) end
    local r = { posts = {}, gesture_of = {}, offices_by_post = {}, crests_by_post = {} }
    for p = 1, 3 do
        r.posts[p] = { office = OFFICES[office_perm[p]], crest = CRESTS[crest_perm[p]] }
        r.offices_by_post[p] = r.posts[p].office
        r.crests_by_post[p] = r.posts[p].crest
    end
    for k = 1, 3 do r.gesture_of[CRESTS[k]] = GESTURES[gesture_perm[k]] end
    r.ask = OFFICES[ask]
    local ask_post
    for p = 1, 3 do if r.posts[p].office == r.ask then ask_post = p end end
    r.answer = { post = ask_post, gesture = r.gesture_of[r.posts[ask_post].crest] }

    r.template_a = force_a or rand(1, #TEMPLATES)
    r.template_b = force_b or rand(1, #TEMPLATES)
    r.clue_a, r.constraints_a = riddle.clue(r.offices_by_post, r.template_a)
    r.clue_b, r.constraints_b = riddle.clue(r.crests_by_post, r.template_b)

    -- oath: crests in gesture order (bow, kneel, salute)
    local parts = {}
    for g = 1, 3 do
        for k = 1, 3 do
            if gesture_perm[k] == g then
                parts[#parts + 1] = CRESTS[k] .. " " .. GESTURE_VERB[GESTURES[g]]
            end
        end
    end
    local tail
    if rand(1, 2) == 1 then
        tail = "Tonight the watch asks for the " .. r.ask .. "."
    else
        tail = "The watch asks for the " .. r.ask .. " tonight."
    end
    r.oath = parts[1] .. ", " .. parts[2] .. ", " .. parts[3] .. ". " .. tail

    -- hint: the asked office is not on one of the two wrong posts
    local others = {}
    for p = 1, 3 do if p ~= ask_post then others[#others + 1] = p end end
    r.hint_post = others[rand(1, 2)]
    r.hint = "The " .. r.ask .. " does not stand on post " .. ROMAN[r.hint_post] .. "."
    r.guided = "Answer post " .. ROMAN[ask_post] .. " with a " .. r.answer.gesture .. ": the " .. r.ask ..
        " holds post " .. ROMAN[ask_post] .. " and the " .. r.posts[ask_post].crest .. " crest there takes the " ..
        r.answer.gesture .. "."
    return r
end

function riddle.generate(rand)
    local office_perm = shuffle({ 1, 2, 3 }, rand)
    local crest_perm = shuffle({ 1, 2, 3 }, rand)
    local gesture_perm = shuffle({ 1, 2, 3 }, rand)
    return riddle.build(office_perm, crest_perm, gesture_perm, rand(1, 3), rand)
end

function riddle.check(r, post, gesture)
    if tonumber(post) ~= r.answer.post then return false end
    if type(gesture) ~= "string" then return false end
    return string.lower(gesture) == r.answer.gesture
end

-- Bell ---------------------------------------------------------------------------------------------------

local RULES = { "reverse", "invert", "rotate" }
local RULE_TEXT = {
    reverse = "Tonight the watch reverses its call.",
    invert = "Tonight the watch answers in opposites.",
    rotate = "Tonight the watch sends the first beat to the back.",
}

local function apply_rule(rule, beats)
    local out = {}
    if rule == "reverse" then
        for i = 1, 3 do out[i] = beats[4 - i] end
    elseif rule == "invert" then
        for i = 1, 3 do out[i] = (beats[i] == "long") and "short" or "long" end
    else
        out[1], out[2], out[3] = beats[2], beats[3], beats[1]
    end
    return out
end

local function seq_key(s) return s[1] .. "," .. s[2] .. "," .. s[3] end
local function seq_text(s) return s[1] .. ", " .. s[2] .. ", " .. s[3] end
riddle.seq_key = seq_key

function riddle.bell_generate(rand)
    local beats, rule, answer
    while true do
        beats = {}
        for i = 1, 3 do beats[i] = (rand(1, 2) == 1) and "long" or "short" end
        if not (beats[1] == beats[2] and beats[2] == beats[3]) then
            rule = RULES[rand(1, 3)]
            answer = apply_rule(rule, beats)
            if seq_key(answer) ~= seq_key(beats) then break end
        end
    end
    -- distractors: the other rules' results and the original, then any remaining sequences
    local seen = { [seq_key(answer)] = true }
    local pool = {}
    local function add(s)
        local k = seq_key(s)
        if not seen[k] then seen[k] = true; pool[#pool + 1] = s end
    end
    for _, rl in ipairs(RULES) do add(apply_rule(rl, beats)) end
    add(beats)
    for n = 0, 7 do
        local s = {}
        for i = 1, 3 do
            local bit = math.floor(n / (2 ^ (i - 1))) % 2
            s[i] = (bit == 1) and "long" or "short"
        end
        if not (s[1] == s[2] and s[2] == s[3]) then add(s) end
    end
    -- keep the most plausible ones first (rule results, original), but shuffle within the first 3 picks' pool
    local head = {}
    for i = 1, math.min(#pool, 4) do head[i] = pool[i] end
    head = shuffle(head, rand)
    local options = { head[1], head[2], head[3] }
    local answer_index = rand(1, 4)
    table.insert(options, answer_index, answer)
    local option_texts = {}
    for i = 1, 4 do option_texts[i] = seq_text(options[i]) end
    return {
        beats = beats, rule = rule, rule_text = RULE_TEXT[rule], answer = answer,
        options = options, option_texts = option_texts, answer_index = answer_index,
        beats_text = seq_text(beats),
    }
end

function riddle.bell_check(b, option_index)
    return tonumber(option_index) == b.answer_index
end

return riddle
