-- Ties it together: keeps the candidate lists fresh, ranks them against the player's position
-- and tells the UI what to show. Heavy work (scanning every quest for pickups) runs as a
-- coroutine spread over frames, so it never causes a visible stutter.

local _, ns = ...
local Planner = ns.NewModule("Planner")

local L = ns.L

Planner.TICK_SECONDS = 1
Planner.SCAN_BUDGET_MS = 4          -- per frame
Planner.SKIP_SECONDS = 600
--- The suggestion only changes when a new one is clearly better, so it does not flicker
--- between two nearly equal options as you walk.
Planner.KEEP_CURRENT_RATIO = 0.85
--- In route mode the route is planned again when something changes, and at least this often,
--- so it starts from where the player actually is.
Planner.ROUTE_REPLAN_SECONDS = 20
--- Below this many quests on offer here, the window points to a better zone.
Planner.FEW_QUESTS = 3
Planner.NEXT_ZONE_MIN_QUESTS = 4
Planner.FLIGHTPATH_DETOUR = 60  -- seconds worth spending to learn a flight point on the way
Planner.FLIGHTPATH_LATER = 240  -- ... when it is in a zone the player stays in or is heading for
Planner.STAY_STOPS = 3          -- so many stops of the route in a zone are a stay

local logActions, pickupActions, eligibleIds = {}, {}, {}
local nextLevelIds = {} -- quests the player can take one level from now (for the route only)
local hardIds = {} -- quests on offer that show red in the game: not worth taking yet
local extraOffers = {} -- the game's own offers that the scan did not find (see Data/Offers.lua)
local hardOffers = {} -- ... and those of them that are red
local unknownCount = 0
local hardActions = {} -- red quests in the log, which the route leaves out
local logDirty, pickupsDirty = true, true
local routePlan, routeDirty, routePlannedAt = nil, true, 0
local routeRoutine
local routeFrame = CreateFrame("Frame")
local scanRoutine
local ranked = {}
local wasOnTaxi = false
local currentKey
local pinnedKey -- chosen by the player from the list; stays first until done or unpinned
local pinnedKeys = {} -- it and the other objectives of the same step
local listeners = {}
local status = L.STATUS_LOADING
local view = { ranked = ranked, status = status, unknown = 0, companions = nil, logFull = false }

local scanFrame = CreateFrame("Frame")

