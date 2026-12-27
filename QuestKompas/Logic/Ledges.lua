-- Targets that stand where the walking map has no ground.
--
-- Now and then somebody stands on a spot no one can walk to: Foggy MacKreel sits on what is left of
-- the middle of a broken bridge, and one has to jump there. Shortest Path Forever then ends the walk
-- at the nearest spot it knows. Under a bridge that is the water, and the player is told to swim.
--
-- So before a way is asked for, the target is looked up in the map (Logic/Land.lua). When there is no
-- ground around it, and the nearest spot is water, the walk goes to the nearest dry ground instead:
-- the end of the bridge. A target that is itself in the water is left alone, for that one is swum to.
--
-- Of the 25,000 places on both continents that QuestieDB names for quests this changes very few: Foggy,
-- and one or two spawns of a creature that has twenty others.
--
-- Stormwind has the opposite: a floor too many. The map has the bare ground under the whole city, with a way
-- from one end of it to the other and none up to the streets. No place has a height, neither the player's nor
-- the target's, so the shortest way from one to the other runs down there, straight through every wall. Which
-- floor of a place belongs to the city shows by asking for the way to each of them from a street. One end of
-- a walk with its height is enough to keep all of it up there. No other city has such a ground.

local _, ns = ...
local Ledges = ns.NewModule("Ledges")

local Land, Util = ns.Land, ns.Util

Ledges.HOLE_YARDS = 3   -- how exact the target's place is: a hole in the map this close is where it stands
Ledges.REACH_YARDS = 60 -- dry ground further away than this is no help
Ledges.OWNER = "QuestKompas floors"
Ledges.PATIENCE_SECONDS = 30 -- an answer that has not come by now is not coming
Ledges.RETRY_SECONDS = 5 -- after the question was refused: combat, still loading ...
Ledges.MAX_PLACES = 60 -- for one question
Ledges.MAX_FLOORS = 250
Ledges.STREETS = { [1453] = { x = 65.0, y = 67.7, z = 99 } } -- [uiMapId] = the Trade District in Stormwind

local known = {} -- [place] = point, or false when the target can be walked to
local heights = {} -- [place] = height of the floor in a city, or false when there is no telling
local learning -- { uiMapId, places = point[], callbacks, at, cancel? }: the question about floors under way
local retryAt = -math.huge

local function keyOf(target)
    return ("%d:%.0f:%.0f"):format(target.continent, target.wx, target.wy)
end

--- Whether the target stands in a cell without ground, or as good as.
local function inHole(land, target)
    local yards = Ledges.HOLE_YARDS
    for north = -yards, yards, yards do
        for west = -yards, yards, yards do
            if Land.Cell(land, Land.CellOf(land, target.wx + north, target.wy + west)) == 0 then
                return true
            end
        end
    end
    return false
end

--- The nearest dry ground when the target itself has none and would be looked for in the water.
---@return table? point
local function search(land, target)
    if not inHole(land, target) then
        return nil
    end
    local gx, gy = Land.CellOf(land, target.wx, target.wy)
    local reach = math.ceil(Ledges.REACH_YARDS / land.size)
    local nearest, ledge, ledgeYards = math.huge, nil, Ledges.REACH_YARDS
    for x = gx - reach, gx + reach do
        for y = gy - reach, gy + reach do
            local height = Land.Dry(land, x, y)
            if height and math.abs(x - gx) <= 1 and math.abs(y - gy) <= 1 then
                return nil -- beside the target: close enough
            end
            if height or Land.Cell(land, x, y) > 0 then
                local point = Land.PointOf(land, x, y)
                local yards = Util.Distance(point.wx, point.wy, target.wx, target.wy)
                nearest = math.min(nearest, yards)
                if height and yards < ledgeYards then
                    ledge, ledgeYards = point, yards
                    ledge.continent, ledge.wz = target.continent, height
                end
            end
        end
        Land.Pause()
    end
    return ledge and ledgeYards > nearest and ledge or nil
end

--- The height of a place in a city with a ground beneath it, once that has been looked up.
---@return number?
function Ledges.HeightOf(point)
    return Ledges.STREETS[point.uiMapId or 0] and heights[keyOf(point)] or nil
end

--- The floors of the places in the map.
---@param isBeside boolean the ones around each place, instead of its own
---@return table[] { place = key, map, x, y, z }
local function floorsOf(land, places, isBeside)
    local floors, reach = {}, isBeside and 1 or 0
    for _, point in ipairs(places) do
        local gx, gy = Land.CellOf(land, point.wx, point.wy)
        for x = gx - reach, gx + reach do
            for y = gy - reach, gy + reach do
                for _, height in ipairs(Land.Floors(land, x, y)) do
                    if #floors < Ledges.MAX_FLOORS then
                        floors[#floors + 1] = { place = keyOf(point), map = point.uiMapId, x = point.x / 100,
                            y = point.y / 100, z = height }
                    end
                end
            end
        end
        Land.Pause()
    end
    return floors
