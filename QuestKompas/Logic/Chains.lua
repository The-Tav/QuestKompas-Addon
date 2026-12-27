-- What a quest leads to. For some quests QuestieDB names the one that follows; for the others only the
-- later quest says what it waits for. So the links are turned round once: a pass over every quest,
-- spread over frames, and not before somebody asks (Logic/Cleanup.lua).

local _, ns = ...
local Chains = ns.NewModule("Chains")

Chains.SCAN_BUDGET_MS = 3

local after            -- [questId] = questId[]: the quests that come after it, once read
local routine, scanFrame

local function read()
    local links = {}
    local function link(from, to)
        if from ~= to then
            links[from] = links[from] or {}
            links[from][to] = true
        end
    end
    local deadline = debugprofilestop() + Chains.SCAN_BUDGET_MS
    for _, questId in ipairs(ns.Database.AllQuestIds()) do
        local opens, waitsFor = ns.Database.QuestLinks(questId)
        for _, other in ipairs(opens) do
            link(questId, other)
        end
        for _, other in ipairs(waitsFor) do
            link(other, questId)
        end
        if debugprofilestop() > deadline then
            coroutine.yield()
            deadline = debugprofilestop() + Chains.SCAN_BUDGET_MS
        end
    end
    for questId, set in pairs(links) do
        local list = {}
        for other in pairs(set) do
            list[#list + 1] = other
        end
        table.sort(list)
        links[questId] = list
    end
    return links
end

--- Whether the links are known. Begins to read them when they are not.
---@return boolean
function Chains.IsReady()
    if after or routine then
        return after ~= nil
    end
    routine = coroutine.create(read)
    scanFrame = scanFrame or CreateFrame("Frame")
    scanFrame:SetScript("OnUpdate", function(self)
        local ok, result = coroutine.resume(routine)
        if ok and coroutine.status(routine) ~= "dead" then
            return
        end
        self:SetScript("OnUpdate", nil)
        routine, after = nil, ok and result or {}
        if not ok then
            ns.Util.Debug("Reading the quest chains failed: " .. tostring(result))
        end
    end)
    return false
end

--- QuestieDB's data changed: read the links again when they are next asked for.
function Chains.InvalidateCache()
    after, routine = nil, nil
    if scanFrame then
        scanFrame:SetScript("OnUpdate", nil)
    end
end

--- The nearest quest further along that somebody wants, by the fewest quests to it.
---@param wanted fun(questId: number): boolean, boolean whether it is one, and whether to look on behind it
---@param most number of links to follow
---@return number? questId, number? links 1 for the quest right after this one
function Chains.Find(questId, wanted, most)
    local seen, front = { [questId] = true }, { questId }
    for links = 1, most do
        local nextFront = {}
        for _, from in ipairs(front) do
            for _, other in ipairs(after and after[from] or {}) do
                if not seen[other] then
                    seen[other] = true
                    local found, goOn = wanted(other)
                    if found then
                        return other, links
                    elseif goOn then
                        nextFront[#nextFront + 1] = other
                    end
                end
            end
        end
        if not nextFront[1] then
            return nil
        end
        front = nextFront
    end
end
