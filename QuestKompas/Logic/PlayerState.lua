-- Everything we read about the character from the game client.

local _, ns = ...
local PlayerState = ns.NewModule("PlayerState")

local state = {
    level = 1,
    raceId = nil,
    raceFlag = nil,
    classFlag = nil,
    classId = nil,
    classToken = nil, -- "WARRIOR", the same in every language
    faction = nil,
    trivialRange = 5,
    xp = 0,
    xpMax = 0,
    rested = nil, -- { xp = left of the rested XP, factor = what it multiplies kills by }
    maxLevel = 60,
    numQuests = 0,  -- quests in the log (not headers)
    maxQuests = 25, -- quest log size; pickups are pointless when it is full
    completed = {}, -- [questId] = true
    active = {},    -- [questId] = { title, ready, failed, xp?, objectives = QuestObjectiveInfo[] }
    activeSet = {}, -- [questId] = true
}
PlayerState.state = state

function PlayerState.RefreshCharacter()
    state.level = UnitLevel("player") or 1
    local _, _, raceId = UnitRace("player")
    local _, classToken, classId = UnitClass("player")
    state.classId, state.classToken = classId, classToken
    state.raceId = raceId
    state.raceFlag = raceId and ns.Database.RaceMask(raceId)
    state.classFlag = classId and 2 ^ (classId - 1)
    state.faction = UnitFactionGroup("player")
    local range = C_QuestLog.GetTrivialRange and C_QuestLog.GetTrivialRange()
    state.trivialRange = (range and range > 0) and range or 5
    if raceId and not state.raceFlag then
        ns.Util.Print(ns.L.UNKNOWN_RACE:format(tostring(raceId)))
    end
end

function PlayerState.RefreshXp()
    state.xp = UnitXP("player") or 0
    state.xpMax = UnitXPMax("player") or 0
    local left = GetXPExhaustion and GetXPExhaustion()
    state.rested = nil
    if left and not (issecretvalue and issecretvalue(left)) and left > 0 then
        local _, _, factor = GetRestState()
        state.rested = { xp = left, factor = factor and factor > 1 and factor or 2 }
    end
    ns.Xp.REST_FACTOR = state.rested and state.rested.factor or 1
    state.maxLevel = (GetMaxPlayerLevel and GetMaxPlayerLevel()) or state.maxLevel
end

---@return number fraction of the current level done, 0-1 (1 at max level)
function PlayerState.LevelProgress()
    if state.level >= state.maxLevel or state.xpMax <= 0 then
        return 1
    end
    return math.min(1, state.xp / state.xpMax)
end

--- How much of the current level an amount of XP is worth, 0 when it cannot be said.
---@return number
function PlayerState.LevelShare(xp)
    if not xp or xp <= 0 or state.xpMax <= 0 or state.level >= state.maxLevel then
        return 0
    end
    return xp / state.xpMax
end

---@return boolean
function PlayerState.IsQuestLogFull()
    return state.numQuests >= state.maxQuests
end

function PlayerState.RefreshCompleted()
    wipe(state.completed)
    local ids = C_QuestLog.GetAllCompletedQuestIDs() or {}
    for i = 1, #ids do
        state.completed[ids[i]] = true
    end
end

--- QUEST_TURNED_IN fires before the completed list catches up; record it right away.
function PlayerState.MarkCompleted(questId)
    state.completed[questId] = true
    state.active[questId] = nil
    state.activeSet[questId] = nil
end

--- The XP the game itself says a quest in the log pays, nil when it does not say.
local function rewardXp(questId)
    local xp = GetQuestLogRewardXP and GetQuestLogRewardXP(questId)
    if not xp or (issecretvalue and issecretvalue(xp)) or xp <= 0 then
        return nil
    end
    return xp
end

local logShape

