-- A personal Quest, never a shared task. Only character buckets may unlock passage.
local J = { task_id = nil } -- TODO(id) same reserved ID as journal/the_shifting_canopy.sql
local parts = { "hide", "fang", "shell", "talon" }

function J.goals(S, client, loot_id)
    local step = S.step(client)
    local function yes(test) return test and 1 or 0 end
    local function has(key) return S.has(client, key) end
    local finished = S.flagged(client)
    local won = finished or has("victory")
    local called = won or has("called") or S.get(client, "encounter") ~= ""
    local goals = {
        [0] = yes(step >= 2),
        [5] = yes(step >= 3),
        [6] = yes(step > 3 or has("kami_started") or has("kami")),
        [7] = (step > 3 or has("kami")) and 4 or math.min(4, S.count(client, "cleansed")),
        [8] = yes(step > 3 or has("kami")),
        [9] = yes(step > 3 or has("karavan_started") or has("karavan")),
        [10] = (step > 3 or has("karavan")) and 3 or math.min(3, S.count(client, "cores")),
        [11] = yes(step >= 5),
        [12] = yes(step >= 6),
        [13] = step >= 7 and 6 or math.min(6, S.count(client, "glands")),
        [14] = yes(has("brood_scout")),
        [15] = yes(called or has("key")),
        [16] = yes(called),
        [17] = yes(won),
        [18] = yes(finished),
    }
    for i, name in ipairs(parts) do
        local id = S.items[name]
        -- Inventory hints never replace the required simultaneous turn-in.
        goals[i] = yes(step >= 3 or (step == 2 and S.valid(id) and
            (loot_id == id or client:GetInventory():HasItem(id, 1, 35) >= 0)))
    end
    return goals
end

function J.sync(S, client, npc, loot_id)
    local task = J.task_id
    if not S.valid(task) or S.step(client) < 1 or client:IsTaskCompleted(task) then return end
    if not client:IsTaskActive(task) then
        -- Rebuild after a dropped quest or a full journal on the next NPC conversation.
        if not npc then return end
        client:AssignTask(task, npc:GetID(), true)
        if not client:IsTaskActive(task) then return end
    end
    local goals = J.goals(S, client, loot_id)
    local who = eq.get_initiator()
    local own = who and who.valid and who:CharacterID() == client:CharacterID()
    for i = 0, 18 do
        if goals[i] > 0 and client:IsTaskActivityActive(task, i) then
            -- EQ's done-count accessor refers to the current quest initiator.
            -- Defer other players' partial objectives until their next personal sync.
            if own or (i ~= 7 and i ~= 10 and i ~= 13) then
                local have = own and eq.get_task_activity_done_count(task, i) or 0
                if have >= 0 and goals[i] > have then
                    client:UpdateTaskActivity(task, i, goals[i] - have)
                end
            end
        end
    end
end
return J
