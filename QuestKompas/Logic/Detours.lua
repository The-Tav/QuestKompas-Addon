-- How much longer the walk between two places is than the straight line. The planner weighs thousands of ways, and
-- on most of them the straight line is close enough. But where mountains stand between two zones it says three
-- minutes for a walk of twenty, and then the route sends the player off to somewhere that does not pay at all.
--
-- Shortest Path Forever knows the walks, when the player has it: one search tells how far it is from one place to
-- many others (its public API, see also Logic/WalkMaps.lua). The answers come some frames later, so the planner goes
-- by the straight line where nothing is known, and once a plan is made this asks for the ways that matter to it.
-- When one of them turns out longer the route is planned again, until there is nothing in it that is not known.
--
-- An answer holds for a place's surroundings too, the wider the further away the other end is. So a few answers tell
-- about a whole ridge, and what is known does not go when the player takes a few steps.
--
-- Without that addon the player's own steps tell: whoever has walked for minutes towards a place that is still as
-- far away has learned that the way there is long.

local _, ns = ...
local Detours = ns.NewModule("Detours")

local Util = ns.Util

Detours.OWNER = "QuestKompas route" -- a name of its own, so that these questions do not cancel the arrow's
Detours.MIN_YARDS = 150      -- a shorter walk is left to the arrow
Detours.USUAL = 1.05         -- no walk is quite straight; so much longer is no detour
Detours.PRECISION = 6        -- an answer holds as far around each end as a sixth of the way
Detours.SMALLEST = 64        -- yards; the smallest surroundings
Detours.LOOSER = 2           -- it serves for twice as far around too, and twice that, until there is a better one
Detours.NO_WAY = 3           -- times the straight line, where the other addon finds no way between two places
Detours.FAR = 3000           -- yards; further than that only the next stop of the route is asked for
Detours.MAX_TARGETS = 60     -- for one question
Detours.MAX_KNOWN = 60000
Detours.PATIENCE_SECONDS = 30 -- an answer that has not come by now is not coming
Detours.NEWS_YARDS = 60      -- so much off from what the plan reckoned with, and it is worth another look
Detours.NEWS_SHARE = 0.15
Detours.SLOW_SECONDS = 1800  -- the player's own steps count for so long; there may be another reason for them

local known, count = {}, 0 -- [continent][size][cells] = yards more than the straight line
local cutOff = {}          -- [continent][cell] = true: places without a way there, so nobody asks again
local slow = {}            -- [continent][cell] = { more, reach, till }: places that took longer than they looked
local queue = {}           -- { from = point, targets = point[], nextPlace = point?, isWhereToNow = boolean }
local pending              -- { at, cancel }: the question under way
local news = false         -- whether anything in this round was other than the plan reckoned with
local onNews

local OFFSET, ROW = 65536, 4096 -- world coordinates are below 65536 either way; a cell is a row and a column

local function cellOf(point, size)
    return math.floor((point.wx + OFFSET) / size) * ROW + math.floor((point.wy + OFFSET) / size)
end

local function isCutOff(point)
    local cells = cutOff[point.continent]
    return cells ~= nil and cells[cellOf(point, Detours.SMALLEST)] == true
end

---@param callback fun() called when walks that matter have turned out other than they looked
function Detours.OnNews(callback)
    onNews = callback
end

function Detours.Reset()
    if pending and pending.cancel then
        pending.cancel()
    end
    known, count, cutOff, slow, queue, pending, news = {}, 0, {}, {}, {}, nil, false
end

--- How large the surroundings are that an answer holds for.
local function sizeFor(straight)
    local size = Detours.SMALLEST
    while size * Detours.PRECISION < straight do
        size = size * 2
    end
    return size
end

--- Where the answers for two places are kept: a table, and the key in it for each direction.
local function cellsOf(a, b, size)
    local land = known[a.continent]
    if not land then
        land = {}
        known[a.continent] = land
    end
    local cells = land[size]
    if not cells then
        cells = {}
        land[size] = cells
    end
    local from, to = cellOf(a, size), cellOf(b, size)
    return cells, from * ROW * ROW + to, to * ROW * ROW + from
end

--- What the player's own steps have told about the way to a place. The nearer the other end is, the less.
local function slowness(place, straight)
    local cells = slow[place.continent]
    local found = cells and cells[cellOf(place, Detours.SMALLEST)]
    return found and GetTime() < found.till and found.more * math.min(1, straight / found.reach) or 0