--- Reads the quest log. Returns true when something the route depends on changed: a quest came
--- or went, an objective was finished or a quest got ready. One more kill does not count.
---@return boolean changed
function PlayerState.RefreshQuestLog()
    -- New tables, not the old ones filled again: the route is planned over several frames and may be in
    -- the middle of reading them.
    local active, activeSet = {}, {}
    local maxQuests = C_QuestLog.GetMaxNumQuestsCanAccept and C_QuestLog.GetMaxNumQuestsCanAccept()
    state.maxQuests = (maxQuests and maxQuests > 0) and maxQuests or state.maxQuests
    local shape, seenBefore = {}, logShape ~= nil and state.active or nil
    for index = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(index)
        if info and not info.isHeader and not info.isHidden and info.questID and info.questID > 0 then
            local questId = info.questID
            local entry = {
                title = info.title,
                ready = C_QuestLog.ReadyForTurnIn(questId) == true or C_QuestLog.IsComplete(questId) == true,
                failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(questId) == true,
                objectives = C_QuestLog.GetQuestObjectives(questId) or {},
                xp = rewardXp(questId),
            }
            if seenBefore then -- since when it is here, for one taken while the addon was watching
                local before = seenBefore[questId]
                entry.takenAt = not before and GetTime() or before and before.takenAt or nil
            end
            active[questId], activeSet[questId] = entry, true
            shape[#shape + 1] = questId .. (entry.ready and "r" or "") .. (entry.failed and "f" or "")
            for _, objective in ipairs(entry.objectives) do
                shape[#shape + 1] = objective.finished and "x" or "-"
            end
        end
    end
    state.active, state.activeSet = active, activeSet
    -- Counted from visible entries: the client's own total can include hidden task quests,
    -- which do not take a slot.
    state.numQuests = ns.Util.Count(state.active)
    local newShape = table.concat(shape, " ")
    local changed = newShape ~= logShape
    logShape = newShape
    return changed
end

function PlayerState.RefreshAll()
    PlayerState.RefreshCharacter()
    PlayerState.RefreshXp()
    PlayerState.RefreshCompleted()
    PlayerState.RefreshQuestLog()
end

--- Context table for ns.Eligibility.Check.
---@return EligibilityContext
function PlayerState.EligibilityContext()
    return {
        level = state.level,
        raceFlag = state.raceFlag,
        classFlag = state.classFlag,
        trivialRange = state.trivialRange,
        completed = state.completed,
        active = state.activeSet,
        hidden = ns.Settings.GetHiddenSet(),
        unseen = ns.Unseen.quests,
        refusedUntil = ns.Refused.Until,
        classQuests = ns.Settings.Get("classQuests"),
        allClasses = ns.Database.AllClassesMask(),
        exclusiveTo = function(questId)
            local record = ns.Database.Quest(questId)
            return record and record.exclusiveTo
        end,
    }
end

-- Optional second opinion from Questie, which keeps a blacklist of quests that exist in the
-- data but not in the game. Questie only promises Questie.API as stable, so this is guarded
-- and silently skipped if Questie changes its internals.
local questieDoable

local function findQuestieDoable()
    if questieDoable ~= nil then
        return questieDoable or nil
    end
    questieDoable = false
    if not (C_AddOns.IsAddOnLoaded("Questie") and QuestieLoader and Questie and Questie.API) then
        return nil
    end
    local ok, questieDB = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    if ok and type(questieDB) == "table" and type(questieDB.IsDoable) == "function" then
        questieDoable = questieDB.IsDoable
    end
    return questieDoable or nil
end

--- true/false when Questie can answer, nil when it cannot (not installed, not ready, error).
---@return boolean?
function PlayerState.QuestieSaysDoable(questId)
    if not (Questie and Questie.API and Questie.API.isReady) then
        return nil
    end
    local isDoable = findQuestieDoable()
    if not isDoable then
        return nil
    end
    local ok, result = pcall(isDoable, questId, false, true)
    if not ok then
        questieDoable = false -- stop asking after the first failure
        ns.Util.Debug("Questie lookup failed: " .. tostring(result))
        return nil
    end
    return result == true
end

function PlayerState.HasQuestie()
    return findQuestieDoable() ~= nil
end
