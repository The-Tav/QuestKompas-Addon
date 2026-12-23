-- Whether the player is already where a step is done, for steps that are done all over a place.
--
-- The creatures of a quest are spread over a camp, a field or a wood. The route needs one point to go
-- to, but once the player stands among them that point means nothing: an arrow that keeps pulling
-- towards it leads away from what they came for. So the arrow leads to the area and lets go inside.
--
-- The area is where the creatures and things really are, out of QuestieDB, so it has the shape of
-- the camp. The player is there when about as much is around them as such a place has to offer, or
-- when the game itself says so: it lights up its own area on the minimap. One particular creature or
-- thing is a spot and not an area, and there the arrow leads all the way.
--
-- When nothing has come of it for a long while, the place is empty or the player is looking in the
-- wrong corner. Then the arrow may help again, to the nearest spot they have not been at lately.

local _, ns = ...
local Area = ns.NewModule("Area")

local Util = ns.Util

Area.FARM_YARDS = 75        -- a place to farm reaches this far around its middle
Area.AROUND_YARDS = 50      -- this close, a creature is in sight
Area.STAY_YARDS = 65        -- the player has left when nothing is this close any more
Area.SCATTERED_YARDS = 25   -- the same as AROUND_YARDS where they live far apart: one at a time
Area.CROWD = 3              -- fewer than this together are lone creatures, not a crowd
Area.SHARE = 1 / 3          -- of the crowd at the place the route chose; the outskirts have less
Area.REACH_YARDS = 300      -- what is further from the chosen place is another place
Area.PATIENCE_SECONDS = 90  -- without anything happening, before the arrow helps again
Area.SEEN_YARDS = 25        -- a spot this close has been looked at
Area.EMPTY_SECONDS = 300    -- how long it counts as looked at; about when things come back
Area.CHECK_SECONDS = 0.25
-- A mine lies under the player's feet long before they are in it. When the walk is this much longer
-- than the straight line, they are not there yet.
Area.WAY_ROUND, Area.WAY_ROUND_YARDS = 1.5, 50

local current -- what is known about the step looked at last, see newStep()

local function distance(a, b)
    return Util.Distance(a.wx, a.wy, b.wx, b.wy)
end

--- How many spots are within `yards` of a place.
---@return number
local function countAround(spots, place, yards)
    local count = 0
    for _, spot in ipairs(spots) do
        if distance(spot, place) <= yards then
            count = count + 1
        end
    end
    return count
end

