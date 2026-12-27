-- Learned walking paths, so the arrow can lead around hills, cliffs and walls.
--
-- An addon cannot read the terrain: the game has no API for heights, walls or its navigation
-- mesh. What it can see is where the player actually walks. Every place the player has walked
-- is walkable, so the positions are stored as a graph: the continent is cut into cells of
-- CELL_YARDS, and two cells are linked when the player walked from one to the other.
--
-- To find the way, A* searches the graph between the player and the target. Leaving the known
-- paths is allowed, but every yard off them costs UNKNOWN_FACTOR yards: a known path wins when
-- it is not much longer than the straight line, and a straight line wins in open country. With
-- no paths learned near the player or the target the result is simply the straight line.
--
-- The graph lives in the account SavedVariables (QuestKompasDB.paths), so every character on
-- the account adds to it and benefits from it. A cell is one number: its key packs the cell's
-- x and y, its value is a bitmask of the neighbours the player walked on to. That keeps the file
-- small and the search fast. A drop off a cliff sets only the bit for the way down.

local _, ns = ...
local Paths = ns.NewModule("Paths")

local Util = ns.Util
local floor, sqrt = math.floor, math.sqrt

Paths.CELL_YARDS = 8
Paths.UNKNOWN_FACTOR = 1.6     -- cost per yard off the known paths: a known way up to 60 % longer wins
Paths.LINK_RADIUS = 40         -- how far off a path the player or the target may be to join it
Paths.MIN_STEP = 2             -- yards; smaller moves are standing still
Paths.MAX_STEP = 45            -- yards between two samples; more is a teleport, death or loading
Paths.MAX_GAP = 3              -- seconds between two samples
Paths.MAX_CELLS = 120000       -- per account, to keep the SavedVariables file small (about 3 MB)
Paths.MAX_EXPANSIONS = 6000    -- A* work limit per search
Paths.LOOKAHEAD = 40           -- yards; the arrow aims this far along the way, counted from beside the player ...
Paths.CORNER_YARDS = 2         -- ... or less far, where the way bends further than this off the line to there
Paths.CORNER_SHARE = 0.5       -- the same as a share of how far beside the way the player is: there is room
Paths.NEAR_YARDS = 10          -- but never nearer than this
Paths.AIM_STEP = 2             -- yards between two places tried
Paths.DIRECT_YARDS = 25        -- closer than this, just go straight
Paths.SEARCH_SECONDS = 30      -- a found way is searched again after this long ...
Paths.STRAY_YARDS = 25         -- ... or when the player is this far off it

local SPAN, OFFSET = 65536, 32768 -- key = (cx + OFFSET) * SPAN + (cy + OFFSET)

-- Neighbours, numbered so that 9 - n is the opposite direction (n = 1..8).
local DX = { -1, -1, -1, 0, 0, 1, 1, 1 }
local DY = { -1, 0, 1, -1, 1, -1, 0, 1 }
local BIT, KEY_STEP, NUMBER, STEP_YARDS = {}, {}, {}, {}
for n = 1, 8 do
    BIT[n] = 2 ^ (n - 1)
    KEY_STEP[n] = DX[n] * SPAN + DY[n]
    NUMBER[KEY_STEP[n]] = n
    STEP_YARDS[n] = sqrt(DX[n] * DX[n] + DY[n] * DY[n]) -- in cells
end

local graph      -- [continent] = { [key] = bitmask }
local cellCount = 0
local last       -- { continent, wx, wy, time }
local recent = {}      -- the backward links the last step added, in case it was part of a drop
local oneWay = false   -- the step being walked is part of a drop
local way        -- the last found way { from, to, points, index, time }

local function keyOf(wx, wy)
    local size = Paths.CELL_YARDS
    return (floor(wx / size) + OFFSET) * SPAN + floor(wy / size) + OFFSET
end

local function centerOf(key)
    local size = Paths.CELL_YARDS
    local cx = floor(key / SPAN)
    return (cx - OFFSET + 0.5) * size, (key - cx * SPAN - OFFSET + 0.5) * size
end

local function hasBit(mask, bit)
    return mask % (2 * bit) >= bit
end

