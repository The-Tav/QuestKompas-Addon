-- The game's own list of quests it offers on a map (the "!" on Blizzard's world map), read
-- from C_QuestLine. This is live data from the client, so it fills gaps in QuestieDB for
-- Forever's new content: a quest the game offers here is available, whatever the database says.
-- The map data loads asynchronously: request it, then read it on QUESTLINE_UPDATE.
--
-- Whoever the player talks to says it too: those offers are heard in the dialog itself.

local _, ns = ...
local Offers = ns.NewModule("Offers")

local byMap = {} -- [uiMapId] = { [questId] = offer }
local requested = {}
local heard = {} -- [questId] = offer, with who said so in `from`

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

--- Who the player talks to; nil when the game keeps it to itself.
local function speaker()
    local guid = UnitGUID("npc")
    return not (issecretvalue and issecretvalue(guid)) and guid or nil
end

local function isPlayer(unit)
    local answer = UnitIsPlayer(unit)
    return not (issecretvalue and issecretvalue(answer)) and answer == true
end

--- Remembers what somebody offers, at the spot where the player stands.
---@param offers table[] { questId, name }
---@param isAll boolean everything they have to offer: what they no longer do is forgotten
---@return boolean changed
local function hear(offers, isAll)
    local player, from = ns.Zones.GetPlayerPosition(), speaker()
    local changed, still = false, {}
    for _, offer in ipairs(player and offers or {}) do
        local questId = offer.questId
        if questId and questId > 0 then
            still[questId] = true
            if not heard[questId] then
                heard[questId] = { questId = questId, name = offer.name, uiMapId = player.uiMapId,
                    x = player.x, y = player.y, from = from }
                changed = true
            end
        end
    end
    for questId, offer in pairs(heard) do
        if isAll and from and offer.from == from and not still[questId] then
            heard[questId], changed = nil, true
        end
    end
    return changed
end

--- Somebody with more to say than quests. Grey and repeatable quests are not worth hearing about.
---@return boolean changed
function Offers.HearGossip()
    local offers = {}
    for _, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
        if not (quest.isTrivial or quest.repeatable or quest.isIgnored) then
            offers[#offers + 1] = { questId = quest.questID, name = quest.title }
        end
    end
    return hear(offers, true)
end

--- Somebody with nothing but quests.
---@return boolean changed
function Offers.HearGreeting()
    local offers = {}
    for index = 1, GetNumAvailableQuests() or 0 do
        local isTrivial, _, isRepeatable, _, questId = GetAvailableQuestInfo(index)
        if not (isTrivial or isRepeatable) then
            offers[#offers + 1] = { questId = questId, name = GetAvailableTitle(index) }
        end
    end
    return hear(offers, true)
end

--- One quest is offered: by whoever has only that one, or picked from a list.
---@param startItemId number? the item it begins with: then it is not offered here
---@return boolean changed
function Offers.HearQuest(startItemId)
    local questId = GetQuestID()
    if startItemId and startItemId ~= 0 or not questId or questId <= 0 or C_QuestLog.IsQuestTrivial(questId)
        or C_QuestLog.IsRepeatableQuest(questId) or isPlayer("questnpc") or isPlayer("npc") then
        return false -- grey, or shared by another player
    end
    return hear({ { questId = questId, name = GetTitleText() } }, false)
end

--- Every offer read so far, one per quest.
---@return table<number, QuestOffer>
function Offers.All()
    local all = {}
    for questId, offer in pairs(heard) do
        all[questId] = offer
    end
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
