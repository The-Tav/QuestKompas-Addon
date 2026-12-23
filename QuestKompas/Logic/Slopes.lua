-- Gentler ground for the walking routes.
--
-- Shortest Path Forever (see Logic/WalkMaps.lua) answers with the shortest walk its map allows, and
-- its map allows a climb right up to the game's own limit of 50 degrees. The map's cells are 8 yards
-- wide, so where a climb is that close to the limit the real ground is often a bit too steep, and
-- the player slides back down in front of a hill the route goes over. The way round is rarely much
-- longer: a few percent, measured on random walks in ten zones.
--
-- So every answer is looked over here before it is used. Where it climbs too steeply, or crosses a
-- place where the player could not get on (Slopes.Block), the stretch around it is searched again
-- with a price on steep ground, and the way round is taken when it is really easier. The rest of the
-- answer stays as it is. The heights come from Logic/Land.lua; without them answers pass unchanged.
--
-- The game looks at how steep the ground is, not at how steeply one goes up it: walking slantwise up
-- a slope that is too steep does not help. So whoever goes up somewhere is charged for the ground
-- there. Walking level along a hillside is free, for that is what most mountain roads do.

local _, ns = ...
local Slopes = ns.NewModule("Slopes")

local Land, Util = ns.Land, ns.Util
local floor, ceil, max, min, sqrt = math.floor, math.ceil, math.max, math.min, math.sqrt

Slopes.STEEP_CLIMB = 0.85      -- yards up per yard (40 degrees): search for a way round
Slopes.STEEP_STEP = 1.2        -- the same over one cell, where the heights are less exact
Slopes.LEVEL_CLIMB = 0.35      -- up to here (19 degrees) one walks along a hillside, not up it
Slopes.REACH_YARDS = 300       -- how far before and after a bad place the way round may leave the route
Slopes.EASY_CLIMB = 0.8        -- up to here (39 degrees) a yard costs a yard in the search ...
Slopes.CLIMB_PRICE = 30        -- ... and each further yard up per yard this much more
Slopes.STRAIGHT_CLIMB = 0.8    -- a corner may be cut over ground up to this steep
Slopes.BLOCK_YARDS = 10        -- the size of a place where the player could not get on
Slopes.BLOCK_FACTOR = 40       -- how much dearer it is to go through such a place
Slopes.MAX_EXPANSIONS = 40000  -- work limit per search

local DX, DY, BIT = Land.DX, Land.DY, Land.BIT
local LENGTH, NUMBER = {}, {}
for n = 1, 8 do
    LENGTH[n] = sqrt(DX[n] * DX[n] + DY[n] * DY[n]) -- in cells
    NUMBER[DX[n] * 3 + DY[n]] = n
end

local blocked = {}   -- [continent] = { { wx, wy }, ... }

--- The cells of the places on this continent where the player could not get on.
---@return table set [gx * row + gy] = true
local function blockedCells(land)
    local set = {}
    local reach = ceil(Slopes.BLOCK_YARDS / land.size)
    for _, spot in ipairs(blocked[land.continent] or {}) do
        local gx, gy = Land.CellOf(land, spot.wx, spot.wy)
        for x = gx - reach, gx + reach do
            for y = gy - reach, gy + reach do
                local middle = Land.PointOf(land, x, y)
                if (x == gx and y == gy)
                    or Util.Distance(middle.wx, middle.wy, spot.wx, spot.wy) <= Slopes.BLOCK_YARDS then
                    set[x * land.row + y] = true
                end
            end
        end
    end
    return set
end

--- How steep a climb is for the player: the ground counts as soon as it goes up in earnest.
---@param up number yards up per yard walked
local function effort(land, up, gx, gy)
    return up > Slopes.LEVEL_CLIMB and max(up, Land.Steepness(land, gx, gy)) or up
end

