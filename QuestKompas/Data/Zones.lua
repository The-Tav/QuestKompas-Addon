-- Map and coordinate helpers.
-- QuestieDB stores spawns per AreaID with 0-100 coordinates on that area's UI map.
-- The client works in UiMapIDs, and C_Map converts a map position to a continent-wide world
-- position in yards, which is what we compare distances in.

local _, ns = ...
local Zones = ns.NewModule("Zones")

local areaToUiMap, subZoneToParent
local dungeons, instanceToArea = {}, {}
local worldCache = {} -- ["uiMap:x:y"] = { continent, wx, wy } or false

local function decode(source, label)
    if type(source) == "table" then
        return source
    end
    if type(source) ~= "string" then
        return {}
    end
    local chunk, err = loadstring(source, "QuestieDB " .. label)
    if not chunk then
        ns.Util.Debug("Could not read " .. label .. ": " .. tostring(err))
        return {}
    end
    local ok, result = pcall(chunk)
    if ok and type(result) == "table" then
        return result
    end
    return {}
end

--- Builds the AreaID -> UiMapID table the same way Questie does: base table, then overrides.
function Zones.Initialize()
    local support = ns.Database.ZoneSupport()
    local private = support and support.private or {}

    areaToUiMap = decode(private.areaIdToUiMapId, "areaIdToUiMapId")
    for areaId, uiMapId in pairs(decode(private.areaIdToUiMapIdOverride, "areaIdToUiMapIdOverride")) do
        areaToUiMap[areaId] = uiMapId
    end

    subZoneToParent = decode(private.subZoneToParentZone, "subZoneToParentZone")
    for areaId, parentId in pairs(decode(private.subZoneToParentZoneOverride, "subZoneToParentZoneOverride")) do
        subZoneToParent[areaId] = parentId
    end
    dungeons = decode(private.dungeons, "dungeons")
    instanceToArea = decode(support and support.instanceIdToAreaId, "instanceIdToAreaId")
    wipe(worldCache)
end

--- QuestieDB's instances: [areaId] = { name, other areaIds or nil, parent areaId, { { areaId, x, y }, ... } }
--- with the entrances last, on the maps outside.
---@return table<number, table>
function Zones.Dungeons()
    return dungeons
end

---@param instanceId number from GetInstanceInfo
---@return number? areaId
function Zones.AreaOfInstance(instanceId)
    return instanceToArea[instanceId]
end

---@param areaId number
---@return number? uiMapId, nil when the area has no usable map (instances, unknown areas)
function Zones.UiMapForArea(areaId)
    if not areaToUiMap then
        return nil
    end
    local uiMapId = areaToUiMap[areaId]
    if not uiMapId and subZoneToParent then
        local parent = subZoneToParent[areaId]
        uiMapId = parent and areaToUiMap[parent]
    end
    if uiMapId and uiMapId > 0 then
        return uiMapId
    end
    return nil
end

--- Converts a 0-100 map position to a world position in yards, for places asked for once.
---@return number? continentId, number? worldX, number? worldY
function Zones.WorldOf(uiMapId, x, y)
    local continentId, position = C_Map.GetWorldPosFromMapPos(uiMapId, CreateVector2D(x / 100, y / 100))
    if continentId and position then
        return continentId, position:GetXY()
    end
end

--- The same, remembered: quest spots are asked for again and again.
---@return number? continentId, number? worldX, number? worldY
function Zones.ToWorld(uiMapId, x, y)
    local key = uiMapId .. ":" .. x .. ":" .. y
    local cached = worldCache[key]
    if cached == nil then
        local continentId, wx, wy = Zones.WorldOf(uiMapId, x, y)
        cached = continentId and { continentId, wx, wy } or false
        worldCache[key] = cached
    end
    if cached then
        return cached[1], cached[2], cached[3]
    end
end

