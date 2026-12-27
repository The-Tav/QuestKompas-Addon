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

--- zoneOrSort of the quests that only exist while a world event is on: seasonal, Darkmoon Faire, the war
--- effort for Ahn'Qiraj, Lunar Festival, the Scourge invasion, Midsummer. While one is on, the game's own
--- offers (Data/Offers.lua) have them.
local EVENT_SORTS = { [-22] = true, [-364] = true, [-365] = true, [-366] = true, [-368] = true, [-369] = true }

--- Children's Week is filed under "Special" together with quests that are always there. These two start it.
local EVENT_QUESTS = { [172] = true, [1468] = true }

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
---@field unseen table<number, boolean>? quests in the data that are not in the game (ns.Unseen)
---@field refusedUntil fun(questId: number): number? the level from which to ask again for a quest that nobody had
---@field classQuests boolean? keep the player's class quests on offer after they turn grey
---@field allClasses number? bitmask of every class
---@field exclusiveTo fun(questId: number): number[]? exclusive group of another quest

--- Whether a quest shows red for the player.
---@param record table
---@return boolean red
---@return number fromLevel the player's level from which on it does not
function Eligibility.IsRed(record, playerLevel)
    local fromLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, playerLevel)
        - Eligibility.RED_LEVELS + 1
    return playerLevel < fromLevel, fromLevel
end

--- Quests this many levels above the player show orange: they can be done, but take longer and cost lives.
Eligibility.ORANGE_LEVELS = 3

--- The level from which a quest suits the player: when it no longer shows orange.
---@return number
function Eligibility.SuitsFrom(record, playerLevel)
    return ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, playerLevel) - Eligibility.ORANGE_LEVELS + 1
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
    return Util.AnyIn(list, completed)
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
            if not Util.AnyIn(alternatives, ctx.completed) then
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
    if ctx.unseen and ctx.unseen[questId] then
        return false, "REASON_UNSEEN"
    end
    local askAgain = ctx.refusedUntil and ctx.refusedUntil(questId)
    if askAgain and ctx.level < askAgain then
        return false, "REASON_REFUSED", askAgain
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
        or EVENT_SORTS[record.zoneOrSort] or EVENT_QUESTS[record.id] then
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
    if Util.AnyIn(record.exclusiveTo, completed) or Util.AnyIn(record.exclusiveTo, active) then
        return false, "REASON_EXCLUSIVE"
    end

    local target = record.breadcrumbForQuestId
    if nonZero(target) and (completed[target] or active[target]) then
        return false, "REASON_BREADCRUMB"
    end
    if Util.AnyIn(record.breadcrumbs, active) then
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

-- What is waited for does not matter for a quest later on, only that the player can get it some day.
local IGNORED = { preQuestSingle = false, preQuestGroup = false, parentQuest = 0, availableStartingWith = 0 }

--- Whether the player can still get a quest some day: now, or at the level it takes.
---@param record table quest record from ns.Database.Quest
---@param ctx EligibilityContext
---@param atMost number? the highest level that counts
---@return boolean
function Eligibility.IsAhead(record, ctx, atMost)
    local level = math.max(ctx.level, record.requiredLevel or 0,
        (record.questLevel or 0) - Eligibility.RED_LEVELS + 1)
    if atMost and level > atMost then
        return false
    end
    local open = setmetatable({}, { __index = function(_, key)
        local ignored = IGNORED[key]
        if ignored ~= nil then
            return ignored
        end
        return record[key]
    end })
    -- Nor does it matter that its giver did not have it the last time (ns.Refused).
    return (Eligibility.Check(open, setmetatable({ level = level, refusedUntil = false }, { __index = ctx })))
end
