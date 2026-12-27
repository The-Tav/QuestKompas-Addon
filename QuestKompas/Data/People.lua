-- NPCs do not all stand where QuestieDB says: it has the one place where the game puts them. Some then
-- walk a round, through town or along a road, and are found anywhere on it. Forever has moved others.
--
-- So this knows two things about an NPC. Where they may be: the round QuestieDB has for them, and every
-- other place where the player has talked to them. And what a merchant really sells, as seen in the
-- merchant's window, and what they had none of. Both are remembered for all characters on the account.

local _, ns = ...
local People = ns.NewModule("People")

local Util = ns.Util

People.WALKS_YARDS = 15     -- whoever gets further than this from their place has to be looked for
People.STEP_YARDS = 15      -- how close together the places on a round are
People.OWN_YARDS = 30       -- a round that comes this close to somebody's place is theirs
People.SAME_YARDS = 20      -- met this close to where they are known to be: nothing new
People.MAX_PLACES = 8       -- remembered for each NPC, the newest first
People.LOOK_SECONDS = 0.5   -- between two looks at a merchant's goods while the game is still loading them
People.LOOKS = 6
People.RESTOCK_SECONDS = 2 * 3600 -- how long somebody without a thing is left alone; the game never says

local PROJECTILE, SHOT = 6, 3 -- item class and one of its subclasses, see Enum.ItemClass
local SPELL_DRINK, SPELL_FOOD = 430, 433 -- the spells behind all food and drink share these names

---@type table<number, table> [npcId] = { places = { { uiMapId, x, y }, ... }?, sells = { [service] = true }?,
---  name?, sides = { [faction letter] = true }, out = { [itemId] = time }?, few = { [itemId] = true }? }
local saved = {}
local restockAt = math.huge -- when somebody may have a thing again
local rounds = {}           -- [npcId .. place] = spots, or false for somebody who stays

---@param savedTable table QuestKompasDB.people
function People.Initialize(savedTable)
    saved, rounds, restockAt = savedTable, {}, 0
end

function People.InvalidateCache()
    rounds = {}
end

local function distance(a, b)
    return Util.Distance(a.wx, a.wy, b.wx, b.wy)
end

local function nearest(points, place)
    local yards = math.huge
    for _, point in ipairs(points) do
        if point.continent == place.continent then
            yards = math.min(yards, distance(point, place))
        end
    end
    return yards
end

-- Where they are ---------------------------------------------------------------------------------

