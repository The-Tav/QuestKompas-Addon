-- Which items the player's quests need, so that none is sold by mistake.
--
-- The game marks its own quest items in the bags. It does not mark ordinary things a quest asks for:
-- cloth, meat, ore, a sword. Those are found here:
--
--   now    a quest in the log asks for it, or it takes one to finish such a quest
--   later  a quest the player can get within LATER_LEVELS levels asks for it
--   starts it begins a quest the player has not done
--
-- What a quest needs comes from QuestieDB, and for quests that are not in it from the quest log's own
-- text. The list from item to quests is made once, spread over frames.

local _, ns = ...
local QuestItems = ns.NewModule("QuestItems")

local Util = ns.Util

QuestItems.LATER_LEVELS = 10
QuestItems.SCAN_BUDGET_MS = 3

local QUEST_CLASS = 12 -- Enum.ItemClass.Questitem

-- The war effort of Ahn'Qiraj asks for nearly every kind of cloth, metal, leather and herb. It only runs
-- now and then, so it is no reason to keep them.
local WAR_EFFORT = -365

local byItem           -- [itemId] = questId[]: every quest that asks for it, once scanned
local begins           -- [itemId] = questId[]: the quests it begins
local routine, scanFrame
local later = {}       -- [itemId] = need[] or false; forgotten when the quests on offer change
local now              -- { items = { [itemId] = need[] }, names = { [name] = need[] } }
local listeners = {}

