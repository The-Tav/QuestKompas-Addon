-- The game's own list of quests it offers on a map (the "!" on Blizzard's world map), read
-- from C_QuestLine. This is live data from the client, so it fills gaps in QuestieDB for
-- Forever's new content: a quest the game offers here is available, whatever the database says.
-- The map data loads asynchronously: request it, then read it on QUESTLINE_UPDATE.

local _, ns = ...
local Offers = ns.NewModule("Offers")

local byMap = {} -- [uiMapId] = { [questId] = offer }
local requested = {}

---@class QuestOffer
---@field questId number
---@field name string
---@field uiMapId number
---@field x number 0-100
---@field y number 0-100

--- Asks the client to load the offers for a map. Cheap; the answer comes as QUESTLINE_UPDATE.
function Offers.Request(uiMapId)
    if uiMapId and C_QuestLine and C_QuestLine.RequestQuestLinesForMap then
        requested[uiMapId] = true
        C_QuestLine.RequestQuestLinesForMap(uiMapId)
    end
end

--- Reads the offers for every requested map. Returns true when something changed.
---@return boolean
function Offers.Refresh()
    if not (C_QuestLine and C_QuestLine.GetAvailableQuestLines) then
        return false
    end
    local changed = false
    for uiMapId in pairs(requested) do
        local offers = {}
        for _, info in ipairs(C_QuestLine.GetAvailableQuestLines(uiMapId) or {}) do
            if info.questID and info.x and info.y and not info.isHidden then
                offers[info.questID] = {
                    questId = info.questID, name = info.questName, uiMapId = uiMapId,
                    x = info.x * 100, y = info.y * 100,
                }
            end
        end
        local old = byMap[uiMapId] or {}
        for questId in pairs(offers) do
            if not old[questId] then changed = true end
        end
        for questId in pairs(old) do
            if not offers[questId] then changed = true end
        end
        byMap[uiMapId] = offers
    end
    return changed
end

--- Every offer read so far, one per quest.
---@return table<number, QuestOffer>
function Offers.All()
    local all = {}
    for _, offers in pairs(byMap) do
        for questId, offer in pairs(offers) do
            all[questId] = offer
        end
    end
    return all
end

---@return table<number, QuestOffer>
function Offers.ForMap(uiMapId)
    return byMap[uiMapId] or {}
end

--- The offer's spot as a world point, like ns.Locations makes them.
---@return table? point
function Offers.Point(offer)
    local continent, wx, wy = ns.Zones.ToWorld(offer.uiMapId, offer.x, offer.y)
    if not continent then
        return nil
    end
    return { uiMapId = offer.uiMapId, x = offer.x, y = offer.y, continent = continent, wx = wx, wy = wy }
end