--- Version 1.3 test builds stored cells as text: ["x:y"] = { ["x:y"] = true, ... }.
local function convertOld(cells)
    local function parse(key)
        local cx, cy = key:match("^(-?%d+):(-?%d+)$")
        return cx and (tonumber(cx) + OFFSET) * SPAN + tonumber(cy) + OFFSET
    end
    local converted = {}
    for key, neighbors in pairs(cells) do
        local from = type(key) == "string" and parse(key)
        if from and type(neighbors) == "table" then
            local mask = 0
            for neighbor in pairs(neighbors) do
                local to = parse(neighbor)
                local n = to and NUMBER[to - from]
                mask = mask + (n and BIT[n] or 0)
            end
            converted[from] = mask
        elseif type(key) == "number" and type(neighbors) == "number" then
            converted[key] = neighbors
        end
    end
    return converted
end

---@param saved table QuestKompasDB.paths
function Paths.Initialize(saved)
    graph = saved
    cellCount = 0
    for continent, cells in pairs(graph) do
        if type(next(cells)) == "string" then
            cells = convertOld(cells)
            graph[continent] = cells
        end
        cellCount = cellCount + Util.Count(cells)
    end
    last, way, oneWay = nil, nil, false
    recent = {}
end

function Paths.CellCount()
    return cellCount
end

--- Notes that the player can walk from one cell to the neighbour in direction n.
---@return boolean added
local function addLink(cells, key, n)
    local mask = cells[key]
    if not mask then
        if cellCount >= Paths.MAX_CELLS then
            return false
        end
        mask = 0
        cellCount = cellCount + 1
    end
    if hasBit(mask, BIT[n]) then
        cells[key] = mask
        return false
    end
    cells[key] = mask + BIT[n]
    return true
end

