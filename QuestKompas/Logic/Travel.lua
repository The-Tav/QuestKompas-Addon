-- Travel time between two points: on foot, or by flight path when the player knows a flight
-- point near both ends and that is faster. The walk is the straight line where nothing better is known
-- (ns.Detours). Pure: the flight points come in as a list, so the tests can check it without a game client.
--
-- Flight paths in the game bend through other flight points, so the straight line is scaled by
-- PATH_FACTOR. The flight speed is learned (ns.Learning) and starts from an estimate.

local _, ns = ...
local Travel = ns.NewModule("Travel")

local Util = ns.Util

Travel.PATH_FACTOR = 1.25
Travel.OVERHEAD = 20 -- seconds: talk to the flight master, take off, land
Travel.FLY_SPEED = 25 -- yards per second until measured
Travel.HEARTH_SECONDS = 25 -- cast and loading screen
--- So much the Hearthstone has to save: it rests for an hour afterwards. The XP is the same without this (measured on
--- 83 characters), but it is used half as often, and it is there when the player wants it.
Travel.HEARTH_GAIN = 120
-- Boats, zeppelins, the tram and a portal (Data/Transports.lua). Timings marked unsure there are not used;
-- these estimates stand in for them.
Travel.TRANSPORT_RIDE = 120       -- seconds aboard per leg
Travel.TRANSPORT_WAIT = 180       -- average seconds at the dock
Travel.TRANSPORT_MIN_SECONDS = 240 -- shorter trips never need a boat; skips the work for them
Travel.CHANGE_YARDS = 400          -- from one ride to the next, for the two to count as one trip

--- Zone maps that lie on an island of their own. Their world coordinates are on the continent's
--- grid, so a straight line would lead over the open sea; only a boat, a flight or the
--- Hearthstone goes there.
Travel.ISLANDS = {
    [1438] = "Teldrassil", [1457] = "Teldrassil", -- Teldrassil and Darnassus
    [2521] = "Zephras Isle",
}

--- Can you get from a to b on foot?
---@return boolean
function Travel.SameLand(a, b)
    return a.continent == b.continent and Travel.ISLANDS[a.uiMapId] == Travel.ISLANDS[b.uiMapId]
end

local TRUSTED = { confirmed = true, probable = true }

local function trusted(route, field)
    local status = route.status
    if type(status) == "table" then
        status = status[field]
    end
    return TRUSTED[status] == true
end

--- Two rides, where the second leaves close to where the first one ends: with a boat to Auberdine and another from
--- there, or to Dalaran and through the portal.
---@param edges table[] single rides
---@return table[] edges with one more field: onward, the second ride
local function changes(edges)
    local pairsOf = {}
    for _, first in ipairs(edges) do
        for _, second in ipairs(edges) do
            local from = second.from
            if first.id ~= second.id and Travel.SameLand(first.to, from)
                and Util.Distance(first.to.wx, first.to.wy, from.wx, from.wy) <= Travel.CHANGE_YARDS then
                pairsOf[#pairsOf + 1] = { from = first.from, to = first.to, kind = first.kind, id = first.id,
                    seconds = first.seconds + second.seconds
                        + Util.Distance(first.to.wx, first.to.wy, from.wx, from.wy) / ns.Route.RUN_SPEED,
                    onward = { transport = second.kind, from = from, to = second.to } }
            end
        end
    end
    return pairsOf
end

