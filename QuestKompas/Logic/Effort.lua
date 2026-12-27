-- How long an objective takes at one of its places: the fights, the way from one creature to the next, and
-- waiting for them to come back where there are few. Walks from spawn to spawn the way a player would, the
-- nearest living one each time. So ten of something that lives in a crowd is quick, ten of something that has
-- three spawns along a river is not, and the place with the easier creatures is the quicker one.

local _, ns = ...
local Effort = ns.NewModule("Effort")

local Util = ns.Util

Effort.REACH = 200          -- yards around the middle of the place that belong to it
Effort.MOST_SPAWNS = 40     -- more than that and there is always one close by
Effort.MOST_KILLS = 15      -- the rest goes on at the same pace
Effort.RESPAWN_SECONDS = 300 -- the usual five minutes; the game does not say
Effort.FIGHT_SECONDS = 20   -- for when they come back, not for how long it takes
--- What walking from one to the next takes where creatures are neither crowded nor thin. The time per kill is
--- learned (ns.Learning) and has this in it.
Effort.USUAL_STEP = 4
--- How many have to be killed for one item where QuestieDB does not know the chance, when a quest asks for several.
--- An assumption until it is learned.
Effort.KILLS_PER_ITEM = 1.6
--- Creatures that have it this much less often than others at the same place are left alone.
Effort.WORTH_KILLING = 0.4

--- How much longer an elite takes alone than another creature of its level. Where a quest's creatures are elites in
--- one place and not in another, that makes it the other. What only elites have is for ns.Candidates.NeedsGroup.
Effort.ELITE_FACTOR = 5

local tours = {} -- [key] = tour

function Effort.InvalidateCache()
    wipe(tours)
end

--- The spawns that belong to a place, those of elites only when there is nothing else.
---@return table[] spawns, boolean elites
local function spawnsAt(middle, points, reach)
    local ordinary, elites = {}, {}
    for _, point in ipairs(points) do
        if point.continent == middle.continent
            and Util.Distance(point.wx, point.wy, middle.wx, middle.wy) <= reach then
            local list = point.npcId and ns.Database.NpcIsElite(point.npcId) and elites or ordinary
            if #list < Effort.MOST_SPAWNS then
                list[#list + 1] = point
            end
        end
    end
    if #ordinary == 0 and #elites > 0 then
        return elites, true
    end
    return ordinary, false
end

--- What one kill brings of what the quest wants.
---@param wanted table? see Effort.Fighting
local function yieldOf(npcId, wanted)
    local drops = wanted and wanted.drops
    if not drops then
        return 1
    end
    -- One of something is usually carried by the one who is asked for.
    return npcId and drops[npcId] or wanted.units > 1 and 1 / Effort.KILLS_PER_ITEM or 1
end

--- One round from spawn to spawn.
---@param middle table point to start from
---@param points table[] a sample of the spawns; points.total says how many there are when it is one
---@param units number how many of what the quest wants
---@param wanted table? see Effort.Fighting; nil for what is just picked up
---@return table tour { step = seconds from one to the next, levels = { [creature level] = share of the visits },
---                     yield = what a visit brings, elites = boolean? }
local function walk(middle, points, units, wanted)
    -- In a sample the nearest one is further away than it is in the game.
    local scale = math.sqrt(#points / math.max(#points, points.total or 0))
    local spawns, elites = spawnsAt(middle, points, Effort.REACH / math.max(scale, 0.25))
    if #spawns == 0 then
        return { step = 0, levels = {}, yield = yieldOf(nil, wanted) }
    end
    local yields, most = {}, 0
    for index, spawn in ipairs(spawns) do
        yields[index] = yieldOf(spawn.npcId, wanted)
        most = math.max(most, yields[index])
    end
    local ready, visits, got = {}, 0, 0
    local clock, between, spot, levels = 0, 0, middle, {}
    while visits < Effort.MOST_KILLS and got < units - 0.01 do
        local best, bestAt
        for index = 1, #spawns do
            local spawn = spawns[index]
            local at = clock + Util.Distance(spot.wx, spot.wy, spawn.wx, spawn.wy) * scale / ns.Route.RUN_SPEED
            at = math.max(at, ready[index] or 0)
            if (not bestAt or at < bestAt) and yields[index] >= most * Effort.WORTH_KILLING then
                best, bestAt = index, at
            end
        end
        if visits > 0 then
            between = between + bestAt - clock
        end
        spot, clock = spawns[best], bestAt + Effort.FIGHT_SECONDS
        ready[best] = clock + Effort.RESPAWN_SECONDS
        local level = spot.npcId and ns.Database.NpcLevel(spot.npcId) or 0
        levels[level] = (levels[level] or 0) + 1
        visits, got = visits + 1, got + yields[best]
    end
    for level, count in pairs(levels) do
        levels[level] = count / visits
    end
    return { step = visits > 1 and between / (visits - 1) or 0, levels = levels, yield = got / visits, elites = elites }
end

---@param key string? the same for the same points and middle; nil when they are not worth remembering
local function tourOf(key, middle, points, units, wanted)
    units = math.min(math.max(1, math.ceil(units)), Effort.MOST_KILLS)
    key = key and key .. ":" .. units
    local tour = key and tours[key]
    if not tour then
        tour = walk(middle, points, units, wanted)
        if key then
            tours[key] = tour
        end
    end
    return tour
end

--- Killing at a place for what a quest wants.
---@param key string? see tourOf
---@param middle table point
---@param points table[]
---@param wanted table { units = number, drops = table<number, number>? (something the creatures carry: how often each
---                     of them has it, where that is known), group = boolean? (the quest is known to need a group,
---                     and is judged as one) }
---@param playerLevel number
---@param usualLevel number the creatures' level where a point does not say, 0 when unknown
---@return number seconds, number xp from the kills, number kills
function Effort.Fighting(key, middle, points, wanted, playerLevel, usualLevel)
    local tour = tourOf(key, middle, points, wanted.units, wanted)
    local factor, xp = 0, 0
    for level, share in pairs(tour.levels) do
        level = level > 0 and level or usualLevel
        factor = factor + share * ns.Xp.FightFactor(level, playerLevel)
        xp = xp + share * ns.Xp.ForKill(level, playerLevel)
    end
    if not next(tour.levels) then
        factor, xp = ns.Xp.FightFactor(usualLevel, playerLevel), ns.Xp.ForKill(usualLevel, playerLevel)
    end
    if tour.elites and not wanted.group then
        factor = factor * Effort.ELITE_FACTOR
    end
    local fight = math.max(ns.Farming.SECONDS_PER_KILL - Effort.USUAL_STEP, ns.Farming.SECONDS_PER_KILL / 2)
    local kills = math.max(1, wanted.units / tour.yield)
    -- The first one is close by, and from there it is one step less than there are fights. That matters for a single
    -- creature that may have to come back: one time in five is a minute more, not five.
    return kills * fight * factor + Effort.USUAL_STEP + (kills - 1) * tour.step, kills * xp, kills
end

--- Gathering so many things that lie about at a place.
---@return number seconds
function Effort.Gathering(key, middle, points, units)
    local step = tourOf(key, middle, points, units).step
    return units * (ns.Route.SECONDS_PER_UNIT + math.max(0, step - Effort.USUAL_STEP))
end