--- Links every cell along a straight walked step, so a fast step leaves no gap in the graph.
local function linkStep(cells, ax, ay, bx, by)
    recent = {}
    local steps = math.max(1, math.ceil(Util.Distance(ax, ay, bx, by) / (Paths.CELL_YARDS * 0.5)))
    local previous = keyOf(ax, ay)
    for i = 1, steps do
        local t = i / steps
        local key = keyOf(ax + (bx - ax) * t, ay + (by - ay) * t)
        local n = NUMBER[key - previous]
        if n then
            addLink(cells, previous, n)
            if oneWay then
                if not cells[key] and cellCount < Paths.MAX_CELLS then
                    cells[key], cellCount = 0, cellCount + 1
                end
            elseif addLink(cells, key, 9 - n) then
                recent[#recent + 1] = { cells = cells, key = key, bit = BIT[9 - n] }
            end
        end
        previous = key
    end
end

--- The player is falling further than a jump: the last step and this one lead down only.
function Paths.MarkDrop()
    for _, link in ipairs(recent) do
        local mask = link.cells[link.key]
        if mask and hasBit(mask, link.bit) then
            link.cells[link.key] = mask - link.bit
        end
    end
    recent = {}
    oneWay = true
end

--- One position sample per planner tick. Records the step since the last sample when the
--- player walked or rode it (not flown, not a teleport).
---@param player table? { continent, wx, wy }
---@param now number seconds
---@param walked boolean false when something else moved the player (ns.Movement)
function Paths.Record(player, now, walked)
    if not graph then
        return
    end
    if not player or not walked then
        last, recent, oneWay = nil, {}, false
        return
    end
    if last and last.continent == player.continent and now - last.time <= Paths.MAX_GAP then
        local step = Util.Distance(last.wx, last.wy, player.wx, player.wy)
        if step < Paths.MIN_STEP then
            last.time = now
            return
        end
        if step <= Paths.MAX_STEP then
            graph[player.continent] = graph[player.continent] or {}
            linkStep(graph[player.continent], last.wx, last.wy, player.wx, player.wy)
        end
    end
    oneWay = false
    last = { continent = player.continent, wx = player.wx, wy = player.wy, time = now }
end

--- Known cells within `radius` yards of a point, with their distance.
local function cellsNear(cells, wx, wy, radius)
    local found = {}
    local center = keyOf(wx, wy)
    local reach = math.ceil(radius / Paths.CELL_YARDS)
    for dx = -reach, reach do
        for dy = -reach, reach do
            local key = center + dx * SPAN + dy
            if cells[key] then
                local x, y = centerOf(key)
                local distance = Util.Distance(wx, wy, x, y)
                if distance <= radius then
                    found[key] = distance
                end
            end
        end
    end
    return found
end

local START, GOAL = "start", "goal"

--- The way from `from` to `to`: a list of points ({ wx, wy }) along learned paths, ending at
--- the target, or nil when going straight is best (or nothing is known).
---@return table[]? points
function Paths.Find(from, to)
    if not graph or from.continent ~= to.continent then
        return nil
    end
    local cells = graph[from.continent]
    local straight = Util.Distance(from.wx, from.wy, to.wx, to.wy)
    if not cells or straight < Paths.DIRECT_YARDS then
        return nil
    end
    local entries = cellsNear(cells, from.wx, from.wy, Paths.LINK_RADIUS)
    local exits = cellsNear(cells, to.wx, to.wy, Paths.LINK_RADIUS)
    if not next(entries) or not next(exits) then
        return nil
    end

    local factor, size = Paths.UNKNOWN_FACTOR, Paths.CELL_YARDS
    local best = { [GOAL] = straight * factor }
    local cameFrom = { [GOAL] = START }
    local heap = {}
    local function heuristic(key)
        local x, y = centerOf(key)
        return Util.Distance(x, y, to.wx, to.wy)
    end
    for key, distance in pairs(entries) do
        local cost = distance * factor
        best[key], cameFrom[key] = cost, START
        Util.HeapPush(heap, cost + heuristic(key), key)
    end
    Util.HeapPush(heap, best[GOAL], GOAL)

    local expansions, closed = 0, {}
    while #heap > 0 and expansions < Paths.MAX_EXPANSIONS do
        local _, key = Util.HeapPop(heap)
        if key == GOAL then
            break
        end
        if not closed[key] then
            closed[key] = true
            expansions = expansions + 1
            local cost = best[key]
            local exitDistance = exits[key]
            if exitDistance then
                local toGoal = cost + exitDistance * factor
                if toGoal < best[GOAL] then
                    best[GOAL], cameFrom[GOAL] = toGoal, key
                    Util.HeapPush(heap, toGoal, GOAL)
                end
            end
            local mask = cells[key]
            for n = 1, 8 do
                if mask % 2 == 1 then
                    local neighbor = key + KEY_STEP[n]
                    if not closed[neighbor] and cells[neighbor] then
                        local candidate = cost + STEP_YARDS[n] * size
                        if not best[neighbor] or candidate < best[neighbor] then
                            best[neighbor], cameFrom[neighbor] = candidate, key
                            Util.HeapPush(heap, candidate + heuristic(neighbor), neighbor)
                        end
                    end
                    mask = mask - 1
                end
                mask = mask / 2
            end
        end
    end

    if cameFrom[GOAL] == START then
        return nil
    end
    local reversed, key = {}, cameFrom[GOAL]
    while key and key ~= START do
        local x, y = centerOf(key)
        reversed[#reversed + 1] = { wx = x, wy = y }
        key = cameFrom[key]
    end
    local points = {}
    for i = #reversed, 1, -1 do
        points[#points + 1] = reversed[i]
    end
    points[#points + 1] = { wx = to.wx, wy = to.wy }
    return points
end

--- The point of a way nearest to the player, from `first` on (what is behind stays behind).
---@return number index, number yards
function Paths.Nearest(points, first, from)
    local nearest, nearestDistance = first, math.huge
    for index = first, #points do
        local distance = Util.Distance(from.wx, from.wy, points[index].wx, points[index].wy)
        if distance < nearestDistance then
            nearest, nearestDistance = index, distance
        end
    end
    return nearest, nearestDistance
end

--- Where on the way the player is: the nearest place on the two stretches that meet in a point.
---@param index number of the point nearest to the player
---@return number wx, number wy, number following index of the point that comes after that place
---@return number yards from the player to there
function Paths.Beside(points, index, player)
    local bestX, bestY, following, nearest = points[index].wx, points[index].wy, index + 1, math.huge
    for first = math.max(1, index - 1), math.min(index, #points - 1) do
        local a, b = points[first], points[first + 1]
        local dx, dy = b.wx - a.wx, b.wy - a.wy
        local square = dx * dx + dy * dy
        local t = square > 0 and ((player.wx - a.wx) * dx + (player.wy - a.wy) * dy) / square or 0
        t = math.min(1, math.max(0, t))
        local wx, wy = a.wx + dx * t, a.wy + dy * t
        local distance = Util.Distance(player.wx, player.wy, wx, wy)
        if distance < nearest then
            bestX, bestY, following, nearest = wx, wy, first + 1, distance
        end
    end
    return bestX, bestY, following, nearest
end

--- How far the way leaves the straight line from a place on it to another, further on.
---@param final number index of the last point of the way before the end of the line
local function bend(points, first, final, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local length, most = sqrt(dx * dx + dy * dy), 0
    for index = first, final do
        local x, y = points[index].wx - ax, points[index].wy - ay
        most = math.max(most, length > 0 and math.abs(x * dy - y * dx) / length or sqrt(x * x + y * y))
    end
    return most
end

--- The place on a way to aim at now: LOOKAHEAD yards further along it than the player is. Whoever walks beside
--- the way is led on, and only gradually back to it: aiming at what is nearest would send them straight to the
--- side. Before a corner it is less far, since aiming past it leads off a narrow way, into the wall or the slope
--- beside it.
---@param index number of the point nearest to the player
---@return table? point { wx, wy } nil when the end of the way is closer than that
---@return number? following index of the point of the way that comes after it
function Paths.Aim(points, index, player)
    if #points < 2 then
        return nil
    end
    local ax, ay, first, off = Paths.Beside(points, index, player)
    local wx, wy, walked, aim, following = ax, ay, 0, nil, nil
    local corner = math.max(Paths.CORNER_YARDS, Paths.CORNER_SHARE * off)
    for i = first, #points do
        local dx, dy = points[i].wx - wx, points[i].wy - wy
        local length = sqrt(dx * dx + dy * dy)
        local steps = math.max(1, math.ceil(length / Paths.AIM_STEP))
        for step = 1, steps do
            local t = step / steps
            local yards = walked + length * t
            local x, y = wx + dx * t, wy + dy * t
            if yards >= Paths.LOOKAHEAD then
                return { wx = x, wy = y }, i
            end
            if aim and yards > Paths.NEAR_YARDS and bend(points, first, i - 1, ax, ay, x, y) > corner then
                return aim, following
            end
            aim, following = { wx = x, wy = y }, i
        end
        wx, wy, walked = points[i].wx, points[i].wy, walked + length
    end
end

--- The way to `to`, from the last search when it still fits: same target, not too old, and the
--- player still on it. Searching is by far the most expensive thing the arrow does.
---@return table? way { points, index } nil when going straight is best
local function currentWay(from, to, now)
    if way and way.wx == to.wx and way.wy == to.wy and way.continent == to.continent
        and now >= way.time and now - way.time < Paths.SEARCH_SECONDS then
        if not way.points then
            -- Straight was best. Ask again after some walking, when a path may be in reach.
            if Util.Distance(from.wx, from.wy, way.fromX, way.fromY) < Paths.STRAY_YARDS then
                return nil
            end
        else
            local nearest, nearestDistance = Paths.Nearest(way.points, way.index, from)
            if nearestDistance <= math.max(Paths.STRAY_YARDS, way.reach or 0) then
                way.index = nearest
                way.reach = nearestDistance -- coming closer to the path's start is not straying
                return way
            end
        end
    end
    local points = Paths.Find(from, to)
    way = { continent = to.continent, wx = to.wx, wy = to.wy, fromX = from.wx, fromY = from.wy,
        points = points, index = 1, time = now,
        reach = points and Util.Distance(from.wx, from.wy, points[1].wx, points[1].wy) }
    return points and way or nil
end

--- The rest of the way NextPoint is following, for drawing it.
---@return table[]? points nil when going straight is best, number? index of the point nearest to the player
function Paths.Ahead(from, to, now)
    local found = currentWay(from, to, now)
    if found then
        return found.points, found.index
    end
end

--- Where to aim now: a place further along the way (Paths.Aim), or the target.
---@param now number? seconds; without it the way is always searched again
---@return table point { continent, wx, wy }, boolean onPath
function Paths.NextPoint(from, to, now)
    if not now then
        way = nil
    end
    local found = currentWay(from, to, now or 0)
    if not found then
        return to, false
    end
    local point = Paths.Aim(found.points, found.index, from)
    if point then
        return { continent = to.continent, wx = point.wx, wy = point.wy }, true
    end
    return to, false
end