end

--- The walk between two places on the same land, as far as it is known; else the straight line.
---@return number yards
function Detours.Yards(a, b)
    local straight = Util.Distance(a.wx, a.wy, b.wx, b.wy)
    if straight < Detours.MIN_YARDS or count == 0 and not next(slow) then
        return straight
    end
    local size = sizeFor(straight)
    for _ = 0, Detours.LOOSER do
        local cells, there, back = cellsOf(a, b, size)
        local more = cells[there] or cells[back]
        if more then
            return straight + more
        end
        size = size * 2
    end
    return straight + math.max(slowness(a, straight), slowness(b, straight))
end

--- Notes how the way to a place has gone, when the player gives it up before getting there.
---@param from table where they began
---@param to table where they were going
---@param player table where they are now
---@param walked number yards since then
function Detours.GaveUp(from, to, player, walked)
    if from.continent ~= to.continent or player.continent ~= to.continent then
        return
    end
    local straight = Util.Distance(from.wx, from.wy, to.wx, to.wy)
    local more = walked + Util.Distance(player.wx, player.wy, to.wx, to.wy) - straight * Detours.USUAL
    if straight < Detours.MIN_YARDS or more <= math.max(Detours.NEWS_YARDS, straight * Detours.NEWS_SHARE) then
        return
    end
    slow[to.continent] = slow[to.continent] or {}
    local cells, cell = slow[to.continent], cellOf(to, Detours.SMALLEST)
    if not cells[cell] or GetTime() >= cells[cell].till or cells[cell].more < more then
        cells[cell] = { more = more, reach = straight, till = GetTime() + Detours.SLOW_SECONDS }
        onNews()
    end
end

local function isKnown(a, b)
    local straight = Util.Distance(a.wx, a.wy, b.wx, b.wy)
    if a.continent ~= b.continent or straight < Detours.MIN_YARDS or isCutOff(a) or isCutOff(b) then
        return true
    end
    local cells, there = cellsOf(a, b, sizeFor(straight))
    return cells[there] ~= nil
end

--- Shortest Path Forever's API, when it is there and can answer this.
---@return table?
local function apiOf()
    local addon = ShortestPathForever
    local api = type(addon) == "table" and addon.API
    if type(api) == "table" and api.version == 2 and type(api.EstimateWalks) == "function" then
        return api
    end
end

--- Whether there is anyone to ask how far a walk is.
function Detours.CanAsk()
    return ns.Settings.Get("walkMaps") and apiOf() ~= nil
end

-- Why there is no answer, where that says nothing about the way.
local NO_ANSWER = { nodata = true, error = true }
-- Why a question is turned down that can be put again in a moment.
local NOT_YET = { combat = true, loading = true }

--- A place as the API names it. One place it cannot make out would turn the whole question down.
local function placeOf(point)
    local place = ns.WalkMaps.PlaceOf(point)
    if place and place.x >= 0 and place.x <= 1 and place.y >= 0 and place.y <= 1 then
        return place
    end
end

local function markCutOff(point)
    cutOff[point.continent] = cutOff[point.continent] or {}
    cutOff[point.continent][cellOf(point, Detours.SMALLEST)] = true
end

---@param yards number
---@param isNext boolean whether the route goes this way
local function remember(from, to, yards, isNext)
    local straight = Util.Distance(from.wx, from.wy, to.wx, to.wy)
    local before = Detours.Yards(from, to)
    local size = sizeFor(straight)
    for _ = 0, Detours.LOOSER do
        local cells, there = cellsOf(from, to, size)
        count = count + (cells[there] == nil and 1 or 0)
        cells[there], size = math.max(0, yards - straight * Detours.USUAL), size * 2
    end
    -- That a place the route does not go to is further away than it looked is one more reason not to.
    local off = isNext and math.abs(yards - before) or before - yards
    news = news or off > math.max(Detours.NEWS_YARDS, straight * Detours.NEWS_SHARE)
end

