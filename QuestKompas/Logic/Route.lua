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
--   3. Other zones. The same again for a plan built around a good quest of each of the richest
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
    visit = 45,              -- a place to find, or something to set off there
    talk = 20,               -- somebody to listen to
    objective = 90,          -- anything else to do that is not killing or collecting
}
Route.SECONDS_PER_UNIT = 12  -- per creature or item still needed, when the log says "3/10"
Route.MAX_STOPS = 28        -- measured on real data: ~4 % more XP per minute than 14, ~16 ms to plan
--- What the player's time is worth, as a share of the best pace any plan has: a quest that pays less for the
--- time it takes is left for later, also when it is in the log already. Not the whole pace, for the best plan
--- has the best quests in it and what comes after will be slower.
Route.PACE_SHARE = 0.5
Route.KEEP_SHARE = 0.8 -- a quest already in the plan stays until it pays this much less than that
--- Fixed seconds per quest when comparing quests (reading, fights on the way, inventory). Without
--- it a turn-in you are standing next to costs ~0 s and makes every other quest look worthless.
Route.QUEST_OVERHEAD = 30
Route.MAX_IMPROVE_PASSES = 8
Route.RETRY_FACTOR = 2 -- how much better a quest may have become since the route got its last one
--- A new plan replaces the last one only when it is worth this much more than going on with it.
Route.SWITCH_GAIN = 1.10
--- ... and what the player is on their way to, or in the middle of, stays first unless another order is worth so
--- much more. Two orders can be almost equally good, and turning round for a few seconds is no gain.
Route.TURN_GAIN = 1.03
--- For every second of its longest way a plan has to be this much better than one that has it all right here.
Route.FAR_DOUBT = 1 / 2400
Route.HORIZON = 1800 -- seconds
Route.LOOK_AHEAD = 4 -- so many of the quests that one leads to are weighed together with it
Route.MAX_ZONES = 3 -- other zones to try a whole plan for
Route.SHARED_WAY = 0.5 -- of the ways between a quest's stops, when there are others to do along them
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
---@field prey table<number, boolean>? [npcId] = true: what is killed there
---@field kills number? how many of them it takes
---@field twins table<RouteStop, number>? stops of other quests that want some of the same creatures, and the share
---                      of the kills here that counts for them; set by the planner
---@field exit table? point: where the player is when the stop is done, when that is not where it began (an escort)
---@field escort RouteStop? the objective that is done as soon as the quest is taken; Route.Join makes it a stop of
---                      its own
---@field quest RouteQuest set by the planner
---@field index number position within its quest, set by the planner
---@field leg number yards from the previous stop, set by the planner
---@field parts RouteStop[]? the objectives it is made of, when there are several (Route.Join)

---@class RouteQuest
---@field questId number
---@field value number XP after weighting for difficulty
---@field weapon number? the part of the value that is for a better weapon (ns.Weapons). The player uses one, so of
---                      several in a route only the best counts
---@field stops RouteStop[] pick-up first, turn-in last; the objectives between them in any order
---@field after number? questId that must be turned in first (chain follow-up)
---@field farm boolean? one stop of farming (ns.Farming); `resize` fits it to the XP earned before it
---@field needXp number? XP the route must earn before the pick-up (quest of the next level)
---@field xp number? XP shown to the player (value is what the planner optimises)
---@field from table? point: where the player comes ashore for it, when it is on another continent
---@field underway number? which of its stops the player is in the middle of and cannot leave (an escort)
---@field now RouteStop[]? those of its stops that come before anything else, whatever they pay (ns.Style)

--- Seconds on foot between two points.
function Route.Walk(a, b)
    if a.continent ~= b.continent then
        return math.huge
    end
    return Util.Distance(a.wx, a.wy, b.wx, b.wy) / Route.RUN_SPEED
end

local travelFunction -- set while a route is worked on; walking when nil
local known = {} -- [a][b] = seconds, for planning asks for the same ones over and over

--- Sets how the player gets around, for the functions below.
---@param options table? { travel = fun(a, b): seconds, how?  (walking when nil),
---                        known = table? (times from earlier calls that still hold; it gets the new ones) }
local function travelBy(options)
    travelFunction, known = options and options.travel, options and options.known or {}
end

--- Back to nothing. The start is where the player was, and no other plan will ask for the way from there.
local function travelDone(start)
    known[start] = nil
    travelBy(nil)
end

--- What is known of the way from a point; lookUp() finds what is missing.
local function knownFrom(a)
    local row = known[a]
    if not row then
        row = {}
        known[a] = row
    end
    return row
end

local function lookUp(row, a, b)
    local seconds = (travelFunction or Route.Walk)(a, b)
    row[b] = seconds
    return seconds
end

local function travel(a, b)
    local row = knownFrom(a)
    return row[b] or lookUp(row, a, b)
end

--- Where the player is after a stop.
local function endOf(stop)
    return stop.exit or stop.point
end

local function workOf(stop)
    return stop.work or Route.WORK_SECONDS[stop.kind] or 0
end

-- Kills that count for several quests. More than a third of the quests that want something killed want it from
-- creatures that another quest of about the same level wants too. Whoever has both does them in one go.

local anyTwins = false -- whether any of the quests that a route is planned with share creatures
local manyWeapons = false -- whether more than one of them gives a better weapon

