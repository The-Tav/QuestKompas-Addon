-- Plans a leveling route: which quests to do next and in which order to visit their stops.
-- Pure: works on plain tables, so the tests can check it without a game client.
--
-- The problem is an orienteering problem with pickup-and-delivery constraints: every quest has
-- stops that must be visited in order (pick up -> objectives -> turn in), a follow-up quest can
-- only be picked up after its parent is turned in, and we want the most XP for the least time.
-- Exact solutions are far too slow for an addon, so we use the standard heuristics:
--
--   1. Greedy insertion. Start with an empty route at the player. In each round, try every quest
--      that is not in the route yet, insert each of its stops where it adds the least time while
--      keeping the order rules, and add the quest with the best XP per added second. Stop when
--      the route is full or the best quest is much worse than the first one we took.
--   2. Local search. Move single stops (relocate) and reverse stretches (2-opt) while the route
--      gets shorter and the order rules still hold.
--   3. Other zones. The same again for a plan built around the best quest of each of the richest
--      zones elsewhere, since greedy steps never see that a long walk can pay.
--   4. Carry on. The last plan, brought up to date and filled up the same way, is kept unless the
--      fresh one is clearly worth more (Route.Worth).
--   5. Join. When everything else is settled, objectives of one quest that ended up in the same area
--      become one stop (Route.Join, ns.Together).
--
-- Time is estimated from distance (running speed) plus a fixed amount of work per stop.

local _, ns = ...
local Route = ns.NewModule("Route")

local Util = ns.Util

Route.RUN_SPEED = 7          -- yards per second on foot
Route.WORK_SECONDS = {       -- time spent at a stop, on top of getting there
    pickup = 5,
    turnin = 5,
    objective = 90,          -- something to do that is not killing or collecting
}
Route.SECONDS_PER_UNIT = 12  -- per creature or item still needed, when the log says "3/10"
Route.MAX_STOPS = 28        -- measured on real data: ~4 % more XP per minute than 14, ~16 ms to plan
Route.MIN_RATIO_SHARE = 0.15 -- stop adding quests worth less than this share of the best one
--- Fixed seconds per quest when comparing quests (reading, fights on the way, inventory). Without
--- it a turn-in you are standing next to costs ~0 s and makes every other quest look worthless.
Route.QUEST_OVERHEAD = 30
Route.MAX_IMPROVE_PASSES = 8
--- A new plan replaces the last one only when it is worth this much more than going on with it.
Route.SWITCH_GAIN = 1.10
Route.HORIZON = 1800 -- seconds
Route.MAX_ZONES = 3 -- other zones to try a whole plan for
Route.ERRAND_SLACK = 1.5
--- Farming replaces quests only when it makes the plan worth this much more: it is dull, and what
--- a place pays is less certain than a quest reward.
Route.FARM_GAIN = 1.2