--- The listener gets a view table:
--- { ranked = entry[], status = string?, unknown = n, pinnedKey = string?, logFull = bool,
---   companions = { turnin, pickup, total, entries }?,
---   others = entry[] (objectives of other quests in the area of the first step) }
---@param callback fun(view: table)
function Planner.OnUpdate(callback)
    listeners[#listeners + 1] = callback
end

--- Makes a step the player's own choice, or lets go of it with nil.
local function pin(key)
    pinnedKey, pinnedKeys = key, { key }
end

--- Moves the chosen step to the front. One with several objectives stays chosen until the last of them
--- is done, though its key goes with the first.
---@return boolean found
local function followPin()
    for _, key in ipairs(pinnedKeys) do
        if ns.Scoring.MoveToFront(ranked, key) then
            pinnedKey, pinnedKeys = ranked[1].action.key, ns.Together.Keys(ranked[1].action)
            return true
        end
    end
    return false
end

local function notify()
    local top = ranked[1]
    view.ranked = ranked
    view.status = status
    view.unknown = unknownCount
    view.pinnedKey = pinnedKey
    view.logFull = ns.PlayerState.IsQuestLogFull()
    -- "Also here" only makes sense when the suggestion is a visit to an NPC.
    local visit = top and top.action.kind ~= "objective" and top.action.kind ~= "farm"
    view.companions = visit and ns.Scoring.Companions(ranked) or nil
    view.others = ns.Together.Others(ranked, ns.Group.State().activeSet)
    for _, callback in ipairs(listeners) do
        callback(view)
    end
end

function Planner.MarkQuestLogDirty()
    logDirty = true
end

function Planner.MarkPickupsDirty()
    pickupsDirty = true
end

function Planner.MarkAllDirty()
    logDirty, pickupsDirty, routeDirty = true, true, true
end

function Planner.MarkRouteDirty()
    routeDirty = true
end

--- Cheap checks first: most of the database is the wrong level and never needs a full record.
--- Returns true for quests of this level, "next" for quests that need exactly one more, and "hard"
--- for quests that are on offer but red.
local function levelPlausible(questId, level, trivialRange)
    local requiredLevel = ns.Database.QuestRequiredLevel(questId) or 0
    if requiredLevel > level + 1 then
        return false
    end
    if requiredLevel == level + 1 then
        return "next"
    end
    local questLevel = ns.Database.QuestLevel(questId) or 0
    if questLevel == -1 or questLevel == 0 then
        return true
    end
    if questLevel < level - trivialRange then
        -- Grey: only the player's own class quests are still worth a closer look.
        return questLevel >= level - trivialRange - ns.Eligibility.CLASS_LEVELS and ns.Candidates.IsClassQuest(questId)
    end
    return questLevel < level + ns.Eligibility.RED_LEVELS or "hard"
end

local function hasGiver(record)
    local givers = record.startedBy
    return givers and ((givers[1] and #givers[1] > 0) or (givers[2] and #givers[2] > 0))
end

local function scanPickups()
    local state = ns.PlayerState.state
    local ctx = ns.PlayerState.EligibilityContext()
    local nextCtx = setmetatable({ level = state.level + 1 }, { __index = ctx })
    local found, nextFound, hard = {}, {}, {}
    local ids = ns.Database.AllQuestIds()
    local deadline = debugprofilestop() + Planner.SCAN_BUDGET_MS
    local atMax = state.level >= (state.maxLevel or 60)
    for i = 1, #ids do
        local questId = ids[i]
        local plausible = levelPlausible(questId, state.level, state.trivialRange)
        if plausible == "next" and not atMax then
            -- Questie's check knows only the current level, so it is skipped here.
            local record = ns.Database.Quest(questId)
            if record and hasGiver(record) and ns.Eligibility.Check(record, nextCtx) then
                nextFound[#nextFound + 1] = questId
            end
        elseif plausible == "hard" then
            -- Everything but the level: as it will be when the quest is no longer red.
            local record = ns.Database.Quest(questId)
            local later = setmetatable({ level = (ns.Database.QuestLevel(questId) or 0)
                - ns.Eligibility.RED_LEVELS + 1 }, { __index = ctx })
            if record and hasGiver(record) and ns.Eligibility.Check(record, later) then
                hard[#hard + 1] = questId
            end
        elseif plausible == true then
            local record = ns.Database.Quest(questId)
            if record and hasGiver(record) and ns.Eligibility.Check(record, ctx) then
                if ns.PlayerState.QuestieSaysDoable(questId) ~= false then
                    -- Read its creatures while we can wait.
                    ns.Candidates.NeedsGroup(record, state.level)
                    ns.Dungeons.Of(record)
                    found[#found + 1] = questId
                end
            end
        end
        if debugprofilestop() > deadline then
            coroutine.yield()
            deadline = debugprofilestop() + Planner.SCAN_BUDGET_MS
        end
    end
    return found, nextFound, hard
end

local function stepScan()
    if not scanRoutine then
        scanFrame:SetScript("OnUpdate", nil)
        return
    end
    local ok, result, nextResult, hardResult = coroutine.resume(scanRoutine)
    if not ok then
        ns.Util.Print(L.ERROR_SCAN:format(tostring(result)))
        scanRoutine = nil
    elseif coroutine.status(scanRoutine) == "dead" then
        scanRoutine = nil
        eligibleIds = result or {}
        nextLevelIds = nextResult or {}
        hardIds = hardResult or {}
        ns.Group.SetOffers(eligibleIds)
        ns.Dungeons.MarkDirty()
        Planner.RebuildPickups()
        ns.Util.Debug(("Scan done: %d quests to pick up, %d at the next level"):format(#eligibleIds, #nextLevelIds))
        Planner.Tick()
    end
    if not scanRoutine then
        scanFrame:SetScript("OnUpdate", nil)
    end
end

--- Pickups = the scan's results plus the game's offers it missed. Cheap; no rescan.
function Planner.RebuildPickups()
    local scanned = {}
    for _, questId in ipairs(eligibleIds) do
        scanned[questId] = true
    end
    hardOffers = {}
    for _, questId in ipairs(hardIds) do
        scanned[questId] = true
        hardOffers[#hardOffers + 1] = { questId = questId }
    end
    local state = ns.PlayerState.state
    extraOffers = {}
    for _, offer in ipairs(ns.Candidates.ExtraOffers(ns.Offers.All(), scanned, state, ns.Settings.IsHidden)) do
        -- The game knows best what it offers, but not what is worth taking.
        local record = ns.Database.Quest(offer.questId)
        local ok, reasonKey = true, nil
        if record then
            ok, reasonKey = ns.Eligibility.Check(record, ns.PlayerState.EligibilityContext())
        end
        if not ok and reasonKey == "REASON_TOO_HARD" then
            hardOffers[#hardOffers + 1] = offer
        elseif ok or reasonKey ~= "REASON_TRIVIAL" then
            extraOffers[#extraOffers + 1] = offer
        end
    end
    pickupActions = ns.Candidates.FromPickups(eligibleIds, state, extraOffers)
    routeDirty = true
end

---@return QuestOffer[]
function Planner.ExtraOffers()
    return extraOffers
end

local function startScan()
    pickupsDirty = false
    scanRoutine = coroutine.create(scanPickups)
    scanFrame:SetScript("OnUpdate", stepScan)
end

local function applyHysteresis(list)
    if not currentKey or #list < 2 then
        return
    end
    for index = 2, #list do
        local entry = list[index]
        if ns.Together.Has(entry.action, currentKey) then
            if entry.score >= list[1].score * Planner.KEEP_CURRENT_RATIO then
                table.remove(list, index)
                table.insert(list, 1, entry)
            end
            return
        end
    end
end

--- Re-ranks with the current position. Runs every tick; rebuilds lists only when marked dirty.
function Planner.Tick()
    if ns.disabled then
        return
    end
    if logDirty then
        logDirty = false
        logActions, unknownCount, hardActions = ns.Candidates.FromQuestLog(ns.PlayerState.state)
    end
    if pickupsDirty and not scanRoutine then
        startScan()
    end

    local player = ns.Zones.GetPlayerPosition()
    local onTaxi = UnitOnTaxi("player") == true
    ns.Group.Tick(GetTime())
    ns.Town.Update(player, GetTime())
    view.town, view.dungeon, view.group = ns.Town.List(), nil, ns.Group.Info(player)
    local walked = ns.Movement.Sample(player, GetTime())
    if ns.Movement.Stuck() and ns.Settings.Get("walkMaps") and ns.WalkMaps.Stuck(player) then
        ns.Util.Print(L.WAY_ROUND)
    end
    ns.Learning.SamplePosition(player, GetTime(), onTaxi, walked)
    ns.Hearth.Sample(player, GetTime())
    if ns.Settings.Get("learnPaths") then
        ns.Paths.Record(player, GetTime(), walked)
    end
    if (wasOnTaxi and not onTaxi) or ns.FlightPoints.Look(player) then
        routeDirty = true -- landed: plan from here; or there are more flight paths to plan with
    end
    wasOnTaxi = onTaxi
    if not player then
        ranked, status = {}, L.STATUS_NO_POSITION
        view.route, view.nearby, view.nextZone, view.hearthAdvice = nil, nil, nil, nil
        ns.Diary.SetPlan(nil)
        notify()
        return
    end

    if ns.Settings.Get("routeMode") then
        ranked = Planner.RouteEntries(player)
    else
        ranked = {}
    end
    view.route = ranked[1] and routePlan or nil
    view.nextZone = Planner.NextZone(player)
    view.nextZoneTravel = Planner.NextZoneTravel(player, view.nextZone)
    view.hearthAdvice = ns.Hearth.Advice(Planner.QuestArea(player, view.nextZone))
    if not ranked[1] then
        ranked = Planner.RankNearby(player)
    end
    ns.Diary.SetPlan(view.route)
    if not scanRoutine then
        ns.Dungeons.Update(player, eligibleIds, { now = GetTime(), epoch = time(), plan = view.route,
            travel = function() return (Planner.TravelFrom(player)) end })
        view.dungeon = ns.Dungeons.Tip()
    end
    if pinnedKey and not followPin() then
        -- Not a step of the route: something from the town checklist, a dungeon's entrance or a quest
        -- here that the route leaves out.
        local extra = ns.Town.Entry(pinnedKey, player) or ns.Dungeons.Entry(pinnedKey, player)
            or ns.Nearby.Entry(pinnedKey, player)
        if extra then
            table.insert(ranked, 1, extra)
        else
            pin(nil) -- done, or no longer possible
        end
    end
    view.nearby = ns.Settings.Get("routeMode") and ns.Nearby.List(player, ranked, hardActions) or nil
    if not pinnedKey and not view.route then
        applyHysteresis(ranked)
    end
    if ranked[1] and not onTaxi then
        -- The plan's hint is for the leg as it was planned. After a flight or a Hearthstone, or
        -- with a pinned stop, the way there from here is another one.
        ranked[1].flight = select(2, Planner.TravelFrom(player)(player, ranked[1].point))
    end
    currentKey = ranked[1] and ranked[1].action.key or nil
    if ranked[1] then
        status = nil
    elseif scanRoutine then
        status = L.STATUS_LOADING
    else
        status = L.STATUS_NOTHING
    end
    notify()
end

---@return table[] zones with quests to pick up, best first (see Scoring.ZoneTotals)
function Planner.ZoneTotals()
    local state = ns.PlayerState.state
    local open = {}
    for _, action in ipairs(pickupActions) do
        if not state.activeSet[action.questId] and not state.completed[action.questId]
            and not ns.Settings.IsHidden(action.questId) then
            open[#open + 1] = action
        end
    end
    return ns.Scoring.ZoneTotals(open)
end

--- Where the player will be questing: the next zone's middle when one is suggested, else here.
function Planner.QuestArea(player, nextZone)
    if nextZone then
        local continent, wx, wy = ns.Zones.ToWorld(nextZone.uiMapId, 50, 50)
        if continent then
            return { continent = continent, wx = wx, wy = wy }
        end
    end
    return player
end

--- A better zone when this one is nearly done: the zone with the most quest XP on offer, if it
--- is not the one the player is in and has enough quests to be worth the trip.
---@return table? zone { uiMapId, count, xp }
function Planner.NextZone(player)
    if scanRoutine then
        return nil
    end
    local zones = Planner.ZoneTotals()
    local here = 0
    for _, zone in ipairs(zones) do
        if zone.uiMapId == player.uiMapId then
            here = zone.count
        end
    end
    if here >= Planner.FEW_QUESTS then
        return nil
    end
    for _, zone in ipairs(zones) do
        if zone.uiMapId ~= player.uiMapId and zone.count >= Planner.NEXT_ZONE_MIN_QUESTS then
            return zone
        end
    end
    return nil
end

local function isExcluded(questId, key)
    if key then
        return ns.Settings.IsSkipped(key)
    end
    return ns.Settings.IsHidden(questId)
end

--- The travel-time function for a player standing here, with everything they can use: known
--- flight paths, boats and the Hearthstone (see ns.Travel).
---@return fun(a: table, b: table): number, table? travel
---@return number? continentMap
function Planner.TravelFrom(player)
    local continentMap = ns.Zones.ContinentMap(player.uiMapId)
    local nodes = continentMap and ns.FlightPoints.Known(continentMap, ns.PlayerState.state.faction) or {}
    return ns.Travel.New(nodes, ns.Route.RUN_SPEED, ns.Travel.FLY_SPEED,
        ns.Hearth.TravelOption(player, GetTime()), Planner.TransportEdges()), continentMap
end

--- Places the route may stop to farm at, up to the next level.
---@param previous RouteStop[]? the last plan's stops
---@return RouteQuest[]
function Planner.Farms(player, travel, previous)
    local state = ns.PlayerState.state
    local needXp = (state.xpMax or 0) - (state.xp or 0)
    if not ns.Settings.Get("farming") or state.level >= (state.maxLevel or 60) or needXp <= 0 then
        return {}
    end
    ns.Farming.Prepare(state.level, Planner.MarkRouteDirty)
    local keep = {}
    for _, stop in ipairs(previous or {}) do
        if stop.kind == "farm" then
            keep[stop.action.key] = true
        end
    end
    return ns.Farming.Quests(player, { level = state.level, needXp = needXp, rested = state.rested, travel = travel,
        isExcluded = function(key) return ns.Settings.IsHidden(key) or ns.Settings.IsSkipped(key) end,
        keep = keep })
end

-- Building the route's candidates reads spawn data that may not be cached yet, and planning a
-- long route takes a few milliseconds, so both run as a coroutine with the same per-frame
-- budget as the pickup scan. The old plan stays on screen meanwhile.
local function buildRoute(player)
    local deadline = debugprofilestop() + Planner.SCAN_BUDGET_MS
    local function yield()
        if debugprofilestop() > deadline then
            coroutine.yield()
            deadline = debugprofilestop() + Planner.SCAN_BUDGET_MS
        end
    end
    local state, shared = ns.Group.State(), ns.Group.Active()
    local nextLevel
    if #nextLevelIds > 0 and state.level < (state.maxLevel or 60) then
        local needXp = math.max(1, (state.xpMax or 0) - (state.xp or 0))
        nextLevel = { ids = nextLevelIds, level = state.level + 1, needXp = needXp }
    end
    if ns.QuestPins.Refresh(ns.Candidates.Unplaced(ns.PlayerState.state), player.uiMapId, yield) then
        logDirty = true -- the list of single steps can place them too
    end
    local quests, _, left = ns.Candidates.RouteQuests(state, eligibleIds, player, {
        isExcluded = isExcluded,
        allowNew = not ns.PlayerState.IsQuestLogFull(),
        eligibility = ns.PlayerState.EligibilityContext(),
        offers = extraOffers,
        nextLevel = nextLevel,
        weight = ns.Group.Size() > 1 and ns.Group.Weight or nil,
        yield = yield,
    })
    local travel, continentMap = Planner.TravelFrom(player)
    -- The route only leaves the last plan for a clear gain.
    local previous = routePlan and routePlan.stops
    local plan = ns.Route.Plan(player, quests, { travel = travel, yield = yield, previous = previous,
        farms = shared and {} or Planner.Farms(player, travel, previous), farmFreely = ns.Farming.IsMeasured() })
    for _, stop in ipairs(plan.stops) do
        if stop.kind == "farm" then
            local minutes = math.max(1, math.floor(stop.work / 60 + 0.5))
            stop.action.detail = stop.action.toLevel and L.FARM_TO_LEVEL:format(stop.action.toLevel, minutes)
                or L.FARM_AWHILE:format(minutes)
        end
    end
    plan = ns.Route.DoHere(player, plan, ns.Nearby.YARDS, ns.Nearby.Room(plan), { travel = travel })
    local errands = ns.Nearby.Judge(player, plan, { quests = quests, left = left, hard = hardOffers }, travel)
    for _, more in ipairs({ Planner.FlightPathErrands(player, continentMap, plan), ns.Dungeons.Errands() }) do
        for _, errand in ipairs(more) do
            errands[#errands + 1] = errand
        end
    end
    plan = ns.Route.AddErrands(player, plan, errands, { travel = travel, yield = yield, keep = currentKey })
    plan = ns.Route.Join(player, plan, { travel = travel })
    ns.Group.ShareRoute(plan)
    return plan
end

local transportEdges

--- Boat, zeppelin and tram connections for the player's faction (built once).
function Planner.TransportEdges()
    if not transportEdges then
        local faction = ns.PlayerState.state.faction
        if not faction or not ns.Transports then
            return {}
        end
        transportEdges = ns.Travel.TransportEdges(ns.Transports.routes, faction, ns.Zones.ToWorld)
    end
    return transportEdges
end

--- How to get to the next zone when it takes a boat or zeppelin: { transport, from, to } or nil.
local nextZoneTravel = { key = nil, how = nil }
function Planner.NextZoneTravel(player, nextZone)
    if not nextZone then
        return nil
    end
    local key = nextZone.uiMapId .. ":" .. player.continent
    if nextZoneTravel.key ~= key then
        local continent, wx, wy = ns.Zones.ToWorld(nextZone.uiMapId, 50, 50)
        local how
        if continent then
            local continentMap = ns.Zones.ContinentMap(player.uiMapId)
            local nodes = continentMap and ns.FlightPoints.Known(continentMap, ns.PlayerState.state.faction) or {}
            local travel = ns.Travel.New(nodes, ns.Route.RUN_SPEED, ns.Travel.FLY_SPEED, nil, Planner.TransportEdges())
            local _, found = travel(player, { continent = continent, wx = wx, wy = wy })
            how = found and found.transport and found or nil
        end
        nextZoneTravel = { key = key, how = how }
    end
    return nextZoneTravel.how
end

--- The zones a flight path will pay in: where the player is heading next, and where the plan has them
--- work for a while, such as a zone they have just come to.
---@param plan table from ns.Route.Plan
---@return table<number, boolean> [uiMapId] = true
local function zonesToStayIn(player, plan)
    local zones, stops = {}, {}
    local nextZone = Planner.NextZone(player)
    if nextZone then
        zones[nextZone.uiMapId] = true
    end
    for _, stop in ipairs(plan.stops) do
        local uiMapId = stop.point.uiMapId
        stops[uiMapId] = (stops[uiMapId] or 0) + 1
        if stops[uiMapId] >= Planner.STAY_STOPS then
            zones[uiMapId] = true
        end
    end
    return zones
end

--- Flight points worth learning: any the route passes close to (a detour of up to
--- FLIGHTPATH_DETOUR seconds), and with a bigger allowance those in the zones the player stays in.
--- One right here comes before the route leaves, and so does a look at the flight master's map while we
--- only think that the player has the point (see ns.FlightPoints).
function Planner.FlightPathErrands(player, continentMap, plan)
    if not continentMap then
        return {}
    end
    local faction = ns.PlayerState.state.faction
    local stay = zonesToStayIn(player, plan)
    local missing, closest, closestYards = {}, nil, nil
    for _, node in ipairs(ns.FlightPoints.Missing(continentMap, faction)) do
        if node.point == node then
            local mapId, x, y = ns.Zones.ToZoneMap(continentMap, node)
            node.point = { continent = node.continent, wx = node.wx, wy = node.wy, uiMapId = mapId, x = x, y = y }
        end
        local yards = node.point.continent == player.continent
            and ns.Util.Distance(node.point.wx, node.point.wy, player.wx, player.wy) or math.huge
        node.near = yards <= ns.Nearby.YARDS
        if node.near or not node.unsure then
            missing[#missing + 1] = node
        end
        if not node.unsure and (not closest or yards < closestYards) then
            closest, closestYards = node, yards
        end
    end
    -- Without a single one the whole route is on foot, so the closest is worth a longer way.
    local first = #ns.FlightPoints.Known(continentMap, faction) == 0 and closest or nil
    local errands = {}
    for _, node in ipairs(missing) do
        local key = "flightpath:" .. node.nodeID
        if not ns.Settings.IsHidden(key) and not ns.Settings.IsSkipped(key) then
            errands[#errands + 1] = {
                key = key, point = node.point, near = node.near and ns.Nearby.YARDS or nil,
                budget = (node == first or stay[node.point.uiMapId]) and Planner.FLIGHTPATH_LATER
                    or Planner.FLIGHTPATH_DETOUR,
                action = { key = key, kind = "flightpath", questId = key, title = node.name,
                    detail = node.unsure and L.FLIGHTPATH_ASK or L.FLIGHTPATH_DETAIL, xp = 0 },
            }
        end
    end
    return errands
end

local function stepRoute()
    if not routeRoutine then
        routeFrame:SetScript("OnUpdate", nil)
        return
    end
    local ok, result = coroutine.resume(routeRoutine)
    if not ok then
        ns.Util.Print(L.ERROR_ROUTE:format(tostring(result)))
        routeRoutine = nil
    elseif coroutine.status(routeRoutine) == "dead" then
        routeRoutine = nil
        routePlan = result
        ns.Util.Debug(("Route planned: %d stops"):format(result and #result.stops or 0))
        Planner.Tick()
    end
    if not routeRoutine then
        routeFrame:SetScript("OnUpdate", nil)
    end
end

local function startRoute(player)
    routeDirty, routePlannedAt = false, time()
    routeRoutine = coroutine.create(function() return buildRoute(player) end)
    routeFrame:SetScript("OnUpdate", stepRoute)
end

--- The quest log objective a stop is about, when the quest was in the log at planning time.
local function logObjective(stop)
    local entry = stop.action.logIndex and ns.Group.State().active[stop.action.questId]
    return entry and entry.objectives[stop.action.logIndex]
end

--- A stop from the last plan that the game has overtaken (picked up, done, handed in).
local function stale(stop)
    local state = ns.PlayerState.state
    local questId = stop.action.questId
    if type(questId) == "number" and ns.Group.Active() then
        return ns.Group.IsOver(stop.action)
    end
    if state.completed[questId] then
        return true
    end
    if stop.kind == "objective" then
        local entry, objective = state.active[questId], logObjective(stop)
        return entry ~= nil and (entry.ready or (objective ~= nil and objective.finished == true))
    end
    return stop.kind == "pickup" and state.activeSet[questId] == true
end

--- What is left to do at a stop: the stop itself, or those of its objectives that are not done yet.
---@return RouteStop[] empty when the game has overtaken all of it
local function whatIsLeft(stop)
    local left = {}
    for _, part in ipairs(stop.parts or { stop }) do
        if not stale(part) then
            local objective = logObjective(part)
            if objective and objective.text then
                part.action.detail = objective.text -- the count goes up between two plans
            end
            left[#left + 1] = part
        end
    end
    return left
end

--- Whether the player has hidden the quest of a step or skipped anything in it.
local function isUnwanted(action)
    local unwanted = isExcluded(action.questId)
    for _, key in ipairs(ns.Together.Keys(action)) do
        unwanted = unwanted or isExcluded(nil, key)
    end
    return unwanted
end

--- Returns the planned stops as ranked entries, in route order, and starts a new plan when
--- something changed or the plan is getting old.
---@return table[]
function Planner.RouteEntries(player)
    local due = routeDirty or not routePlan or time() - routePlannedAt >= Planner.ROUTE_REPLAN_SECONDS
    if UnitOnTaxi("player") then
        due = false -- nothing to choose in the air, and the route would start from mid-flight
    end
    -- In a party one plans for all, and the others follow that route.
    local shared = ns.Group.Active() and not ns.Group.IsHost()
        and ns.Group.Plan(player, (Planner.TravelFrom(player)))
    if shared then
        routePlan, routeDirty = shared, true -- plan afresh when the others are gone
        ns.Nearby.Clear()
    elseif due and not routeRoutine and not scanRoutine then
        startRoute(player)
    end
    local entries = {}
    for _, stop in ipairs(routePlan and routePlan.stops or {}) do
        local left = shared and isUnwanted(stop.action) and {} or whatIsLeft(stop)
        if left[1] then
            local actions, point = {}, left[1].point
            for index, part in ipairs(left) do
                actions[index] = part.action
            end
            entries[#entries + 1] = {
                action = ns.Together.Action(actions), point = point, order = #entries + 1, leg = stop.leg, score = 0,
                flight = stop.flight,
                distance = point.continent == player.continent
                    and ns.Util.Distance(point.wx, point.wy, player.wx, player.wy) or 0,
            }
        end
    end
    return entries
end

--- The one-step ranking: every possible action scored by XP per distance from here.
---@return table[]
function Planner.RankNearby(player)
    local all = {}
    for _, action in ipairs(logActions) do
        -- "Skjul quest" on a quest already in the log hides its steps too.
        if not ns.Settings.IsHidden(action.questId) then
            all[#all + 1] = action
        end
    end
    local state = ns.PlayerState.state
    -- With a full quest log a new quest cannot be accepted, so pickups would only mislead.
    if not ns.PlayerState.IsQuestLogFull() then
        for _, action in ipairs(pickupActions) do
            -- A pickup may have been taken since the scan; the log list covers it now.
            if not state.activeSet[action.questId] and not state.completed[action.questId] then
                all[#all + 1] = action
            end
        end
    end

    return ns.Together.Join(ns.Scoring.Rank(all, player, ns.Settings.IsSkipped))
end

function Planner.Start()
    if Planner.ticker then
        return
    end
    Planner.ticker = C_Timer.NewTicker(Planner.TICK_SECONDS, Planner.Tick)
    C_Timer.NewTicker(ns.Movement.POLL_SECONDS, function()
        if ns.Movement.Poll() then
            ns.Paths.MarkDrop()
        end
    end)
    Planner.Tick()
end

function Planner.GetTop()
    return ranked[1]
end

function Planner.SkipTop()
    local top = ranked[1]
    if top then
        for _, key in ipairs(ns.Together.Keys(top.action)) do
            ns.Settings.Skip(key, Planner.SKIP_SECONDS)
        end
        if pinnedKey == top.action.key then
            pin(nil)
        end
        currentKey = nil
        routeDirty = true
        Planner.Tick()
    end
end

--- Makes a suggestion the target until it is done (or unpinned), whatever the score says.
---@param key string action key
function Planner.Pin(key)
    pin(key)
    currentKey = key
    Planner.Tick()
end

function Planner.Unpin()
    pin(nil)
    currentKey = nil -- let the best suggestion take over at once
    Planner.Tick()
end

---@return string?
function Planner.GetPinnedKey()
    return pinnedKey
end

function Planner.HideTopQuest()
    local top = ranked[1]
    if top then
        ns.Settings.Hide(top.action.questId)
        ns.Util.Print(L.CMD_HIDDEN:format(top.action.title))
        if pinnedKey == top.action.key then
            pin(nil)
        end
        currentKey = nil
        Planner.MarkAllDirty()
        Planner.Tick()
    end
end

--- Explains, for /qk hvorfor, why a quest is or is not offered as a pickup.
---@return string
function Planner.Explain(questId)
    local record = ns.Database.Quest(questId)
    if not record then
        return L.CMD_WHY_UNKNOWN:format(questId)
    end
    local name = record.name or "?"
    local ok, reasonKey, value = ns.Eligibility.Check(record, ns.PlayerState.EligibilityContext())
    if ok and not hasGiver(record) then
        ok, reasonKey = false, "REASON_NO_STARTER"
    end
    if ok and ns.PlayerState.QuestieSaysDoable(questId) == false then
        ok, reasonKey = false, "REASON_QUESTIE"
    end
    if ok then
        local text = L.CMD_WHY_OK:format(questId, name)
        if not view.route then
            return text
        end
        for index, entry in ipairs(ranked) do
            if entry.action.key == "pickup:" .. questId then
                return text .. " " .. L.CMD_WHY_STOP:format(index)
            end
        end
        return text .. " " .. L.CMD_WHY_LEFT:format(ns.Nearby.Reason(questId) or L.CMD_WHY_OTHERS)
    end
    local reason = L[reasonKey] or reasonKey
    if value then
        reason = reason:format(value)
    end
    return L.CMD_WHY_NO:format(questId, name, reason)
end

---@return table summary for /qk status
function Planner.Summary()
    return {
        logActions = #logActions,
        pickups = #eligibleIds,
        gameOffers = #extraOffers,
        pickupActions = #pickupActions,
        unknown = unknownCount,
        ranked = #ranked,
        scanning = scanRoutine ~= nil,
        pinned = pinnedKey,
        routeStops = routePlan and #routePlan.stops or 0,
        routing = routeRoutine ~= nil,
    }
end
