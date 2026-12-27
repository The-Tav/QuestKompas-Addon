-- Real walking routes for the arrow, when the addon Shortest Path Forever is installed.
--
-- An addon cannot read the terrain, but walking maps can be worked out ahead of time from the
-- game's own files. Shortest Path Forever ships such maps for the whole world and answers other
-- addons through its public API: "how do I walk from the player to this place?". The answer comes
-- a few frames later and goes round cliffs, walls and water, also where nobody on the account has
-- walked before. QuestKompas only asks; it holds none of their code or data. Where the target cannot
-- be walked to, Logic/Ledges.lua says how far to go, and Logic/Slopes.lua leads the answer round
-- climbs that are too steep.
--
-- Without that addon, in combat, or when it has no answer, the arrow uses the learned paths
-- (Logic/Paths.lua) as before. While the first answer is on its way Searching() says so, and the
-- arrow and the maps show that the way is still being worked out.
--
-- That addon can also guide the player itself, with an arrow and a line on the maps of its own.
-- Leading() tells when it does, so the player has one arrow to follow and not two.

local _, ns = ...
local WalkMaps = ns.NewModule("WalkMaps")

local Util = ns.Util

WalkMaps.OWNER = "QuestKompas"
WalkMaps.STEP_YARDS = 10       -- the answer holds only the bends; points are filled in this close
WalkMaps.RETRY_SECONDS = 5     -- after the question was refused: combat, still loading ...
WalkMaps.FAILED_SECONDS = 30   -- after a search that found no way there
WalkMaps.PATIENCE_SECONDS = 60 -- an answer that has not come by now is not coming
WalkMaps.SAME_YARDS = 3        -- maps round a place; this close it is the same one

local way       -- { target, points, index, left = { yards from each point to the target }, gap? }
local pending   -- { target, at, cancel }
local retryAt = -math.huge
local refused = false -- the last question was turned down, not answered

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

--- A place as the API names it: a map, 0-1 coordinates on it, and the height when that is known.
---@return table? { map, x, y, z? }
function WalkMaps.PlaceOf(target)
    if target.uiMapId and target.x and target.y then
        return { map = target.uiMapId, x = target.x / 100, y = target.y / 100,
            z = target.wz or ns.Ledges.HeightOf(target) }
    end
    local uiMapId, position = C_Map.GetMapPosFromWorldPos(target.continent, CreateVector2D(target.wx, target.wy))
    if not uiMapId or not position then
        return nil
    end
    local x, y = position:GetXY()
    return { map = uiMapId, x = x, y = y, z = target.wz }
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
---@return table[] points
local function fillIn(bends)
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

--- Where the player stands, without a word about the floor. The other addon follows which one that is, but after a
--- flight it may not know, or be wrong. From here it starts on the one with the shortest way.
---@param place table? given when there was no way to it: worth another try only when its own floor is known
---@return table?
local function startAnyway(from, place)
    local player = from == "player" and (not place or place.z) and ns.Zones.GetPlayerPosition()
    return player and { map = player.uiMapId, x = player.x / 100, y = player.y / 100 } or nil
end

--- Asks for the way to a place, and looks the answer over before it is handed on. `done` is called
--- once: with the bends of the way; with nothing when there is no way; or with refused = true when the
--- question was not taken, or should be asked again. That can be at once or some frames later.
---@param owner string one question at a time for each name
---@param from table|"player" a place as the API names it
---@param to table { continent, wx, wy, wz?, uiMapId?, x?, y? }
---@param done fun(bends: table[]?, gap: number?, refused: boolean?) gap: yards at the end without ground
---@return fun() cancel
function WalkMaps.Ask(owner, from, to, done)
    local cancel
    local function question(ledge, start)
        local place, answered = WalkMaps.PlaceOf(ledge or to), false
        cancel = nil
        if not place then
            done(nil)
            return
        end
        -- Another addon's code: an error there must not stop the arrow.
        local ok, stop, refusal = pcall(WalkMaps.Api().WalkPath, owner, start or from, place, function(path)
            answered = true
            local bends = path and type(path.waypoints) == "table" and WalkMaps.Bends(path.waypoints, to)
            if bends then
                cancel = ns.Slopes.Ease(to.continent, bends, function(eased)
                    done(eased, ledge and Util.Distance(ledge.wx, ledge.wy, to.wx, to.wy))
                end)
            elseif ledge then
                ns.Ledges.Reject(to)
                done(nil, nil, true)
            elseif not start and startAnyway(from, place) then
                question(nil, startAnyway(from, place))
            else
                done(nil)
            end
        end)
        if ok and stop then
            cancel = cancel or not answered and stop or nil
        elseif not answered and not start and refusal == "floor" and startAnyway(from) then
            question(ledge, startAnyway(from))
        elseif not answered then
            done(nil, nil, true)
        end
    end
    local stopLooking = ns.Ledges.Find(to, function(ledge, isLater)
        if isLater then
            done(nil, nil, true)
        else
            question(ledge)
        end
    end)
    cancel = cancel or stopLooking
    return function()
        if cancel then
            pcall(cancel)
        end
    end
end

