-- Where the useful NPCs stand: innkeepers, class trainers, flight masters, vendors and those who
-- repair. Read once from QuestieDB (NPC flags and titles), spread over frames, for ns.Hearth, ns.Town
-- and ns.FlightPoints. The quest givers the player has dealt with before are among them, as "met".

local _, ns = ...
local Services = ns.NewModule("Services")

local Util = ns.Util

Services.SCAN_BUDGET_MS = 3

local places          -- [service] = { { npcId, point }, ... }, once scanned
local routine, scanFrame

--- The NPCs of completed quests, those that always stand in the same place.
---@param questIds number[]
---@return table[] places
local function met(questIds, yield)
    local list, seen = {}, {}
    for _, questId in ipairs(questIds) do
        for _, npcId in ipairs(ns.Database.QuestNpcs(questId)) do
            if not seen[npcId] then
                seen[npcId] = true
                local points = ns.Locations.ForNpc(npcId)
                if #points == 1 then
                    list[#list + 1] = { npcId = npcId, point = points[1] }
                end
            end
        end
        yield()
    end
    return list
end

--- Starts the scan. Safe to call again; it only runs once.
---@param factionGroup string? "Horde" | "Alliance"
---@param classToken string? English class token from UnitClass, e.g. "WARRIOR"
---@param completed table<number, boolean> the quests the player has done
function Services.Scan(factionGroup, classToken, completed)
    local letter = factionGroup == "Horde" and "H" or factionGroup == "Alliance" and "A" or nil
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
                    list[#list + 1] = { npcId = npcId, point = point }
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
            places = ok and result or {}
            if not ok then
                Util.Debug("Service scan failed: " .. tostring(result))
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

---@return boolean
function Services.Is(service, npcId)
    for _, place in ipairs(places and places[service] or {}) do
        if place.npcId == npcId then
            return true
        end
    end
    return false
end
