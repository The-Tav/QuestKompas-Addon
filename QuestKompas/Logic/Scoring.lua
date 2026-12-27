-- Ranks candidate actions. Pure: works on plain tables, so the tests can check the ranking.
--
-- score = (value + clusterShare * value of other actions near the same spot) / (distance + overhead)
--
-- * value is the expected XP, weighted by how close the action is to paying out: a turn-in pays
--   now, an objective is part of the way, a pickup only opens the door.
-- * the cluster term rewards spots where several things can be done in one trip.
-- * difficulty scales down orange and red quests (see Xp.DifficultyFactor).
-- * the overhead stops a tiny XP gain right next to you from beating everything else.

local _, ns = ...
local Scoring = ns.NewModule("Scoring")

local Util = ns.Util

Scoring.WEIGHTS = { turnin = 1.0, objective = 0.6, pickup = 0.4 }
Scoring.CLUSTER_RADIUS = 120 -- yards
Scoring.CLUSTER_SHARE = 0.35
Scoring.TRAVEL_OVERHEAD = 40 -- yards

--- Nearest point on the player's continent.
---@return table? point, number? distance
function Scoring.NearestPoint(points, player)
    local best, bestDistance
    for i = 1, #points do
        local point = points[i]
        if point.continent == player.continent then
            local distance = Util.Distance(point.wx, point.wy, player.wx, player.wy)
            if not bestDistance or distance < bestDistance then
                best, bestDistance = point, distance
            end
        end
    end
    return best, bestDistance
end

---@param actions table[] from ns.Candidates
---@param player table { continent, wx, wy }
---@param isSkipped fun(key: string): boolean?
---@return table[] ranked list of { action, point, distance, value, score }, best first
function Scoring.Rank(actions, player, isSkipped)
    local scored = {}
    for _, action in ipairs(actions) do
        if not (isSkipped and isSkipped(action.key)) then
            local point, distance = Scoring.NearestPoint(action.points, player)
            if point then
                scored[#scored + 1] = {
                    action = action,
                    point = point,
                    distance = distance,
                    value = (action.xp or 0) * (Scoring.WEIGHTS[action.kind] or 0.5) * (action.difficulty or 1),
                }
            end
        end
    end

    local radius, share, overhead = Scoring.CLUSTER_RADIUS, Scoring.CLUSTER_SHARE, Scoring.TRAVEL_OVERHEAD
    for i = 1, #scored do
        local entry = scored[i]
        local nearbyValue = 0
        for j = 1, #scored do
            if i ~= j then
                local other = scored[j]
                if Util.Distance(entry.point.wx, entry.point.wy, other.point.wx, other.point.wy) <= radius then
                    nearbyValue = nearbyValue + other.value
                end
            end
        end
        entry.nearbyValue = nearbyValue
        entry.score = (entry.value + share * nearbyValue) / (entry.distance + overhead)
    end

    table.sort(scored, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.action.key < b.action.key -- stable order for equal scores
    end)
    return scored
end

--- Moves the entry with the given action key to the front, or the one that key is a part of (see
--- ns.Together). Used for a pinned suggestion.
---@return boolean found
function Scoring.MoveToFront(list, key)
    for index = 1, #list do
        if ns.Together.Has(list[index].action, key) then
            if index > 1 then
                table.insert(list, 1, table.remove(list, index))
            end
            return true
        end
    end
    return false
end

Scoring.SAME_SPOT_RADIUS = 10 -- yards: "the same NPC" for turn-ins and pickups

--- Other NPC interactions (turn-ins and pickups) at the same spot as the first entry, so the
--- window can say "also here: turn in 1, pick up 2" and the player does them in one visit.
---@return table { turnin = n, pickup = n, total = n, entries = entry[] }
function Scoring.Companions(list)
    local result = { turnin = 0, pickup = 0, total = 0, entries = {} }
    local top = list[1]
    if not top then
        return result
    end
    local radius = Scoring.SAME_SPOT_RADIUS
    for index = 2, #list do
        local entry = list[index]
        local kind = entry.action.kind
        if (kind == "turnin" or kind == "pickup") and entry.point.continent == top.point.continent
            and Util.Distance(entry.point.wx, entry.point.wy, top.point.wx, top.point.wy) <= radius then
            result[kind] = result[kind] + 1
            result.total = result.total + 1
            result.entries[#result.entries + 1] = entry
        end
    end
    return result
end

--- Adds up the quests that can be picked up per zone (by the quest giver's map), for the
--- "next zone" hint. Value is weighted for difficulty, like the ranking. Of the better weapons that quests there
--- give (`weapon`, a part of what they are worth) only the best one counts.
---@param actions table[] pickup actions from ns.Candidates.FromPickups
---@return table[] { uiMapId, count, xp, value }, best value first
function Scoring.ZoneTotals(actions)
    local byMap, list = {}, {}
    for _, action in ipairs(actions) do
        local point = action.points and action.points[1]
        if point and point.uiMapId and (action.xp or 0) > 0 then
            local zone = byMap[point.uiMapId]
            if not zone then
                zone = { uiMapId = point.uiMapId, count = 0, xp = 0, value = 0, weapon = 0 }
                byMap[point.uiMapId] = zone
                list[#list + 1] = zone
            end
            zone.count = zone.count + 1
            zone.xp = zone.xp + (action.xp or 0)
            local weapon = action.weapon or 0
            local better = math.max(0, weapon - zone.weapon)
            zone.value = zone.value + (action.xp or 0) * (action.difficulty or 1) - weapon + better
            zone.weapon = zone.weapon + better
        end
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then
            return a.value > b.value
        end
        return a.uiMapId < b.uiMapId
    end)
    return list
end
