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

local _, ns = ...
local Ledges = ns.NewModule("Ledges")

local Land, Util = ns.Land, ns.Util

Ledges.HOLE_YARDS = 3   -- how exact the target's place is: a hole in the map this close is where it stands
Ledges.REACH_YARDS = 60 -- dry ground further away than this is no help

local known = {} -- [place] = point, or false when the target can be walked to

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

--- Finds out where to walk for a target. The callback comes at once when that is known already or
--- there is no map to look in, else some frames later.
---@param target table { continent, wx, wy, wz? }
---@param callback fun(ledge: table?) { continent, wx, wy, wz }, nil when one can walk to the target
---@return fun() cancel
function Ledges.Find(target, callback)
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