--- Where the player has talked to an NPC, apart from where QuestieDB has them.
---@return table[] points like those of ns.Locations
function People.Places(npcId)
    local points, known = {}, saved[npcId]
    for _, place in ipairs(known and known.places or {}) do
        local point = ns.Locations.Point(place[1], place[2], place[3], npcId, People.Name(npcId))
        if point then
            point.met = true
            points[#points + 1] = point
        end
    end
    return points
end

---@return string?
function People.Name(npcId)
    return ns.Database.NpcName(npcId) or saved[npcId] and saved[npcId].name
end

--- Adds a way somebody walks, as places STEP_YARDS apart. The way back is often the way out, so what
--- is there already is left out.
local function addWay(spots, uiMapId, way, npcId, name)
    local last
    for _, corner in ipairs(way) do
        local to = ns.Locations.Point(uiMapId, corner[1], corner[2], npcId, name)
        local steps = to and last and math.max(1, math.ceil(distance(last, to) / People.STEP_YARDS)) or 1
        for step = 1, to and steps or 0 do
            local share = step / steps
            local spot = step == steps and to or ns.Locations.Point(uiMapId, last.x + (to.x - last.x) * share,
                last.y + (to.y - last.y) * share, npcId, name)
            if spot and nearest(spots, spot) >= People.STEP_YARDS / 2 then
                spots[#spots + 1] = spot
            end
        end
        last = to or last
    end
end

local function findRound(place)
    local npcId, name = place.npcId, place.label
    local homes = ns.Locations.ForNpc(npcId)
    -- With one place it is all about the same one. Somebody QuestieDB does not know is taken to be one, too.
    local alone = #homes <= 1 or homes[1].met
    local spots = {}
    for areaId, ways in pairs(ns.Database.NpcWaypoints(npcId) or {}) do
        local uiMapId = ns.Zones.UiMapForArea(areaId)
        for _, way in ipairs(uiMapId and ways or {}) do
            local walked = {}
            addWay(walked, uiMapId, way, npcId, name)
            if alone or nearest(walked, place) <= People.OWN_YARDS then
                for _, spot in ipairs(walked) do
                    spots[#spots + 1] = spot
                end
            end
        end
    end
    for _, met in ipairs(People.Places(npcId)) do
        if alone or distance(met, place) <= nearest(homes, met) then
            spots[#spots + 1] = met
        end
    end
    local round, far = { place }, 0
    for _, spot in ipairs(spots) do
        if spot.continent == place.continent and distance(spot, place) > 0 then
            round[#round + 1], far = spot, math.max(far, distance(spot, place))
        end
    end
    return far > People.WALKS_YARDS and round or nil
end

--- Everywhere somebody may be who does not stay in one place.
---@param place table a point of an NPC, from ns.Locations
---@return table[]? spots nil when they are found where the point is, and for what is no NPC
function People.Round(place)
    if not place.npcId then
        return nil
    end
    local key = ("%d:%d:%d"):format(place.npcId, place.wx, place.wy)
    if rounds[key] == nil then
        rounds[key] = findRound(place) or false
    end
    return rounds[key] or nil
end

local function record(npcId)
    local known = saved[npcId] or {}
    saved[npcId] = known
    if not ns.Database.NpcName(npcId) then
        local name = UnitName("npc")
        known.name = not Util.IsSecret(name) and name or known.name
    end
    return known
end

--- The player talks to somebody, so that is where they are. Remembered when it is news.
---@return boolean found whether nobody knew where to find them until now
function People.Met()
    local npcId, player = Util.NpcId("npc"), ns.Zones.GetPlayerPosition()
    if not npcId or not player then
        return false
    end
    local homes = ns.Locations.ForNpc(npcId, true)
    local inData = #homes > 0
    for _, home in ipairs(inData and homes or People.Places(npcId)) do
        if nearest(People.Round(home) or { home }, player) <= People.SAME_YARDS then
            return false
        end
    end
    local known = record(npcId)
    known.places = known.places or {}
    table.insert(known.places, 1, { player.uiMapId, player.x, player.y })
    known.places[People.MAX_PLACES + 1] = nil
    rounds = {}
    ns.Locations.Forget(npcId)
    return not inData
end

-- What they sell ---------------------------------------------------------------------------------

--- What kind of supplies an item is.
---@return string? kind "food", "drink", "arrows" or "shots"; nil for anything else
function People.SupplyKind(itemId)
    local item, spell = C_Item, C_Spell
    if item and item.GetItemInfoInstant then
        local class, subclass = select(6, item.GetItemInfoInstant(itemId))
        if class == PROJECTILE then
            return subclass == SHOT and "shots" or "arrows"
        end
    end
    local use = item and item.GetItemSpell and item.GetItemSpell(itemId)
    if use and spell and spell.GetSpellName then
        return use == spell.GetSpellName(SPELL_FOOD) and "food" or use == spell.GetSpellName(SPELL_DRINK) and "drink"
            or nil
    end
end

--- One look at the open merchant's goods.
---@return table<string, boolean>? sells nil when the game is still loading some of them
local function readGoods()
    local sells = { vendor = true, repair = CanMerchantRepair() == true or nil }
    for index = 1, GetMerchantNumItems() or 0 do
        local itemId = GetMerchantItemID(index)
        if itemId and not C_Item.GetItemInfo(itemId) then
            return nil
        end
        local kind = itemId and People.SupplyKind(itemId)
        if kind then
            sells[kind] = true
        end
    end
    return sells
end

--- A merchant's window opened: what they sell from now on counts for more than the data.
---@param side string? "A" | "H", the player's faction
---@param done fun(npcId: number) when it is known
function People.SeeGoods(side, done)
    local npcId = Util.NpcId("npc")
    if not (npcId and side and GetMerchantNumItems and GetMerchantItemID) then
        return
    end
    local looks = 0
    local function look()
        looks = looks + 1
        if Util.NpcId("npc") ~= npcId or (GetMerchantNumItems() or 0) == 0 then
            return -- gone, or nothing to see
        end
        local sells = readGoods()
        if sells then
            local known = record(npcId)
            known.sells, known.sides = sells, known.sides or {}
            known.sides[side] = true
            done(npcId)
        elseif looks < People.LOOKS then
            C_Timer.After(People.LOOK_SECONDS, look)
        end
    end
    look()
end

--- What the player has seen a merchant sell.
---@return table<string, boolean>? sells by service, nil when they have not been there
function People.Sells(npcId)
    return saved[npcId] and saved[npcId].sells
end

--- Whether somebody had none of a thing a short while ago.
---@return boolean
function People.IsOut(npcId, itemId)
    local since = saved[npcId] and saved[npcId].out and saved[npcId].out[itemId]
    return since ~= nil and time() - since < People.RESTOCK_SECONDS
end

--- Whether a thing is one that merchants have only a few of, or were without: going there may be in vain.
---@return boolean
function People.IsScarce(itemId)
    if ns.Tips.SCARCE[itemId] then
        return true
    end
    for _, known in pairs(saved) do
        if known.few and known.few[itemId] then
            return true
        end
    end
    return false
end

--- Notes which things a merchant has.
---@param itemIds number[] those that count
---@param stock table<number, number> [itemId] = how many there are, -1 for any number
---@return number[] gone what they have run out of since the last look
---@return boolean changed whether there is any news at all
function People.SeeStock(npcId, itemIds, stock)
    local gone, changed = {}, false
    for _, itemId in ipairs(itemIds) do
        local known, count = record(npcId), stock[itemId] or 0
        known.out, known.few = known.out or {}, known.few or {}
        local wasOut, wasFew = People.IsOut(npcId, itemId), known.few[itemId]
        known.out[itemId] = count == 0 and time() or nil
        known.few[itemId] = count >= 0 or nil
        if count == 0 and not wasOut then
            gone[#gone + 1] = itemId
        end
        changed = changed or wasOut ~= (count == 0) or wasFew ~= known.few[itemId]
    end
    restockAt = 0
    return gone, changed
end

--- Whether somebody who was without a thing may have it again by now. Says so once.
---@return boolean
function People.Restocked()
    local now = time()
    if now < restockAt then
        return false
    end
    local due
    due, restockAt = false, math.huge
    for _, known in pairs(saved) do
        for itemId, since in pairs(known.out or {}) do
            if now - since >= People.RESTOCK_SECONDS then
                due, known.out[itemId] = true, nil
            else
                restockAt = math.min(restockAt, since + People.RESTOCK_SECONDS)
            end
        end
    end
    return due
end

--- The merchants players of a faction have been at.
---@param side string "A" | "H"
---@return number[] npcIds
function People.Merchants(side)
    local npcIds = {}
    for npcId, known in pairs(saved) do
        if known.sells and known.sides and known.sides[side] then
            npcIds[#npcIds + 1] = npcId
        end
    end
    table.sort(npcIds)
    return npcIds
end
