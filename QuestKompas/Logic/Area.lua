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
--
-- The other way round with one NPC who walks around (ns.People): the player is never there just
-- because they stand where the walk begins. Once they are near it, the arrow leads along the walk, from
-- one stretch they have not looked at to the next, until they have found who they are looking for.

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
Area.LOST_YARDS = 150       -- this far from a walk that somebody goes, the player is not looking for them any more
-- A mine lies under the player's feet long before they are in it. When the walk is this much longer
-- than the straight line, they are not there yet.
Area.WAY_ROUND, Area.WAY_ROUND_YARDS = 1.5, 50

local current -- what is known about the step looked at last, see newStep()
local search  -- the same for one with an NPC who walks around: { key, place, spots, seen, on, lead, checkedAt }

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

--- Notes where the player is now.
local function markSeen(spots, seen, player, now)
    for _, spot in ipairs(spots) do
        if distance(spot, player) <= Area.SEEN_YARDS then
            seen[spot] = now
        end
    end
end

--- Where to look next for somebody who walks around: the nearest stretch the player has not been at,
--- and when they have been everywhere, the one that is longest ago.
---@return table? spot nil when all of it is in sight
local function nextStretch(player)
    local seen = search.seen
    if search.lead and seen[search.lead] == search.leadSeen then
        return search.lead -- still on the way there
    end
    local best, bestSeen, bestYards
    for _, spot in ipairs(search.spots) do
        local seenAt, yards = seen[spot] or -math.huge, distance(spot, player)
        if yards > Area.SEEN_YARDS
            and (not best or seenAt < bestSeen or (seenAt == bestSeen and yards < bestYards)) then
            best, bestSeen, bestYards = spot, seenAt, yards
        end
    end
    search.leadSeen = best and seen[best]
    return best
end

--- The round of the one NPC a step is about, for whom the step's place is only where it begins.
---@param entry table ranked entry from ns.Planner
---@return table[]? spots nil when they stay in one place, and when any of many will do
function Area.Round(entry)
    local action, round = entry.action, ns.People.Round(entry.point)
    local index = round and not entry.point.sold and ns.Together.IndexOf(action)
    if index and (action.parts
        or #ns.Candidates.Spots(action.questId, index, ns.Group.State()) > ns.Route.UNIQUE_SPAWNS) then
        return nil
    end
    return round
end

--- Area.Look for a step with an NPC who walks around.
local function lookFor(player, now)
    local npcId = search.place.npcId
    if ns.Util.NpcId("target") == npcId or ns.Util.NpcId("npc") == npcId then
        search.seen, search.lead = {}, nil -- found; should they get away, they are not far
        return true, nil, search.place.label
    end
    if now < search.checkedAt or now - search.checkedAt >= Area.CHECK_SECONDS then
        search.checkedAt = now
        local yards = search.on and Area.LOST_YARDS or Area.AROUND_YARDS
        search.on = countAround(search.spots, player, yards) > 0 and (search.on or canWalkIn(search, player, now))
        if search.on then
            markSeen(search.spots, search.seen, player, now)
            search.lead = nextStretch(player)
        else
            search.lead = nil
        end
    end
    return search.on and not search.lead, search.lead, search.place.label
end

--- Whether the player is where the step is done, so that there is nowhere to point.
---@param entry table ranked entry from ns.Planner
---@param player table { continent, wx, wy }
---@param now number seconds
---@return boolean here
---@return table? lead where to look next: when nothing has happened here for a long while, or for somebody
---        who walks around
---@return string? who the name of somebody who walks around and has to be found
function Area.Look(entry, player, now)
    local action, place = entry.action, entry.point
    if place.continent ~= player.continent then
        return false
    end
    if action.kind == "farm" then
        return distance(player, place) <= Area.FARM_YARDS
    end
    local key = table.concat(ns.Together.Keys(action), " ")
    if not search or search.key ~= key or distance(search.place, place) > 0 then
        search = { key = key, place = place, spots = Area.Round(entry), seen = {}, on = false, checkedAt = -math.huge }
    end
    if search.spots then
        return lookFor(player, now)
    end
    if place.sold or not ns.Together.IndexOf(action) then
        return false
    end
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
    markSeen(step.spots, step.seen, player, now)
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
    current, search = nil, nil
end
