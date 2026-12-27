-- What the next step takes: the item to use, and the creatures or people to find. UI/StepButtons.lua has a
-- button for each next to the arrow.
--
-- The item is the one the game itself puts next to the quest in its list of objectives. Few quests from
-- Classic have that, so what the quest giver handed over and what QuestieDB says the quest takes count
-- too, when they can be used and are in the bags.
--
-- Whom to find: whoever takes or gives the quest, or the creatures that live where the route goes.
-- An item often drops from many kinds. Only those near the stop are of any use there.

local _, ns = ...
local StepHelp = ns.NewModule("StepHelp")

local Util = ns.Util

StepHelp.NEAR_YARDS = 150   -- creatures this close to the stop live there
StepHelp.MASTER_YARDS = 60  -- the flight master is this close to his flight point
StepHelp.MAX_NAMES = 6
StepHelp.MAX_MACRO = 255    -- characters; the game cuts off the rest

local function secret(value)
    return issecretvalue ~= nil and issecretvalue(value)
end

-- The item ------------------------------------------------------------------------------------------

---@return number how many the player has with them, 0 when the game does not say
local function count(itemId)
    local number = C_Item.GetItemCount and C_Item.GetItemCount(itemId)
    return number and not secret(number) and number or 0
end

--- The item in the game's own list of objectives.
---@param ready boolean the quest only has to be handed in
---@return number? itemId
local function gamesItem(questId, ready)
    local index = GetQuestLogSpecialItemInfo and C_QuestLog.GetLogIndexForQuestID
        and C_QuestLog.GetLogIndexForQuestID(questId)
    if not index then
        return nil
    end
    local link, _, _, whenReady = GetQuestLogSpecialItemInfo(index)
    return link and (not ready or whenReady) and C_Item.GetItemInfoInstant(link) or nil
end

--- What can be used for a step, from what the player has with them.
---@param entry table ranked entry from ns.Planner
---@return number? itemId
---@return number? count
function StepHelp.Item(entry)
    local action, how = entry.action, ns.Travel.FirstOf(entry.flight)
    if how then
        return how.hearth and ns.Hearth.ITEM_ID or nil
    end
    local quest = ns.PlayerState.state.active[action.questId]
    if not quest or not (C_Item and (action.kind == "objective" or action.kind == "turnin")) then
        return nil
    end
    local itemId = gamesItem(action.questId, quest.ready)
    if itemId and count(itemId) > 0 then
        return itemId, count(itemId)
    end
    if quest.ready or not ns.Database.QuestExists(action.questId) then
        return nil
    end
    local handed, _, tools = ns.Database.QuestHandedItem(action.questId), ns.Database.QuestItems(action.questId)
    local ids = { handed }
    for _, id in ipairs(tools or {}) do
        ids[#ids + 1] = id
    end
    for _, id in ipairs(ids) do
        if count(id) > 0 and C_Item.GetItemSpell(id) then
            return id, count(id)
        end
    end
end

-- Whom to find --------------------------------------------------------------------------------------

--- The names of those who are at a place, the most common first. When none is, whoever is closest.
---@param npcIds number[]
---@param place table { continent, wx, wy }
---@return string[]
local function namesAt(npcIds, place)
    local found = {}
    for order = 1, math.min(#npcIds, ns.Locations.MAX_ITEM_SOURCES) do -- as many as the stop was chosen from
        local npcId, near, closest = npcIds[order], 0, math.huge
        for _, point in ipairs(ns.Locations.ForNpc(npcId, true)) do
            if point.continent == place.continent then
                local yards = Util.Distance(point.wx, point.wy, place.wx, place.wy)
                closest = math.min(closest, yards)
                near = near + (yards <= StepHelp.NEAR_YARDS and 1 or 0)
            end
        end
        found[order] = { name = ns.Database.NpcName(npcId), near = near, closest = closest, order = order }
    end
    table.sort(found, function(a, b)
        if a.near ~= b.near then
            return a.near > b.near
        elseif a.closest ~= b.closest then
            return a.closest < b.closest
        end
        return a.order < b.order
    end)
    local names, seen = {}, {}
    for _, creature in ipairs(found) do
        local name = creature.name
        if name and not seen[name] and #names < StepHelp.MAX_NAMES and (creature.near > 0 or #names == 0) then
            seen[name] = true
            names[#names + 1] = name
        end
    end
    return names
end

--- The creatures or people that what is left of a step is about.
---@return number[] npcIds
local function creaturesOf(action)
    local npcIds, state = {}, ns.Group.State()
    for _, part in ipairs(action.parts or { action }) do
        for _, npcId in ipairs(ns.Candidates.Creatures(action.questId, ns.Together.IndexOf(part), state)) do
            npcIds[#npcIds + 1] = npcId
        end
    end
    return npcIds
end

local function findNames(entry)
    local action, how = entry.action, ns.Travel.FirstOf(entry.flight)
    if how and (how.hearth or how.transport) then
        return {}
    elseif how or action.kind == "flightpath" then
        local place = how and how.from or entry.point
        local master, yards = ns.Services.Nearest("flightmaster", place)
        return { master and yards <= StepHelp.MASTER_YARDS and ns.Database.NpcName(master.npcId) or nil }
    elseif action.kind == "farm" then
        return action.names or {}
    elseif action.key:find("^town:") then
        return { action.detail }
    elseif entry.point.sold then -- by whoever stands there
        return { ns.Database.NpcName(entry.point.npcId) }
    end
    local record = ns.Database.Quest(action.questId)
    if action.kind == "objective" then
        return namesAt(creaturesOf(action), entry.point)
    elseif record then
        local people = action.kind == "turnin" and record.finishedBy or record.startedBy
        return namesAt(people and people[1] or {}, entry.point)
    end
    return {}
end

local lastKey, lastNames

--- Whom to find for a step. Asked several times a second, so the answer is kept.
---@param entry table ranked entry from ns.Planner
---@return string[] names empty when it is not about anybody
function StepHelp.Names(entry)
    local how = ns.Travel.FirstOf(entry.flight)
    local key = table.concat({ table.concat(ns.Together.Keys(entry.action), " "), math.floor(entry.point.wx),
        math.floor(entry.point.wy), how and (how.from and how.from.name or "hearth") or "" }, "@")
    if key ~= lastKey then
        local names = findNames(entry)
        -- Before ns.Services has read everybody, an empty answer may only mean that it is early.
        if #names == 0 and not ns.Services.IsReady() then
            return names
        end
        lastKey, lastNames = key, names
    end
    return lastNames
end

--- Forgets the answer, e.g. when the quest data changed.
function StepHelp.Reset()
    lastKey, lastNames = nil, nil
end

--- A macro that targets the nearest of them. With several kinds the next is only tried while there is
--- nobody alive to show for it. So a target from before has to go first, but not an enemy in a fight.
---@param names string[]
---@return string? macro nil without anybody to target
function StepHelp.Macro(names)
    local usable = {}
    for _, name in ipairs(names) do
        if not name:find("[%[%];\n]") then -- these mean something else in a macro
            usable[#usable + 1] = name
        end
    end
    if #usable < 2 then
        return usable[1] and "/targetexact " .. usable[1] or nil
    end
    local macro = "/cleartarget [nocombat][noharm][dead]\n/targetexact " .. usable[1]
    for index = 2, #usable do
        local longer = macro .. "\n/targetexact [noexists][dead] " .. usable[index]
        if #longer > StepHelp.MAX_MACRO then
            break
        end
        macro = longer
    end
    return macro
end
