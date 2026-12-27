-- Where the useful NPCs stand: innkeepers, class trainers, flight masters, vendors and those who
-- repair. Read once from QuestieDB (NPC flags and titles), spread over frames, for ns.Hearth, ns.Town
-- and ns.FlightPoints. The quest givers the player has dealt with before are among them, as "met".
--
-- What the player has seen a merchant sell counts for more than the data (ns.People), and so does
-- somebody who stays in one place over somebody who has to be looked for.

local _, ns = ...
local Services = ns.NewModule("Services")

local Util = ns.Util

Services.SCAN_BUDGET_MS = 3
-- What a vendor who walks around costs, in yards: about as far as one gets while looking for them.
Services.WALKER_YARDS = 200
Services.STOP_YARDS = 100 -- and one more stop, when somebody else sells the other thing too

-- What a merchant's window tells about.
local AT_MERCHANTS = { "vendor", "repair", "food", "drink", "arrows", "shots" }

local places          -- [service] = { { npcId, point, walks }, ... }, once scanned
local offered         -- [service] = { [npcId] = true }
local routine, scanFrame

local function letterOf(factionGroup)
    return factionGroup == "Horde" and "H" or factionGroup == "Alliance" and "A" or nil
end

--- The NPCs of completed quests, those that are always found in the same place.
---@param questIds number[]
---@return table[] places
local function met(questIds, yield)
    local list, seen = {}, {}
    for _, questId in ipairs(questIds) do
        for _, npcId in ipairs(ns.Database.QuestNpcs(questId)) do
            if not seen[npcId] then
                seen[npcId] = true
                local points = ns.Locations.ForNpc(npcId)
                if #points == 1 and not ns.People.Round(points[1]) then
                    list[#list + 1] = { npcId = npcId, point = points[1] }
                end
            end
        end
        yield()
    end
    return list
end

--- What the player saw a merchant sell goes in, and what they do not have after all goes out.
local function correct(npcId)
    local sells = ns.People.Sells(npcId)
    for _, service in ipairs(AT_MERCHANTS) do
        local list, by = places[service] or {}, offered[service] or {}
        places[service], offered[service] = list, by
        if sells[service] and not by[npcId] then
            for _, point in ipairs(ns.Locations.ForNpc(npcId)) do
                list[#list + 1] = { npcId = npcId, point = point, walks = ns.People.Round(point) ~= nil }
            end
            by[npcId] = true
        elseif not sells[service] and by[npcId] then
            for index = #list, 1, -1 do
                if list[index].npcId == npcId then
                    table.remove(list, index)
                end
            end
            by[npcId] = nil
        end
        for _, place in ipairs(list) do
            if place.npcId == npcId then
                place.walks = ns.People.Round(place.point) ~= nil -- they may just have been met elsewhere
            end
        end
    end
end

--- Starts the scan. Safe to call again; it only runs once.
---@param factionGroup string? "Horde" | "Alliance"
---@param classToken string? English class token from UnitClass, e.g. "WARRIOR"
---@param completed table<number, boolean> the quests the player has done
function Services.Scan(factionGroup, classToken, completed)
    local letter = letterOf(factionGroup)
    if places or routine or not letter then
        return
    end
    local questIds = {} -- a copy: the set changes when a quest is turned in during the scan
    for questId in pairs(completed) do
        questIds[#questIds + 1] = questId
    end
    routine = coroutine.create(function()
        local deadline = debugprofilestop() + Services.SCAN_BUDGET_MS
        local function yield()
            if debugprofilestop() > deadline then
                coroutine.yield()
                deadline = debugprofilestop() + Services.SCAN_BUDGET_MS
            end
        end
        local found = {}
        for service, npcIds in pairs(ns.Database.ServiceNpcs(letter, classToken, yield)) do
            local list = {}
            for _, npcId in ipairs(npcIds) do
                yield()
                for _, point in ipairs(ns.Locations.ForNpc(npcId)) do
                    list[#list + 1] = { npcId = npcId, point = point, walks = ns.People.Round(point) ~= nil }
                end
            end
            found[service] = list
        end
        found.met = met(questIds, yield)
        return found
    end)
    scanFrame = scanFrame or CreateFrame("Frame")
    scanFrame:SetScript("OnUpdate", function(self)
        local ok, result = coroutine.resume(routine)
        if not ok or coroutine.status(routine) == "dead" then
            places, offered = ok and result or {}, {}
            if not ok then
                Util.Debug("Service scan failed: " .. tostring(result))
            end
            for service, list in pairs(places) do
                offered[service] = {}
                for _, place in ipairs(list) do
                    offered[service][place.npcId] = true
                end
            end
            for _, npcId in ipairs(ns.People.Merchants(letter)) do
                correct(npcId)
            end
            routine = nil
            self:SetScript("OnUpdate", nil)
        end
    end)
end

---@return boolean
function Services.IsReady()
    return places ~= nil
end

--- Everybody of a service.
---@return table[] places { npcId, point }
function Services.All(service)
    return places and places[service] or {}
end

--- The nearest NPC of a service on the same continent.
---@param service string "innkeeper", "trainer", "flightmaster", "repair", "vendor", "food", "drink",
---        "arrows", "shots" or "met"
---@param from table { continent, wx, wy }
---@return table? place { npcId, point }, number? yards
function Services.Nearest(service, from)
    local best, bestDistance
    for _, place in ipairs(places and places[service] or {}) do
        local point = place.point
        if point.continent == from.continent then
            local distance = Util.Distance(point.wx, point.wy, from.wx, from.wy)
            if not bestDistance or distance < bestDistance then
                best, bestDistance = place, distance
            end
        end
    end
    return best, bestDistance
end

--- Who to go to. The nearest one, but somebody who stays in one place rather than somebody who walks
--- around, and one for two things rather than two.
---@param service string
---@param also string? another service the player needs now
---@param from table { continent, wx, wy }
---@param isAllowed (fun(place: table, yards: number): boolean)? none, and everybody is
---@return table? place { npcId, point, walks }, number? yards
function Services.Choose(service, also, from, isAllowed)
    local best, bestYards, bestCost
    for _, place in ipairs(places and places[service] or {}) do
        local point = place.point
        if point.continent == from.continent then
            local yards = Util.Distance(point.wx, point.wy, from.wx, from.wy)
            local cost = yards + (place.walks and Services.WALKER_YARDS or 0)
                + (also and not Services.Is(also, place.npcId) and Services.STOP_YARDS or 0)
            if (not best or cost < bestCost) and (not isAllowed or isAllowed(place, yards)) then
                best, bestYards, bestCost = place, yards, cost
            end
        end
    end
    return best, bestYards
end

---@return boolean
function Services.Is(service, npcId)
    return offered ~= nil and offered[service] ~= nil and offered[service][npcId] == true
end

--- The player looks at a merchant's goods. What is not for sale here is not looked for here again.
---@param factionGroup string? "Horde" | "Alliance"
function Services.MerchantOpened(factionGroup)
    ns.People.SeeGoods(letterOf(factionGroup), function(npcId)
        if places then
            correct(npcId)
        end
    end)
end