--- Puts the next question. Called now and then, and whenever an answer has come.
function Detours.Step()
    if pending and GetTime() - pending.at > Detours.PATIENCE_SECONDS then
        local cancel = pending.cancel
        pending = nil
        if cancel then
            pcall(cancel)
        end
    end
    if news and not pending and not queue[1] then
        news = false
        onNews()
        return
    end
    local api = not pending and queue[1] and apiOf()
    if not api or InCombatLockdown() or ns.WalkMaps.Busy() then
        return -- it answers nothing in combat, and the way the arrow shows comes first
    end
    local isLooking, isLater = ns.Ledges.Learn(queue[1].targets, Detours.Step)
    if isLooking or isLater then
        return -- in a city with a ground beneath it the answer depends on the floor
    end
    local question = table.remove(queue, 1)
    local request, targets, places, asked = { at = GetTime() }, {}, {}, {}
    for _, target in ipairs(question.targets) do
        -- One answer does for places close together.
        local _, key = cellsOf(question.from, target, Detours.SMALLEST)
        local place = not asked[key] and not isKnown(question.from, target) and placeOf(target)
        if place and #targets < Detours.MAX_TARGETS then
            asked[key] = true
            targets[#targets + 1], places[#places + 1] = target, place
        end
    end
    local from = #targets > 0 and placeOf(question.from)
    if not from then
        return Detours.Step()
    end
    pending = request
    -- Another addon's code: an error there must not stop the route.
    local ok, cancel, refusal = pcall(api.EstimateWalks, Detours.OWNER, from, places, function(costs, reason)
        if pending ~= request then
            return
        end
        pending = nil
        if type(costs) ~= "table" or NO_ANSWER[reason] then
            Detours.Step()
            return
        end
        local anyWay = false
        for index, target in ipairs(targets) do
            if type(costs[index]) == "number" then
                anyWay = true
                remember(question.from, target, costs[index], target == question.nextPlace)
            end
        end
        if not anyWay and #targets == 1 and not reason then
            -- One of the two has no way to the other, and nobody knows which. Whatever way there is will be a long one.
            local yards = Util.Distance(question.from.wx, question.from.wy, targets[1].wx, targets[1].wy)
            remember(question.from, targets[1], yards * Detours.NO_WAY, targets[1] == question.nextPlace)
        elseif not anyWay then
            markCutOff(question.from) -- no way to any of them, or a place off the map: it is this one that has none
        end
        for index, target in ipairs(anyWay and targets or {}) do
            if not costs[index] then
                markCutOff(target)
            end
        end
        if news and question.isWhereToNow then
            queue = {} -- the rest rests on this one, and the player is on the way already
        end
        Detours.Step()
    end)
    if ok and cancel then
        request.cancel = cancel
    elseif pending == request then
        pending = nil
        if ok and NOT_YET[refusal] then
            table.insert(queue, 1, question)
        end
    end
end

--- What a plan rests on: the ways from each of its stops, and from the player, to the next one and to the other
--- places there is something to do.
---@param player table
---@param stops RouteStop[]
---@param quests RouteQuest[] all there is to choose from
---@param yield fun()? called between one place and the next
function Detours.Look(player, stops, quests, yield)
    if not Detours.CanAsk() then
        return
    end
    if count > Detours.MAX_KNOWN then
        known, count = {}, 0
    end
    local places, questions = {}, {}
    for _, quest in ipairs(quests) do
        for _, stop in ipairs(quest.stops) do
            places[#places + 1] = stop.point
        end
    end
    local function ask(from, nextPlace)
        local targets, distance = {}, {}
        for _, place in ipairs(places) do
            if place.continent == from.continent and not distance[place] then
                distance[place] = Util.Distance(from.wx, from.wy, place.wx, place.wy)
                if distance[place] <= Detours.FAR and not isKnown(from, place) then
                    targets[#targets + 1] = place
                end
            end
        end
        table.sort(targets, function(a, b) return distance[a] < distance[b] end)
        if nextPlace and nextPlace.continent == from.continent and not isKnown(from, nextPlace) then
            table.insert(targets, 1, nextPlace)
        end
        if #targets > 0 then
            questions[#questions + 1] = { from = from, targets = targets, nextPlace = nextPlace,
                isWhereToNow = from == player }
        end
        if yield then
            yield()
        end
    end
    local from = player
    for _, stop in ipairs(stops) do
        local ride = stop.flight
        while ride and ride.from do
            local first = ns.Travel.FirstOf(ride)
            ask(from, first.from)
            from = first.to
            if first ~= ride then
                ride = { from = ride.from, to = ride.to, onward = ride.onward } -- after the flight to the dock
            else
                ride = ride.onward
            end
        end
        from = ride and ride.hearth or from
        ask(from, stop.point)
        from = stop.exit or stop.point
    end
    ask(from)
    queue, news = questions, false
    Detours.Step()
end