--- Everywhere what is left of a step can be done.
---@return table[] spots none when QuestieDB does not know
---@return boolean onlyKills whether every creature that counts moves the quest on
---@return boolean several whether it takes more than one of something
local function readStep(action)
    local state = ns.Group.State()
    local entry = state.active[action.questId]
    local spots, onlyKills, several = {}, true, false
    for _, part in ipairs(action.parts or { action }) do
        local index = ns.Together.IndexOf(part)
        for _, spot in ipairs(ns.Candidates.Spots(action.questId, index, state)) do
            spots[#spots + 1] = spot
        end
        local objective = entry and entry.objectives[index] or {}
        onlyKills = onlyKills and objective.type == "monster"
        several = several or (objective.numRequired or 0) > 1
    end
    return spots, onlyKills, several
end

---@param before table? what is known when it is the same step, but the route chose another corner
local function newStep(key, entry, now, before)
    local place = entry.point
    local step = {
        key = key, place = place, spots = {},
        text = entry.action.detail,             -- the counters; they change when something comes of it
        since = before and before.since or now, -- the last time something happened
        checkedAt = -math.huge,
        seen = before and before.seen or {},    -- [spot] = when the player was there
        inside = before ~= nil and before.inside, lead = nil, -- the answer
    }
    if before then
        step.all, step.onlyKills, step.several = before.all, before.onlyKills, before.several
    else
        step.all, step.onlyKills, step.several = readStep(entry.action)
    end
    for _, spot in ipairs(step.all) do
        if spot.continent == place.continent and distance(spot, place) <= Area.REACH_YARDS then
            step.spots[#step.spots + 1] = spot
        end
    end
    local crowd = countAround(step.spots, place, Area.AROUND_YARDS)
    if crowd >= Area.CROWD then
        step.yards, step.need = Area.AROUND_YARDS, math.max(Area.CROWD, math.ceil(crowd * Area.SHARE))
    elseif #step.spots > ns.Route.UNIQUE_SPAWNS then
        step.yards, step.need = Area.SCATTERED_YARDS, 1
    elseif #step.all == 0 and step.several then
        step.yards, step.need = 0, 1 -- only the game knows where: its area, and a pin somewhere in it
    end
    return step
end

--- Whether the game counts this as the quest's area: the one it lights up on the minimap.
local function gameSaysHere(questId)
    return C_Minimap ~= nil and C_Minimap.IsInsideQuestBlob ~= nil and C_Minimap.IsInsideQuestBlob(questId) == true
end

--- Whether the way to the place is about as long as it looks.
local function canWalkIn(step, player, now)
    if not (ns.Settings.Get("walkMaps") and ns.WalkMaps.Available()) then
        return true
    end
    local _, yards = ns.WalkMaps.NextPoint(player, step.place, now) -- what the arrow asks too
    if ns.WalkMaps.Searching(step.place) then
        return false -- known in a moment
    end
    return not yards or yards <= distance(player, step.place) * Area.WAY_ROUND + Area.WAY_ROUND_YARDS
end

local function isInside(step, player, questId, now)
    if step.inside then
        return countAround(step.spots, player, Area.STAY_YARDS) > 0 or gameSaysHere(questId)
    end
    local around = countAround(step.spots, player, step.yards)
    -- The game's area covers all of the quest, so it only counts close to what this step is about.
    local close = around > 0 or #step.all == 0 or distance(player, step.place) <= ns.Together.YARDS
    return (around >= step.need or (close and gameSaysHere(questId))) and canWalkIn(step, player, now)
end

--- The nearest spot the player has not been at lately. The one chosen stays until they get there.
local function nextSpot(step, player, now)
    if step.lead and not step.seen[step.lead] then
        return step.lead
    end
    local best, bestYards
    for _, spot in ipairs(step.spots) do
        local seenAt = step.seen[spot]
        local yards = distance(spot, player)
        if (not seenAt or now - seenAt >= Area.EMPTY_SECONDS) and (not best or yards < bestYards) then
            best, bestYards = spot, yards
        end
    end
    if best then
        step.seen[best] = nil
    end
    return best
end

--- Whether the player is where the step is done, so that there is nowhere to point.
---@param entry table ranked entry from ns.Planner
---@param player table { continent, wx, wy }
---@param now number seconds
---@return boolean here
---@return table? lead where to look next, when nothing has happened here for a long while
function Area.Look(entry, player, now)
    local action, place = entry.action, entry.point
    if place.continent ~= player.continent then
        return false
    end
    if action.kind == "farm" then
        return distance(player, place) <= Area.FARM_YARDS
    end
    if not ns.Together.IndexOf(action) then
        return false
    end
    local key = table.concat(ns.Together.Keys(action), " ")
    local step = current
    if not step or step.key ~= key or distance(step.place, place) > 0 then
        step = newStep(key, entry, now, step and step.key == key and step or nil)
        current = step
    end
    if not step.need or (now >= step.checkedAt and now - step.checkedAt < Area.CHECK_SECONDS) then
        return step.inside, step.lead
    end
    step.checkedAt = now

    local wasInside = step.inside
    step.inside = isInside(step, player, action.questId, now)
    for _, spot in ipairs(step.spots) do
        if distance(spot, player) <= Area.SEEN_YARDS then
            step.seen[spot] = now
        end
    end
    local fighting = InCombatLockdown()
    if not wasInside or action.detail ~= step.text or (fighting and not step.onlyKills) then
        step.since, step.text = now, action.detail
    end
    if not step.inside or fighting or now - step.since < Area.PATIENCE_SECONDS then
        step.lead = nil
    else
        step.lead = nextSpot(step, player, now)
    end
    return step.inside, step.lead
end

--- Forgets the step, e.g. when the quest data changed.
function Area.Reset()
    current = nil
end
