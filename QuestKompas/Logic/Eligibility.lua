-- Can the player pick up this quest right now? Pure logic over a quest record and a context,
-- so it runs in the unit tests without a game client.
-- The rules mirror Questie's QuestieDB.IsDoable (GPL-3.0, github.com/Questie/Questie) as
-- reference; this is an independent implementation of the same game rules.

local _, ns = ...
local Eligibility = ns.NewModule("Eligibility")

local Util = ns.Util

--- specialFlags bit 1 = repeatable. Bit 2 is not looked at: it means that the quest is completed by
--- something happening in the game (exploring a place, an escort, taming a beast), not that it waits
--- for a world event.
local SPECIAL_REPEATABLE = 1

--- Repeatable only so that a lost item can be had again: each starts a chain for paladins.
--- [questId] = the quest that follows
local REPEATABLE_STARTS = { [1641] = 1642, [1645] = 1646 }

--- zoneOrSort of the quests that only exist while a world event is on: seasonal, Darkmoon Faire,
--- Lunar Festival, Midsummer. While one is on, the game's own offers (Data/Offers.lua) have them.
local EVENT_SORTS = { [-22] = true, [-364] = true, [-366] = true, [-369] = true }

--- Quests this many levels above the player show red in the game and are not worth taking yet.
--- They come back by themselves after a level-up (the planner rescans then).
Eligibility.RED_LEVELS = 5

--- Class quests stay on offer this many levels after they have turned grey: what they lead to, an
--- ability or an item for the class, is worth having later too.
Eligibility.CLASS_LEVELS = 8

---@class EligibilityContext
---@field level number
---@field raceFlag number?
---@field classFlag number?
---@field trivialRange number levels below the player at which a quest turns grey
---@field completed table<number, boolean>
---@field active table<number, boolean>
---@field hidden table<number, boolean>?
---@field classQuests boolean? keep the player's class quests on offer after they turn grey
---@field allClasses number? bitmask of every class
---@field exclusiveTo fun(questId: number): number[]? exclusive group of another quest

local function anyIn(list, set)
    if list then
        for i = 1, #list do
            if set[list[i]] then
                return true
            end
        end
    end
    return false
end

--- Whether a quest shows red for the player.
---@param record table
---@return boolean red
---@return number fromLevel the player's level from which on it does not
function Eligibility.IsRed(record, playerLevel)
    local fromLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, playerLevel)
        - Eligibility.RED_LEVELS + 1
    return playerLevel < fromLevel, fromLevel
end

local function nonZero(value)
    return value ~= nil and value ~= 0
end

--- A quest for the player's class, not one that just lists every class.
---@param requiredClasses number? bitmask
---@param classFlag number? the player's class
---@param allClasses number? bitmask of every class
---@return boolean
function Eligibility.IsClassQuest(requiredClasses, classFlag, allClasses)
    return nonZero(requiredClasses) and requiredClasses ~= allClasses and Util.HasFlag(requiredClasses, classFlag)
end

--- How many levels below the player a quest may be.
local function levelsBelow(record, ctx)
    local grey = ctx.trivialRange or 0
    if ctx.classQuests and Eligibility.IsClassQuest(record.requiredClasses, ctx.classFlag, ctx.allClasses) then
        return grey + Eligibility.CLASS_LEVELS
    end
    return grey
end

--- preQuestSingle: one of the listed quests must be complete.
local function preQuestSingleMet(list, completed)
    if not list or #list == 0 then
        return true
    end
    return anyIn(list, completed)
end

--- preQuestGroup: every listed quest must be complete, or a quest exclusive to it must be.
--- A negative id means "this exact quest", without the exclusive fallback.
local function preQuestGroupMet(list, ctx)
    if not list then
        return true
    end
    for i = 1, #list do
        local id = list[i]
        if id < 0 then
            if not ctx.completed[-id] then
                return false
            end
        elseif not ctx.completed[id] then
            local alternatives = ctx.exclusiveTo and ctx.exclusiveTo(id)
            if not anyIn(alternatives, ctx.completed) then
                return false
            end
        end
    end
    return true
