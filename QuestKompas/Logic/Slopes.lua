-- Gentler ground for the walking routes.
--
-- Shortest Path Forever (see Logic/WalkMaps.lua) answers with the shortest walk its map allows, and
-- its map allows a climb right up to the game's own limit of 50 degrees. The map's cells are 8 yards
-- wide, so where a climb is that close to the limit the real ground is often a bit too steep, and
-- the player slides back down in front of a hill the route goes over. The way round is rarely much
-- longer: a few percent, measured on walks between the stops of real routes.
--
-- So every answer is looked over here before it is used. Where it climbs too steeply, or crosses a
-- place where the player could not get on (Slopes.Block), the stretch around it is searched again
-- with a price on steep ground, and the way round is taken when it costs less. The rest of the
-- answer stays as it is. The price rises with how steep it is, because the map cannot tell for sure
-- where the limit is: 35 degrees on it are worth a few steps to the side, 45 a long way round. In the
-- game a hill in Duskwood where the map says 39 to 44 could not be climbed, and of the places a player had
-- walked in some hours not one was over 30.
--
-- The heights come from Logic/Land.lua; without them answers pass unchanged.
--
-- The game looks at how steep the ground is, not at how steeply one goes up it: walking slantwise up
-- a slope that is too steep does not help. So whoever goes up somewhere is charged for the ground
-- there. Walking level along a hillside is free, for that is what most mountain roads do.

local _, ns = ...
local Slopes = ns.NewModule("Slopes")

local Land, Util = ns.Land, ns.Util
local floor, ceil, max, min, sqrt = math.floor, math.ceil, math.max, math.min, math.sqrt

Slopes.STEEP_CLIMB = 0.65      -- yards up per yard (33 degrees): search for a way round
Slopes.STEEP_STEP = 0.95       -- the same over one cell, where the heights are less exact
Slopes.LEVEL_CLIMB = 0.35      -- up to here (19 degrees) one walks along a hillside, not up it
Slopes.REACH_YARDS = { 300, 100, 40 } -- how far before and after a bad place the way round may leave the
                               -- route; the next one is for when there is no way round with the first
Slopes.EASY_CLIMB = 0.55       -- up to here (29 degrees) a yard costs a yard ...
Slopes.CLIMB_PRICE = 80        -- ... and more above it, times the square of the rest: 3 at 35 degrees, 17 at 45
Slopes.WORTH_SHARE = 0.2       -- the way round has to save this much of what the steep places cost
Slopes.STRAIGHT_SHARE = 1.02   -- straight on may cost this much of what the cells do: heights are rounded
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

--- What a yard costs that goes up this much, on this kind of ground.
---@param up number yards up per yard walked
local function priceOf(land, up, water, isClosed)
    local over = up - Slopes.EASY_CLIMB
    return (over > 0 and 1 + over * over * Slopes.CLIMB_PRICE or 1) * (water and land.swim or 1)
        * (isClosed and Slopes.BLOCK_FACTOR or 1)
end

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
---                 gx, gy, water, height? }  no height where the map cannot tell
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
                    water = code >= Land.WATER * 256, height = code > 0 and not layered and height or nil }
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

--- What the route costs between two of its samples.
local function costOf(land, samples, first, last, closed)
    local cost = 0
    for index = first, last - 1 do
        local a, b = samples[index], samples[index + 1]
        cost = cost + (b.at - a.at) * priceOf(land, effort(land, climb(land, a, b), b.gx, b.gy), b.water,
            closed[b.gx * land.row + b.gy])
    end
    return cost
end