---@class RouteStop
---@field kind string "pickup" | "objective" | "turnin"
---@field key string action key, the same as ns.Candidates uses
---@field point table { continent, wx, wy, uiMapId, x, y }
---@field options table[]? { point, work } places where the stop can be done; the planner picks
---                        the one that fits the route and sets point and work
---@field work number? seconds spent at the stop (defaults from WORK_SECONDS)
---@field gain number? XP earned at the stop itself, by the kills there (part of the quest's value)
---@field quest RouteQuest set by the planner
---@field index number position within its quest, set by the planner
---@field leg number yards from the previous stop, set by the planner
---@field parts RouteStop[]? the objectives it is made of, when there are several (Route.Join)

---@class RouteQuest
---@field questId number
---@field value number XP after weighting for difficulty
---@field stops RouteStop[] pick-up first, turn-in last; the objectives between them in any order
---@field after number? questId that must be turned in first (chain follow-up)
---@field farm boolean? one stop of farming (ns.Farming); `resize` fits it to the XP earned before it
---@field needXp number? XP the route must earn before the pick-up (quest of the next level)
---@field xp number? XP shown to the player (value is what the planner optimises)

--- Seconds on foot between two points.
function Route.Walk(a, b)
    if a.continent ~= b.continent then
        return math.huge
    end
    return Util.Distance(a.wx, a.wy, b.wx, b.wy) / Route.RUN_SPEED
end

local travelFunction -- set for the duration of Route.Plan; walking when nil

local function travel(a, b)
    return (travelFunction or Route.Walk)(a, b)
end

local function workOf(stop)
    return stop.work or Route.WORK_SECONDS[stop.kind] or 0
end

--- Seconds to walk the route from the start and do every stop.
---@return number
function Route.Cost(start, stops)
    local total, previous = 0, start
    for i = 1, #stops do
        local stop = stops[i]
        total = total + travel(previous, stop.point) + workOf(stop)
        previous = stop.point
    end
    return total
end

--- XP a stop earns along the route: the kills at an objective, the reward at the turn-in.
local function earned(stop)
    if stop.quest.partial then
        return 0 -- its value is a guess at what the quest will be worth later
    elseif stop.index == #stop.quest.stops then
        return stop.quest.xp or stop.quest.value
    end
    return stop.gain or 0
end

--- Follows a route stop by stop and knows which stop the rules allow next: a quest starts with
--- its first stop and ends with its last, objectives in between go in any order, a follow-up
--- waits for its parent's turn-in, and a quest of the next level waits for the XP to get there.
local function newProgress()
    return { count = {}, started = {}, turnedIn = {}, gained = 0 }
end

local function isObjective(stop)
    return stop.kind == "objective" and (stop.index < #stop.quest.stops or stop.quest.partial == true)
end

local function allowed(progress, stop)
    local quest = stop.quest
    local count = progress.count[quest] or 0
    if count == 0 then
        if stop.index ~= 1 and not (isObjective(stop) and quest.stops[1].kind == "objective") then
            return false
        end
        return (not quest.after or progress.turnedIn[quest.after] == true)
            and (not quest.needXp or progress.gained >= quest.needXp)
    end
    if isObjective(stop) then
        return true
    end
    return stop.index == count + 1
end

local function advance(progress, stop)
    local quest = stop.quest
    progress.count[quest] = (progress.count[quest] or 0) + 1
    if stop.index == #quest.stops and not quest.partial then
        progress.turnedIn[quest.questId] = true
    end
    progress.gained = progress.gained + earned(stop)
end

--- Fits the farming in a route to what the quests before it leave short, and takes it out when
--- they leave nothing.
local function resizeFarms(route)
    local gained, index = 0, 1
    while route[index] do
        local stop = route[index]
        if stop.quest.farm and not stop.quest.resize(gained) then
            table.remove(route, index)
        else
            gained, index = gained + earned(stop), index + 1
        end
    end
end

--- True when every stop comes at a point where the rules allow it.
---@return boolean valid, RouteStop? culprit the first stop that comes too early
function Route.IsValid(stops)
    local progress = newProgress()
    for i = 1, #stops do
        if not allowed(progress, stops[i]) then
            return false, stops[i]
        end
        advance(progress, stops[i])
    end
    return true
end

local tidySameSpot -- defined below, used by Route.Plan

local function copy(list)
    local out = {}
    for i = 1, #list do
        out[i] = list[i]
    end
    return out
end

--- The place in the route (and which of the stop's places) that adds the least time, looking
--- from position `earliest` on. Sets the stop to that place.
---@return number? position nil when the stop cannot be reached from anywhere
---@return number addedSeconds travel and work
local function placeCheapest(start, route, stop, earliest)
    local options = stop.options
    local bestPosition, bestCost, bestOption = nil, math.huge, nil
    for o = 1, options and #options or 1 do
        local option = options and options[o]
        local point = option and option.point or stop.point
        local work = option and option.work or workOf(stop)
        for position = earliest, #route + 1 do
            local previous = position > 1 and route[position - 1].point or start
            local nextStop = route[position]
            local cost = travel(previous, point) + work
            if nextStop and cost < math.huge then
                cost = cost + travel(point, nextStop.point) - travel(previous, nextStop.point)
            end
            if cost < bestCost then
                bestPosition, bestCost, bestOption = position, cost, option
            end
        end
    end
    if bestOption then
        stop.point, stop.work = bestOption.point, bestOption.work
    end
    return bestPosition, bestCost
end

--- Places a quest's stops from number `from` on, keeping pick-up, objectives, turn-in in order.
---@param route RouteStop[] changed in place
---@param earliest number first position the stops may take
---@return number? addedSeconds nil when a stop cannot be placed
local function placeStops(start, route, quest, from, earliest)
    local added, latest = 0, earliest - 1
    for index = from, #quest.stops do
        local stop = quest.stops[index]
        local free = isObjective(stop)
        local position, cost = placeCheapest(start, route, stop, free and earliest or latest + 1)
        if not position then
            return nil
        end
        table.insert(route, position, stop)
        latest = position <= latest and latest + 1 or position
        if not free then
            earliest = position + 1
        end
        added = added + cost
    end
    return added
end

--- Inserts all of a quest's stops at their cheapest legal places.
---@return table? newRoute, number addedSeconds
local function insertQuest(start, route, quest, turnInPosition)
    local earliest = 1
    if quest.after then
        local position = turnInPosition[quest.after]
        if not position then
            return nil, math.huge
        end
        earliest = position + 1
    end
    if quest.needXp and quest.needXp > 0 then
        local gained, position = 0, nil
        for p = 1, #route do
            gained = gained + earned(route[p])
            if gained >= quest.needXp then
                position = p
                break
            end
        end
        if not position then
            return nil, math.huge
        end
        earliest = math.max(earliest, position + 1)
    end
    local candidate = copy(route)
    local added = placeStops(start, candidate, quest, 1, earliest)
    if not added then
        return nil, math.huge
    end
    return candidate, added
end

local function turnInPositions(route)
    local positions = {}
    for position, stop in ipairs(route) do
        if stop.index == #stop.quest.stops and not stop.quest.partial then
            positions[stop.quest.questId] = position
        end
    end
    return positions
end

--- Step 1: greedy insertion, from an empty route or on top of one that is already there.
---@return RouteStop[] route, number? firstRatio XP per second of the best quest
local function build(start, quests, maxStops, yield, seed, firstRatio)
    local route, used = seed or {}, {}
    for _, stop in ipairs(route) do
        used[stop.quest] = true
    end
    while true do
        local bestQuest, bestRoute, bestRatio
        local positions = turnInPositions(route)
        for _, quest in ipairs(quests) do
            yield()
            if not used[quest] and #route + #quest.stops <= maxStops then
                local candidate, added = insertQuest(start, route, quest, positions)
                if candidate then
                    local ratio = quest.value / (added + Route.QUEST_OVERHEAD)
                    if not bestRatio or ratio > bestRatio
                        or (ratio == bestRatio and quest.questId < bestQuest.questId) then
                        bestQuest, bestRoute, bestRatio = quest, candidate, ratio
                    end
                end
            end
        end
        if not bestQuest then
            break
        end
        firstRatio = firstRatio or bestRatio
        if bestRatio < firstRatio * Route.MIN_RATIO_SHARE then
            break
        end
        used[bestQuest] = true
        route = bestRoute
    end
    return route, firstRatio
end

--- Moves a stop to the best of its places given the stops around it.
---@return boolean changed
local function chooseOption(start, route, position)
    local stop = route[position]
    local options = stop.options
    if not options or #options < 2 then
        return false
    end
    local previous = position > 1 and route[position - 1].point or start
    local nextStop = route[position + 1]
    local function costAt(point, work)
        return travel(previous, point) + work + (nextStop and travel(point, nextStop.point) or 0)
    end
    local best, bestCost = nil, costAt(stop.point, workOf(stop)) - 1e-6
    for i = 1, #options do
        local cost = costAt(options[i].point, options[i].work)
        if cost < bestCost then
            best, bestCost = options[i], cost
        end
    end
    if best then
        stop.point, stop.work = best.point, best.work
        return true
    end
    return false
end

--- Step 2: relocate single stops, reverse stretches and move objectives to another of their
--- places while it helps and stays legal. The travel time is checked first, since it rules out
--- nearly every move and is cheaper than the order rules.
local function improve(start, route, yield)
    local function pointAt(position)
        return position < 1 and start or route[position].point
    end
    for _ = 1, Route.MAX_IMPROVE_PASSES do
        local improved = false
        -- Relocate
        for from = 1, #route do
            yield()
            for to = 1, #route do
                if to ~= from then
                    local point = route[from].point
                    local before, after = pointAt(from - 1), route[from + 1]
                    -- Neighbours at the new place, in the route without the stop.
                    local left = pointAt(to < from and to - 1 or to)
                    local right = route[to < from and to or to + 1]
                    local removed = travel(before, point) + (after and travel(point, after.point) or 0)
                        + (right and travel(left, right.point) or 0)
                    local added = (after and travel(before, after.point) or 0) + travel(left, point)
                        + (right and travel(point, right.point) or 0)
                    if added < removed - 1e-6 then
                        local candidate = copy(route)
                        table.insert(candidate, to, table.remove(candidate, from))
                        if Route.IsValid(candidate) then
                            route, improved = candidate, true
                        end
                    end
                end
            end
        end
        -- 2-opt
        for i = 1, #route - 1 do
            yield()
            -- The legs inside the stretch, as they are and walked backwards, grow with j.
            local forward, backward = 0, 0
            for j = i + 1, #route do
                forward = forward + travel(route[j - 1].point, route[j].point)
                backward = backward + travel(route[j].point, route[j - 1].point)
                local left, right = pointAt(i - 1), route[j + 1]
                local old = travel(left, route[i].point) + forward
                    + (right and travel(route[j].point, right.point) or 0)
                local new = travel(left, route[j].point) + backward
                    + (right and travel(route[i].point, right.point) or 0)
                if new < old - 1e-6 then
                    local candidate = copy(route)
                    for k = i, j do
                        candidate[k] = route[i + j - k]
                    end
                    if Route.IsValid(candidate) then
                        route, improved = candidate, true
                        forward, backward = backward, forward
                    end
                end
            end
        end
        for position = 1, #route do
            improved = chooseOption(start, route, position) or improved
        end
        if not improved then
            break
        end
    end
    return route
end

local KIND_ORDER = { turnin = 1, pickup = 2, objective = 3, farm = 4 }
Route.SAME_SPOT_YARDS = 5

--- At one spot the order costs nothing, so make it the natural one: hand in first (that can
--- unlock the next quest), then pick up, then go to work. Within each run of stops at the same
--- spot, repeatedly take the allowed stop with the best kind, keeping the order rules.
function tidySameSpot(route)
    local progress = newProgress()
    local i = 1
    while i <= #route do
        local anchor = route[i].point
        local j = i
        while j < #route do
            local point = route[j + 1].point
            if point.continent ~= anchor.continent
                or Util.Distance(point.wx, point.wy, anchor.wx, anchor.wy) > Route.SAME_SPOT_YARDS then
                break
            end
            j = j + 1
        end
        local remaining = {}
        for k = i, j do
            remaining[#remaining + 1] = route[k]
        end
        for k = i, j do
            local bestIndex
            for r, stop in ipairs(remaining) do
                local better = not bestIndex or KIND_ORDER[stop.kind] < KIND_ORDER[remaining[bestIndex].kind]
                if better and allowed(progress, stop) then
                    bestIndex = r
                end
            end
            local stop = table.remove(remaining, bestIndex or 1)
            route[k] = stop
            advance(progress, stop)
        end
        i = j + 1
    end
end

--- What a route is worth: the XP along it, where XP earned later counts for less (half after
--- about 0.7 x Route.HORIZON). That makes a short and a long route comparable, and it fits what
--- is known: the far end of a plan will be planned again many times before the player gets there.
function Route.Worth(start, route)
    local horizon = Route.HORIZON
    local worth, seconds, previous, killed = 0, 0, start, {}
    for i = 1, #route do
        local stop = route[i]
        local quest, work = stop.quest, workOf(stop)
        seconds = seconds + travel(previous, stop.point)
        previous = stop.point
        -- Kills pay all the way through the work, a turn-in pays at the end.
        local kills = quest.farm and quest.value or stop.gain or 0
        if kills > 0 and work > 0 then
            worth = worth + kills * horizon / work
                * (math.exp(-seconds / horizon) - math.exp(-(seconds + work) / horizon))
        end
        seconds = seconds + work
        killed[quest] = (killed[quest] or 0) + kills
        if stop.index == #quest.stops then
            worth = worth + (quest.value - killed[quest]) * math.exp(-seconds / horizon)
        end
    end
    return worth
end

local function keyOf(stop)
    return stop.key or (stop.action and stop.action.key)
end

--- Sets an objective to the one of its places that is at `point`, when it still has it.
local function keepPlace(stop, point)
    for _, option in ipairs(stop.options or {}) do
        local place = option.point
        if place.continent == point.continent and place.wx == point.wx and place.wy == point.wy then
            stop.point, stop.work = place, option.work
        end
    end
end

--- The last plan carried on from here: its stops that are still to be done, in the same order.
--- Quests that got another step since then are left out, for the greedy step to put back.
---@param previous RouteStop[] the last plan's stops
---@return RouteStop[]? route nil when nothing of it is left
local function carryOn(quests, previous)
    previous = ns.Together.Split(previous)
    local position = {}
    for index, stop in ipairs(previous) do
        position[keyOf(stop)] = index
    end
    local route = {}
    for _, quest in ipairs(quests) do
        local all = true
        for _, stop in ipairs(quest.stops) do
            all = all and position[keyOf(stop)] ~= nil
        end
        if all then
            for _, stop in ipairs(quest.stops) do
                route[#route + 1] = stop
            end
        end
    end
    table.sort(route, function(a, b)
        return position[keyOf(a)] < position[keyOf(b)]
    end)
    -- What the rules no longer allow goes out, for example a follow-up whose parent was dropped.
    local valid, culprit = Route.IsValid(route)
    while not valid do
        for index = #route, 1, -1 do
            if route[index].quest == culprit.quest then
                table.remove(route, index)
            end
        end
        valid, culprit = Route.IsValid(route)
    end
    if #route == 0 then
        return nil
    end
    for _, stop in ipairs(route) do
        keepPlace(stop, previous[position[keyOf(stop)]].point)
    end
    return route
end

--- The most valuable quest of each of the richest zones the route does not start in. Greedy
--- insertion compares one quest at a time, so it never sees that a long walk pays when there are
--- many quests at the other end; a plan built around one of these does.
---@return RouteQuest[]
local function zoneLeaders(start, quests, route)
    local zones, list = {}, {}
    local first = route[1] and route[1].point.uiMapId
    for _, quest in ipairs(quests) do
        local map = quest.stops[1].point.uiMapId
        if map and map ~= start.uiMapId and map ~= first and not quest.after and not quest.needXp then
            local zone = zones[map]
            if not zone then
                zone = { value = 0, map = map }
                zones[map] = zone
                list[#list + 1] = zone
            end
            zone.value = zone.value + quest.value
            local leader = zone.leader
            if not leader or quest.value > leader.value
                or (quest.value == leader.value and quest.questId < leader.questId) then
                zone.leader = quest
            end
        end
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then
            return a.value > b.value
        end
        return a.map < b.map
    end)
    local leaders = {}
    for index = 1, math.min(Route.MAX_ZONES, #list) do
        leaders[index] = list[index].leader
    end
    return leaders
end

local function link(quest)
    for index, stop in ipairs(quest.stops) do
        stop.quest, stop.index = quest, index
    end
    return quest
end

--- Two ways to use a place to farm: go there first, or do the quests of the plan and then farm
--- what is missing to the next level. Either way the quests that opens are filled in after it.
---@return table draft the best one, or the plan without farming
local function withFarming(plain, farms, maxStops, draft)
    local best, limit = plain, plain.worth * Route.FARM_GAIN
    local function try(seed)
        local other = draft(seed)
        if other.worth > limit then
            best, limit = other, other.worth
        end
    end
    for _, farm in ipairs(farms) do
        farm.resize(0)
        try({ farm.stops[1] })
    end
    if #plain.route == 0 or #plain.route >= maxStops then
        return best
    end
    local gained, last = 0, nil
    for index, stop in ipairs(plain.route) do
        stop.point, stop.work = plain.places[index].point, plain.places[index].work
        gained, last = gained + earned(stop), stop.point
    end
    local nearest, nearestSeconds
    for _, farm in ipairs(farms) do
        local seconds = farm.resize(gained) and travel(last, farm.stops[1].point) + farm.stops[1].work
        if seconds and (not nearest or seconds < nearestSeconds) then
            nearest, nearestSeconds = farm, seconds
        end
    end
    if nearest then
        local seed = copy(plain.route)
        seed[#seed + 1] = nearest.stops[1]
        try(seed)
    end
    return best
end

---@param start table { continent, wx, wy }
---@param quests RouteQuest[]
---@param options table? { maxStops = n, travel = fun(a, b): seconds, flight?, yield = fun()?,
---                        previous = RouteStop[]? (the last plan's stops),
---                        farms = RouteQuest[]? (from ns.Farming), farmFreely = boolean? (else
---                        only when there is nothing else to do) }
---@return table plan { stops = RouteStop[], seconds = n, xp = n, earns = n, quests = n }
function Route.Plan(start, quests, options)
    local maxStops = options and options.maxStops or Route.MAX_STOPS
    local yield = options and options.yield or function() end
    travelFunction = options and options.travel
    local usable, farms = {}, {}
    for _, quest in ipairs(quests) do
        if #quest.stops > 0 and quest.value > 0 then
            usable[#usable + 1] = link(quest)
        end
    end
    for _, farm in ipairs(options and options.farms or {}) do
        if farm.resize(0) then
            farms[#farms + 1] = link(farm)
        end
    end
    -- The plans share their stops, so each remembers which places it chose for them.
    local function draft(seed, firstRatio)
        local route, ratio = build(start, usable, maxStops, yield, seed, firstRatio)
        route = improve(start, route, yield)
        resizeFarms(route)
        local places = {}
        for index, stop in ipairs(route) do
            places[index] = { point = stop.point, work = stop.work }
        end
        return { route = route, places = places, worth = Route.Worth(start, route), firstRatio = ratio }
    end

    local best = draft()
    local firstRatio = best.firstRatio
    for _, quest in ipairs(zoneLeaders(start, usable, best.route)) do
        local seed = insertQuest(start, {}, quest, {})
        local other = seed and draft(seed)
        if other and other.worth > best.worth then
            best = other
        end
    end
    local carriable = copy(usable)
    if #farms > 0 and (#best.route == 0 or options.farmFreely) then
        best = withFarming(best, farms, maxStops, draft)
        for _, farm in ipairs(farms) do
            carriable[#carriable + 1] = farm
        end
    end
    local seed = options and options.previous and carryOn(carriable, options.previous)
    if seed then
        -- Two plans can be almost equally good, and which one is ahead changes as the player
        -- walks. So the last plan goes on unless a fresh one is clearly better.
        local carried = draft(seed, firstRatio)
        if carried.worth * Route.SWITCH_GAIN >= best.worth then
            best = carried
        end
    end
    local route = best.route
    for index, stop in ipairs(route) do
        stop.point, stop.work = best.places[index].point, best.places[index].work
    end
    resizeFarms(route)
    tidySameSpot(route)
    local plan = Route.Summarize(start, route)
    travelFunction = nil
    return plan
end

--- Sets how each stop is reached from the one before: yards, and the ride when that is faster.
local function setLeg(previous, stop, seconds)
    local point = stop.point
    stop.leg = point.continent == previous.continent
        and Util.Distance(previous.wx, previous.wy, point.wx, point.wy) or 0
    local _, flight = seconds(previous, point)
    stop.flight = flight -- { from, to } when flying is faster, else nil
end

--- The same for stops that somebody else planned (ns.Group).
---@param start table
---@param stops table[] { point }
---@param seconds fun(a: table, b: table): number, table?
function Route.Legs(start, stops, seconds)
    local previous = start
    for _, stop in ipairs(stops) do
        setLeg(previous, stop, seconds)
        previous = stop.point
    end
end

--- Legs, flights, total time and XP of a finished list of stops. `xp` is what the quests pay;
--- `earns` is all the route brings in, kills included.
---@return table plan { stops, seconds, xp, earns, quests }
function Route.Summarize(start, route)
    local seconds = Route.Cost(start, route)
    local xp, earns, questSet, count = 0, 0, {}, 0
    local previous = start
    for _, stop in ipairs(route) do
        setLeg(previous, stop, travel)
        previous = stop.point
        earns = earns + (stop.quest.errand and 0 or earned(stop))
        if not questSet[stop.quest] and not stop.quest.errand then
            questSet[stop.quest] = true
            count = count + (stop.quest.farm and 0 or 1)
            xp = xp + (stop.quest.xp or stop.quest.value)
        end
    end
    return { stops = route, seconds = seconds, xp = xp, earns = earns, quests = count }
end

local function isWithin(start, point, yards)
    return point.continent == start.continent and Util.Distance(point.wx, point.wy, start.wx, start.wy) <= yards
end

--- How many stops the route makes within so many yards of the start before it leaves.
local function stopsHere(start, route, yards)
    local count = 0
    while route[count + 1] and isWithin(start, route[count + 1].point, yards) do
        count = count + 1
    end
    return count
end

--- Where in the route a visit adds the least time, and how many seconds that is.
---@param last number the last position to try
---@param late boolean? where it costs the same, come last: after what is handed in at the same spot
local function cheapestPosition(start, route, point, last, late)
    local bestPosition, bestDelta
    for position = 1, last do
        local previous = position > 1 and route[position - 1].point or start
        local nextStop = route[position]
        local delta = travel(previous, point) + Route.WORK_SECONDS.pickup
        if nextStop then
            delta = delta + travel(point, nextStop.point) - travel(previous, nextStop.point)
        end
        if not bestDelta or delta < bestDelta or late and delta < bestDelta + 0.01 then
            bestPosition, bestDelta = position, delta
        end
    end
    return bestPosition, bestDelta
end

--- What the route hands in or picks up near the start, but only when it comes back there, is done before
--- it leaves. That costs next to nothing, and the plan will have changed before it comes back.
---@param plan table from Route.Plan
---@param yards number
---@param room number how many more quests there is room for in the log
---@param options table? { travel = fun(a, b) }
---@return table plan
function Route.DoHere(start, plan, yards, room, options)
    travelFunction = options and options.travel
    local route = copy(plan.stops)
    --- @param last boolean? of places that cost the same take the last
    local function bringForward(isWanted, last)
        for index = 1, #route do
            local stop, here = route[index], stopsHere(start, route, yards)
            if index > here and isWithin(start, stop.point, yards) and isWanted(stop) then
                table.remove(route, index)
                table.insert(route, (cheapestPosition(start, route, stop.point, here + 1, last)), stop)
            end
        end
    end
    bringForward(function(stop)
        return stop.kind == "turnin" and stop.index == 1 -- all there is left to do for the quest
    end)
    bringForward(function(stop)
        if room <= 0 or stop.kind ~= "pickup" or stop.quest.after or stop.quest.needXp then
            return false
        end
        room = room - 1
        return true
    end, true)
    local result = Route.Summarize(start, route)
    travelFunction = nil
    return result
end

--- Adds errands that earn no XP on the route, such as learning a flight path, where the detour to
--- them is within their budget of seconds. Cheapest detours first; each is one extra stop.
---@param plan table from Route.Plan
---@param errands table[] { key, point, budget, action,
---                         near = number? (only before the route gets this many yards away) }
---@param options table? { travel = fun(a, b), yield = fun()?,
---                        keep = string? (key the player is heading for) }
---@return table plan
function Route.AddErrands(start, plan, errands, options)
    travelFunction = options and options.travel
    local route = copy(plan.stops)
    local pending = copy(errands)
    local keep = options and options.keep
    local yield = options and options.yield or function() end
    while #pending > 0 do
        local bestIndex, bestPosition, bestDelta
        for index, errand in ipairs(pending) do
            yield()
            -- One the player is already heading for stays first, and gets some slack, so a small
            -- change in the numbers does not turn them around.
            local heading = errand.key == keep
            local budget = heading and errand.budget * Route.ERRAND_SLACK or errand.budget
            local last = heading and 1 or 1 + (errand.near and stopsHere(start, route, errand.near) or #route)
            local position, delta = cheapestPosition(start, route, errand.point, last, errand.near ~= nil)
            if delta <= budget and (not bestDelta or delta < bestDelta) then
                bestIndex, bestPosition, bestDelta = index, position, delta
            end
        end
        if not bestIndex then
            break
        end
        local errand = table.remove(pending, bestIndex)
        local quest = { questId = errand.key, value = 0, xp = 0, errand = true, stops = {} }
        local stop = { kind = errand.action.kind, key = errand.key, point = errand.point, action = errand.action,
            work = Route.WORK_SECONDS.pickup, quest = quest, index = 1 }
        quest.stops[1] = stop
        table.insert(route, bestPosition, stop)
    end
    local result = Route.Summarize(start, route)
    travelFunction = nil
    return result
end

--- Makes one stop of the objectives of a quest that are done in the same area (see ns.Together). The
--- last thing to do with a plan: the rules for the order count the stops of a quest one by one.
---@param plan table from Route.Plan or Route.AddErrands
---@param options table? { travel = fun(a, b) }
---@return table plan
function Route.Join(start, plan, options)
    travelFunction = options and options.travel
    local route = ns.Together.Join(plan.stops)
    for _, stop in ipairs(route) do
        if stop.parts then
            local work, gain, previous = 0, 0, nil
            for _, part in ipairs(stop.parts) do
                -- The few steps from one to the next still take their time.
                work = work + workOf(part) + (previous and travel(previous.point, part.point) or 0)
                gain, previous = gain + (part.gain or 0), part
            end
            stop.work, stop.gain = work, gain
        end
    end
    local result = Route.Summarize(start, route)
    travelFunction = nil
    return result
end

Route.DENSITY_SAMPLE = 120 -- the check is quadratic; an even sample finds the same crowds
Route.CLUSTER_RADIUS = 60  -- yards

--- The separate places where a creature or item is found: crowded spots, most crowded first.
--- That is where you go to kill ten of something, not the nearest lone spawn.
---@param points table[]
---@param continent number only points on this continent count
---@param radius number? yards
---@return table[] clusters { point, count }
function Route.Clusters(points, continent, radius)
    radius = radius or Route.CLUSTER_RADIUS
    local onContinent = {}
    for i = 1, #points do
        if points[i].continent == continent then
            onContinent[#onContinent + 1] = points[i]
        end
    end
    if #onContinent > Route.DENSITY_SAMPLE then
        local sampled, step = {}, #onContinent / Route.DENSITY_SAMPLE
        for i = 0, Route.DENSITY_SAMPLE - 1 do
            sampled[#sampled + 1] = onContinent[math.floor(i * step) + 1]
        end
        onContinent = sampled
    end
    local ranked = {}
    for i, point in ipairs(onContinent) do
        local count = 0
        for _, other in ipairs(onContinent) do
            if Util.Distance(point.wx, point.wy, other.wx, other.wy) <= radius then
                count = count + 1
            end
        end
        ranked[i] = { point = point, count = count, order = i }
    end
    table.sort(ranked, function(a, b)
        if a.count ~= b.count then
            return a.count > b.count
        end
        return a.order < b.order
    end)
    local clusters = {}
    for _, candidate in ipairs(ranked) do
        local apart = true
        for _, cluster in ipairs(clusters) do
            if Util.Distance(candidate.point.wx, candidate.point.wy, cluster.point.wx, cluster.point.wy)
                <= 2 * radius then
                apart = false
                break
            end
        end
        if apart then
            clusters[#clusters + 1] = candidate
        end
    end
    return clusters
end

Route.MAX_OPTIONS = 4      -- places per objective the planner chooses between
Route.SPARSE_WORK = 0.6    -- how much thinner spawns slow the work down

--- The places worth considering for an objective: those with the least travel from the points
--- the quest is tied to (player, quest giver, turn-in) plus work. Work takes longer where the
--- spawns are thinner than in the best place.
---@param clusters table[] from Route.Clusters
---@param anchors table[] points
---@param work number seconds in the most crowded place
---@return table[] options { point, work }, best first
function Route.Options(clusters, anchors, work)
    local options = {}
    local densest = clusters[1] and clusters[1].count or 1
    for index, cluster in ipairs(clusters) do
        local nearest = math.huge
        for _, anchor in ipairs(anchors) do
            nearest = math.min(nearest, Route.Walk(anchor, cluster.point))
        end
        local slow = 1 + Route.SPARSE_WORK * (math.sqrt(densest / cluster.count) - 1)
        options[index] = { point = cluster.point, work = work * slow, order = index,
            cost = (nearest < math.huge and nearest or 0) + work * slow }
    end
    table.sort(options, function(a, b)
        if a.cost ~= b.cost then
            return a.cost < b.cost
        end
        return a.order < b.order
    end)
    for index = #options, Route.MAX_OPTIONS + 1, -1 do
        options[index] = nil
    end
    return options
end

Route.USUAL_UNITS = 8   -- what a quest usually asks for of a common creature or item
Route.UNIQUE_SPAWNS = 2 -- up to this many places: one particular creature or thing

--- Seconds of work for an objective, from the log's counts or else its text ("Boar slain: 3/10").
--- QuestieDB does not say how many a quest not yet taken asks for, so the number of places is the
--- clue: nobody asks for eight of a creature that lives in one spot.
---@param text string?
---@param have number? numFulfilled
---@param need number? numRequired
---@param spawns number? places where it is found
---@return number
function Route.ObjectiveWork(text, have, need, spawns)
    if not (have and need) then
        local textHave, textNeed = (text or ""):match("(%d+)%s*/%s*(%d+)")
        have, need = tonumber(textHave), tonumber(textNeed)
    end
    if have and need and need > have then
        return (need - have) * Route.SECONDS_PER_UNIT
    end
    if spawns and spawns > 0 then
        local units = spawns <= Route.UNIQUE_SPAWNS and 1 or math.min(Route.USUAL_UNITS, math.ceil(spawns / 2))
        return units * Route.SECONDS_PER_UNIT
    end
    return Route.WORK_SECONDS.objective
end
