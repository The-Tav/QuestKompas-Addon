-- Where the game's own world map shows the quests in the log. QuestieDB does not know every
-- Forever quest, or not where every part of it is; the client does, once the quest is in the log.
-- Only used for what QuestieDB cannot place: one pin says less than a list of spawns.

local _, ns = ...
local QuestPins = ns.NewModule("QuestPins")

local ZONE_TYPE = 3 -- Enum.UIMapType.Zone

local pins = {} -- [questId] = { point = point, ready = boolean }

--- Takes the pins of the wanted quests from one map.
---@return boolean changed whether a quest got its first pin for this step
local function read(uiMapId, wanted)
    local changed = false
    for _, info in ipairs(C_QuestLog.GetQuestsOnMap(uiMapId) or {}) do
        local questId = info.questID
        if questId and wanted[questId] ~= nil and info.x and info.y then
            local x, y = info.x * 100, info.y * 100
            local continent, wx, wy = ns.Zones.ToWorld(uiMapId, x, y)
            if continent then
                changed = changed or pins[questId] == nil
                pins[questId] = { ready = wanted[questId], point = {
                    uiMapId = uiMapId, x = x, y = y, continent = continent, wx = wx, wy = wy } }
                wanted[questId] = nil
            end
        end
    end
    return changed
end

--- Reads the pins of the given quests: from the player's own map, and the rest of the continent
--- for those that are not on it. A quest the game shows nowhere has no pin.
---@param wanted table<number, boolean> [questId] = ready to turn in?; emptied as pins are found
---@param uiMapId number the player's map
---@param yield fun()?
---@return boolean changed whether quests can now be placed that could not before
function QuestPins.Refresh(wanted, uiMapId, yield)
    for questId, pin in pairs(pins) do
        -- The pin moves on when the quest does; one for another step is worse than none.
        if wanted[questId] ~= pin.ready then
            pins[questId] = nil
        end
    end
    if next(wanted) == nil or not C_QuestLog.GetQuestsOnMap then
        return false
    end
    local changed = read(uiMapId, wanted)
    local continentMap = next(wanted) ~= nil and C_Map.GetMapChildrenInfo and ns.Zones.ContinentMap(uiMapId)
    local zones = continentMap and C_Map.GetMapChildrenInfo(continentMap, ZONE_TYPE, true)
    for _, zone in ipairs(zones or {}) do
        if zone.mapID ~= uiMapId then
            changed = read(zone.mapID, wanted) or changed
        end
        if next(wanted) == nil then
            break
        end
        if yield then
            yield()
        end
    end
    return changed
end

--- The pin of a quest at this step, as a world point.
---@param questId number
---@param ready boolean ready to turn in?
---@return table? point
function QuestPins.Point(questId, ready)
    local pin = pins[questId]
    return pin and pin.ready == ready and pin.point or nil
end
