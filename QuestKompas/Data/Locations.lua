-- Turns QuestieDB entities (NPCs, objects, items, quest triggers) into world points we can
-- measure distances to. Points are cached per entity for the session.

local _, ns = ...
local Locations = ns.NewModule("Locations")

--- A creature with hundreds of spawns does not need hundreds of points to find the nearest
--- one; an even sample keeps the cost of scoring flat.
Locations.MAX_POINTS_PER_ENTITY = 80
--- What an item drops from is spread over more creatures and zones, so it takes more points to have some of them
--- wherever the player is.
Locations.MAX_POINTS_PER_ITEM = 400
--- What even more creatures have is found all over the world, now and then, and nowhere in particular.
Locations.MAX_ITEM_SOURCES = 100

local CAPITAL_OF = {
    [1453] = "Alliance", [1455] = "Alliance", [1457] = "Alliance", -- Stormwind City, Ironforge, Darnassus
    [1454] = "Horde", [1456] = "Horde", [1458] = "Horde",          -- Orgrimmar, Thunder Bluff, Undercity
}

local cache = { npc = {}, object = {}, item = {} }
local asked = {} -- [npcId] = { [itemId] = true }: what quests could have the player buy from whom

function Locations.InvalidateCache()
    for _, entityCache in pairs(cache) do
        wipe(entityCache)
    end
end

--- One place on a map as a world point.
---@param x number 0-100
---@param y number 0-100
---@param npcId number? who stands there; ns.People knows whether they stay
---@param label string? shown to the player, e.g. an NPC name
---@return table? point nil on a map without a place in the world
function Locations.Point(uiMapId, x, y, npcId, label)
    local continent, wx, wy = ns.Zones.ToWorld(uiMapId, x, y)
    return continent and { uiMapId = uiMapId, x = x, y = y, continent = continent, wx = wx, wy = wy,
        npcId = npcId, label = label } or nil
end

--- Converts a QuestieDB spawn list ({[areaId] = {{x, y, phase?}, ...}}) to world points.
--- Instance sentinels (-1, -1) and areas without a map are skipped.
---@param spawns table?
---@param out table list to append to
---@param label string? shown to the player, e.g. an NPC name
---@param height number? world yards, only known where it matters (ns.Tips)
---@param npcId number?
local function appendSpawns(spawns, out, label, height, npcId)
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
                    local place = Locations.Point(uiMapId, x, y, npcId, label)
                    if place then
                        place.wz = height
                        out[#out + 1] = place
                    end
                end
            end
        end
    end
    return out
end

--- An even share of the points when there are very many; `total` says how many there were.
---@param limit number? how many to keep
local function sample(points, limit)
    limit = limit or Locations.MAX_POINTS_PER_ENTITY
    if #points <= limit then
        return points
    end
    local sampled, step = { total = points.total or #points }, #points / limit
    for i = 0, limit - 1 do
        sampled[#sampled + 1] = points[math.floor(i * step) + 1]
    end
    return sampled
end

--- Every spawn, neither sampled nor cached: for counting creatures (ns.Farming).
---@return table[] points
function Locations.AllForNpc(npcId)
    return appendSpawns(ns.Database.NpcSpawns(npcId), {}, ns.Database.NpcName(npcId), nil, npcId)
end

--- Somebody is out of a thing, or has it again.
function Locations.StockChanged()
    wipe(cache.item)
end

--- What the quests looked at since login could have the player buy from an NPC.
---@return number[] itemIds
function Locations.BoughtFrom(npcId)
    local itemIds = {}
    for itemId in pairs(asked[npcId] or {}) do
        itemIds[#itemIds + 1] = itemId
    end
    table.sort(itemIds)
    return itemIds
end

--- The player met an NPC somewhere new.
function Locations.Forget(npcId)
    cache.npc[npcId] = nil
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
            ns.Tips.NPCS[npcId], npcId))
        if #points == 0 then
            points = ns.People.Places(npcId) -- not in the data, but the player has met them
        end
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
    out.total = (out.total or 0) + (points.total or #points)
    for i = 1, #points do
        out[#out + 1] = points[i]
    end
end

--- The vendors who sell a thing to the player's side; every one of them, since it is the nearest that counts.
--- Those who walk around only when nobody else has it, and not those who had none of it a while ago. The points
--- are marked `sold`: one visit is enough, however many it takes. When merchants run out of it, they are `scarce`.
local function forBuying(itemId)
    local points, walking = {}, {}
    local scarce = ns.People.IsScarce(itemId) or nil
    for _, npcId in ipairs(Locations.OwnGivers({ ns.Database.ItemVendors(itemId) })) do
        asked[npcId] = asked[npcId] or {}
        asked[npcId][itemId] = true
        for _, point in ipairs(ns.People.IsOut(npcId, itemId) and {} or Locations.ForNpc(npcId)) do
            local counter = { sold = true, scarce = scarce, itemId = itemId }
            for key, value in pairs(point) do
                counter[key] = value
            end
            local list = ns.People.Round(point) and walking or points
            list[#list + 1] = counter
        end
    end
    return #points > 0 and points or walking
end

--- Whether there is somebody to buy from on every continent where the thing can also be found.
local function soldWherever(found, counters)
    local sold = {}
    for _, point in ipairs(counters) do
        sold[point.continent] = true
    end
    for _, point in ipairs(found) do
        if not sold[point.continent] then
            return false
        end
    end
    return #counters > 0
end

--- Where an item drops (creatures and objects), or where it is bought when that is easier.
---@return table[] points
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
        local counters = forBuying(itemId)
        if soldWherever(points, counters) then
            points = counters
        elseif not all then
            points = sample(points, Locations.MAX_POINTS_PER_ITEM)
        end
        if not all then
            cache.item[itemId] = points
        end
    end
    return points
end

--- The NPCs among quest givers or finishers that deal with the player. Some quests are given by
--- somebody in every capital, the other side's too.
---@param givers table? {npcIds?, objectIds?, itemIds?}
---@return number[] npcIds
function Locations.OwnGivers(givers)
    local own, faction = {}, ns.PlayerState.state.faction
    for _, npcId in ipairs(givers and givers[1] or {}) do
        if not ns.Database.IsEnemy(npcId, faction) then
            own[#own + 1] = npcId
        end
    end
    return own
end

--- Quest givers or finishers: {npcIds?, objectIds?, itemIds?}. Item starters are skipped:
--- an item that starts a quest drops somewhere and is not a place to walk to on purpose.
--- Neither is the other side's capital, whoever stands there: a few quests are open to both sides, and their giver
--- greets everybody, but the guards do not.
---@return table[] points
function Locations.ForQuestGivers(givers)
    local points, faction = {}, ns.PlayerState.state.faction
    if not givers then
        return points
    end
    local function append(places)
        for i = 1, #places do
            local side = CAPITAL_OF[places[i].uiMapId]
            if not side or side == faction then
                points[#points + 1] = places[i]
            end
        end
    end
    for _, npcId in ipairs(Locations.OwnGivers(givers)) do
        append(Locations.ForNpc(npcId))
    end
    for _, objectId in ipairs(givers[2] or {}) do
        append(Locations.ForObject(objectId))
    end
    return points
end

--- Raw spawn lists inside quest data (triggerEnd, extraObjectives) are not cached per entity.
---@return table[] points
function Locations.ForSpawnList(spawns, label, all)
    local points = appendSpawns(spawns, {}, label)
    return all and points or sample(points)
end