local function follow(target, bends, gap)
    local points = fillIn(bends)
    local left = { [#points] = 0 }
    for i = #points - 1, 1, -1 do
        left[i] = left[i + 1] + Util.Distance(points[i].wx, points[i].wy, points[i + 1].wx, points[i + 1].wy)
    end
    way = { target = target, points = points, index = 1, left = left, gap = gap }
end

local function ask(target, now)
    if now < retryAt then
        return
    end
    local request = { target = { continent = target.continent, wx = target.wx, wy = target.wy }, at = now }
    pending = request
    request.cancel = WalkMaps.Ask(WalkMaps.OWNER, "player", target, function(bends, gap, again)
        if pending ~= request then
            return -- the answer to an older question
        end
        pending, refused = nil, again == true
        if bends then
            follow(request.target, bends, gap)
        elseif again then
            retryAt = GetTime() + WalkMaps.RETRY_SECONDS
        else
            way, retryAt = nil, GetTime() + WalkMaps.FAILED_SECONDS
        end
    end)
end

--- The other addon answers nothing in combat. When it is over there is no reason to wait longer.
function WalkMaps.CombatEnded()
    if refused then
        retryAt, refused = -math.huge, false
    end
end

--- Forgets the way and any question under way.
function WalkMaps.Reset()
    if pending and pending.cancel then
        pending.cancel()
    end
    way, pending, retryAt, refused = nil, nil, -math.huge, false
end

--- Whether a question is under way. The arrow's comes before those for the rest of the map.
---@return boolean
function WalkMaps.Busy()
    return pending ~= nil
end

--- Whether the way to `target` is being worked out, and there is none to follow until then.
---@return boolean
function WalkMaps.Searching(target)
    return pending ~= nil and way == nil and samePlace(pending.target, target)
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
    if pending and now - pending.at >= WalkMaps.PATIENCE_SECONDS then
        local cancel = pending.cancel
        pending, retryAt = nil, now + WalkMaps.FAILED_SECONDS
        cancel()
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
    if #way.points > 1 then -- measured to the very place beside the player, so that it runs down evenly
        local wx, wy, following, off = ns.Paths.Beside(way.points, index, player)
        local nextPoint = way.points[following]
        left = off + Util.Distance(wx, wy, nextPoint.wx, nextPoint.wy) + way.left[following]
    end
    way.yards, way.measuredAt = left, now
    local point = ns.Paths.Aim(way.points, index, player)
    return point and { continent = target.continent, wx = point.wx, wy = point.wy } or target, left
end

--- The player runs, but gets no further along the way. Notes the place just ahead, where the arrow points,
--- so that the next way leads round it, and asks for that way.
---@param player table { continent, wx, wy }
---@return boolean noted false when no way is being followed here, or the place was known already
function WalkMaps.Stuck(player)
    if not way or way.target.continent ~= player.continent or way.left[way.index] < ns.Paths.DIRECT_YARDS then
        return false
    end
    local index, distance = ns.Paths.Nearest(way.points, way.index, player)
    if distance > ns.Paths.STRAY_YARDS then
        return false
    end
    local aim = ns.Paths.Aim(way.points, index, player) or way.target
    local yards = Util.Distance(player.wx, player.wy, aim.wx, aim.wy)
    local share = WalkMaps.STEP_YARDS / math.max(WalkMaps.STEP_YARDS, yards)
    local wx, wy = player.wx + (aim.wx - player.wx) * share, player.wy + (aim.wy - player.wy) * share
    if not ns.Slopes.Block(player.continent, wx, wy) then
        return false
    end
    WalkMaps.Reset()
    return true
end

--- The walk to `target` as NextPoint measured it a moment ago, so that the window and the arrow
--- name the same distance. Nil when nothing follows a way there right now.
---@return number? yards
function WalkMaps.YardsTo(target, now)
    if way and way.yards and samePlace(way.target, target) and now - way.measuredAt < WalkMaps.RETRY_SECONDS then
        return way.yards
    end
end

--- How far it is from the end of the ground to `target`, when the way there cannot be walked all along.
---@return number? yards nil when it can, or nothing is known about it
function WalkMaps.Gap(target)
    return way and samePlace(way.target, target) and way.gap or nil
end

--- The rest of the way NextPoint is following to `target`, for drawing it.
---@return table[]? points, number? index of the point nearest to the player
function WalkMaps.Ahead(target)
    if way and samePlace(way.target, target) then
        return way.points, way.index
    end
end

-- The other addon's own guidance ------------------------------------------------------------------

--- One of the API's functions that ask about a journey, called; nil when it is not there or fails.
local function askApi(name, ...)
    local api = WalkMaps.Api()
    if api and type(api[name]) == "function" then
        local ok, answer = pcall(api[name], ...)
        return ok and answer or nil
    end
end

--- Whether Shortest Path Forever is leading the player somewhere with an arrow of its own.
---@return boolean
function WalkMaps.Leading()
    local saved = ShortestPathForeverDB
    if type(saved) == "table" and saved.arrow == false then
        return false -- its arrow is turned off, so ours is the only one
    end
    return askApi("Active") == true
end

--- Where the player's own journey in that addon goes: one started from the map, or by a waypoint.
---@return table? place { map, x, y } with 0-1 coordinates
function WalkMaps.JourneyGoal()
    local journey = askApi("Journey")
    local goal = type(journey) == "table" and journey.owner == nil and journey.goal
    if type(goal) == "table" and goal.map and goal.x and goal.y then
        return goal
    end
end

--- Whether a place as the game's maps name it is this point of ours.
---@param map number uiMapID
---@param x number 0-1
---@param y number 0-1
---@param point table { continent, wx, wy }
---@return boolean
function WalkMaps.IsPlace(map, x, y, point)
    local continent, wx, wy = ns.Zones.WorldOf(map, x * 100, y * 100)
    return continent ~= nil and continent == point.continent
        and Util.Distance(wx, wy, point.wx, point.wy) <= WalkMaps.SAME_YARDS
end

--- Ends the journey to `goal`, which a waypoint of ours started. The API lets an addon end only its own
--- journeys, so it is taken over first. Not possible in combat.
---@return boolean ended
function WalkMaps.EndJourney(goal)
    return askApi("Navigate", WalkMaps.OWNER, goal.map, goal.x, goal.y) == true
        and askApi("Cancel", WalkMaps.OWNER) == true
end
