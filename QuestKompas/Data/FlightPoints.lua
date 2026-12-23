-- Which flight points the player has.
--
-- The game's list for a map (C_TaxiMap.GetTaxiNodesForMap) has every flight point on it, but in
-- WoW Forever it calls all of them discovered, also those the player never spoke to. Only the map
-- that a flight master opens tells the truth, so what it shows is remembered per character:
--
--   true    the player can fly there
--   false   it was not on the map: there is a flight path to learn
--   nil     not known, because no flight master's map has been open since
--
-- The route flies only between points that are true. Where Shortest Path Forever is installed, the
-- points it has seen on such a map count too.

local _, ns = ...
local FlightPoints = ns.NewModule("FlightPoints")

local Util = ns.Util

FlightPoints.MASTER_YARDS = 100 -- the flight master stands this close to the point on the map

local saved      -- QuestKompasCharDB.flights: [nodeID] = true | false
local known = {} -- [continentMapId] = nodes, until something changes

---@param savedTable table QuestKompasCharDB.flights
function FlightPoints.Initialize(savedTable)
    saved = savedTable
    wipe(known)
end

function FlightPoints.Invalidate()
    wipe(known)
end

--- Whether the player has a flight point; nil when nothing has told us.
---@param nodeId number
---@return boolean?
function FlightPoints.Has(nodeId)
    local own = saved and saved[nodeId]
    if own then
        return true
    end
    local other = ShortestPathForeverCharDB
    if type(other) == "table" and type(other.taxi) == "table" and other.taxi[nodeId] == true then
        return true
    end
    return own
end

--- Reads the map that a flight master has open.
---@return boolean changed
function FlightPoints.Read()
    local mapId = GetTaxiMapID and GetTaxiMapID()
    local list = mapId and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(mapId) or {}
    local slots, changed = NumTaxiNodes and NumTaxiNodes() or 0, false
    for _, info in ipairs(list) do
        local slot = info.slotIndex
        local kind = slot and slot >= 1 and slot <= slots and TaxiNodeGetType(slot)
        local has
        if kind == "CURRENT" or kind == "REACHABLE" then
            has = true
        elseif kind == "DISTANT" and saved[info.nodeID] == nil then
            has = false -- a point that was seen before stays: it can be on a network of its own
        end
        if has ~= nil and saved[info.nodeID] ~= has then
            saved[info.nodeID], changed = has, true
        end
    end
    if changed then
        wipe(known)
    end
    return changed
end

--- The flight points on a map that the player's faction can use, known or not.
---@param uiMapId number a continent or zone map
---@param factionGroup string? "Horde" / "Alliance"
---@return table[] nodes { nodeID, name, continent, wx, wy, uiMapId, x, y }
---@return boolean ready false when the client has no list yet, as right after login
local function nodesOn(uiMapId, factionGroup)
    local own = factionGroup == "Horde" and 1 or factionGroup == "Alliance" and 2 or nil
    local taxiMap = C_TaxiMap
    local list = taxiMap and taxiMap.GetTaxiNodesForMap and taxiMap.GetTaxiNodesForMap(uiMapId) or {}
    local nodes = {}
    for _, info in ipairs(list) do
        -- Enum.FlightPathFaction: 0 neutral, 1 Horde, 2 Alliance.
        if (info.faction == 0 or info.faction == own) and info.position then
            local x, y = info.position:GetXY()
            local continent, wx, wy = ns.Zones.ToWorld(uiMapId, x * 100, y * 100)
            if continent then
                nodes[#nodes + 1] = { nodeID = info.nodeID, name = info.name, continent = continent, wx = wx, wy = wy,
                    uiMapId = uiMapId, x = x * 100, y = y * 100 }
            end
        end
    end
    return nodes, #list > 0
end

--- The flight points on a continent that the player can fly between.
---@return table[] nodes, each on the map of its zone
function FlightPoints.Known(continentMapId, factionGroup)
    if known[continentMapId] then
        return known[continentMapId]
    end
    local found = {}
    local nodes, ready = nodesOn(continentMapId, factionGroup)
    for _, node in ipairs(nodes) do
        if FlightPoints.Has(node.nodeID) then
            node.uiMapId, node.x, node.y = ns.Zones.ToZoneMap(continentMapId, node)
            found[#found + 1] = node
        end
    end
    if ready then
        known[continentMapId] = found
    end
    return found
end

--- Where the flight master of a point stands. nil when QuestieDB has flight masters, but none here:
--- then there is nobody to send the player to.
local function masterOf(node)
    local master, yards = ns.Services.Nearest("flightmaster", node)
    if not master then
        return node
    end
    return yards <= FlightPoints.MASTER_YARDS and master.point or nil
end

--- The flight points on a map that the player does not have, or may not have.
---@param uiMapId number a continent or zone map
---@return table[] nodes, with `point` (where to go) and `seen` (it was left out of a flight master's map)
function FlightPoints.Missing(uiMapId, factionGroup)
    local found = {}
    if not ns.Services.IsReady() then
        return found
    end
    for _, node in ipairs((nodesOn(uiMapId, factionGroup))) do
        local has = FlightPoints.Has(node.nodeID)
        node.point = not has and masterOf(node) or nil
        if node.point then
            node.seen = has == false
            found[#found + 1] = node
        end
    end
    return found
end

--- The game says that a flight path was learned: it is the one where the player stands.
---@param player table? position
---@return boolean changed
function FlightPoints.Learned(player)
    local continentMap = player and ns.Zones.ContinentMap(player.uiMapId)
    local best, bestYards
    for _, node in ipairs(continentMap and nodesOn(continentMap, ns.PlayerState.state.faction) or {}) do
        local yards = node.continent == player.continent
            and Util.Distance(node.wx, node.wy, player.wx, player.wy) or math.huge
        if yards <= FlightPoints.MASTER_YARDS and (not bestYards or yards < bestYards) then
            best, bestYards = node, yards
        end
    end
    if not best or saved[best.nodeID] then
        return false
    end
    saved[best.nodeID] = true
    wipe(known)
    return true
end
