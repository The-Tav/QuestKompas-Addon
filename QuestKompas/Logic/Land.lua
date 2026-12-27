-- The walking map of the world, read out of Shortest Path Forever's memory.
--
-- An addon cannot read the terrain. Shortest Path Forever has worked out a map of it ahead of time:
-- for every cell of 8 yards whether one can stand there, how high it is, and in which directions one
-- can walk on. Its public API answers with routes, not with heights, so what QuestKompas needs to
-- judge a route (Logic/Slopes.lua) or a place (Logic/Ledges.lua) is read from the map here.
--
-- The map is not part of that API and may change with any version. So only the format this file knows
-- is read, everything about it stays in this file, and without it the callers do without. A job that
-- comes to a tile it cannot read ends there: a tile that is taken for empty would look like a wall to
-- walk round. Nothing of the map is stored or shipped with QuestKompas.
--
-- Unpacking a tile takes a few milliseconds, so the work runs as jobs, one at a time and a little per
-- frame.

local _, ns = ...
local Land = ns.NewModule("Land")

local Util = ns.Util
local floor, max = math.floor, math.max

Land.FORMAT = 4
Land.FLOOR_YARDS = 10          -- surfaces in one cell further apart than this are floors, not one hillside
Land.BUDGET_MS = 3             -- work per frame
Land.WATER = 2                 -- what a cell is: ground is 1

-- The eight steps in the order of the bits in a cell's code: x is north, y is west.
Land.DX = { 1, -1, 0, 0, 1, 1, -1, -1 }
Land.DY = { 0, 0, 1, -1, 1, -1, 1, -1 }
Land.BIT = { 1, 2, 4, 8, 16, 32, 64, 128 }

local TILE_YARDS = 1600 / 3    -- a map tile, the unit the walking map is stored in
local UNREADABLE = "unreadable" -- a tile that is there, but not in a form known here

local queue = {}     -- jobs under way, one at a time
local worker         -- frame that runs them
local deadline = 0
local clusters = {}  -- [continent] = { [key] = tile, UNREADABLE, or false when there is none }

--- Inside a job: lets the game draw a frame when this one's share of time is spent.
function Land.Pause()
    if debugprofilestop() > deadline then
        coroutine.yield()
    end
end

--- The walking map of a continent, nil when it is missing or in a format unknown here.
---@return table?
function Land.For(continent)
    local maps = ShortestPathForeverPathData
    local data = type(maps) == "table" and maps[continent]
    local packed = type(data) == "table" and data.format == Land.FORMAT and data.packed
    if type(packed) ~= "table" or type(packed.grid) ~= "table" or type(packed.height) ~= "table"
        or type(packed.floor) ~= "table" or not C_EncodingUtil then
        return nil
    end
    for _, field in ipairs({ "cx0", "cy0", "nx", "ny", "cells", "zstep", "swim" }) do
        if type(data[field]) ~= "number" then
            return nil
        end
    end
    clusters[continent] = clusters[continent] or {}
    return { continent = continent, packed = packed, tiles = clusters[continent], nx = data.nx, ny = data.ny,
        cells = data.cells, zstep = data.zstep, swim = max(1, data.swim), size = TILE_YARDS / data.cells,
        west = data.cx0 * TILE_YARDS, south = data.cy0 * TILE_YARDS, row = data.ny * data.cells }
end

-- Reading a tile. Everything in it is a row of numbers from 0 to 63, each written as one letter, but for
-- the floors: since the end of 2026 most of what is known about them stands in columns of plain bytes.

local DIGIT = {}
local COLON = (":"):byte()
do
    local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for index = 1, #letters do
        DIGIT[letters:byte(index)] = index - 1
    end
end

local function unpackField(blocks)
    local parts = {}
    for index, block in ipairs(blocks) do
        local raw = C_EncodingUtil.DecodeBase64(block)
        parts[index] = C_EncodingUtil.DecompressString(raw, Enum.CompressionMethod.Zlib)
    end
    return table.concat(parts)
end

local function pairAt(s, pos)
    local high, low = s:byte(pos, pos + 1)
    return DIGIT[high] * 64 + DIGIT[low]
end

local function tripleAt(s, pos)
    local high, middle, low = s:byte(pos, pos + 2)
    return (DIGIT[high] * 64 + DIGIT[middle]) * 64 + DIGIT[low]
end