--- Notes on each stop which stops of other quests its kills help along.
---@param quests RouteQuest[]
local function findTwins(quests)
    anyTwins = false
    local hunted = {} -- [npcId] = the stops that want it
    for _, quest in ipairs(quests) do
        quest.hasTwins = nil
        for _, stop in ipairs(quest.stops) do
            stop.twins = nil
            for npcId in pairs(stop.kills and stop.prey or {}) do
                hunted[npcId] = hunted[npcId] or {}
                table.insert(hunted[npcId], stop)
            end
        end
    end
    local shared = {} -- [stop] = { [other stop] = how many kinds of creatures they have in common }
    for _, stops in pairs(hunted) do
        for _, stop in ipairs(#stops > 1 and stops or {}) do
            shared[stop] = shared[stop] or {}
            for _, other in ipairs(stops) do
                if other.quest ~= stop.quest then
                    shared[stop][other] = (shared[stop][other] or 0) + 1
                end
            end
        end
    end
    for stop, others in pairs(shared) do
        local kinds = 0
        for _ in pairs(stop.prey) do
            kinds = kinds + 1
        end
        for other, count in pairs(others) do
            stop.twins = stop.twins or {}
            stop.twins[other] = count / kinds
            stop.quest.hasTwins, anyTwins = true, true
        end
    end
end

local function mustBeTaken(quest)
    return quest.stops[1].kind == "pickup"
end

--- How much of each stop is done already when the player gets there, by kills for other quests in the log.
---@param route RouteStop[]
---@return table<RouteStop, number>? done [stop] = more than 0, up to 1; nil when there is nothing
local function doneBefore(route)
    if not anyTwins then
        return nil
    end
    local taken, visited, done = {}, {}, nil
    for index = 1, #route do
        local stop = route[index]
        local quest = stop.quest
        if stop.kind == "pickup" then
            taken[quest] = true
        elseif stop.twins then
            visited[stop] = true
            local kills = stop.kills * (1 - (done and done[stop] or 0))
            for other, share in pairs(stop.twins) do
                if not visited[other] and (taken[other.quest] or not mustBeTaken(other.quest)) then
                    done = done or {}
                    done[other] = math.min(1, (done[other] or 0) + kills * share / other.kills)
                end
            end
        end
    end
    return done
end

--- What the quests of a route count for better weapons that the player will not use, for having a better one.
---@return number xp
local function spareWeapons(route)
    local all, best = 0, 0
    for index = 1, manyWeapons and #route or 0 do
        local stop = route[index]
        local weapon = stop.index == 1 and stop.quest.weapon
        if weapon then
            all, best = all + weapon, math.max(best, weapon)
        end
    end
    return all - best
end

--- What kills that count twice save a route.
---@return number seconds, number xp what the kills are counted for once too often in the quests' values
local function savedBy(route)
    local done = doneBefore(route)
    if not done then
        return 0, 0
    end
    local seconds, xp = 0, 0
    for index = 1, #route do
        local stop = route[index]
        local share = done[stop]
        if share then
            seconds, xp = seconds + share * workOf(stop), xp + share * (stop.gain or 0)
        end
    end
    return seconds, xp
end

--- What the quests of a route are worth less together than one by one.
---@return number xp
local function countedTwice(route)
    local _, xp = savedBy(route)
    return xp + spareWeapons(route)
end

--- Seconds to walk the route from the start and do every stop.
---@return number
function Route.Cost(start, stops)
    local total, previous = 0, start
    for i = 1, #stops do
        local stop = stops[i]
        total = total + travel(previous, stop.point) + workOf(stop)
        previous = endOf(stop)
    end
    return total - (savedBy(stops))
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
--- waits for its parent's turn-in, a quest of the next level waits for the XP to get there, and none is
--- picked up while the log is full.
local logRoom = math.huge -- how many quests there is room for in the log, set while a route is planned

local function newProgress()
    return { count = {}, turnedIn = {}, gained = 0, held = 0 }
end

--- How a stop changes the number of quests in the log.
local function takes(stop)
    return stop.kind == "pickup" and 1 or stop.kind == "turnin" and -1 or 0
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
            and (stop.kind ~= "pickup" or progress.held < logRoom)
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
    progress.held = progress.held + takes(stop)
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

local function appendAll(list, more)
    for i = 1, #more do
        list[#list + 1] = more[i]
    end
    return list
end

local function copy(list)
    return appendAll({}, list)
end

--- The place in the route (and which of the stop's places) that adds the least time, looking
--- from position `earliest` on. Sets the stop to that place.
---@return number? position nil when the stop cannot be reached from anywhere
---@param latest number? the last position to look at
---@return number addedSeconds travel and work
local function placeCheapest(start, route, stop, earliest, latest)
    -- Nearly all of the time a plan takes goes here, so it looks the travel times up itself.
    local options = stop.options
    local bestPosition, bestCost, bestOption = nil, math.huge, nil
    for o = 1, options and #options or 1 do
        local option = options and options[o]
        local point = option and option.point or stop.point
        local work = option and option.work or workOf(stop)
        local onward = knownFrom(stop.exit or point)
        local previous = earliest > 1 and endOf(route[earliest - 1]) or start
        for position = earliest, latest or #route + 1 do
            local before = knownFrom(previous)
            local cost = (before[point] or lookUp(before, previous, point)) + work
            local nextStop = route[position]
            if nextStop then
                local nextPoint = nextStop.point
                if cost < math.huge then
                    cost = cost + (onward[nextPoint] or lookUp(onward, stop.exit or point, nextPoint))
                        - (before[nextPoint] or lookUp(before, previous, nextPoint))
                end
                previous = nextStop.exit or nextPoint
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
---@param before number? the last position for the first of them
---@return number? addedSeconds nil when a stop cannot be placed
local function placeStops(start, route, quest, from, earliest, before)
    local added, latest = 0, earliest - 1
    for index = from, #quest.stops do
        local stop = quest.stops[index]
        local free = isObjective(stop)
        local position, cost = placeCheapest(start, route, stop, free and earliest or latest + 1,
            index == from and before or nil)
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

--- The first position from where on the log always has room for one more quest.
---@return number? position nil when it is full at the end
local function firstWithRoom(route)
    local held, position = 0, 1
    if held >= logRoom then
        position = nil
    end
    for index, stop in ipairs(route) do
        held = held + takes(stop)
        if held >= logRoom then
            position = nil
        else
            position = position or index + 1
        end
    end
    return position
end

--- The position of the first stop that a quest could be done together with.
local function firstTwin(route, quest)
    for position, stop in ipairs(route) do
        for other in pairs(stop.twins or {}) do
            if other.quest == quest then
                return position
            end
        end
    end
end

--- Inserts all of a quest's stops at their cheapest legal places.
---@return table? newRoute, number addedSeconds, number sharedXp what its kills or its weapon count for in vain
local function insertQuest(start, route, quest, turnInPosition)
    local earliest = 1
    if quest.after then
        local position = turnInPosition[quest.after]
        if not position then
            return nil, math.huge, 0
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
            return nil, math.huge, 0
        end
        earliest = math.max(earliest, position + 1)
    end
    if logRoom < Route.MAX_STOPS / 2 and quest.stops[1].kind == "pickup" then
        local position = firstWithRoom(route)
        if not position then
            return nil, math.huge, 0
        end
        earliest = math.max(earliest, position)
    end
    local candidate = copy(route)
    local added = placeStops(start, candidate, quest, 1, earliest)
    if not added then
        return nil, math.huge, 0
    end
    local spare = quest.weapon and spareWeapons(candidate) - spareWeapons(route) or 0
    if not quest.hasTwins then
        return candidate, added, spare
    end
    local seconds, xp = savedBy(route)
    local saved, shared = savedBy(candidate)
    added, shared = added + seconds - saved, shared - xp + spare
    -- It may pay to fetch the quest before the work it has in common with another begins.
    local twin = mustBeTaken(quest) and firstTwin(route, quest)
    if twin and twin >= earliest then
        local other = copy(route)
        local more = placeStops(start, other, quest, 1, earliest, twin)
        local otherSaved, otherShared = savedBy(other)
        more = more and more + seconds - otherSaved
        if more and more < added then
            return other, more, otherShared - xp + spare
        end
    end
    return candidate, added, shared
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

--- XP per second for adding a quest: by itself, or together with what it leads to when that is better, the most
--- valuable first. A quest that pays nothing but opens good ones is found that way.
---@param followUps table<number, RouteQuest[]> [questId] = the quests that wait for it
local function rate(start, quest, candidate, added, shared, maxStops, followUps)
    local value, seconds = quest.value - shared, added + Route.QUEST_OVERHEAD
    local best, open = value / seconds, followUps[quest.questId]
    if not open then
        return best
    end
    open = copy(open)
    for _ = 1, Route.LOOK_AHEAD do
        local first
        for index, other in ipairs(open) do
            if not first or other.value > open[first].value then
                first = index
            end
        end
        local child = first and table.remove(open, first)
        if not child then
            break
        end
        if #candidate + #child.stops <= maxStops then
            local route, more, sharedMore = insertQuest(start, candidate, child, turnInPositions(candidate))
            if route then
                candidate = route
                value, seconds = value + child.value - sharedMore, seconds + more + Route.QUEST_OVERHEAD
                best = math.max(best, value / seconds)
                appendAll(open, followUps[child.questId] or {})
            end
        end
    end
    return best
end

local function byParent(quests)
    local followUps = {}
    for _, quest in ipairs(quests) do
        if quest.after then
            followUps[quest.after] = followUps[quest.after] or {}
            table.insert(followUps[quest.after], quest)
        end
    end
    return followUps
end

--- XP per second of a whole route, with the time that quests take besides their stops. One that is over
--- before the horizon does not count as faster than its XP is over that long: what comes next is not known. A better
--- weapon does not count: it is worth its time once, and other quests are not measured against it.
local function paceOf(start, route)
    local value, seconds, counted = 0, Route.Cost(start, route), {}
    for _, stop in ipairs(route) do
        if not counted[stop.quest] then
            counted[stop.quest] = true
            value = value + stop.quest.value - (stop.quest.weapon or 0)
            seconds = seconds + Route.QUEST_OVERHEAD
        end
    end
    local _, shared = savedBy(route)
    return (value - shared) / math.max(seconds, Route.HORIZON)
end

--- Step 1: greedy insertion, from an empty route or on top of one that is already there.
---@param least number? XP per second a quest has to pay; a share of the route's own pace when not given
---@return RouteStop[]
local function build(start, quests, maxStops, yield, seed, least)
    local route, used, followUps = seed or {}, {}, byParent(quests)
    for _, stop in ipairs(route) do
        used[stop.quest] = true
    end
    local tried, favourite = {}, nil -- [quest] = its ratio when it was last tried, and the best of them
    while true do
        local bestQuest, bestRoute, bestRatio
        local positions, room = turnInPositions(route), maxStops - #route
        local function try(quest)
            yield()
            local candidate, added, shared = insertQuest(start, route, quest, positions)
            if candidate then
                local ratio = rate(start, quest, candidate, added, shared, maxStops, followUps)
                tried[quest] = ratio
                if not bestRatio or ratio > bestRatio
                    or (ratio == bestRatio and quest.questId < bestQuest.questId) then
                    bestQuest, bestRoute, bestRatio = quest, candidate, ratio
                end
            end
        end
        if favourite and #favourite.stops <= room then
            try(favourite)
        end
        for _, quest in ipairs(quests) do
            -- One that paid far less than the best does now has not become the best in the meantime.
            if not used[quest] and quest ~= favourite and #quest.stops <= room
                and not (bestRatio and tried[quest] and tried[quest] * Route.RETRY_FACTOR < bestRatio) then
                try(quest)
            end
        end
        if not bestQuest then
            break
        end
        if bestRatio < (least or paceOf(start, route) * Route.PACE_SHARE) then
            break
        end
        used[bestQuest] = true
        route = bestRoute
        favourite = nil
        for _, quest in ipairs(quests) do
            local ratio = not used[quest] and tried[quest]
            if ratio and (not favourite or ratio > tried[favourite]) then
                favourite = quest
            end
        end
    end
    return route
end

--- Moves a stop to the best of its places given the stops around it.
---@return boolean changed
local function chooseOption(start, route, position)
    local stop = route[position]
    local options = stop.options
    if not options or #options < 2 then
        return false
    end
    local previous = position > 1 and endOf(route[position - 1]) or start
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
    --- Where the player leaves from for the stop after this one.
    local function leave(position)
        return position < 1 and start or endOf(route[position])
    end
    --- Whether a change that saves so many seconds on the way is allowed, and still saves some when kills that
    --- count twice no longer do.
    local function isBetter(candidate, seconds)
        return Route.IsValid(candidate)
            and (not anyTwins or seconds + savedBy(candidate) - savedBy(route) > 1e-6)
    end
    for _ = 1, Route.MAX_IMPROVE_PASSES do
        local improved = false
        -- Relocate
        for from = 1, #route do
            yield()
            local point, last = route[from].point, endOf(route[from])
            local before, after = leave(from - 1), route[from + 1]
            local onward = knownFrom(last)
            local saved = travel(before, point)
                + (after and travel(last, after.point) - travel(before, after.point) or 0)
            for to = 1, #route do
                if to ~= from then
                    -- Neighbours at the new place, in the route without the stop.
                    local left = leave(to < from and to - 1 or to)
                    local right = route[to < from and to or to + 1]
                    local there = knownFrom(left)
                    local added = there[point] or lookUp(there, left, point)
                    if right and added < math.huge then
                        right = right.point
                        added = added + (onward[right] or lookUp(onward, last, right))
                            - (there[right] or lookUp(there, left, right))
                    end
                    if added < saved - 1e-6 then
                        local candidate = copy(route)
                        table.insert(candidate, to, table.remove(candidate, from))
                        if isBetter(candidate, saved - added) then
                            route, improved = candidate, true
                            break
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
                forward = forward + travel(endOf(route[j - 1]), route[j].point)
                backward = backward + travel(endOf(route[j]), route[j - 1].point)
                local left, right = leave(i - 1), route[j + 1]
                local old = travel(left, route[i].point) + forward
                    + (right and travel(endOf(route[j]), right.point) or 0)
                local new = travel(left, route[j].point) + backward
                    + (right and travel(endOf(route[i]), right.point) or 0)
                if new < old - 1e-6 then
                    local candidate = copy(route)
                    for k = i, j do
                        candidate[k] = route[i + j - k]
                    end
                    if isBetter(candidate, old - new) then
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

--- A route without a quest and without those that wait for it, and what that saves and costs.
---@param cost number of the route
---@param shared number XP that it counts twice
---@return RouteStop[] rest, number seconds, number value
local function without(start, route, quest, cost, shared)
    local gone, rest, value, count = { [quest.questId] = true }, {}, 0, 0
    -- A follow-up comes after what it waits for, so once through is enough.
    for _, stop in ipairs(route) do
        local after = stop.quest.after
        if stop.quest == quest or (after and gone[after]) then
            if stop.index == 1 then
                value, count = value + stop.quest.value, count + 1
            end
            gone[stop.quest.questId] = true
        else
            rest[#rest + 1] = stop
        end
    end
    return rest, cost - Route.Cost(start, rest) + count * Route.QUEST_OVERHEAD, value - shared + countedTwice(rest)
end

--- Takes the quests out that do not pay for the time they add, the worst first.
---@param pace number XP per second the player's time is worth
---@param planned table<number, boolean|string>? quests of the last plan, which get some slack; "goal" is one the
---        player is on the way to, and stays
local function trim(start, route, pace, planned, yield)
    while true do
        local cost, best, loss = Route.Cost(start, route), nil, 0
        local shared, looked = countedTwice(route), {}
        for _, stop in ipairs(route) do
            local quest = stop.quest
            if not looked[quest] and not quest.farm and not (planned and planned[quest.questId] == "goal") then
                looked[quest] = true
                yield()
                local rest, seconds, value = without(start, route, quest, cost, shared)
                local share = planned and planned[quest.questId] and Route.KEEP_SHARE or 1
                if seconds * pace * share - value > loss and Route.IsValid(rest) then
                    best, loss = rest, seconds * pace * share - value
                end
            end
        end
        if not best then
            return route
        end
        route = best
    end
end

local KIND_ORDER = { turnin = 1, pickup = 2, objective = 3, farm = 4 }
Route.SAME_SPOT_YARDS = 5

--- At one spot the order costs nothing, so make it the natural one: hand in first (that can
--- unlock the next quest), then pick up, then go to work. Within each run of stops at the same
--- spot, repeatedly take the allowed stop with the best kind, keeping the order rules. An escort leads away
--- from the spot, so it comes last.
function tidySameSpot(route)
    local function order(stop)
        return stop.exit and math.huge or KIND_ORDER[stop.kind]
    end
    local progress = newProgress()
    local i = 1
    while i <= #route do
        local anchor = route[i].point
        local j = i
        while j < #route and not route[j].exit do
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
                local better = not bestIndex or order(stop) < order(remaining[bestIndex])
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
---@param pace number? XP per second that comes after the route; without it a short one looks poor
function Route.Worth(start, route, pace)
    local horizon = Route.HORIZON
    local worth, seconds, previous, killed, weapon = 0, 0, start, {}, 0
    local done = doneBefore(route)
    for i = 1, #route do
        local stop = route[i]
        local quest, work = stop.quest, workOf(stop)
        seconds = seconds + travel(previous, stop.point)
        previous = endOf(stop)
        -- Kills pay all the way through the work, a turn-in pays at the end.
        local kills = quest.farm and quest.value or stop.gain or 0
        killed[quest] = (killed[quest] or 0) + kills
        if done and done[stop] then
            work, kills = work * (1 - done[stop]), kills * (1 - done[stop])
        end
        if kills > 0 and work > 0 then
            worth = worth + kills * horizon / work
                * (math.exp(-seconds / horizon) - math.exp(-(seconds + work) / horizon))
        end
        seconds = seconds + work
        if stop.index == #quest.stops then
            local better = math.max(0, (quest.weapon or 0) - weapon)
            worth = worth + (quest.value - killed[quest] - (quest.weapon or 0) + better)
                * math.exp(-seconds / horizon)
            weapon = weapon + better
        end
    end
    return worth + (pace or 0) * horizon * math.exp(-seconds / horizon)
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

--- What there is to earn in a zone within the horizon, best things first, by the same measure as Route.Worth, and
--- a quest to build a plan there around: the most valuable of those that come first.
---@param quests RouteQuest[] the zone's, never empty
---@return number worth
---@return RouteQuest? leader
local function prospect(start, quests)
    local seconds = {}
    for _, quest in ipairs(quests) do
        local sum, previous = Route.QUEST_OVERHEAD, nil
        for _, stop in ipairs(quest.stops) do
            sum = sum + workOf(stop) + (previous and travel(previous, stop.point) or 0) * Route.SHARED_WAY
            previous = endOf(stop)
        end
        seconds[quest] = sum
    end
    table.sort(quests, function(a, b)
        local first, second = a.value / seconds[a], b.value / seconds[b]
        return first > second or (first == second and a.questId < b.questId)
    end)
    local away = travel(start, quests[1].stops[1].point)
    local worth, spent, leader, weapon = 0, 0, nil, 0
    for _, quest in ipairs(quests) do
        if not quest.after and (not leader or spent < Route.HORIZON / 2 and quest.value > leader.value) then
            leader = quest
        end
        spent = spent + seconds[quest]
        local better = math.max(0, (quest.weapon or 0) - weapon)
        worth = worth + (quest.value - (quest.weapon or 0) + better) * math.exp(-(away + spent) / Route.HORIZON)
        weapon = weapon + better
    end
    return worth, leader
end

--- A quest from each of the richest zones the route does not start in. Greedy insertion
--- compares one quest at a time, so it never sees that a long walk pays when there are many quests at
--- the other end, or that it leaves a zone too soon; a plan built around one of these does.
---@return RouteQuest[]
local function zoneLeaders(start, quests, route, yield)
    local zones, list = {}, {}
    local first = route[1] and route[1].point.uiMapId
    for _, quest in ipairs(quests) do
        local map = quest.stops[1].point.uiMapId
        if map and map ~= first and not quest.needXp then
            if not zones[map] then
                zones[map] = { map = map, quests = {} }
                list[#list + 1] = zones[map]
            end
            table.insert(zones[map].quests, quest)
        end
    end
    for _, zone in ipairs(list) do
        yield()
        zone.worth, zone.leader = prospect(start, zone.quests)
    end
    table.sort(list, function(a, b)
        return a.worth > b.worth or (a.worth == b.worth and a.map < b.map)
    end)
    local leaders = {}
    for _, zone in ipairs(list) do
        if zone.leader and #leaders < Route.MAX_ZONES then
            leaders[#leaders + 1] = zone.leader
        end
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
        gained, last = gained + earned(stop), endOf(stop)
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

Route.NEARLY_SECONDS = 30 -- a step the player is on the way to stays in the plan when it is no further away than this
Route.THERE_YARDS = 50     -- this close to its place they have begun with it

--- Whether a route has a step in it.
local function hasStep(route, key)
    for _, stop in ipairs(route) do
        if keyOf(stop) == key then
            return true
        end
    end
    return false
end

--- The route with the last plan's first stop still first, when that is as good or nearly so.
---@param first RouteStop
local function stayOnCourse(start, route, first, pace)
    for index, stop in ipairs(route) do
        if ns.Together.Has(first.action or first, keyOf(stop)) then
            local other = copy(route)
            table.insert(other, 1, table.remove(other, index))
            if index > 1 and Route.IsValid(other)
                and Route.Worth(start, other, pace) * Route.TURN_GAIN >= Route.Worth(start, route, pace) then
                return other
            end
            return route
        end
    end
    return route
end

--- A quest with other stops, for a plan with only a part of it.
local function sameBut(quest, stops)
    local other = {}
    for key, value in pairs(quest) do
        other[key] = value
    end
    other.stops, other.now = stops, nil
    return other
end

--- The plan when the player is in the middle of something: that first, and the rest from where it ends.
local function planFrom(start, quests, busy, options)
    -- The quests are looked at again after this, so what is left of this one is a copy.
    local others, left = {}, sameBut(busy, copy(busy.stops))
    left.underway = nil
    local first = table.remove(left.stops, busy.underway)
    for _, stop in ipairs(busy.now or {}) do
        if stop ~= first then
            left.now = left.now or {}
            table.insert(left.now, stop)
        end
    end
    for _, quest in ipairs(quests) do
        if quest ~= busy then
            others[#others + 1] = quest
        elseif #left.stops > 0 then
            others[#others + 1] = left
        end
    end
    local rest = Route.Plan(first.point, others, options)
    first.quest, first.index = left, 0
    table.insert(rest.stops, 1, first)
    travelBy(options)
    local plan = Route.Summarize(start, rest.stops)
    plan.pace, plan.underway = rest.pace, true
    travelDone(start)
    return plan
end

--- The best plan there is. The arguments are those of Route.Plan, and one more option: `everything` for a plan with
--- all that fits in, whatever it pays.
local function planBest(start, quests, options)
    local maxStops, goal = options.maxStops or Route.MAX_STOPS, options.goal
    local yield = options.yield or function() end
    logRoom = options.room or math.huge
    travelBy(options)
    goal = goal and travel(start, goal.point) <= Route.NEARLY_SECONDS and goal or nil
    local usable, farms, leads = {}, {}, byParent(quests)
    for _, quest in ipairs(quests) do
        if #quest.stops > 0 and (quest.value > 0 or leads[quest.questId]) then
            usable[#usable + 1] = link(quest)
        end
    end
    findTwins(usable)
    local weapons = 0
    for _, quest in ipairs(usable) do
        weapons = weapons + ((quest.weapon or 0) > 0 and 1 or 0)
    end
    manyWeapons = weapons > 1
    for _, farm in ipairs(options.farms or {}) do
        if farm.resize(0) then
            farms[#farms + 1] = link(farm)
        end
    end
    local planned
    if options.previous then
        planned = {}
        for _, stop in ipairs(options.previous) do
            local isGoal = goal and ns.Together.Has(stop.action or stop, goal.key)
            planned[stop.quest.questId] = isGoal and "goal" or planned[stop.quest.questId] or true
        end
    end
    -- The plans share their stops, so each remembers which places it chose for them.
    local function remember(route)
        local places = {}
        for index, stop in ipairs(route) do
            places[index] = { point = stop.point, work = stop.work }
        end
        return { route = route, places = places }
    end
    local function recall(plan)
        for index, stop in ipairs(plan.route) do
            stop.point, stop.work = plan.places[index].point, plan.places[index].work
        end
        return copy(plan.route)
    end

    local pace = options.pace

    -- A plan without what does not pay for its time at that pace, and filled up with what does.
    local function draft(seed)
        seed = trim(start, seed, pace, planned, yield)
        local route = build(start, usable, maxStops, yield, seed, pace)
        route = trim(start, improve(start, route, yield), pace, planned, yield)
        resizeFarms(route)
        local plan = remember(route)
        plan.worth = Route.Worth(start, route, pace)
        return plan
    end

    --- What a plan counts for next to another one. The longer its longest way is, and the sooner it comes, the
    --- better the plan has to be: what waits there is less certain than what is right here, and nobody likes
    --- to be sent out of a zone where there is still enough to do.
    local function standing(plan)
        local longest, seconds, previous = 0, 0, start
        for index, stop in ipairs(plan.route) do
            local place = plan.places[index]
            local way = travel(previous, place.point)
            longest = math.max(longest, way * math.exp(-seconds / Route.HORIZON))
            seconds, previous = seconds + way + (place.work or workOf(stop)), stop.exit or place.point
        end
        return plan.worth / (1 + longest * Route.FAR_DOUBT)
    end

    --- The last plan, from where the player is now.
    local function carry(carriable)
        local seed = options.previous and carryOn(carriable, options.previous)
        return seed and draft(seed)
    end

    --- The last plan or a fresh one.
    local function better(carried, fresh)
        if carried and goal and hasStep(carried.route, goal.key) and not hasStep(fresh.route, goal.key) then
            return carried -- better or not: the player is nearly there
        end
        return carried and standing(carried) * Route.SWITCH_GAIN >= standing(fresh) and carried or fresh
    end

    --- The best plan there is, made from nothing.
    local function afresh()
        -- First every plan with whatever can be fitted in, to see what pace there is to be had.
        local sketches = {}
        pace = 0
        local function sketch(seed)
            local route = improve(start, build(start, usable, maxStops, yield, seed), yield)
            sketches[#sketches + 1] = remember(route)
            pace = math.max(pace, paceOf(start, route))
            return route
        end
        for _, quest in ipairs(zoneLeaders(start, usable, sketch(), yield)) do
            local seed = insertQuest(start, {}, quest, {})
            if seed then
                sketch(seed)
            end
        end
        pace = pace * Route.PACE_SHARE
        local best
        for _, other in ipairs(sketches) do
            local plan = draft(recall(other))
            if not best or standing(plan) > standing(best) then
                best = plan
            end
        end
        local carriable = copy(usable)
        if #farms > 0 and (#best.route == 0 or options.farmFreely) then
            best = withFarming(best, farms, maxStops, draft)
            appendAll(carriable, farms)
        end
        -- Two plans can be almost equally good, and which one is ahead changes as the player
        -- walks. So the last plan goes on unless a fresh one is clearly better.
        return better(carry(carriable), best)
    end

    --- Everything there is, for as long as there is room: nothing has to pay for its time.
    local function all()
        local again = pace ~= nil
        pace = 0
        local carried = carry(usable)
        if carried and again then
            return carried
        end
        return better(carried, draft({}))
    end

    local best
    if options.everything then
        best = all()
    elseif pace and options.previous then
        best = carry(appendAll(copy(usable), farms))
    end
    if not best or #best.route == 0 and not options.everything then
        best = afresh()
    end
    local route = best.route
    for index, stop in ipairs(route) do
        stop.point, stop.work = best.places[index].point, best.places[index].work
        if goal and keyOf(stop) == goal.key and goal.nearest > Route.THERE_YARDS then
            keepPlace(stop, goal.point) -- of several places for it, the one the player is going to
        end
    end
    local target = options.previous and options.previous[1]
    route = target and stayOnCourse(start, route, target, pace) or route
    resizeFarms(route)
    tidySameSpot(route)
    -- From here on a stop takes the time that is left when the player gets there.
    for stop, share in pairs(doneBefore(route) or {}) do
        stop.work, stop.gain = workOf(stop) * (1 - share), (stop.gain or 0) * (1 - share)
    end
    anyTwins, manyWeapons = false, false
    local plan = Route.Summarize(start, route)
    plan.pace = pace -- what the player's time was reckoned to be worth
    logRoom = math.huge
    travelDone(start)
    return plan
end

Route.WORTH_GOING_ON = 4 -- with room for fewer stops than this, what comes after the things to do first is left out

--- The stops of a quest that come before anything else, and with them the step the player is nearly at.
---@param goal table? { key }
---@return RouteStop[]? stops nil when there are none
local function withGoal(quest, goal)
    for _, stop in ipairs(goal and quest.stops or {}) do
        if ns.Together.Has(stop.action or stop, goal.key) then
            local now, isIn = {}, {}
            for _, other in ipairs(quest.now or {}) do
                isIn[other] = true
            end
            isIn[stop] = true
            for _, other in ipairs(quest.stops) do
                now[#now + 1] = isIn[other] and other or nil
            end
            return now
        end
    end
    return quest.now
end

--- The plan when the player wants some things done before anything else, whatever they pay (ns.Style): those first,
--- and the rest from where that ends.
local function planInTurn(start, quests, options)
    local maxStops = options.maxStops or Route.MAX_STOPS
    local function plan(from, some, changes)
        return planBest(from, some, setmetatable(changes, { __index = options }))
    end
    travelBy(options)
    local goal = options.goal
    goal = goal and travel(start, goal.point) <= Route.NEARLY_SECONDS and goal or nil
    local first = {}
    for _, quest in ipairs(quests) do
        local now = withGoal(quest, goal)
        if now then
            local some = quest
            if #now < #quest.stops then
                -- The rest of it leads somewhere else, so what the quest itself pays is not earned yet.
                some = sameBut(quest, copy(now))
                some.partial, some.xp = true, 0
            end
            first[#first + 1] = some
        end
    end
    local route = plan(start, first, { everything = true, pace = options.pace and 0, farms = {} }).stops

    -- What that leaves of the other quests, and of these.
    local planned, turnedIn, room, gained = {}, {}, options.room or math.huge, 0
    for _, stop in ipairs(route) do
        planned[stop] = true
        room, gained = room - takes(stop), gained + earned(stop)
        if stop.index == #stop.quest.stops and not stop.quest.partial then
            turnedIn[stop.quest.questId] = true
        end
    end
    local others = {}
    for _, quest in ipairs(quests) do
        local stops, value = {}, quest.value
        for _, stop in ipairs(quest.stops) do
            if planned[stop] then
                value = value - (stop.gain or 0)
            else
                stops[#stops + 1] = stop
            end
        end
        if #stops > 0 then
            local left = sameBut(quest, stops)
            left.value = value
            left.after = not turnedIn[quest.after or 0] and quest.after or nil
            left.needXp = quest.needXp and quest.needXp > gained and quest.needXp - gained or nil
            others[#others + 1] = left
        end
    end
    local rest
    if #route == 0 or maxStops - #route >= Route.WORTH_GOING_ON then
        rest = plan(route[1] and endOf(route[#route]) or start, others, { maxStops = maxStops - #route, room = room,
            farms = #route == 0 and options.farms or {}, goal = false }) -- the goal is in the first part
        for _, stop in ipairs(rest.stops) do
            planned[stop] = true
        end
        appendAll(route, rest.stops)
    end

    -- From here on a quest that is planned to its end is one quest again.
    for _, quest in ipairs(quests) do
        local whole = true
        for _, stop in ipairs(quest.stops) do
            whole = whole and planned[stop]
        end
        if whole then
            link(quest)
        end
    end
    travelBy(options)
    local result = Route.Summarize(start, route)
    result.pace = rest and rest.pace or 0
    travelDone(start)
    return result
end

---@param start table { continent, wx, wy }
---@param quests RouteQuest[]
---@param options table? { maxStops = n, travel = fun(a, b): seconds, flight?, known = table?, yield = fun()?,
---                        room = number? (quests there is room for in the log),
---                        previous = RouteStop[]? (the last plan's stops),
---                        goal = table? (the step of that plan the player is on the way to, which the new one keeps
---                        when they are nearly there: { key, point, nearest = yards from it at best }),
---                        pace = number? (the last plan's pace: then only that plan is carried on, which is
---                        much less work than comparing it with new ones),
---                        farms = RouteQuest[]? (from ns.Farming), farmFreely = boolean? (else
---                        only when there is nothing else to do) }
---@return table plan { stops = RouteStop[], seconds = n, xp = n, earns = n, quests = n, pace = n,
---                     underway = boolean? (the player is in the middle of the first stop and cannot leave it) }
function Route.Plan(start, quests, options)
    local plan = planBest
    for _, quest in ipairs(quests) do
        if quest.underway then
            return planFrom(start, quests, quest, options)
        elseif quest.now then
            plan = planInTurn
        end
    end
    return plan(start, quests, options or {})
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
        setLeg(previous, stop, travelFunction or Route.Walk)
        previous = endOf(stop)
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
---@param first number the first position to try
---@param last number the last one
---@param late boolean? where it costs the same, come last: after what is handed in at the same spot
---@return number? position nil when there is none to try
---@return number? seconds
local function cheapestPosition(start, route, point, first, last, late)
    local bestPosition, bestDelta
    for position = first, last do
        local previous = position > 1 and endOf(route[position - 1]) or start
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
    travelBy(options)
    local route = copy(plan.stops)
    --- @param last boolean? of places that cost the same take the last
    local function bringForward(isWanted, last)
        for index = 1, #route do
            local stop, here = route[index], stopsHere(start, route, yards)
            if index > here and isWithin(start, stop.point, yards) and isWanted(stop) then
                table.remove(route, index)
                table.insert(route, (cheapestPosition(start, route, stop.point, 1, here + 1, last)), stop)
            end
        end
    end
    bringForward(function(stop)
        return stop.kind == "turnin" and stop.index == 1 -- all there is left to do for the quest
    end)
    bringForward(function(stop)
        if room <= 0 or stop.kind ~= "pickup" or stop.escort or stop.quest.after or stop.quest.needXp then
            return false
        end
        room = room - 1
        return true
    end, true)
    local result = Route.Summarize(start, route)
    travelDone(start)
    return result
end

--- Adds errands that earn no XP on the route, such as learning a flight path, where the detour to
--- them is within their budget of seconds. Cheapest detours first; each is one extra stop.
---@param plan table from Route.Plan
---@param errands table[] { key, point, budget, action,
---                         near = number? (only before the route gets this many yards away),
---                         notFirst = boolean? (only after another stop) }
---@param options table? { travel = fun(a, b), yield = fun()?,
---                        keep = string? (key the player is heading for) }
---@return table plan
function Route.AddErrands(start, plan, errands, options)
    travelBy(options)
    local route = copy(plan.stops)
    local pending = copy(errands)
    local keep = options and options.keep
    local yield = options and options.yield or function() end
    while #pending > 0 do
        local bestIndex, bestPosition, bestDelta
        for index, errand in ipairs(pending) do
            yield()
            local position, delta
            if errand.key == keep then
                -- One the player is already heading for stays first, and gets some slack, so a small
                -- change in the numbers does not turn them around.
                position, delta = cheapestPosition(start, route, errand.point, 1, 1)
                position = delta <= errand.budget * Route.ERRAND_SLACK and position or nil
            end
            if not position then
                local last = 1 + (errand.near and stopsHere(start, route, errand.near) or #route)
                position, delta = cheapestPosition(start, route, errand.point, errand.notFirst and 2 or 1, last,
                    errand.near ~= nil)
                position = position and delta <= errand.budget and position or nil
            end
            if position and (not bestDelta or delta < bestDelta) then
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
    travelDone(start)
    return result
end

--- The same plan with one of its stops first, when the rules allow that.
---@param plan table
---@param key string
---@param options table? { travel = fun(a, b) }
---@return table plan
function Route.StartWith(start, plan, key, options)
    for index, stop in ipairs(plan.stops) do
        if ns.Together.Has(stop.action or stop, key) then
            local route = copy(plan.stops)
            table.insert(route, 1, table.remove(route, index))
            if index == 1 or not Route.IsValid(route) then
                return plan
            end
            travelBy(options)
            local result = Route.Summarize(start, route)
            travelDone(start)
            return result
        end
    end
    return plan
end

--- An escort as the player sees it: taking the quest, and then bringing somebody to where it ends.
local function unfold(route)
    local list = {}
    for _, stop in ipairs(route) do
        list[#list + 1] = stop
        if stop.escort then
            local way = stop.escort
            way.quest, way.index = stop.quest, stop.index
            list[#list + 1] = way
            stop.exit, stop.escort, stop.work = nil, nil, Route.WORK_SECONDS.pickup
        end
    end
    return list
end

--- Makes one stop of the objectives of a quest that are done in the same area (see ns.Together), and two of an
--- escort. The last thing to do with a plan: the rules for the order count the stops of a quest one by one.
---@param plan table from Route.Plan or Route.AddErrands
---@param options table? { travel = fun(a, b) }
---@return table plan
function Route.Join(start, plan, options)
    travelBy(options)
    local route = ns.Together.Join(unfold(plan.stops))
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
    travelDone(start)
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
Route.MAX_LOOKS = 6        -- ... and that it looks at closely first
Route.SPARSE_WORK = 0.6    -- how much thinner spawns slow the work down, at first glance

--- The places worth considering for an objective: those with the least travel from the points
--- the quest is tied to (player, quest giver, turn-in) plus work. Work takes longer where the
--- spawns are thinner than in the best place.
---@param clusters table[] from Route.Clusters
---@param anchors table[] points
---@param work number seconds in the most crowded place
---@param look (fun(cluster: table): number, number?)? a closer look at a place: seconds of work, XP from kills, kills,
---             seconds from one creature to the next
---@return table[] options { point, work, gain?, kills?, between? }, best first
function Route.Options(clusters, anchors, work, look)
    local options = {}
    local densest = clusters[1] and clusters[1].count or 1
    local function keepBest(most)
        table.sort(options, function(a, b)
            if a.cost ~= b.cost then
                return a.cost < b.cost
            end
            return a.order < b.order
        end)
        for index = #options, most + 1, -1 do
            options[index] = nil
        end
    end
    for index, cluster in ipairs(clusters) do
        local nearest = math.huge
        for _, anchor in ipairs(anchors) do
            nearest = math.min(nearest, Route.Walk(anchor, cluster.point))
        end
        nearest = nearest < math.huge and nearest or 0
        local slow = 1 + Route.SPARSE_WORK * (math.sqrt(densest / cluster.count) - 1)
        options[index] = { point = cluster.point, work = work * slow, order = index, nearest = nearest,
            cost = nearest + work * slow }
    end
    if look then
        keepBest(Route.MAX_LOOKS)
        for _, option in ipairs(options) do
            option.work, option.gain, option.kills, option.between = look(clusters[option.order])
            option.cost = option.nearest + option.work
        end
    end
    keepBest(Route.MAX_OPTIONS)
    return options
end

Route.USUAL_UNITS = 8   -- what a quest usually asks for of a common creature or item
Route.UNIQUE_SPAWNS = 2 -- up to this many places: one particular creature or thing

--- How many an objective still wants, from the log's counts or else its text ("Boar slain: 3/10").
--- QuestieDB does not say how many a quest not yet taken asks for, so the number of places is the
--- clue: nobody asks for eight of a creature that lives in one spot.
---@param text string?
---@param have number? numFulfilled
---@param need number? numRequired
---@param spawns number? places where it is found
---@return number? units nil when it is not something to count
function Route.ObjectiveUnits(text, have, need, spawns)
    if not (have and need) then
        local textHave, textNeed = (text or ""):match("(%d+)%s*/%s*(%d+)")
        have, need = tonumber(textHave), tonumber(textNeed)
    end
    if have and need and need > have then
        return need - have
    end
    if spawns and spawns > 0 then
        return spawns <= Route.UNIQUE_SPAWNS and 1 or math.min(Route.USUAL_UNITS, math.ceil(spawns / 2))
    end
end

--- Seconds of work for an objective, where nothing is known about its places.
---@return number
function Route.ObjectiveWork(text, have, need, spawns)
    local units = Route.ObjectiveUnits(text, have, need, spawns)
    return units and units * Route.SECONDS_PER_UNIT or Route.WORK_SECONDS.objective
end