--- The player's current position, or nil where the client hides it (instances, loading).
---@return table? { uiMapId, x, y, continent, wx, wy } with x and y in 0-100
function Zones.GetPlayerPosition()
    local uiMapId = C_Map.GetBestMapForUnit("player")
    if not uiMapId then
        return nil
    end
    local position = C_Map.GetPlayerMapPosition(uiMapId, "player")
    if not position then
        return nil
    end
    local px, py = position:GetXY()
    if not px or (px == 0 and py == 0) then
        return nil
    end
    local continentId, worldPosition = C_Map.GetWorldPosFromMapPos(uiMapId, position)
    if not continentId or not worldPosition then
        return nil
    end
    local wx, wy = worldPosition:GetXY()
    return { uiMapId = uiMapId, x = px * 100, y = py * 100, continent = continentId, wx = wx, wy = wy }
end

local axesCache = {} -- [uiMapId] = { northX, northY, westX, westY } or false

--- Which way north and west point in the world coordinates of a map, measured from the map
--- itself, so the arrow does not depend on how C_Map orders its axes.
local function axesOf(uiMapId)
    local cached = axesCache[uiMapId]
    if cached == nil then
        cached = false
        local _, cx, cy = Zones.ToWorld(uiMapId, 50, 50)
        local _, nx, ny = Zones.ToWorld(uiMapId, 50, 40) -- up on the map is north
        local _, wx, wy = Zones.ToWorld(uiMapId, 40, 50) -- left on the map is west
        if cx and nx and wx then
            local northLength = ns.Util.Distance(cx, cy, nx, ny)
            local westLength = ns.Util.Distance(cx, cy, wx, wy)
            if northLength > 0 and westLength > 0 then
                cached = { (nx - cx) / northLength, (ny - cy) / northLength,
                    (wx - cx) / westLength, (wy - cy) / westLength }
            end
        end
        axesCache[uiMapId] = cached
    end
    return cached or nil
end

--- How far north and west one world point lies of another. Needs a map there to know the axes.
---@return number? north yards, number? west yards
function Zones.Offset(uiMapId, from, to)
    local axes = axesOf(uiMapId)
    if not axes then
        return nil
    end
    local dx, dy = to.wx - from.wx, to.wy - from.wy
    return dx * axes[1] + dy * axes[2], dx * axes[3] + dy * axes[4]
end

--- Direction from one world point to another as the game measures facing: radians from north,
--- counter-clockwise.
---@return number? radians
function Zones.Bearing(uiMapId, from, to)
    local north, west = Zones.Offset(uiMapId, from, to)
    if not north or (north == 0 and west == 0) then
        return nil
    end
    return math.atan2(west, north)
end

--- Turns world points into 0-1 places on a map. Zone and continent maps are plain rectangles of
--- the world, so three points give the whole conversion, and a line of hundreds of points costs
--- no calls to the game.
---@return table? { continent, At = fun(wx, wy): x, y } nil for a map without world coordinates
function Zones.Projection(uiMapId)
    local continent, ox, oy = Zones.WorldOf(uiMapId, 30, 30)
    local continentA, ax, ay = Zones.WorldOf(uiMapId, 70, 30)
    local continentB, bx, by = Zones.WorldOf(uiMapId, 30, 70)
    if not continent or continentA ~= continent or continentB ~= continent then
        return nil -- the map of the whole world has no single set of coordinates
    end
    ax, ay, bx, by = (ax - ox) / 0.4, (ay - oy) / 0.4, (bx - ox) / 0.4, (by - oy) / 0.4
    local determinant = ax * by - ay * bx
    if determinant == 0 then
        return nil
    end
    return { continent = continent, At = function(wx, wy)
        local dx, dy = wx - ox, wy - oy
        return 0.3 + (dx * by - dy * bx) / determinant, 0.3 + (dy * ax - dx * ay) / determinant
    end }
end

--- How many yards a map is wide, nil for a map without world coordinates.
---@return number?
function Zones.MapWidth(uiMapId)
    local continent, ax, ay = Zones.WorldOf(uiMapId, 10, 50)
    local other, bx, by = Zones.WorldOf(uiMapId, 90, 50)
    if not continent or other ~= continent then
        return nil
    end
    return ns.Util.Distance(ax, ay, bx, by) / 0.8
end

local mapNameCache = {}

---@return string
function Zones.MapName(uiMapId)
    local name = mapNameCache[uiMapId]
    if not name then
        local info = C_Map.GetMapInfo(uiMapId)
        name = info and info.name or ("#" .. tostring(uiMapId))
        mapNameCache[uiMapId] = name
    end
    return name
