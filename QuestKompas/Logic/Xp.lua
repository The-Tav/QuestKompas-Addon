-- Quest XP estimate. Pure functions; no WoW API.
-- Classic-era rule: full XP up to 5 levels above the quest, then 80/60/40/20 %, and 10 % from
-- 10 levels above. Forever's exact formula is not published, so treat the result as an estimate.

local _, ns = ...
local Xp = ns.NewModule("Xp")

local REDUCTION = { [6] = 0.8, [7] = 0.6, [8] = 0.4, [9] = 0.2 }

--- Used when QuestieDB has no XP row for a quest. Roughly the median Classic reward per level.
---@param questLevel number
---@return number
function Xp.Fallback(questLevel)
    local level = math.max(1, questLevel or 1)
    return 25 * level + 2 * level * level
end

---@param baseXp number XP at or below the quest's level
---@param questLevel number
---@param playerLevel number
---@return number
function Xp.Effective(baseXp, questLevel, playerLevel)
    if not baseXp or baseXp <= 0 then
        return 0
    end
    local diff = (playerLevel or 0) - (questLevel or 0)
    if diff <= 5 then
        return baseXp
    end
    if diff >= 10 then
        return baseXp * 0.1
    end
    return baseXp * REDUCTION[diff]
end

--- Resolves the quest level QuestieDB uses for scaling quests (-1 means "your level").
---@return number questLevel, number requiredLevel
function Xp.EffectiveLevels(questLevel, requiredLevel, playerLevel)
    requiredLevel = requiredLevel or 0
    if questLevel == -1 then
        if requiredLevel > playerLevel then
            return requiredLevel, requiredLevel
        end
        return playerLevel, playerLevel
    end
    if not questLevel or questLevel == 0 then
        questLevel = math.max(requiredLevel, 1)
    end
    return questLevel, requiredLevel
end

--- Expected XP for the player from a quest record and the database XP row.
---@param record table quest record from ns.Database.Quest
---@param playerLevel number
---@param xpLevel number? level the database XP row is for
---@param xpValue number? database XP
---@return number
function Xp.ForQuest(record, playerLevel, xpLevel, xpValue)
    local questLevel = Xp.EffectiveLevels(record.questLevel, record.requiredLevel, playerLevel)
    local base = xpValue
    if not base or base <= 0 then
        base = Xp.Fallback(questLevel)
    end
    return Xp.Effective(base, xpLevel and xpLevel > 0 and xpLevel or questLevel, playerLevel)
end

--- What kills give this player compared to one at their own level (learned, see ns.Learning).
Xp.KILL_FACTOR = 1
--- What rested XP multiplies kills by right now, 1 when there is none (see ns.PlayerState).
Xp.REST_FACTOR = 1

-- { highest player level, levels below the player at which a creature gives nothing }
local GREY_SPAN = { { 7, 5 }, { 9, 6 }, { 11, 7 }, { 15, 8 }, { 19, 9 }, { 29, 11 }, { 39, 12 }, { 44, 13 },
    { 49, 14 }, { 54, 15 }, { math.huge, 16 } }

--- XP for one kill at the player's own level (Classic rule).
---@param playerLevel number
---@return number
function Xp.KillBase(playerLevel)
    return 45 + 5 * playerLevel
end

--- XP from one level to the next, by the Classic rule. Forever's may differ, so use it to compare levels.
---@param level number
---@return number
function Xp.ToNext(level)
    local more = level <= 28 and 0 or level == 29 and 1 or level == 30 and 3 or level == 31 and 6 or 5 * (level - 30)
    return (8 * level + more) * Xp.KillBase(level)
end

--- XP for killing a normal creature, by the Classic rule: a little more for higher levels, less
--- and in the end nothing for lower ones.
---@param creatureLevel number? the player's own level when unknown
---@param playerLevel number
---@return number
function Xp.ForKill(creatureLevel, playerLevel)
    local base = Xp.KillBase(playerLevel)
    local diff = (creatureLevel and creatureLevel > 0 and creatureLevel or playerLevel) - playerLevel
    if diff >= 0 then
        return base * (1 + 0.05 * math.min(4, diff))
    end
    for _, row in ipairs(GREY_SPAN) do
        if playerLevel <= row[1] then
            return base * math.max(0, 1 + diff / row[2])
        end
    end
end

-- [creature's level minus the player's] = what a fight and the rest after it take compared to one at the player's own
-- level. Health and damage grow about 5 % a level, and by Classic's rule spells hit 96, 95, 94, 83, 72, 61 and 50 % of
-- the time from the same level to six above. The rest, about a third of it, follows the damage taken and so grows with
-- the square of that.
local FIRST, FIGHT_FACTOR = -5, { 0.72, 0.77, 0.82, 0.88, 0.94, 1, 1.08, 1.17, 1.41, 1.74, 2.2, 2.88 }
-- ... = how often it ends with the player dead. Assumptions: once in 250 fights at the same level, once in 40 three
-- levels up, once in 11 five levels up.
local DEATH_CHANCE = { 0.001, 0.001, 0.001, 0.002, 0.003, 0.004, 0.007, 0.012, 0.025, 0.05, 0.09, 0.15 }

local function byLevel(row, creatureLevel, playerLevel)
    local place = math.max(1, math.min(#row, creatureLevel - playerLevel - FIRST + 1))
    local below = math.floor(place)
    local above = math.min(#row, below + 1)
    return row[below] + (row[above] - row[below]) * (place - below)
end

--- How much longer (or shorter) a fight takes for the creature's level. What it takes this player is for ns.Fights.
---@param creatureLevel number 0 when unknown
---@return number factor 1 at the player's own level
function Xp.FightFactor(creatureLevel, playerLevel)
    return byLevel(FIGHT_FACTOR, creatureLevel > 0 and creatureLevel or playerLevel, playerLevel)
end

--- How often a fight is reckoned to end with the player dead.
---@param creatureLevel number 0 when unknown
---@return number chance 0-1
function Xp.DeathChance(creatureLevel, playerLevel)
    return byLevel(DEATH_CHANCE, creatureLevel > 0 and creatureLevel or playerLevel, playerLevel)
end

--- How much a quest's XP is worth given how hard it is. That orange quests (3-4 levels above you) take longer is
--- in the time they are given (ns.Fights). This is for what waiting is worth: the same quest is quicker and
--- safer a level or two later, and what suits the player now should come first. Turn-ins are not scaled: the
--- work is done.
---@return number factor 0-1
function Xp.DifficultyFactor(questLevel, playerLevel)
    local diff = (questLevel or 0) - (playerLevel or 0)
    if diff >= 5 then
        return 0.3
    elseif diff >= 3 then
        return 0.7
    end
    return 1
end
