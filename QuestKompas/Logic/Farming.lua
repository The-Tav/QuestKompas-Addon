-- Farming: places where killing creatures of your own level can pay better than walking on to
-- the next quest, for example to reach the level that opens a new round of quests.
--
-- A place is an area with many creatures you can fight. What it pays is the XP per kill (the
-- Classic rule times what your own kills turned out to give, rested XP included) over your own
-- measured time from one kill to the next, rests included. The route planner (ns.Route) decides
-- whether a stop there makes the whole plan worth more.

local _, ns = ...
local Farming = ns.NewModule("Farming")

local Util = ns.Util

Farming.SECONDS_PER_KILL = 25  -- from one kill to the next, rests included (learned, see ns.Learning)
Farming.MIN_KILLS = 20         -- kills to measure before farming may push quests aside
Farming.LEVELS_BELOW = 5       -- how far below the player a creature may be
Farming.LEVELS_ABOVE = 1
Farming.DANGER_LEVELS = 4      -- higher ones than that are counted as danger up to this much further
Farming.CELL = 50              -- yards; a place is 3 x 3 cells
Farming.MIN_CREATURES = 8
Farming.USUAL_CREATURES = 12   -- per place; more of them means shorter walks between kills
Farming.RESPAWN_SECONDS = 300  -- Classic's usual time. A place cannot pay faster than it refills.
Farming.MAX_DANGER = 0.1       -- share of elites and creatures too high for the player
Farming.MIN_RATE_SHARE = 0.5   -- drop places that pay less than this share of the best one
Farming.MAX_PLACES = 80        -- per continent
Farming.MAX_CHOICES = 2        -- places the route planner tries a whole plan for
Farming.MAX_SECONDS = 1800     -- longest stretch planned at one place
Farming.SCAN_BUDGET_MS = 2     -- per frame

local cache = { level = nil, places = nil }
local routine, scanFrame
local creatures -- { { id, level, elite }, ... }, read once

function Farming.InvalidateCache()
    cache.level, cache.places, creatures = nil, nil, nil
end

local function cellKey(column, row)
    return column * 100000 + row
end

