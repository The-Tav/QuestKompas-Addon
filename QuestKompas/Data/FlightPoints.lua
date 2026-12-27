-- Which flight points the player has.
--
-- The game's list for a map (C_TaxiMap.GetTaxiNodesForMap) has every flight point on it, but in
-- WoW Forever it calls all of them discovered, also those the player never spoke to. Only the map
-- that a flight master opens tells the truth, and nothing but talking to one opens it. So this is
-- put together, and remembered per character, from what there is to go by:
--
--   true      The player can fly there: a flight master's map showed it, or the game said "New flight
--             path discovered!" there.
--   "likely"  The player had been there before QuestKompas came along, and whoever comes by takes the
--             flight path. The route counts on it, and the first flight master's map settles it.
--   false     A flight master's map did not have it.
--   nil       The player has not been there, as far as the game and the quests can tell.
--
-- Where Shortest Path Forever is installed, the points it has seen on such a map count too.

local _, ns = ...
local FlightPoints = ns.NewModule("FlightPoints")

local Util = ns.Util

FlightPoints.MASTER_YARDS = 100 -- the flight master stands this close to the point on the map
FlightPoints.MET_YARDS = 150    -- who has done a quest for somebody this close has been there

local LIKELY = "likely"

local saved      -- QuestKompasCharDB.flights: [nodeID] = true | "likely" | false, and `looked`, see Look
local known = {} -- [continentMapId] = nodes, until something changes

---@param savedTable table QuestKompasCharDB.flights
function FlightPoints.Initialize(savedTable)
    saved = savedTable
    wipe(known)
end

function FlightPoints.Invalidate()
    wipe(known)
end

--- Whether the player has a flight point; nil when they have never been there.
---@param nodeId number
---@return boolean|string|nil has true, "likely", false or nil
function FlightPoints.Has(nodeId)
    local own = saved and saved[nodeId]
    if own == true then
        return true
    end
    local other = ShortestPathForeverCharDB
    if type(other) == "table" and type(other.taxi) == "table" and other.taxi[nodeId] == true then
        return true
    end
    return own
end

--- How many flight points are known for sure, and how many are likely.
---@return number sure, number likely
function FlightPoints.Count()
    local sure, likely = 0, 0
    for nodeId, has in pairs(saved) do
        if type(nodeId) == "number" then
            sure, likely = sure + (has == true and 1 or 0), likely + (has == LIKELY and 1 or 0)
        end
    end
    return sure, likely
end

--- Reads the map that a flight master has open. It settles every point on the continent.
---@return boolean changed
function FlightPoints.Read()
    local mapId = GetTaxiMapID and GetTaxiMapID()
    local list = mapId and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and C_TaxiMap.GetAllTaxiNodes(mapId) or {}
    local slots, here, seen = NumTaxiNodes and NumTaxiNodes() or 0, false, {}
    for _, info in ipairs(list) do
        local slot = info.slotIndex
        local kind = slot and slot >= 1 and slot <= slots and TaxiNodeGetType(slot)
        here = here or kind == "CURRENT"
        seen[info.nodeID] = kind == "CURRENT" or kind == "REACHABLE"
    end
    local changed = false
    for nodeId, has in pairs(here and seen or {}) do
        -- A point that was seen before stays: it can be on a network of its own.
        if saved[nodeId] ~= has and saved[nodeId] ~= true then
            saved[nodeId], changed = has, true
        end
    end
    if changed then
        wipe(known)
    end
    return changed
end

--- Where a flight point is on the map that a flight master has open, if they fly there.
---@return number? slot what the game's functions for that map go by
function FlightPoints.Slot(nodeId)
    local mapId = nodeId and GetTaxiMapID and GetTaxiMapID()
    for _, info in ipairs(mapId and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes(mapId) or {}) do
        local slot = info.nodeID == nodeId and info.slotIndex
        if slot and slot >= 1 and slot <= NumTaxiNodes() and TaxiNodeGetType(slot) == "REACHABLE" then
            return slot
        end
    end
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
        if (info.faction == 0 or info.faction == own) and info.position and not Util.IsLeftover(info.name) then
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

--- The flight points the character has from before QuestKompas came along are not to be read anywhere,
--- so once per character this goes by where they have been: areas they have explored, and places where
--- they have done quests. From then on the game's message tells of each new one.
---@param player table? position
---@return boolean changed
function FlightPoints.Look(player)
    if not player or saved.looked or not ns.Services.IsReady() then
        return false
    end
    local faction, any, changed = ns.PlayerState.state.faction, false, false
    for _, continentMapId in ipairs(ns.Zones.Continents(player.uiMapId)) do
        local nodes, settled = nodesOn(continentMapId, faction), false
        for _, node in ipairs(nodes) do
            any = true
            settled = settled or saved[node.nodeID] == false -- a flight master's map has been read there
        end
        for _, node in ipairs(settled and {} or nodes) do
            if FlightPoints.Has(node.nodeID) == nil then
                local _, yards = ns.Services.Nearest("met", node)
                if (yards and yards <= FlightPoints.MET_YARDS) or ns.Zones.IsExplored(continentMapId, node) then
                    saved[node.nodeID], changed = LIKELY, true
                end
            end
        end
    end
    saved.looked = any or nil -- the client has no list yet right after login
    if changed then
        wipe(known)
    end
    return changed
end

--- The flight points on a continent that the player can fly between, as far as we know.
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

--- The same for all continents, the one with this map first: where a boat goes, the player may know flight points.
---@param uiMapId number a zone map
---@return table[] nodes
function FlightPoints.KnownAnywhere(uiMapId, factionGroup)
    if known.anywhere then
        return known.anywhere
    end
    local own = ns.Zones.ContinentMap(uiMapId)
    local found = { unpack(own and FlightPoints.Known(own, factionGroup) or {}) }
    for _, continentMapId in ipairs(ns.Zones.Continents(uiMapId)) do
        for _, node in ipairs(continentMapId ~= own and FlightPoints.Known(continentMapId, factionGroup) or {}) do
            found[#found + 1] = node
        end
    end
    known.anywhere = own and known[own] and found or nil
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

--- The flight points on a continent that the player does not have, or may not have.
---@return table[] nodes, with `point` (where to go) and `unsure` (the player has been there, so most likely
---                has it)
function FlightPoints.Missing(continentMapId, factionGroup)
    local found = {}
    if not ns.Services.IsReady() then
        return found
    end
    for _, node in ipairs((nodesOn(continentMapId, factionGroup))) do
        local has = FlightPoints.Has(node.nodeID)
        node.point = has ~= true and masterOf(node) or nil
        if node.point then
            node.unsure = has == LIKELY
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
    if not best or saved[best.nodeID] == true then
        return false
    end
    saved[best.nodeID] = true
    wipe(known)
    return true
end