--- Called when the answers may have changed.
function QuestItems.OnChange(callback)
    listeners[#listeners + 1] = callback
end

local function changed()
    for _, callback in ipairs(listeners) do
        callback()
    end
end

--- The quest log changed.
function QuestItems.LogChanged()
    now = nil
    changed()
end

--- Quests were taken or finished, or the level changed: other quests are ahead now.
function QuestItems.MarkDirty()
    now, later = nil, {}
    changed()
end

local function scan()
    local asked, starting = {}, {}
    local function note(list, itemIds, questId)
        for _, itemId in ipairs(itemIds or {}) do
            list[itemId] = list[itemId] or {}
            table.insert(list[itemId], questId)
        end
    end
    local deadline = debugprofilestop() + QuestItems.SCAN_BUDGET_MS
    for _, questId in ipairs(ns.Database.AllQuestIds()) do
        local wanted, tools, starters = ns.Database.QuestItems(questId)
        note(asked, wanted, questId)
        note(asked, tools, questId)
        note(starting, starters, questId)
        if debugprofilestop() > deadline then
            coroutine.yield()
            deadline = debugprofilestop() + QuestItems.SCAN_BUDGET_MS
        end
    end
    return asked, starting
end

--- Reads every quest again. Also after another addon has published corrections.
function QuestItems.Scan()
    routine = coroutine.create(scan)
    scanFrame = scanFrame or CreateFrame("Frame")
    scanFrame:SetScript("OnUpdate", function(self)
        local ok, asked, starting = coroutine.resume(routine)
        if not ok or coroutine.status(routine) == "dead" then
            routine = nil
            self:SetScript("OnUpdate", nil)
            if ok then
                byItem, begins = asked, starting
                QuestItems.MarkDirty()
            else
                Util.Debug("Quest item scan failed: " .. tostring(asked))
            end
        end
    end)
end

-- Quests in the log ---------------------------------------------------------------------------------

--- "3/10 Linen Cloth" or "Linen Cloth: 3/10" as "linen cloth".
local function nameIn(text)
    return (text or ""):gsub("%d+%s*/%s*%d+", ""):gsub("^[%s:]+", ""):gsub("[%s:]+$", ""):lower()
end

local function add(list, key, need)
    list[key] = list[key] or {}
    for _, other in ipairs(list[key]) do
        if other.questId == need.questId then
            return
        end
    end
    table.insert(list[key], need)
end

local function readLog()
    local found = { items = {}, names = {} }
    for questId, entry in pairs(ns.PlayerState.state.active) do
        local record = ns.Database.Quest(questId)
        local function need(objective)
            return { questId = questId, title = record and record.name or entry.title or "?",
                have = objective and objective.numFulfilled, count = objective and objective.numRequired }
        end
        local objectives = {}
        for _, objective in ipairs(entry.objectives) do
            if objective.type == "item" then
                local name = nameIn(objective.text)
                if name ~= "" then
                    objectives[name] = objective
                    add(found.names, name, need(objective))
                end
            end
        end
        local wanted, tools
        if record then
            wanted, tools = ns.Database.QuestItems(questId)
        end
        for _, itemId in ipairs(wanted or {}) do
            local name = ns.Database.ItemName(itemId)
            add(found.items, itemId, need(name and objectives[name:lower()]))
        end
        for _, itemId in ipairs(not entry.ready and tools or {}) do
            add(found.items, itemId, need())
        end
    end
    return found
end

-- Quests to come ------------------------------------------------------------------------------------

-- What is waited for does not matter here, only that the player can get the quest some day.
local IGNORED = { preQuestSingle = false, preQuestGroup = false, parentQuest = 0, availableStartingWith = 0 }

local function isAhead(questId, ctx)
    local record = ns.Database.Quest(questId)
    local givers = record and record.zoneOrSort ~= WAR_EFFORT and record.startedBy
    if not givers or not (givers[1] and givers[1][1] or givers[2] and givers[2][1] or givers[3] and givers[3][1]) then
        return false
    end
    -- As it will be when the player is high enough for it, up to LATER_LEVELS from now.
    local level = math.max(ctx.level, record.requiredLevel or 0,
        (record.questLevel or 0) - ns.Eligibility.RED_LEVELS + 1)
    if level > ctx.level + QuestItems.LATER_LEVELS then
        return false
    end
    local then_ = setmetatable({ level = level }, { __index = ctx })
    local open = setmetatable({}, { __index = function(_, key)
        local ignored = IGNORED[key]
        if ignored ~= nil then
            return ignored
        end
        return record[key]
    end })
    return (ns.Eligibility.Check(open, then_)) == true
end

local function findLater(itemId)
    local list = {}
    local ctx = byItem and byItem[itemId] and ns.PlayerState.EligibilityContext()
    for _, questId in ipairs(ctx and byItem[itemId] or {}) do
        if isAhead(questId, ctx) then
            local record = ns.Database.Quest(questId)
            list[#list + 1] = { questId = questId, title = record.name, required = record.requiredLevel or 0 }
        end
    end
    table.sort(list, function(a, b)
        if a.required ~= b.required then
            return a.required < b.required
        end
        return a.questId < b.questId
    end)
    return list[1] and list or false
end

-- Answers -------------------------------------------------------------------------------------------

--- The quests in the log that need an item, nil when none does.
---@param name string? the item's name, for quests that are not in QuestieDB
---@return table[]? needs { questId, title, have?, count? }
function QuestItems.Now(itemId, name)
    now = now or readLog()
    return now.items[itemId] or name and now.names[name:lower()] or nil
end

--- The quests to come that need an item, the first one first; nil when none does or it is not known yet.
---@return table[]?
function QuestItems.Later(itemId)
    if later[itemId] == nil then
        later[itemId] = findLater(itemId)
    end
    return later[itemId] or nil
end

--- The quest an item begins, when the player has not done it; at any level, for the item stays in the bag.
---@return number? questId
function QuestItems.Starts(itemId)
    local state = ns.PlayerState.state
    for _, questId in ipairs(begins and begins[itemId] or {}) do
        if not state.completed[questId] and not state.activeSet[questId] then
            local record = ns.Database.Quest(questId)
            if record and Util.MatchesMask(record.requiredRaces, state.raceFlag)
                and Util.MatchesMask(record.requiredClasses, state.classFlag) then
                return questId
            end
        end
    end
end

--- Why an item should be kept; nil when no quest needs it.
---@return string? reason "now", "starts" or "later"
function QuestItems.Reason(itemId, name)
    return QuestItems.Now(itemId, name) and "now" or QuestItems.Starts(itemId) and "starts"
        or QuestItems.Later(itemId) and "later" or nil
end

--- Whether an item belongs to a quest by its kind, as the game says it.
---@return boolean
function QuestItems.IsQuestKind(itemId)
    local instant = C_Item and C_Item.GetItemInfoInstant
    return instant ~= nil and select(6, instant(itemId)) == QUEST_CLASS
end

--- How many of an item the quests in the log ask for together; nil when it cannot be said.
---@return number?
function QuestItems.Required(itemId, name)
    local total = 0
    for _, need in ipairs(QuestItems.Now(itemId, name) or {}) do
        if not need.count or need.count <= 0 then
            return nil
        end
        total = total + need.count
    end
    return total
end