--- Sorts the spawns of every creature near the player's level into cells per continent.
local function fillCells(level, yield)
    local continents = {}
    creatures = creatures or ns.Database.Creatures(yield)
    for _, creature in ipairs(creatures) do
        local diff = creature.level - level
        if diff >= -Farming.LEVELS_BELOW and diff <= Farming.LEVELS_ABOVE + Farming.DANGER_LEVELS then
            yield()
            local danger = creature.elite or diff > Farming.LEVELS_ABOVE
            local xp = danger and 0 or ns.Xp.ForKill(creature.level, level)
            for _, point in ipairs((danger or xp > 0) and ns.Locations.AllForNpc(creature.id) or {}) do
                local cells = continents[point.continent]
                if not cells then
                    cells = {}
                    continents[point.continent] = cells
                end
                local column, row = math.floor(point.wx / Farming.CELL), math.floor(point.wy / Farming.CELL)
                local key = cellKey(column, row)
                local cell = cells[key]
                if not cell then
                    cell = { column = column, row = row, count = 0, xp = 0, danger = 0, points = {} }
                    cells[key] = cell
                end
                if danger then
                    cell.danger = cell.danger + 1
                else
                    cell.count, cell.xp = cell.count + 1, cell.xp + xp
                    cell.points[#cell.points + 1] = point
                end
            end
        end
    end
    return continents
end

--- Seconds from one kill to the next where `count` creatures live, for this player.
---@return number
function Farming.SecondsPerKill(count)
    local sparse = 1 + ns.Route.SPARSE_WORK / 2 * (math.sqrt(Farming.USUAL_CREATURES / count) - 1)
    return math.max(Farming.SECONDS_PER_KILL * math.max(0.8, sparse), Farming.RESPAWN_SECONDS / count)
end

--- The place around a cell: its 3 x 3 cells taken together.
---@return table? { key, count, xp (per kill), rate, point, names }
local function placeAt(cells, cell)
    local count, xp, danger, sumX, sumY, points = 0, 0, 0, 0, 0, {}
    for column = cell.column - 1, cell.column + 1 do
        for row = cell.row - 1, cell.row + 1 do
            local near = cells[cellKey(column, row)]
            if near then
                count, xp, danger = count + near.count, xp + near.xp, danger + near.danger
                for _, point in ipairs(near.points) do
                    points[#points + 1] = point
                    sumX, sumY = sumX + point.wx, sumY + point.wy
                end
            end
        end
    end
    if count < Farming.MIN_CREATURES or danger > Farming.MAX_DANGER * count then
        return nil
    end
    -- A creature near the middle is somewhere you can stand; the exact middle may be in a wall.
    local middleX, middleY, best, bestDistance = sumX / count, sumY / count, nil, nil
    local byName, names = {}, {}
    for _, point in ipairs(points) do
        local distance = Util.Distance(point.wx, point.wy, middleX, middleY)
        if not bestDistance or distance < bestDistance then
            best, bestDistance = point, distance
        end
        if point.label then
            if not byName[point.label] then
                names[#names + 1] = point.label
            end
            byName[point.label] = (byName[point.label] or 0) + 1
        end
    end
    table.sort(names, function(a, b)
        if byName[a] ~= byName[b] then
            return byName[a] > byName[b]
        end
        return a < b
    end)
    return { key = "farm:" .. best.continent .. ":" .. cell.column .. ":" .. cell.row, count = count,
        xp = xp / count, rate = xp / count / Farming.SecondsPerKill(count), point = best, names = names }
end

--- The best places to farm at a level on each continent, best first.
---@return table<number, table[]> places
local function findPlaces(level, yield)
    local places = {}
    for continent, cells in pairs(fillCells(level, yield)) do
        local list = {}
        for _, cell in pairs(cells) do
            yield()
            if cell.count > 0 then
                list[#list + 1] = placeAt(cells, cell)
            end
        end
        table.sort(list, function(a, b)
            if a.rate ~= b.rate then
                return a.rate > b.rate
            end
            return a.key < b.key
        end)
        -- Neighbouring cells describe the same crowd: keep the best of them.
        local kept = {}
        for _, place in ipairs(list) do
            yield()
            local apart = #kept < Farming.MAX_PLACES and place.rate >= list[1].rate * Farming.MIN_RATE_SHARE
            for _, other in ipairs(kept) do
                apart = apart and Util.Distance(place.point.wx, place.point.wy, other.point.wx, other.point.wy)
                    > 2 * Farming.CELL
            end
            if apart then
                kept[#kept + 1] = place
            end
        end
        places[continent] = kept
    end
    return places
end

--- Finds the places for a level in the background, a little each frame: it reads thousands of
--- creatures. Until it is done, the places of the last level are used.
---@param level number
---@param onReady fun()
function Farming.Prepare(level, onReady)
    if cache.level == level or routine then
        return
    end
    local deadline
    routine = coroutine.create(function()
        return findPlaces(level, function()
            if debugprofilestop() > deadline then
                coroutine.yield()
            end
        end)
    end)
    scanFrame = scanFrame or CreateFrame("Frame")
    scanFrame:SetScript("OnUpdate", function(self)
        deadline = debugprofilestop() + Farming.SCAN_BUDGET_MS
        local ok, result = coroutine.resume(routine)
        if ok and coroutine.status(routine) ~= "dead" then
            return
        end
        routine = nil
        self:SetScript("OnUpdate", nil)
        cache.level, cache.places = level, ok and result or {}
        if ok and next(cache.places) then
            onReady()
        elseif not ok then
            Util.Debug("Farming scan failed: " .. tostring(result))
        end
    end)
end

---@param continent number
---@return table[] places best first, empty while they are being looked for
function Farming.Places(continent)
    return cache.places and cache.places[continent] or {}
end

--- Seconds it takes to earn an amount of XP at a place. Rested XP makes the first part faster.
---@param place table from Farming.Places
---@param xp number
---@param rested table? { xp = what is left of the rested XP, factor = 2 }
local function secondsFor(place, xp, rested)
    local perSecond = place.xp * ns.Xp.KILL_FACTOR / Farming.SecondsPerKill(place.count)
    local pool = rested and math.min(xp, rested.xp) or 0
    return pool / (perSecond * (rested and rested.factor or 1)) + (xp - pool) / perSecond
end

--- Farming stops for the route planner: the places that get the player to the next level first,
--- walking included, plus the one in the last plan. The planner calls `resize` with the XP the
--- route earns before the stop, so farming only makes up what the quests leave short.
---@param player table { continent, wx, wy }
---@param options table { level, needXp, rested?, travel = fun(a, b), isExcluded = fun(key): boolean,
---                       keep = table<string, boolean>? (keys in the last plan) }
---@return RouteQuest[] stops
function Farming.Quests(player, options)
    local ranked = {}
    for order, place in ipairs(Farming.Places(player.continent)) do
        if not options.isExcluded(place.key) then
            local seconds = options.travel(player, place.point) + secondsFor(place, options.needXp, options.rested)
            if seconds < math.huge then
                ranked[#ranked + 1] = { place = place, seconds = seconds, order = order }
            end
        end
    end
    table.sort(ranked, function(a, b)
        if a.seconds ~= b.seconds then
            return a.seconds < b.seconds
        end
        return a.order < b.order
    end)
    local quests = {}
    for index, entry in ipairs(ranked) do
        local place = entry.place
        if index <= Farming.MAX_CHOICES or (options.keep and options.keep[place.key]) then
            local action = { key = place.key, kind = "farm", questId = place.key, names = place.names,
                title = table.concat(place.names, ", ", 1, math.min(2, #place.names)) }
            local stop = { kind = "farm", point = place.point, action = action }
            local quest = { questId = place.key, farm = true, stops = { stop } }
            function quest.resize(earned)
                local missing = math.max(0, options.needXp - earned)
                local seconds = secondsFor(place, missing, options.rested)
                local share = math.min(1, Farming.MAX_SECONDS / math.max(seconds, 1))
                quest.xp = missing * share
                quest.value, action.xp, stop.work = quest.xp, quest.xp, seconds * share
                action.toLevel = share == 1 and options.level + 1 or nil
                return missing > 0
            end
            quests[#quests + 1] = quest
        end
    end
    return quests
end

--- Enough kills measured to say that farming beats a quest?
---@return boolean
function Farming.IsMeasured()
    local stats = ns.Learning.Stats()
    return stats ~= nil and (stats.paceSamples or 0) >= Farming.MIN_KILLS
end