end

local CONTINENT_TYPE = 2 -- Enum.UIMapType.Continent

--- The continent map a map belongs to, by walking up the parents.
---@return number? uiMapId
function Zones.ContinentMap(uiMapId)
    local mapId = uiMapId
    for _ = 1, 10 do
        local info = mapId and C_Map.GetMapInfo(mapId)
        if not info then
            return nil
        end
        if info.mapType == CONTINENT_TYPE then
            return mapId
        end
        mapId = info.parentMapID
    end
    return nil
end

--- A place on a continent map as the zone map there shows it.
---@param continentMapId number
---@param place table { continent, wx, wy, x, y } with x and y (0-100) on the continent map
---@return number uiMapId, number x, number y
function Zones.ToZoneMap(continentMapId, place)
    local zone = C_Map.GetMapInfoAtPosition and C_Map.GetMapInfoAtPosition(continentMapId, place.x / 100, place.y / 100)
    if zone and zone.mapID and zone.mapID ~= continentMapId and C_Map.GetMapPosFromWorldPos then
        local _, position = C_Map.GetMapPosFromWorldPos(place.continent, CreateVector2D(place.wx, place.wy), zone.mapID)
        if position then
            local x, y = position:GetXY()
            return zone.mapID, x * 100, y * 100
        end
    end
    return continentMapId, place.x, place.y
end

local flightCache = {} -- [continentMapId] = nodes

function Zones.InvalidateFlightNodes()
    wipe(flightCache)
end

--- Flight points on a continent that the player has discovered and may use.
---@param continentMapId number
---@param factionGroup string? "Horde" / "Alliance"
---@return table[] { name, continent, wx, wy, uiMapId, x, y }
function Zones.FlightNodes(continentMapId, factionGroup)
    local cached = flightCache[continentMapId]
    if cached then
        return cached
    end
    local nodes = {}
    local own = factionGroup == "Horde" and 1 or factionGroup == "Alliance" and 2 or nil
    local taxiMap = C_TaxiMap
    local list = taxiMap and taxiMap.GetTaxiNodesForMap and taxiMap.GetTaxiNodesForMap(continentMapId) or {}
    for _, info in ipairs(list) do
        -- Enum.FlightPathFaction: 0 neutral, 1 Horde, 2 Alliance.
        if not info.isUndiscovered and (info.faction == 0 or info.faction == own) and info.position then
            local continent, position = C_Map.GetWorldPosFromMapPos(continentMapId, info.position)
            if continent and position then
                local wx, wy = position:GetXY()
                local x, y = info.position:GetXY()
                local node = { name = info.name, continent = continent, wx = wx, wy = wy, x = x * 100, y = y * 100 }
                node.uiMapId, node.x, node.y = Zones.ToZoneMap(continentMapId, node)
                nodes[#nodes + 1] = node
            end
        end
    end
    if #list > 0 then -- right after login the client can still be without the list
        flightCache[continentMapId] = nodes
    end
    return nodes
end

--- Flight points of the player's faction on a map that the player has not learned yet.
---@param uiMapId number a continent or zone map
---@return table[] { nodeID, name, continent, wx, wy, uiMapId, x, y }
function Zones.UndiscoveredFlightNodes(uiMapId, factionGroup)
    local nodes = {}
    local own = factionGroup == "Horde" and 1 or factionGroup == "Alliance" and 2 or nil
    local taxiMap = C_TaxiMap
    local list = taxiMap and taxiMap.GetTaxiNodesForMap and taxiMap.GetTaxiNodesForMap(uiMapId) or {}
    for _, info in ipairs(list) do
        if info.isUndiscovered and (info.faction == 0 or info.faction == own) and info.position then
            local x, y = info.position:GetXY()
            local continent, wx, wy = Zones.ToWorld(uiMapId, x * 100, y * 100)
            if continent then
                nodes[#nodes + 1] = { nodeID = info.nodeID, name = info.name, continent = continent,
                    wx = wx, wy = wy, uiMapId = uiMapId, x = x * 100, y = y * 100 }
            end
        end
    end
    return nodes
end