--- The cheapest way over the ground between two cells.
---@param most number a way that costs more is no use
---@return table[]? cells { gx, gy, cost = from the start }[]
local function search(land, from, to, closed, most)
    local row, size = land.row, land.size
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
                reversed[#reversed + 1] = { gx = gx, gy = id - gx * row, cost = best[id] }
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
            local code, height, layered = Land.Cell(land, gx, gy)
            for n = 1, 8 do
                if code % (2 * BIT[n]) >= BIT[n] then
                    local x, y = gx + DX[n], gy + DY[n]
                    local neighbor = x * row + y
                    local nextCode, nextHeight, nextLayered = 0, nil, nil
                    if y >= 0 and y < row and not done[neighbor] then
                        nextCode, nextHeight, nextLayered = Land.Cell(land, x, y)
                    end
                    if nextCode > 0 then
                        local yards = LENGTH[n] * size
                        -- Between floors nobody knows which one the height is of.
                        local up = (layered or nextLayered) and 0 or effort(land, (nextHeight - height) / yards, x, y)
                        local cost = best[id]
                            + yards * priceOf(land, up, nextCode >= Land.WATER * 256, closed[neighbor])
                        if not best[neighbor] or cost < best[neighbor] then
                            best[neighbor], cameFrom[neighbor] = cost, id
                            local dx, dy = x - to.gx, y - to.gy
                            local atLeast = cost + sqrt(dx * dx + dy * dy) * size
                            if atLeast < most then
                                Util.HeapPush(heap, atLeast, neighbor)
                            end
                        end
                    end
                end
            end
        end
    end
end

--- What it costs to walk straight from the middle of one cell to another; nil when one cannot, or not
--- on one kind of ground.
local function straightCost(land, from, to, closed)
    local dx, dy = to.gx - from.gx, to.gy - from.gy
    local steps = ceil(sqrt(dx * dx + dy * dy) * 4)
    local yards = sqrt(dx * dx + dy * dy) * land.size / steps -- of one step
    local gx, gy = from.gx, from.gy
    local code, height, layered = Land.Cell(land, gx, gy)
    local kind = floor(code / 256)
    local cost, price = 0, priceOf(land, 0, kind == Land.WATER)
    for step = 1, steps do
        local x = floor(from.gx + dx * step / steps + 0.5)
        local y = floor(from.gy + dy * step / steps + 0.5)
        if x ~= gx or y ~= gy then
            local n = NUMBER[(x - gx) * 3 + y - gy]
            local nextCode, nextHeight, nextLayered = Land.Cell(land, x, y)
            if code % (2 * BIT[n]) < BIT[n] or floor(nextCode / 256) ~= kind then
                return nil
            end
            local up = (layered or nextLayered) and 0
                or effort(land, (nextHeight - height) / (LENGTH[n] * land.size), x, y)
            price = priceOf(land, up, kind == Land.WATER, closed[x * land.row + y])
            gx, gy, code, height, layered = x, y, nextCode, nextHeight, nextLayered
        end
        cost = cost + yards * price
    end
    return cost
end

--- The bends of a way over cells: the points between which one can walk straight, and hardly dearer
--- than from cell to cell.
---@return table[] points { wx, wy }, without the two ends
local function straighten(land, cells, closed)
    local points, index = {}, 1
    while index < #cells do
        local furthest, misses, try = index + 1, 0, index + 2
        while try <= #cells and misses < 6 do -- a line can be clear again just past a corner
            local cost = straightCost(land, cells[index], cells[try], closed)
            if cost and cost <= (cells[try].cost - cells[index].cost) * Slopes.STRAIGHT_SHARE then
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

--- The stretches to search again: around every bad place, as far as `reach` lets the way leave the
--- route. Stretches that touch become one.
---@return table[] stretches { first, last, bad = the bad ones in it } indexes into the samples
local function stretchesAround(samples, bad, reach)
    local stretches = {}
    for _, index in ipairs(bad) do
        local first, last = index, min(index + 1, #samples)
        while first > 1 and samples[index].at - samples[first - 1].at <= reach do
            first = first - 1
        end
        while last < #samples and samples[last + 1].at - samples[index].at <= reach do
            last = last + 1
        end
        local before = stretches[#stretches]
        if before and first <= before.last then
            before.last = last
            before.bad[#before.bad + 1] = index
        else
            stretches[#stretches + 1] = { first = first, last = last, bad = { index } }
        end
    end
    -- The ends must stand on ground the map is sure of.
    for _, stretch in ipairs(stretches) do
        while stretch.first < stretch.bad[1] and not samples[stretch.first].height do
            stretch.first = stretch.first + 1
        end
        while stretch.last > stretch.bad[#stretch.bad] + 1 and not samples[stretch.last].height do
            stretch.last = stretch.last - 1
        end
    end
    return stretches
end

--- Finds the ways round the bad places that cost less than going on as the route does.
---@param found table[] gets { first, last = samples, way = points }, in the order of the route
local function waysRound(land, samples, bad, closed, found, try)
    for _, stretch in ipairs(stretchesAround(samples, bad, Slopes.REACH_YARDS[try])) do
        local first, last = samples[stretch.first], samples[stretch.last]
        local cost = costOf(land, samples, stretch.first, stretch.last, closed)
        local most = cost - (cost - (last.at - first.at)) * Slopes.WORTH_SHARE
        local cells = first.height and last.height and search(land, first, last, closed, most)
        local way = cells and straighten(land, cells, closed)
        if way then
            table.insert(way, 1, { wx = first.wx, wy = first.wy })
            way[#way + 1] = { wx = last.wx, wy = last.wy }
            local crossed = sample(land, way)
            way = costOf(land, crossed, 1, #crossed, closed) < most and way
        end
        if way then
            found[#found + 1] = { first = first, last = last, way = way }
        elseif Slopes.REACH_YARDS[try + 1] then
            waysRound(land, samples, stretch.bad, closed, found, try + 1)
        end
    end
end

local function ease(land, bends)
    local closed = blockedCells(land)
    local samples = sample(land, bends)
    local bad = badPlaces(land, samples, closed)
    if #bad == 0 then
        return bends
    end
    local found, eased, nextBend = {}, {}, 1
    waysRound(land, samples, bad, closed, found, 1)
    for _, round in ipairs(found) do
        for bend = nextBend, round.first.bend do
            eased[#eased + 1] = bends[bend]
        end
        local corner = eased[#eased]
        for index, point in ipairs(round.way) do
            if index > 1 or not corner or corner.wx ~= point.wx or corner.wy ~= point.wy then
                eased[#eased + 1] = point
            end
        end
        nextBend = round.last.bend + 1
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