--- The transport connections a character can use, between world points: single rides, and two in a row.
--- Routes whose faction or docks are unsure are left out.
---@param routes table[] Data/Transports.lua routes
---@param faction string "Alliance" | "Horde"
---@param toWorld fun(uiMapId, x, y): continent, wx, wy
---@param nameOf (fun(stop: table): string)? else stop.name
---@param raceId number? for a route that is only for one race
---@return table[] edges { from, to, seconds, kind, id, onward = { transport, from, to }? }
function Travel.TransportEdges(routes, faction, toWorld, nameOf, raceId)
    local edges = {}
    for _, route in ipairs(routes or {}) do
        local usable = (route.faction == "Both" or route.faction == faction) and trusted(route, "faction")
            and (not route.raceId or route.raceId == raceId)
        local docks = {}
        for index, stop in ipairs(route.stops or {}) do
            local continent, wx, wy
            if TRUSTED[stop.status] then
                continent, wx, wy = toWorld(stop.uiMapId, stop.x, stop.y)
            end
            if not continent then
                usable = false
                break
            end
            docks[index] = { name = nameOf and nameOf(stop) or stop.name, continent = continent, wx = wx, wy = wy,
                uiMapId = stop.uiMapId, x = stop.x, y = stop.y }
        end
        if usable and #docks >= 2 then
            local legs = route.legs or {}
            local legsTrusted = trusted(route, "legs")
            local wait = trusted(route, "interval") and route.interval and route.interval / 2 or Travel.TRANSPORT_WAIT
            local function leg(i)
                return legsTrusted and legs[i] or Travel.TRANSPORT_RIDE
            end
            local count = #docks
            if route.loop then
                -- Stay aboard from any stop to any later stop around the loop.
                for i = 1, count do
                    local ride = 0
                    for step = 1, count - 1 do
                        ride = ride + leg((i + step - 2) % count + 1)
                        local j = (i + step - 1) % count + 1
                        edges[#edges + 1] = { from = docks[i], to = docks[j], seconds = wait + ride,
                            kind = route.kind, id = route.id }
                    end
                end
            else
                edges[#edges + 1] = { from = docks[1], to = docks[2], seconds = wait + leg(1),
                    kind = route.kind, id = route.id }
                edges[#edges + 1] = not route.oneWay and { from = docks[2], to = docks[1], seconds = wait + leg(2),
                    kind = route.kind, id = route.id } or nil
            end
        end
    end
    for _, edge in ipairs(changes(edges)) do
        edges[#edges + 1] = edge
    end
    return edges
end

---@param nodes table[] known flight points { name, continent, wx, wy, uiMapId }
---@param runSpeed number yards per second on foot
---@param flySpeed number? yards per second on a flight path
---@param hearth table? { point, from, name }: the Hearthstone, usable from `from` only (once)
---@param edges table[]? transport connections from Travel.TransportEdges
---@return fun(a: table, b: table): number, table? seconds, and how: { from, to } (flight path),
---        { hearth, name } or { transport = kind, from, to, before = flight path to the dock?, onward = second ride? }
---        (boat, zeppelin, tram)
---@return fun(point: table) forget: nobody will ask about this point again, such as where the player was
function Travel.New(nodes, runSpeed, flySpeed, hearth, edges)
    flySpeed = flySpeed or Travel.FLY_SPEED
    -- Planning asks for the same pairs thousands of times. The caches live as long as this function, so points
    -- that come and go have to be forgotten (weak keys would make garbage collection stutter).
    local nearestCache, flights = {}, {}

    local function nearestNode(point)
        local cached = nearestCache[point]
        if cached ~= nil then
            return cached or nil
        end
        local best, bestDistance
        for i = 1, #nodes do
            local node = nodes[i]
            if Travel.SameLand(node, point) then
                local distance = ns.Detours.Yards(point, node)
                if not bestDistance or distance < bestDistance then
                    best, bestDistance = node, distance
                end
            end
        end
        nearestCache[point] = best and { node = best, distance = bestDistance } or false
        return nearestCache[point] or nil
    end

    local function flightBetween(from, to)
        local byFrom = flights[from]
        if not byFrom then
            byFrom = {}
            flights[from] = byFrom
        end
        local flight = byFrom[to]
        if not flight then
            flight = { from = from, to = to }
            byFrom[to] = flight
        end
        return flight
    end

    local function direct(a, b)
        if a.continent ~= b.continent then
            return math.huge
        end
        local walk = Travel.SameLand(a, b) and ns.Detours.Yards(a, b) / runSpeed or math.huge
        if walk <= Travel.OVERHEAD * 2 or #nodes < 2 then
            return walk
        end
        local fromA, toB = nearestNode(a), nearestNode(b)
        if not fromA or not toB or fromA.node == toB.node then
            return walk
        end
        local flight = Util.Distance(fromA.node.wx, fromA.node.wy, toB.node.wx, toB.node.wy) * Travel.PATH_FACTOR
        local viaFlight = fromA.distance / runSpeed + Travel.OVERHEAD + flight / flySpeed + toB.distance / runSpeed
        if viaFlight < walk then
            return viaFlight, flightBetween(fromA.node, toB.node)
        end
        return walk
    end

    local transportCache = {}

    --- The best single boat, zeppelin or tram ride between a and b, when there is one.
    ---@param most number seconds it takes without: whatever takes longer is no use
    local function viaTransport(a, b, most)
        local byB = transportCache[a]
        if not byB then
            byB = {}
            transportCache[a] = byB
        end
        local cached = byB[b]
        if cached then
            return cached[1], cached[2]
        end
        local best, how = most, nil
        for i = 1, #edges do
            local edge = edges[i]
            local ashore = (edge.onward or edge).to
            if edge.from.continent == a.continent and ashore.continent == b.continent and edge.seconds < best then
                local toDock, flight = direct(a, edge.from)
                local seconds = toDock + edge.seconds + direct(ashore, b)
                if seconds < best then
                    best, how = seconds, { transport = edge.kind, from = edge.from, to = edge.to, before = flight,
                        onward = edge.onward }
                end
            end
        end
        byB[b] = { best, how }
        return best, how
    end

    local function between(a, b)
        local seconds, flight = direct(a, b)
        if edges and #edges > 0 and seconds >= Travel.TRANSPORT_MIN_SECONDS then
            local byBoat, how = viaTransport(a, b, seconds)
            if byBoat < seconds then
                seconds, flight = byBoat, how
            end
        end
        return seconds, flight
    end
    local function forget(point)
        nearestCache[point], transportCache[point] = nil, nil
    end
    return hearth and Travel.WithHearth(between, hearth) or between, forget
end

--- What the player takes first: the flight path to the dock when there is one before the boat.
---@param how table? from Travel.New
---@return table?
function Travel.FirstOf(how)
    return how and how.before or how
end

--- Where the player gets off for the last time.
---@param how table? from Travel.New
---@return table? point
function Travel.Ashore(how)
    return how and (how.onward or how).to
end

--- The same ways to travel, with the Hearthstone on top.
---@param between fun(a: table, b: table): number, table? from Travel.New
---@param hearth table see Travel.New
function Travel.WithHearth(between, hearth)
    return function(a, b)
        local seconds, how = between(a, b)
        if a == hearth.from then
            local viaHearth = Travel.HEARTH_SECONDS + between(hearth.point, b)
            if viaHearth + Travel.HEARTH_GAIN < seconds then
                return viaHearth, { hearth = hearth.point, name = hearth.name }
            end
        end
        return seconds, how
    end
end