--- The route as the cells it crosses, one about every cell length.
---@return table[] samples { wx, wy, bend = index of the bend before it, at = yards from the start,
---                 gx, gy, height? }  no height where the map cannot tell
local function sample(land, bends)
    local samples, at = {}, 0
    for bend = 1, #bends do
        local a, b = bends[bend], bends[bend + 1]
        local length = b and Util.Distance(a.wx, a.wy, b.wx, b.wy) or 0
        local steps = b and max(1, ceil(length / land.size)) or 1
        for step = 0, steps - 1 do
            local t = step / steps
            local wx, wy = b and a.wx + (b.wx - a.wx) * t or a.wx, b and a.wy + (b.wy - a.wy) * t or a.wy
            local gx, gy = Land.CellOf(land, wx, wy)
            local last = samples[#samples]
            if not last or last.gx ~= gx or last.gy ~= gy then
                local code, height, layered = Land.Cell(land, gx, gy)
                samples[#samples + 1] = { wx = wx, wy = wy, bend = bend, at = at + length * t, gx = gx, gy = gy,
                    height = code > 0 and not layered and height or nil }
            end
        end
        at = at + length
        Land.Pause()
    end
    return samples
end

--- Yards up per yard walked between two samples; 0 when the map cannot tell.
local function climb(land, a, b)
    if not a or not b or not a.height or not b.height then
        return 0
    end
    return (b.height - a.height) / (Util.Distance(a.gx, a.gy, b.gx, b.gy) * land.size)
end

--- The samples where the route is hard to walk.
---@return number[] indexes
local function badPlaces(land, samples, closed)
    local bad = {}
    for index, here in ipairs(samples) do
        local middle, after = samples[index + 1], samples[index + 2]
        local over = middle and middle.height and after and (after.gx ~= here.gx or after.gy ~= here.gy)
        if closed[here.gx * land.row + here.gy] or climb(land, here, middle) >= Slopes.STEEP_STEP
            or (over and effort(land, climb(land, here, after), middle.gx, middle.gy) >= Slopes.STEEP_CLIMB) then
            bad[#bad + 1] = index
        end
    end
    return bad
end

--- The cheapest way over the ground between two cells, with a price on steep climbs.
---@return table[]? cells { gx, gy }[]
local function search(land, from, to, closed)
    local row, size = land.row, land.size
    local easy, price = Slopes.EASY_CLIMB, Slopes.CLIMB_PRICE
    local start, goal = from.gx * row + from.gy, to.gx * row + to.gy
    local best, cameFrom, done, heap = { [start] = 0 }, {}, {}, {}
    Util.HeapPush(heap, 0, start)
    local expansions = 0
    while #heap > 0 and expansions < Slopes.MAX_EXPANSIONS do
        local _, id = Util.HeapPop(heap)
        if id == goal then
            local reversed = {}
            while id do
                local gx = floor(id / row)
                reversed[#reversed + 1] = { gx = gx, gy = id - gx * row }
                id = cameFrom[id]
            end
            local cells = {}
            for index = #reversed, 1, -1 do
                cells[#cells + 1] = reversed[index]
            end
            return cells
        end
        if not done[id] then
            done[id] = true
            expansions = expansions + 1
            if expansions % 8 == 0 then
                Land.Pause()
            end
            local gx = floor(id / row)
            local gy = id - gx * row
            local code, height = Land.Cell(land, gx, gy)
            for n = 1, 8 do
                if code % (2 * BIT[n]) >= BIT[n] then
                    local x, y = gx + DX[n], gy + DY[n]
                    local neighbor = x * row + y
                    local nextCode, nextHeight = 0, nil
                    if y >= 0 and y < row and not done[neighbor] then
                        nextCode, nextHeight = Land.Cell(land, x, y)
                    end
                    if nextCode > 0 then
                        local yards = LENGTH[n] * size
                        local up = effort(land, (nextHeight - height) / yards, x, y)
                        local cost = yards * (nextCode >= Land.WATER * 256 and land.swim or 1)
                            * (up > easy and 1 + (up - easy) * price or 1)
                            * (closed[neighbor] and Slopes.BLOCK_FACTOR or 1) + best[id]
                        if not best[neighbor] or cost < best[neighbor] then
                            best[neighbor], cameFrom[neighbor] = cost, id
                            local dx, dy = x - to.gx, y - to.gy
                            Util.HeapPush(heap, cost + sqrt(dx * dx + dy * dy) * size, neighbor)
                        end
                    end
                end
            end
        end
    end
end

--- Whether one can walk straight from the middle of one cell to another over easy ground.
local function clear(land, from, to, closed)
    local dx, dy = to.gx - from.gx, to.gy - from.gy
    local steps = ceil(sqrt(dx * dx + dy * dy) * 4)
    local gx, gy = from.gx, from.gy
    local code, height = Land.Cell(land, gx, gy)
    local kind = floor(code / 256)
    for step = 1, steps do
        local x = floor(from.gx + dx * step / steps + 0.5)
        local y = floor(from.gy + dy * step / steps + 0.5)
        if x ~= gx or y ~= gy then
            local n = NUMBER[(x - gx) * 3 + y - gy]
            local nextCode, nextHeight = Land.Cell(land, x, y)
            if code % (2 * BIT[n]) < BIT[n] or floor(nextCode / 256) ~= kind or closed[x * land.row + y]
                or effort(land, (nextHeight - height) / (LENGTH[n] * land.size), x, y) > Slopes.STRAIGHT_CLIMB then
                return false
            end
            gx, gy, code, height = x, y, nextCode, nextHeight
        end
    end
    return true
end

--- The bends of a way over cells: the points between which one can walk straight.
---@return table[] points { wx, wy }, without the two ends
local function straighten(land, cells, closed)
    local points, index = {}, 1
    while index < #cells do
        local furthest, misses, try = index + 1, 0, index + 2
        while try <= #cells and misses < 6 do -- a line can be clear again just past a corner
            if clear(land, cells[index], cells[try], closed) then
                furthest, misses = try, 0
            else
                misses = misses + 1
            end
            try = try + 1
        end
        index = furthest
        if index < #cells then
            points[#points + 1] = Land.PointOf(land, cells[index].gx, cells[index].gy)
        end
        Land.Pause()
    end
    return points
end

--- The stretches to search again: around every bad place, as far as REACH_YARDS lets the way leave
--- the route. Stretches that touch become one.
---@return table[] stretches { first, last, bad = number of bad samples } indexes into the samples
local function stretchesAround(samples, bad)
    local stretches = {}
    for _, index in ipairs(bad) do
        local first, last = index, min(index + 1, #samples)
        while first > 1 and samples[index].at - samples[first - 1].at <= Slopes.REACH_YARDS do
            first = first - 1
        end
        while last < #samples and samples[last + 1].at - samples[index].at <= Slopes.REACH_YARDS do
            last = last + 1
        end
        local before = stretches[#stretches]
        if before and first <= before.last then
            before.last, before.bad, before.lastBad = last, before.bad + 1, index
        else
            stretches[#stretches + 1] = { first = first, last = last, bad = 1, firstBad = index, lastBad = index }
        end
    end
    -- The ends must stand on ground the map is sure of.
    for _, stretch in ipairs(stretches) do
        while stretch.first < stretch.firstBad and not samples[stretch.first].height do
            stretch.first = stretch.first + 1
        end
        while stretch.last > stretch.lastBad + 1 and not samples[stretch.last].height do
            stretch.last = stretch.last - 1
        end
    end
    return stretches
end

local function ease(land, bends)
    local closed = blockedCells(land)
    local samples = sample(land, bends)
    local bad = badPlaces(land, samples, closed)
    if #bad == 0 then
        return bends
    end
    local eased, nextBend = {}, 1
    for _, stretch in ipairs(stretchesAround(samples, bad)) do
        local first, last = samples[stretch.first], samples[stretch.last]
        local cells = first.height and last.height and search(land, first, last, closed)
        if cells then
            local way = straighten(land, cells, closed)
            table.insert(way, 1, { wx = first.wx, wy = first.wy })
            way[#way + 1] = { wx = last.wx, wy = last.wy }
            -- Only an easier way is worth being longer.
            if #badPlaces(land, sample(land, way), closed) < stretch.bad then
                for bend = nextBend, first.bend do
                    eased[#eased + 1] = bends[bend]
                end
                local corner = eased[#eased]
                for index, point in ipairs(way) do
                    if index > 1 or not corner or corner.wx ~= point.wx or corner.wy ~= point.wy then
                        eased[#eased + 1] = point
                    end
                end
                nextBend = last.bend + 1
            end
        end
    end
    for bend = nextBend, #bends do
        eased[#eased + 1] = bends[bend]
    end
    return eased
end

--- Looks a route over and leads it round climbs that are too steep and places the player could not
--- pass. The callback gets the route to use: at once when there is no map to look in, else some
--- frames later.
---@param continent number
---@param bends table[] { wx, wy }
---@param callback fun(bends: table[])
---@return fun() cancel
function Slopes.Ease(continent, bends, callback)
    local land = #bends > 1 and Land.For(continent)
    if not land then
        callback(bends)
        return function() end
    end
    return Land.Run(function()
        return ease(land, bends)
    end, function(eased)
        callback(eased or bends)
    end)
end

--- Notes that the player could not get on at a place. Routes looked over from now on go round it, for
--- as long as this session lasts.
---@return boolean noted false when it was known already or nothing can be done about it
function Slopes.Block(continent, wx, wy)
    if not Land.For(continent) then
        return false
    end
    blocked[continent] = blocked[continent] or {}
    for _, spot in ipairs(blocked[continent]) do
        if Util.Distance(spot.wx, spot.wy, wx, wy) < Slopes.BLOCK_YARDS then
            return false
        end
    end
    table.insert(blocked[continent], { wx = wx, wy = wy })
    return true
end
