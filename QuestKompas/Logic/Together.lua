-- Objectives of one quest that are done in the same area are one step for the player: "kill 10
-- Highwaymen" and "kill 6 Mercenaries" in the same camp is one trip, not two stops 20 yards apart.
--
-- The route is planned with every objective by itself, since each has places of its own to choose
-- between. Only then, when the places are known, are those that ended up together joined. So this
-- changes what the player is told, not where the route goes, and objectives of a quest that are far
-- apart stay separate steps.
--
-- A joined step lists all that is left to do there and is done when the last of it is. It leads to
-- the first of its places where something is left.
--
-- Pure: works on anything with an action and a point, both stops of a plan and ranked entries.

local _, ns = ...
local Together = ns.NewModule("Together")

local Util = ns.Util

--- How far apart two places can be and still be one area: as far as a place to farm reaches
--- (ns.Area.FARM_YARDS), about ten seconds on foot. Of 81 pairs of objectives in the routes of 21
--- characters, 36 were this close, most of them within 50 yards.
Together.YARDS = 75

---@return boolean
function Together.IsNear(a, b)
    return a.continent == b.continent and Util.Distance(a.wx, a.wy, b.wx, b.wy) <= Together.YARDS
end

--- The number of an objective within its quest, nil for any other step.
---@return number?
function Together.IndexOf(action)
    return tonumber(action.key:match("^objective:%d+:(%d+)$"))
end

--- The keys of all that a step is made of; most steps have only their own.
---@return string[]
function Together.Keys(action)
    local keys = {}
    for index, part in ipairs(action.parts or { action }) do
        keys[index] = part.key
    end
    return keys
end

--- Whether a key means this step or something in it.
---@return boolean
function Together.Has(action, key)
    for _, part in ipairs(action.parts or { action }) do
        if part.key == key then
            return true
        end
    end
    return false
end

--- One action for several objectives of a quest, in the order the quest log has them. Its key is that
--- of the first, whatever order the route takes them in.
---@param actions table[]
---@return table action the only one there is, or one with `parts` and a line of `detail` for each
function Together.Action(actions)
    if #actions == 1 then
        return actions[1]
    end
    local parts, lines, seen, xp = {}, {}, {}, 0
    for index, action in ipairs(actions) do
        parts[index] = action
    end
    table.sort(parts, function(a, b) return Together.IndexOf(a) < Together.IndexOf(b) end)
    for _, action in ipairs(parts) do
        xp = xp + (action.xp or 0)
        if action.detail and not seen[action.detail] then -- some quests have two of the same name
            seen[action.detail] = true
            lines[#lines + 1] = action.detail
        end
    end
    local joined = {}
    for key, value in pairs(parts[1]) do
        joined[key] = value
    end
    joined.parts, joined.xp = parts, xp
    joined.detail = lines[1] and table.concat(lines, "\n") or nil
    return joined
end

--- Joins the objectives in a list that belong together, at the place of the first of them. Doing the
--- others there and then is always allowed: the objectives of a quest go in any order.
---@param list table[] { action, point }, in the order the player will do them
---@return table[] joined the same items, and a new one with `parts` (the items) for each group
function Together.Join(list)
    local groups, result = {}, {}
    -- What a vendor sells is a visit of its own, even next to where the rest is done.
    local function isWork(item)
        return Together.IndexOf(item.action) ~= nil and not item.point.sold
    end
    for _, item in ipairs(list) do
        local home
        if isWork(item) then
            for _, group in ipairs(groups) do
                if isWork(group[1]) and group[1].action.questId == item.action.questId
                    and Together.IsNear(group[1].point, item.point) then
                    home = group
                    break
                end
            end
        end
        if home then
            home[#home + 1] = item
        else
            groups[#groups + 1] = { item }
        end
    end
    for index, group in ipairs(groups) do
        local item = group[1]
        if #group > 1 then
            local actions = {}
            item = {}
            for key, value in pairs(group[1]) do
                item[key] = value
            end
            for part, member in ipairs(group) do
                actions[part] = member.action
            end
            item.action, item.parts = Together.Action(actions), group
        end
        result[index] = item
    end
    return result
end

--- The list as it was before Together.Join, but with what was joined side by side.
---@return table[]
function Together.Split(list)
    local result = {}
    for _, item in ipairs(list) do
        for _, part in ipairs(item.parts or { item }) do
            result[#result + 1] = part
        end
    end
    return result
end

--- What else can be done in the area of the first step: objectives of other quests. They stay steps
--- of their own, since each quest is skipped, hidden and chosen by itself, but the player should know
--- while they are there.
---@param list table[] ranked entries
---@param held table<number, boolean> the quests in the log
---@return table[] entries
function Together.Others(list, held)
    local others, top = {}, list[1]
    if top and Together.IndexOf(top.action) then
        for index = 2, #list do
            local entry = list[index]
            if Together.IndexOf(entry.action) and entry.action.questId ~= top.action.questId
                and held[entry.action.questId] and Together.IsNear(top.point, entry.point) then
                others[#others + 1] = entry
            end
        end
    end
    return others
end
