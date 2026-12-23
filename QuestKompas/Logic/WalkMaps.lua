-- Real walking routes for the arrow, when the addon Shortest Path Forever is installed.
--
-- An addon cannot read the terrain, but walking maps can be worked out ahead of time from the
-- game's own files. Shortest Path Forever ships such maps for the whole world and answers other
-- addons through its public API: "how do I walk from the player to this place?". The answer comes
-- a few frames later and goes round cliffs, walls and water, also where nobody on the account has
-- walked before. QuestKompas only asks; it holds none of their code or data.
--
-- Without that addon, in combat, or when it has no answer, the arrow uses the learned paths
-- (Logic/Paths.lua) as before.

local _, ns = ...
local WalkMaps = ns.NewModule("WalkMaps")

local Util = ns.Util

WalkMaps.OWNER = "QuestKompas"
WalkMaps.STEP_YARDS = 10       -- the answer holds only the bends; points are filled in this close
WalkMaps.RETRY_SECONDS = 5     -- after the question was refused: combat, still loading ...
WalkMaps.FAILED_SECONDS = 30   -- after a search that found no way there

local way       -- { target, points, index, left = { yards from each point to the target } }
local pending   -- { target, cancel }
local retryAt = -math.huge

--- Shortest Path Forever's API when it is there and can start from where the player stands.
---@return table?
function WalkMaps.Api()
    local addon = ShortestPathForever
    local found = type(addon) == "table" and addon.API
    if type(found) ~= "table" or found.version ~= 2 or type(found.minor) ~= "number" or found.minor < 13
        or type(found.WalkPath) ~= "function" then
        return nil
    end
    return found
end

function WalkMaps.Available()
    return WalkMaps.Api() ~= nil
end

local function samePlace(a, b)
    return a.continent == b.continent and a.wx == b.wx and a.wy == b.wy
end

--- A place as the API names it: a map and 0-1 coordinates on it.
---@return table? { map, x, y }
function WalkMaps.PlaceOf(target)
    if target.uiMapId and target.x and target.y then
        return { map = target.uiMapId, x = target.x / 100, y = target.y / 100 }
    end
    local uiMapId, position = C_Map.GetMapPosFromWorldPos(target.continent, CreateVector2D(target.wx, target.wy))
    if not uiMapId or not position then
        return nil
    end
    local x, y = position:GetXY()
    return { map = uiMapId, x = x, y = y }
end

--- An answer's bends as world points, ending at the target.
---@return table[]? bends nil when one cannot be placed
function WalkMaps.Bends(waypoints, target)
    local bends = {}
    for _, waypoint in ipairs(waypoints) do
        local continent, wx, wy = ns.Zones.WorldOf(waypoint.map, waypoint.x * 100, waypoint.y * 100)
        if continent ~= target.continent then
            return nil
        end
        bends[#bends + 1] = { wx = wx, wy = wy }
    end
    bends[#bends + 1] = { wx = target.wx, wy = target.wy }
    return bends
end

--- The bends with points filled in, close enough together to follow.
---@return table[]? points
local function pointsOf(waypoints, target)
    local bends = WalkMaps.Bends(waypoints, target)
    if not bends then
        return nil
    end
    local points = { bends[1] }
    for i = 2, #bends do
        local a, b = bends[i - 1], bends[i]
        local steps = math.max(1, math.ceil(Util.Distance(a.wx, a.wy, b.wx, b.wy) / WalkMaps.STEP_YARDS))
        for step = 1, steps do
            local t = step / steps
            points[#points + 1] = { wx = a.wx + (b.wx - a.wx) * t, wy = a.wy + (b.wy - a.wy) * t }
        end
    end
    return points
end

local function receive(request, path)
    if pending ~= request then
        return -- an answer to an older question
    end
    pending = nil
    local points = path and type(path.waypoints) == "table" and pointsOf(path.waypoints, request.target)
    if not points then
        way, retryAt = nil, GetTime() + WalkMaps.FAILED_SECONDS
        return
    end
    local left = { [#points] = 0 }
    for i = #points - 1, 1, -1 do
        left[i] = left[i + 1] + Util.Distance(points[i].wx, points[i].wy, points[i + 1].wx, points[i + 1].wy)
    end
    way = { target = request.target, points = points, index = 1, left = left }
end

local function ask(target, now)
    if now < retryAt then
        return
    end
    local place = WalkMaps.PlaceOf(target)
    local request = { target = { continent = target.continent, wx = target.wx, wy = target.wy } }
    pending = request
    -- Another addon's code: an error there must not stop the arrow.
    local ok, cancel = pcall(function()
        return place and WalkMaps.Api().WalkPath(WalkMaps.OWNER, "player", place, function(path)
            receive(request, path)
        end)
    end)
    if ok and cancel then
        request.cancel = cancel
    elseif pending == request then
        pending, retryAt = nil, now + WalkMaps.RETRY_SECONDS
    end
end

--- Forgets the way and any question under way.
function WalkMaps.Reset()
    if pending and pending.cancel then
        pcall(pending.cancel)
    end
    way, pending, retryAt = nil, nil, -math.huge
end

--- Where to aim now to walk to `target`, or nil when there is no walking route (yet).
---@param player table { continent, wx, wy }
---@param target table { continent, wx, wy, uiMapId?, x?, y? }
---@param now number seconds
---@return table? point { continent, wx, wy }, number? yards left to walk
function WalkMaps.NextPoint(player, target, now)
    if not WalkMaps.Api() then
        way = nil
        return nil
    end
    local previous = way and way.target or pending and pending.target
    if previous and not samePlace(previous, target) then
        WalkMaps.Reset()
    end
    if not way then
        if not pending then
            ask(target, now)
        end
        return nil
    end

    local index, distance = ns.Paths.Nearest(way.points, way.index, player)
    if distance > ns.Paths.STRAY_YARDS and not pending then
        ask(target, now) -- off the route: keep to the old one until the new one is there
    end
    way.index = index
    local left = distance + way.left[index]
    way.yards, way.measuredAt = left, now
    for i = index, #way.points do
        local point = way.points[i]
        if Util.Distance(player.wx, player.wy, point.wx, point.wy) >= ns.Paths.LOOKAHEAD then
            return { continent = target.continent, wx = point.wx, wy = point.wy }, left
        end
    end
    return target, left
end

--- The walk to `target` as NextPoint measured it a moment ago, so that the window and the arrow
--- name the same distance. Nil when nothing follows a way there right now.
---@return number? yards
function WalkMaps.YardsTo(target, now)
    if way and way.yards and samePlace(way.target, target) and now - way.measuredAt < WalkMaps.RETRY_SECONDS then
        return way.yards
    end
end

--- The rest of the way NextPoint is following to `target`, for drawing it.
---@return table[]? points, number? index of the point nearest to the player
function WalkMaps.Ahead(target)
    if way and samePlace(way.target, target) then
        return way.points, way.index
    end
end