end

--- Ends the question under way, and tells those who wait for it.
---@param isAnswered boolean otherwise the same places can be asked for again in a while
local function finish(isAnswered)
    local request = learning
    learning = nil
    if isAnswered then
        for _, point in ipairs(request.places) do
            heights[keyOf(point)] = heights[keyOf(point)] or false
        end
    else
        retryAt = GetTime() + Ledges.RETRY_SECONDS
    end
    for _, callback in ipairs(request.callbacks) do
        callback()
    end
end

--- Asks how far it is from the street to each floor. The nearest one is the place's; most have only one.
---@param floors table[]
---@param done fun() called some frames later, when there is an answer
local function askForFloors(request, floors, done)
    local street, api = Ledges.STREETS[request.uiMapId], ns.WalkMaps.Api()
    if not api or type(api.EstimateWalks) ~= "function" then
        finish(true)
        return
    end
    -- Another addon's code: an error there must not stop the route.
    local ok, cancel, refusal = pcall(api.EstimateWalks, Ledges.OWNER,
        { map = request.uiMapId, x = street.x / 100, y = street.y / 100, z = street.z }, floors, function(costs)
            if learning ~= request then
                return
            end
            local nearest = {}
            for index, floor in ipairs(floors) do
                local yards = type(costs) == "table" and costs[index]
                if yards and yards < (nearest[floor.place] or math.huge) then
                    nearest[floor.place], heights[floor.place] = yards, floor.z
                end
            end
            done()
        end)
    if ok and cancel then
        request.cancel = cancel
    elseif learning == request then
        finish(not (ok and (refusal == "combat" or refusal == "loading")))
    end
end

--- Looks up the floors of the places, and then the ones around those that have none of their own to walk to: a place
--- in a wall, or in the water of a canal.
local function look(request, land, isBeside)
    local places = {}
    for _, point in ipairs(request.places) do
        places[#places + 1] = not heights[keyOf(point)] and point or nil
    end
    Land.Run(function()
        return floorsOf(land, places, isBeside)
    end, function(floors)
        if learning ~= request then
            return
        end
        local function done()
            if isBeside then
                finish(true)
            else
                look(request, land, true)
            end
        end
        if floors and floors[1] then
            askForFloors(request, floors, done)
        else
            done()
        end
    end)
end

--- Looks up the floors of those places that are in a city with a ground beneath it.
---@param places table[] { continent, wx, wy, uiMapId?, x?, y?, wz? }
---@param callback fun() called some frames later, and only when there was something to look up
---@return boolean isLooking
---@return boolean isLater the other addon was not ready a moment ago; the question is to be put again
function Ledges.Learn(places, callback)
    if learning and GetTime() - learning.at > Ledges.PATIENCE_SECONDS then
        if learning.cancel then
            pcall(learning.cancel)
        end
        finish(false)
    end
    local request = { places = {}, callbacks = { callback }, at = GetTime() }
    for _, point in ipairs(places) do
        if Ledges.STREETS[point.uiMapId or 0] and not point.wz and heights[keyOf(point)] == nil
            and point.uiMapId == (request.uiMapId or point.uiMapId) and #request.places < Ledges.MAX_PLACES then
            request.uiMapId = point.uiMapId
            request.places[#request.places + 1] = point
        end
    end
    local land = request.uiMapId and Land.For(request.places[1].continent)
    if not land or GetTime() < retryAt then
        return false, land ~= nil
    end
    if learning then
        table.insert(learning.callbacks, callback)
        return true, false
    end
    learning = request
    look(request, land, false)
    return true, false
end

--- Finds out where to walk for a target. The callback comes at once when that is known already or
--- there is no map to look in, else some frames later.
---@param target table { continent, wx, wy, wz?, uiMapId?, x?, y? }
---@param callback fun(ledge: table?, isLater: boolean?) ledge: { continent, wx, wy, wz }, nil when one can walk to
---        the target; isLater: its floor could not be looked up yet, so it is too early to ask for the way
---@return fun() cancel
function Ledges.Find(target, callback)
    if Ledges.STREETS[target.uiMapId or 0] and not target.wz then
        local isWanted = true
        local function answer()
            -- Again after the answer, for that may have been about other places.
            if isWanted then
                local isLooking, isLater = Ledges.Learn({ target }, answer)
                if not isLooking then
                    callback(nil, isLater)
                end
            end
        end
        answer()
        return function() isWanted = false end
    end
    local land = not target.wz and Land.For(target.continent)
    local key = keyOf(target)
    if not land or known[key] ~= nil then
        callback(land and known[key] or nil)
        return function() end
    end
    return Land.Run(function()
        return search(land, target)
    end, function(ledge)
        known[key] = ledge or false
        callback(ledge)
    end)
end

--- There is no way to the ledge found for a target, so do not name it again.
function Ledges.Reject(target)
    known[keyOf(target)] = false
end
