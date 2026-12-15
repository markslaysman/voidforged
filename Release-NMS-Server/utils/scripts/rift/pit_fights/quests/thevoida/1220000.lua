-- ============================================================================
-- PIT FIGHTS: the Pit Bookie (npc_types 1220000), The Void
-- Deploy to: quests/thevoida/1220000.lua
-- Takes bets, pays winnings, shows odds, results and the weekly ladder, sends players to watch.
-- Also the clock: every 5 s it posts the announcements and settles finished fights.
-- ============================================================================

local ab  = require("arena_core")
local cfg = ab.cfg

-- Everything the Bookie says goes to the player as a tell (less spam around him); the speaker is whoever
-- talked to him last (event_say sets it). Without one (shouldn't happen) he says it aloud.
local listener
local function tell(npc, text)
    if listener and listener.valid then
        listener:Message(257, npc:GetCleanName() .. " tells you, '" .. text .. "'")
    else
        npc:Say(text)
    end
end

local function link(text, display) return "[" .. eq.say_link(text, true, display or text) .. "]" end

local function next_match()
    local at = ab.next_fight_at()
    return at and ab.match(at)
end

local function side_from(m, word)
    word = (word or ""):lower()
    for _, side in ipairs({ "a", "b" }) do
        local key, name = m[side], m.name[side]:lower()
        if word == key or (#word >= 3 and name:find(word, 1, true)) then return side end
    end
end

local function is_open(m, t) return t >= m.at - cfg.open_before end

local function menu(npc, client, m)
    local t = os.time()
    local links = { link("bet"), link("how it works"), link("my bets"), link("collect"), link("last fight"), link("ladder") }
    if is_open(m, t) then table.insert(links, 2, link("watch")) end
    tell(npc, ab.esc(table.concat(links, "  ")))
end

local function show_sides(npc, m)
    tell(npc, ab.esc(string.format("Who do you back? %s (%d%%) or %s (%d%%)", link("back " .. m.a, m.name.a), m.odds.a,
        link("back " .. m.b, m.name.b), m.odds.b)))
end

local function show_amounts(npc, client, m, side)
    local bet = ab.get_bet(m, client:CharacterID())
    if bet and bet.side ~= side then
        tell(npc, ab.esc(string.format("You've backed %s already. You can add to that bet, not switch sides.", m.name[bet.side])))
        return
    end
    for _, c in ipairs(cfg.currencies) do
        local opts = {}
        for _, amount in ipairs(c.presets) do
            opts[#opts + 1] = link(string.format("bet %s %d %s", m[side], amount, c.key), ab.commas(amount))
        end
        if #opts > 0 then tell(npc, ab.esc(string.format("On %s, in %s: %s", m.name[side], c.name, table.concat(opts, " ")))) end
    end
    local limits = {}
    for _, c in ipairs(cfg.currencies) do limits[#limits + 1] = ab.commas(c.cap) .. " " .. c.name end
    tell(npc, ab.esc(string.format("Or name your own: \"bet %s <amount> <%s>\". Limit per fight: %s.", m[side],
        cfg.currencies[1].key .. "|" .. cfg.currencies[#cfg.currencies].key, table.concat(limits, ", "))))
end

local function how_it_works(npc)
    tell(npc, ab.esc(string.format("Two legends fight in the arena %s. Bets are open until the gates open. "
        .. "You don't have to watch, but you can: the arena opens %d minutes before the fight.", ab.schedule_text(), cfg.open_before / 60)))
    tell(npc, ab.esc("The posted odds are the real odds: they come from each legend's standing, and the result follows them "
        .. "exactly. An underdog at 40% wins two fights in five."))
    tell(npc, ab.esc(string.format("Each currency has its own pool. Winners split the losing side's pool, less a %d%% house cut, in "
        .. "proportion to their stakes, so a winning bet always gets its stake back plus a share. If nobody takes the other side "
        .. "in a currency, those bets are refunded.", cfg.house_cut_pct)))
    tell(npc, ab.esc("One side per fight: you can add to your bet, but not switch. Winnings wait here until you collect them."))
    tell(npc, ab.esc(string.format("The weekly ladder ranks you by how many of your picks were right (at least %d picks to be ranked). Each Monday the best record is crowned.",
        cfg.ladder_min_picks or 1)))
end

local function my_bets(npc, client, m)
    local bet = m and ab.get_bet(m, client:CharacterID())
    if bet then
        tell(npc, ab.esc(string.format("On the next fight you have %s on %s.", ab.amounts_text(bet.amounts), m.name[bet.side])))
    else
        tell(npc, ab.esc("You have nothing on the next fight."))
    end
    local owed = ab.owed(client:CharacterID())
    if next(owed) then tell(npc, ab.esc("Waiting for you: " .. ab.amounts_text(owed) .. ". " .. link("collect") .. " it.")) end
end

local function last_fight(npc, client)
    local id = tonumber(eq.get_data("ab_last") or "")
    if not id then tell(npc, ab.esc("No fight has been settled yet.")) return end
    local m = ab.match(id)
    local lines = ab.report(m)
    if lines then
        for _, line in ipairs(lines) do client:Message(15, ab.esc(line)) end
    else
        local w = eq.get_data("ab_set_" .. m.id)
        if w == "void" or m.void then
            client:Message(15, ab.esc(string.format("%s against %s was called off, and every bet refunded.", m.name.a, m.name.b)))
        elseif w == "a" or w == "b" then
            client:Message(15, ab.esc(string.format("%s defeated %s. Nobody was in the stands to see how.", m.name[w], m.name[ab.loser_of(w)])))
        end
    end
end

local function ladder(npc, client)
    local week = ab.week_of(os.time())
    local top = ab.week_top(week)
    if #top == 0 then
        client:Message(15, ab.esc("This week's ladder is empty so far."))
    else
        client:Message(15, ab.esc("This week's best picks:"))
        for i = 1, math.min(cfg.ladder_show, #top) do
            local e = top[i]
            client:Message(15, ab.esc(string.format("%d. %s: %d%% (%d of %d right)%s", i, e.name, ab.hit_rate(e), e.correct, e.picks,
                ab.qualifies(e) and "" or " - not ranked yet")))
        end
    end
    local r = ab.week_record(week, client:CharacterID())
    client:Message(15, ab.esc(string.format("You: %d%% (%d of %d right)%s.", ab.hit_rate(r), r.correct, r.picks,
        ab.qualifies(r) and "" or string.format(", %d picks needed to be ranked", cfg.ladder_min_picks or 1))))
    local last = ab.week_top(week - 1)[1]
    if last and ab.qualifies(last) then client:Message(15, ab.esc(string.format("Last week's champion: %s, %d%% (%d of %d right).", last.name, ab.hit_rate(last), last.correct, last.picks))) end
end

local GM_HELP = "pitfights status | mode on/test/off | test <minutes> (bossA bossB) | test cancel | seed <boss> <amount> <plat/shards> | winner (test fights) | settle"

local function gm(npc, client, msg)
    if client:Admin() < cfg.gm_status then return false end
    local function say(text) client:Message(15, ab.esc("[Pit Fights] " .. text)) end
    if msg:find("^gm mode") then
        local v = msg:match("^gm mode (%a+)")
        if v == "on" or v == "test" or v == "off" then
            ab.set_mode(v)
            if v == "off" and ab.test_at() and ab.test_at() > os.time() then
                ab.cancel_test()
                say("The pending GM test fight is cancelled.")
            end
            npc:SetEntityVariable("ab_hidden", "")   -- re-apply visibility now
            ab.apply_visibility(npc)
            say(({ on = "ON: open to everyone.", test = "TEST: runs, but only GMs see the Bookie, bets and announcements.",
                   off = "OFF: hidden, no fights. Bets already placed still settle." })[v])
        else
            say("Say: pitfights mode on | test | off")
        end
        return true
    end
    if msg:find("^gm status") then
        local at = ab.next_fight_at()
        local m = at and ab.match(at)
        say(string.format("Mode: %s. Schedule: %s. Salt: %s.", ab.mode():upper(), ab.schedule_text(), ab.salt() and "ok" or "MISSING"))
        local run, left = ab.fight_in_progress()
        if run then say(string.format("In progress: %s, settles in %s.", ab.matchup_text(run), ab.duration(left))) end
        if m then say(string.format("Next fight in %s: %s%s.", ab.duration(at - os.time()), ab.matchup_text(m),
            ab.is_scheduled(at) and "" or " (GM test)")) end
        return true
    end
    if msg:find("^gm help") or msg == "gm" then say(GM_HELP) return true end
    if msg:find("^gm test cancel") then
        local at = ab.test_at()
        if at and at > os.time() then
            ab.cancel_test()
            say("Test fight cancelled. Bets already on it still settle at its time.")
        else
            say("There is no pending test fight.")
        end
        return true
    end
    -- gm test <minutes> [bossA bossB]: an extra fight (boss keys as in the config; without them, the day's pair)
    local mins, rest = msg:match("^gm test (%d+)%s*(.*)$")
    if mins then
        if ab.mode() == "off" then
            say("Pit Fights is off. Say \"pitfights mode test\" first.")
            return true
        end
        local t = os.time()
        local at = t + tonumber(mins) * 60
        -- It may not overlap a scheduled fight (from its walk-out to a minute after it ends)
        for _, n in ipairs(ab.scheduled_near(at, 1, 1)) do
            if at + cfg.fight_seconds + 60 > n - cfg.intro_seconds and at - cfg.intro_seconds < n + cfg.fight_seconds + 60 then
                say("That would overlap a scheduled fight. Pick another time.")
                return true
            end
        end
        local a, b = rest:match("^(%w+)%s+(%w+)")
        local known = {}
        for _, k in ipairs(ab.roster) do known[k] = true end
        if (rest ~= "" and not a) or (a and not (known[a] and known[b] and a ~= b)) then
            local bad = {}
            for w in rest:gmatch("%S+") do if not known[w] then bad[#bad + 1] = w end end
            say((#bad > 0 and ("Unknown boss: " .. table.concat(bad, ", ") .. ". ") or "")
                .. "Name two different bosses (or none for the day's pair): " .. table.concat(ab.roster, " "))
            return true
        end
        if not a then
            -- the day's pair: the next scheduled fight's matchup
            for _, n in ipairs(ab.scheduled_near(t, 0, 2)) do
                if n > t then
                    local dm = ab.match(n)
                    if dm then a, b = dm.a, dm.b end
                    break
                end
            end
        end
        -- the pair first, then the time, so a zone never sees the time without its pair
        if a then eq.set_data("ab_test_mu", a .. "|" .. b, "86400") else eq.delete_data("ab_test_mu") end
        eq.set_data("ab_test_at", tostring(at), "86400")
        ab.forget_test()
        local m = ab.match(at)
        say(string.format("Test fight in %s minutes: %s.", mins, ab.matchup_text(m)))
        return true
    end
    local side_word, amount, cur = msg:match("^gm seed (%S+) (%d+) (%S+)")
    if side_word then
        local m = next_match()
        local side, c = m and side_from(m, side_word), ab.currency(cur)
        if side and c then
            ab.seed_pool(m, side, c, tonumber(amount))
            say(string.format("Seeded %s %s on %s (house money: it never comes back to you; if this side loses, the winners share it).", ab.commas(tonumber(amount)), c.name, m.name[side]))
        else
            say("Say: pitfights seed <boss> <amount> <plat/shards> (a boss in the next fight)")
        end
        return true
    end
    if msg:find("^gm settle") then
        local n = ab.settle_due() or 0
        say(n == 0 and "Nothing was due." or string.format("Settled %d fight%s.", n, n == 1 and "" or "s"))
        return true
    end
    if msg:find("^gm winner") then
        local m = next_match()
        if m and ab.is_scheduled(m.at) then
            say("winner only works on GM test fights. The next fight is a scheduled one.")
            return true
        end
        local w = m and ab.winner(m)
        pcall(eq.debug, ab.esc(string.format("[Pit Fights] %s checked the winner of test fight %s", client:GetCleanName(), m and m.id or "-")))
        say(w and ("Test fight winner: " .. m.name[w]) or "No salt: the arena is closed.")
        return true
    end
    return false
end

function event_spawn(e)
    ab.apply_visibility(e.self)
    eq.set_timer("ab_tick", 5000)
end

function event_timer(e)
    if ab.on_hide_timer(e.self, e.timer) then return end
    if e.timer ~= "ab_tick" then return end
    ab.apply_visibility(e.self)                      -- hidden from players unless Pit Fights is on
    if eq.get_zone_instance_id() ~= 0 then return end   -- only the main Void settles
    ab.settle_due()                                   -- always, so bets placed before a switch-off still pay
    ab.announce_tick()
end

-- GM commands said anywhere in The Void or The Arena Two ("pitfights ..."): global_player.pl stores "charid|command" in the
-- ab_gm_cmd bucket and signals the Bookie, which works even while it's hidden
function event_signal(e)
    if e.signal ~= 1 then return end
    local char_id, cmd = (eq.get_data("ab_gm_cmd") or ""):match("^(%d+)|(.*)$")
    eq.delete_data("ab_gm_cmd")
    if not char_id then return end
    local client = eq.get_entity_list():GetClientByCharID(tonumber(char_id))
    if not (client and client.valid) then return end
    local msg = ("gm " .. cmd):lower():gsub("%s+$", "")
    if not gm(e.self, client, msg) then client:Message(15, ab.esc("[Pit Fights] " .. GM_HELP)) end
end

function event_say(e)
    local npc, client, msg = e.self, e.other, e.message
    listener = client
    local lower = msg:lower()
    if not ab.open_to(client) then return end   -- off, or test and not a GM: the Bookie isn't there
    ab.settle_due()
    local m = next_match()
    if not m then return end

    if lower:find("hail") then
        if not ab.salt() then tell(npc, ab.esc("The arena is closed today. Come back later.")) return end
        local run, left = ab.fight_in_progress()
        if run then tell(npc, ab.esc(string.format("%s is on in the arena right now. Results in about %s.", ab.matchup_text(run), ab.duration(left)))) end
        tell(npc, ab.esc(string.format("Step up, %s. Next in the arena, %s from now: %s.", client:GetCleanName(),
            ab.duration(m.at - os.time()), ab.matchup_text(m))))
        menu(npc, client, m)

    elseif lower:find("^gm ") then
        gm(npc, client, lower)

    elseif lower:find("^bet ") then
        local side_word, amount, cur = lower:match("^bet (%S+) ([%d,]+) (%S+)")
        local side = side_word and side_from(m, side_word)
        local c = cur and ab.currency(cur)
        if not (side and c) then
            local only = side_from(m, lower:match("^bet (%S+)"))
            if only and not amount then show_amounts(npc, client, m, only) return end
            tell(npc, ab.esc(string.format("Say it like this: \"bet %s 10000 %s\".", m.a, cfg.currencies[1].key)))
            return
        end
        local n = tonumber((amount:gsub(",", "")))
        if not n then tell(npc, ab.esc(string.format("Say it like this: \"bet %s 10000 %s\".", m.a, cfg.currencies[1].key))) return end
        local ok, text = ab.place_bet(client, m, side, c, n)
        tell(npc, ab.esc(ok and ("Done. " .. text) or text))

    elseif lower:find("^bet") then
        show_sides(npc, m)

    elseif lower:find("^back ") then
        local side = side_from(m, lower:match("^back (%S+)"))
        if side then show_amounts(npc, client, m, side) else show_sides(npc, m) end

    elseif lower:find("how it works") then
        how_it_works(npc)

    elseif lower:find("my bets") then
        my_bets(npc, client, m)

    elseif lower:find("^collect") then
        local paid = ab.collect(client)
        if next(paid) then tell(npc, ab.esc("Here you are: " .. ab.amounts_text(paid) .. "."))
        else tell(npc, ab.esc("I'm not holding anything for you.")) end

    elseif lower:find("last fight") then
        last_fight(npc, client)

    elseif lower:find("ladder") then
        ladder(npc, client)

    elseif lower:find("^watch") then
        local t = os.time()
        if is_open(m, t) or t < (ab.past_fight_times(t)[1] or 0) + cfg.fight_seconds + 120 then
            local s = cfg.spectate
            client:MovePC(cfg.zone.zone_id, s[1], s[2], s[3], s[4])
        else
            tell(npc, ab.esc(string.format("The arena opens %d minutes before the fight, in %s.", cfg.open_before / 60,
                ab.duration(m.at - cfg.open_before - t))))
        end
    end
end

function event_trade(e)
    local item_lib = require("items")
    item_lib.return_items(e.self, e.other, e.trade)
end
