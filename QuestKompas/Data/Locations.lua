-- Turns QuestieDB entities (NPCs, objects, items, quest triggers) into world points we can
-- measure distances to. Points are cached per entity for the session.

local _, ns = ...
local Locations = ns.NewModule("Locations")

--- A creature with hundreds of spawns does not need hundreds of points to find the nearest
--- one; an even sample keeps the cost of scoring flat.
Locations.MAX_POINTS_PER_ENTITY = 80
--- Items can drop from many creatures; only the first sources are worth walking to.
Locations.MAX_ITEM_SOURCES = 12

local cache = { npc = {}, object = {}, item = {} }

function Locations.InvalidateCache()
    for _, entityCache in pairs(cache) do
        wipe(entityCache)
    end
end

--- Converts a QuestieDB spawn list ({[areaId] = {{x, y, phase?}, ...}}) to world points.
--- Instance sentinels (-1, -1) and areas without a map are skipped.
---@param spawns table?
---@param out table list to append to
---@param label string? shown to the player, e.g. an NPC name
---@param height number? world yards, only known where it matters (ns.Tips)
local function appendSpawns(spawns, out, label, height)
    if not spawns then
        return out
    end
    for areaId, coordinates in pairs(spawns) do
        local uiMapId = ns.Zones.UiMapForArea(areaId)
        if uiMapId and type(coordinates) == "table" then
            for i = 1, #coordinates do
                local point = coordinates[i]
                local x, y = point[1], point[2]
                if x and y and x >= 0 and y >= 0 then
                    local continent, wx, wy = ns.Zones.ToWorld(uiMapId, x, y)
                    if continent then
                        out[#out + 1] = {
                            uiMapId = uiMapId, x = x, y = y,
                            continent = continent, wx = wx, wy = wy, wz = height,
                            label = label,
                        }
                    end
                end
            end
        end
    end
    return out
end

local function sample(points)
    local limit = Locations.MAX_POINTS_PER_ENTITY
    if #points <= limit then
        return points
    end
    local sampled, step = {}, #points / limit
    for i = 0, limit - 1 do
        sampled[#sampled + 1] = points[math.floor(i * step) + 1]
    end
    return sampled
end

--- Every spawn, neither sampled nor cached: for counting creatures (ns.Farming).
---@return table[] points
function Locations.AllForNpc(npcId)
    return appendSpawns(ns.Database.NpcSpawns(npcId), {}, ns.Database.NpcName(npcId))
end

---@param all boolean? every one of them, not a sample; here and below for looking closely at one place
---@return table[] points
function Locations.ForNpc(npcId, all)
    if all then
        return Locations.AllForNpc(npcId)
    end
    local points = cache.npc[npcId]
    if not points then
        points = sample(appendSpawns(ns.Database.NpcSpawns(npcId), {}, ns.Database.NpcName(npcId),
            ns.Tips.NPCS[npcId]))
        cache.npc[npcId] = points
    end
    return points
end

---@return table[] points
function Locations.ForObject(objectId, all)
    if all then
        return appendSpawns(ns.Database.ObjectSpawns(objectId), {}, ns.Database.ObjectName(objectId))
    end
    local points = cache.object[objectId]
    if not points then
        points = sample(appendSpawns(ns.Database.ObjectSpawns(objectId), {}, ns.Database.ObjectName(objectId),
            ns.Tips.OBJECTS[objectId]))
        cache.object[objectId] = points
    end
    return points
end

local function appendAll(out, points)
    for i = 1, #points do
        out[#out + 1] = points[i]
    end
end

---@return table[] points where the item drops (creatures and objects)
function Locations.ForItem(itemId, all)
    local points = not all and cache.item[itemId]
    if not points then
        points = {}
        local npcIds, objectIds = ns.Database.ItemSources(itemId)
        local budget = Locations.MAX_ITEM_SOURCES
        for _, npcId in ipairs(npcIds or {}) do
            if budget <= 0 then break end
            appendAll(points, Locations.ForNpc(npcId, all))
            budget = budget - 1
        end
        for _, objectId in ipairs(objectIds or {}) do
            if budget <= 0 then break end
            appendAll(points, Locations.ForObject(objectId, all))
            budget = budget - 1
        end
        if not all then
            points = sample(points)
            cache.item[itemId] = points
        end
    end
    return points
end

--- Quest givers or finishers: {npcIds?, objectIds?, itemIds?}. Item starters are skipped:
--- an item that starts a quest drops somewhere and is not a place to walk to on purpose.
---@return table[] points
function Locations.ForQuestGivers(givers)
    local points = {}
    if not givers then
        return points
    end
    for _, npcId in ipairs(givers[1] or {}) do
        appendAll(points, Locations.ForNpc(npcId))
    end
    for _, objectId in ipairs(givers[2] or {}) do
        appendAll(points, Locations.ForObject(objectId))
    end
    return points
end

--- Raw spawn lists inside quest data (triggerEnd, extraObjectives) are not cached per entity.
---@return table[] points
function Locations.ForSpawnList(spawns, label, all)
    local points = appendSpawns(spawns, {}, label)
    return all and points or sample(points)
end