--- Every cell as value * 256 + mask of open steps; 0 where nobody can stand.
local function readGrid(s, count)
    local palette, colors = {}, DIGIT[s:byte(1)]
    for index = 0, colors - 1 do
        palette[index] = pairAt(s, 2 + 2 * index)
    end
    local cells, n, pos, current = {}, 0, 2 + 2 * colors, 0
    while pos <= #s do
        local symbol = DIGIT[s:byte(pos)]
        pos = pos + 1
        local times = 1
        if symbol >= 48 then
            times = symbol - 47
        elseif symbol == 47 then
            current, pos = pairAt(s, pos), pos + 2
        else
            current = palette[symbol]
        end
        for _ = 1, times do
            n = n + 1
            cells[n] = current >= 256 and current or 0
        end
    end
    assert(n == count, "a tile of another size")
    return cells
end

--- The height of every cell somebody can stand in, in yards.
local function readHeights(s, cells, side, zstep)
    local heights = {}
    local pos, times, change, last = 1, 0, 0, 0
    for index = 1, #cells do
        if cells[index] > 0 then
            local before = (index - 1) % side > 0 and heights[index - 1] or heights[index - side] or last
            if times > 0 then
                times, last = times - 1, before + change
            else
                local symbol = DIGIT[s:byte(pos)]
                pos = pos + 1
                if symbol == 47 then
                    last, pos = pairAt(s, pos) - 2048, pos + 2
                else
                    change = symbol - 23
                    local more = DIGIT[s:byte(pos)]
                    while more and more >= 48 do
                        times, pos = times + more - 47, pos + 1
                        more = DIGIT[s:byte(pos)]
                    end
                    last = before + change
                end
            end
            heights[index] = last
        end
    end
    for index, height in pairs(heights) do
        heights[index] = height * zstep
    end
    return heights
end

--- The surfaces a tile has besides the first one of each cell, in the order of the cells. Either each has
--- its numbers together, or, after a colon and how many there are, first come what they all are, then the
--- low and the high half of how much higher each is than the one before, four columns in all, and then
--- the cells.
---@return fun(): number?, number?, number? next the cell's index, what the surface is, its height in yards
local function floorsOf(s)
    local columns = s:byte(1) == COLON
    local count, n, cell, height = tripleAt(s, columns and 2 or 1), 0, 0, 0
    local pos = columns and 5 + 4 * count or 4
    return function()
        n = n + 1
        if n > count then
            return nil
        end
        local step = DIGIT[s:byte(pos)]
        pos = pos + 1
        if step == 63 then
            step, pos = 63 + tripleAt(s, pos), pos + 3
        end
        cell = cell + step
        if columns then
            height = (height + s:byte(4 + n + count) + 256 * s:byte(4 + n + 2 * count)) % 4096
            return cell + 1, s:byte(4 + n), height - 2048
        end
        pos = pos + 5
        return cell + 1, DIGIT[s:byte(pos - 5)], pairAt(s, pos - 4) - 2048
    end
end

--- Takes the cells with more surfaces into account. On a hillside the map often cuts one cell into
--- pieces at different heights: then the middle of them says best how high the ground is. Surfaces
--- further apart are floors, as at a bridge, a cave or a house, and which one a route uses is unknown.
---@return table<number, boolean> layered the cells with floors
---@return table<number, number[]> decks heights of the dry surfaces that are not the cell's first one, and
---        that one as it was before it was evened out, as `first`
local function readFloors(s, heights)
    local sums, counts, layered, decks = {}, {}, {}, {}
    for index, kind, height in floorsOf(s) do
        local base = heights[index]
        if not base or math.abs(height - base) > Land.FLOOR_YARDS then
            layered[index] = true
        end
        if kind ~= Land.WATER then
            decks[index] = decks[index] or { first = base }
            table.insert(decks[index], height)
        end
        sums[index], counts[index] = (sums[index] or base or 0) + height, (counts[index] or 1) + 1
    end
    for index, sum in pairs(sums) do
        if heights[index] and not layered[index] then
            heights[index] = sum / counts[index]
        end
    end
    return layered, decks
end

local function loadTile(land, key)
    local packed = land.packed
    local tile = false
    if packed.grid[key] and packed.height[key] then
        local ok, result = pcall(function()
            local cells = readGrid(unpackField(packed.grid[key]), land.cells * land.cells)
            local heights = readHeights(unpackField(packed.height[key]), cells, land.cells, land.zstep)
            local layered, decks = {}, {}
            if packed.floor[key] then
                layered, decks = readFloors(unpackField(packed.floor[key]), heights)
            end
            return { cells = cells, heights = heights, layered = layered, decks = decks, steepness = {} }
        end)
        tile = ok and result or UNREADABLE
        if not ok then
            Util.Debug("Walking map tile unreadable: " .. tostring(result))
        end
    end
    land.tiles[key] = tile
    Land.Pause()
    return tile
end