end

--- Checks one quest. Returns true, or false plus a reason key from ns.L (and an optional value).
---@param record table quest record from ns.Database.Quest
---@param ctx EligibilityContext
---@return boolean ok, string? reasonKey, any reasonValue
function Eligibility.Check(record, ctx)
    local questId = record.id
    local completed, active = ctx.completed, ctx.active

    if completed[questId] then
        return false, "REASON_COMPLETED"
    end
    if active[questId] then
        return false, "REASON_ACTIVE"
    end
    if ctx.hidden and ctx.hidden[questId] then
        return false, "REASON_HIDDEN"
    end
    if not Util.MatchesMask(record.requiredRaces, ctx.raceFlag) then
        return false, "REASON_RACE"
    end
    if not Util.MatchesMask(record.requiredClasses, ctx.classFlag) then
        return false, "REASON_CLASS"
    end

    local questLevel, requiredLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, ctx.level)
    if requiredLevel > ctx.level then
        return false, "REASON_LEVEL_LOW", requiredLevel
    end
    if nonZero(record.requiredMaxLevel) and ctx.level > record.requiredMaxLevel then
        return false, "REASON_LEVEL_HIGH", record.requiredMaxLevel
    end
    if questLevel < ctx.level - levelsBelow(record, ctx) then
        return false, "REASON_TRIVIAL"
    end
    if questLevel >= ctx.level + Eligibility.RED_LEVELS then
        return false, "REASON_TOO_HARD", questLevel
    end

    local follower = REPEATABLE_STARTS[record.id]
    if follower and (ctx.completed[follower] or ctx.active[follower]) then
        return false, "REASON_CHAIN_AHEAD"
    elseif Util.HasFlag(record.specialFlags or 0, SPECIAL_REPEATABLE) and not follower
        or EVENT_SORTS[record.zoneOrSort] then
        return false, "REASON_REPEATABLE"
    end

    -- preQuestSingle and preQuestGroup are mutually exclusive; single takes precedence.
    if record.preQuestSingle and #record.preQuestSingle > 0 then
        if not preQuestSingleMet(record.preQuestSingle, completed) then
            return false, "REASON_PREQUEST"
        end
    elseif not preQuestGroupMet(record.preQuestGroup, ctx) then
        return false, "REASON_PREQUEST"
    end

    if nonZero(record.parentQuest) and not active[record.parentQuest] then
        return false, "REASON_PARENT"
    end
    local nextQuest = record.nextQuestInChain
    if nonZero(nextQuest) and (completed[nextQuest] or active[nextQuest]) then
        return false, "REASON_CHAIN_AHEAD"
    end
    if anyIn(record.exclusiveTo, completed) or anyIn(record.exclusiveTo, active) then
        return false, "REASON_EXCLUSIVE"
    end

    local target = record.breadcrumbForQuestId
    if nonZero(target) and (completed[target] or active[target]) then
        return false, "REASON_BREADCRUMB"
    end
    if anyIn(record.breadcrumbs, active) then
        return false, "REASON_BREADCRUMB"
    end
    if nonZero(record.disabledByQuest) and active[record.disabledByQuest] then
        return false, "REASON_DISABLED"
    end
    if nonZero(record.availableUntilCompleted) and completed[record.availableUntilCompleted] then
        return false, "REASON_UNTIL"
    end
    local startsWith = record.availableStartingWith
    if nonZero(startsWith) and not (completed[startsWith] or active[startsWith]) then
        return false, "REASON_STARTING"
    end

    -- Conservative: profession, reputation and spell gates are not modelled in v1, so those
    -- quests are left out rather than suggested to someone who cannot take them.
    if record.requiredSkill or record.requiredRanks or nonZero(record.requiredSpecialization) then
        return false, "REASON_PROFESSION"
    end
    if record.requiredMinRep then
        return false, "REASON_REPUTATION"
    end
    if nonZero(record.requiredSpell) and record.requiredSpell > 0 then
        return false, "REASON_SPELL"
    end

    return true
end