---@return table? tile, number? index of the cell in it
local function tileAt(land, gx, gy)
    local side = land.cells
    local cx, cy = floor(gx / side), floor(gy / side)
    if cx < 0 or cy < 0 or cx >= land.nx or cy >= land.ny then
        return nil
    end
    local key = cx * land.ny + cy + 1
    local tile = land.tiles[key]
    if tile == nil then
        tile = loadTile(land, key)
    end
    if tile == UNREADABLE then
        error("a tile cannot be read", 0) -- the job ends here, see Land.Run
    end
    if tile then
        return tile, (gx - cx * side) * side + gy - cy * side + 1
    end
end

--- What the map says about a cell: 0 when nobody can stand there.
---@return number code what it is * 256 + a bit for each direction one can walk on in
---@return number? height
---@return boolean? layered whether there are more floors, so that the height may be another one's
---@return number[]? decks heights of dry ground above or below the first surface, see readFloors
function Land.Cell(land, gx, gy)
    local tile, index = tileAt(land, gx, gy)
    if not tile then
        return 0
    end
    return tile.cells[index], tile.heights[index], tile.layered[index], tile.decks[index]
end

--- The rise from a cell along one axis, between the two neighbours one can walk to. A wall beside a
--- road is not one of them, so it does not make the road steep.
local function rise(land, gx, gy, code, height, there, back)
    local up, cells = 0, 0
    for sign, n in pairs({ [1] = there, [-1] = back }) do
        if code % (2 * Land.BIT[n]) >= Land.BIT[n] then
            local other, otherHeight, layered = Land.Cell(land, gx + Land.DX[n], gy + Land.DY[n])
            if other > 0 and not layered then
                up, cells = up + sign * (otherHeight - height), cells + 1
            end
        end
    end
    return cells > 0 and up / (cells * land.size) or 0
end

--- How steep the ground of a cell is, whichever way one crosses it.
---@return number yards up per yard; 0 when the map cannot tell
function Land.Steepness(land, gx, gy)
    local tile, index = tileAt(land, gx, gy)
    if not tile or tile.cells[index] == 0 or tile.layered[index] then
        return 0
    end
    if not tile.steepness[index] then
        local code, height = tile.cells[index], tile.heights[index]
        local north, west = rise(land, gx, gy, code, height, 1, 2), rise(land, gx, gy, code, height, 3, 4)
        tile.steepness[index] = math.sqrt(north * north + west * west)
    end
    return tile.steepness[index]
end

function Land.CellOf(land, wx, wy)
    return floor((wx - land.west) / land.size), floor((wy - land.south) / land.size)
end

function Land.PointOf(land, gx, gy)
    return { wx = land.west + (gx + 0.5) * land.size, wy = land.south + (gy + 0.5) * land.size }
end

--- The height of the dry ground in a cell, on a bridge or a pier too; nil when there is none.
---@return number? height
function Land.Dry(land, gx, gy)
    local code, height, _, decks = Land.Cell(land, gx, gy)
    return code >= 256 and code < Land.WATER * 256 and height or decks and decks[#decks] or nil
end

--- The heights of all the dry ground in a cell: the streets of a city, and what is under and over them.
---@return number[] heights
function Land.Floors(land, gx, gy)
    local code, height, _, decks = Land.Cell(land, gx, gy)
    local isDry = code >= 256 and code < Land.WATER * 256
    local heights = { isDry and (decks and decks.first or height) or nil }
    for _, deck in ipairs(decks or {}) do
        heights[#heights + 1] = deck
    end
    return heights
end

local function work(self)
    local job = queue[1]
    while job and job.cancelled do
        table.remove(queue, 1)
        job = queue[1]
    end
    if not job then
        self:SetScript("OnUpdate", nil)
        clusters = {} -- a tile is about 100 kB; it is quick to read again
        return
    end
    deadline = debugprofilestop() + Land.BUDGET_MS
    local ok, result = coroutine.resume(job.routine)
    if ok and coroutine.status(job.routine) ~= "dead" then
        return
    end
    table.remove(queue, 1)
    if not ok then
        Util.Debug("Reading the walking map failed: " .. tostring(result))
    end
    job.done(ok and result or nil)
end

--- Runs a job over the next frames. It calls Land.Pause() often, and what it returns goes to `done`:
--- nil when it failed.
---@param job fun(): any
---@param done fun(result: any)
---@return fun() cancel
function Land.Run(job, done)
    local entry = { done = done, routine = coroutine.create(job) }
    queue[#queue + 1] = entry
    worker = worker or CreateFrame("Frame")
    worker:SetScript("OnUpdate", work)
    return function()
        entry.cancelled = true
    end
end
