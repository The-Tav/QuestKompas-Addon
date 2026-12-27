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
--- The last plan is carried on from where the player is, and this often it is also compared with new ones.
Planner.COMPARE_SECONDS = 60
--- What the player does shows at once, but if something keeps reporting changes there is a pause after so many.
Planner.ROUTES_IN_A_ROW = 10
Planner.ROUTE_PAUSE_SECONDS = 2
--- What the route has turned away from it does not turn back to for so long, unless something was done in between.
Planner.TURN_BACK_SECONDS = 300
--- ... and to what is right where the player is only so often.
Planner.TURNS_NEARBY = 2
--- When the player has gone this far towards a step, it stays the target until it is done ...
Planner.SET_OUT_YARDS = 20
--- ... but for a stop right beside the way there, as long as the target is not close yet. In seconds.
Planner.ASIDE_SECONDS = 15
Planner.ASIDE_DETOUR = 30
Planner.CLOSE_YARDS = 200
--- Getting this much further away from it again means that the player has other plans, when it takes longer to get
--- there now than at first. The way round a hill leads away from it, too, so else it takes twice as much.
Planner.ASTRAY_YARDS = 200
--- Further away than one has walked by this much: a flight, a boat or a Hearthstone.
Planner.CARRIED_YARDS = 100
--- The way there has turned out this much longer than it looked when the player set out. In seconds.
Planner.LONGER_SECONDS = 120
--- Below this many quests on offer here, the window points to a better zone.
Planner.FEW_QUESTS = 3
Planner.NEXT_ZONE_MIN_QUESTS = 4
Planner.SEA_ZONES = 2 -- so many zones on another continent are weighed against those on this one
Planner.FLIGHTPATH_DETOUR = 60  -- seconds worth spending to learn a flight point on the way
Planner.FLIGHTPATH_LATER = 240  -- ... when it is in a zone the player stays in or is heading for
Planner.STAY_STOPS = 3          -- so many stops of the route in a zone are a stay

local logActions, pickupActions, eligibleIds = {}, {}, {}
local nextLevelIds = {} -- quests the player can take one level from now (for the route only)
local hardIds = {} -- quests on offer that show red in the game: not worth taking yet
local leadsTo = {} -- [questId] = the quests of the player's level that wait for it
local extraOffers = {} -- the game's own offers that the scan did not find (see Data/Offers.lua)
local hardOffers = {} -- ... and those of them that are red
local unknownCount = 0
local hardActions = {} -- red quests in the log, which the route leaves out
local logDirty, pickupsDirty = true, true
local routePlan, routeDirty, routePlannedAt = nil, true, 0
local routePlannedFrom -- where the player stood
local routeRoutine
local plansInARow = 0 -- without a pause in between
local routeFrame = CreateFrame("Frame")
local scanRoutine
local ranked = {}
local wasOnTaxi = false
local currentKey
local pinnedKey -- chosen by the player from the list; stays first until done or unpinned
local pinnedKeys = {} -- it and the other objectives of the same step
local listeners = {}
local status -- why there is no step, in words
local view = { ranked = ranked, unknown = 0, companions = nil, logFull = false }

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

--- Notes what a quest waits for. QuestieDB names the next one in a chain, but that is only two in three of those
--- that wait: "Sting of the Scorpid" comes after "Cutting Teeth" too.
local function noteLeads(leads, record)
    local waitsFor = record.preQuestSingle and #record.preQuestSingle > 0 and record.preQuestSingle
        or record.preQuestGroup or {}
    for _, questId in ipairs(waitsFor) do
        questId = math.abs(questId)
        leads[questId] = leads[questId] or {}
        table.insert(leads[questId], record.id)
    end
end

local function scanPickups()
    local state = ns.PlayerState.state
    local ctx = ns.PlayerState.EligibilityContext()
    local nextCtx = setmetatable({ level = state.level + 1 }, { __index = ctx })
    local found, nextFound, hard, leads = {}, {}, {}, {}
    local ids = ns.Database.AllQuestIds()
    local deadline = debugprofilestop() + Planner.SCAN_BUDGET_MS
    local atMax = state.level >= (state.maxLevel or 60)
    for i = 1, #ids do
        local questId = ids[i]
        local plausible = levelPlausible(questId, state.level, state.trivialRange)
        if plausible == "next" and not atMax then
            -- Questie's check knows only the current level, so it is skipped here.
            local record = ns.Database.Quest(questId)
            if record and hasGiver(record) then
                local ok, reasonKey = ns.Eligibility.Check(record, nextCtx)
                if ok then
                    nextFound[#nextFound + 1] = questId
                elseif reasonKey == "REASON_PREQUEST" then
                    noteLeads(leads, record)
                end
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
            if record and hasGiver(record) then
                local ok, reasonKey = ns.Eligibility.Check(record, ctx)
                if ok and ns.PlayerState.QuestieSaysDoable(questId) ~= false then
                    -- Read its creatures while we can wait.
                    ns.Candidates.NeedsGroup(record, state.level)
                    ns.Dungeons.Of(record)
                    found[#found + 1] = questId
                elseif reasonKey == "REASON_PREQUEST" then
                    noteLeads(leads, record)
                end
            end
        end
        if debugprofilestop() > deadline then
            coroutine.yield()
            deadline = debugprofilestop() + Planner.SCAN_BUDGET_MS
        end
    end
    return { found = found, next = nextFound, hard = hard, leads = leads }
end

local function stepScan()
    if not scanRoutine then
        scanFrame:SetScript("OnUpdate", nil)
        return
    end
    local ok, result = coroutine.resume(scanRoutine)
    if not ok then
        ns.Util.Print(L.ERROR_SCAN:format(tostring(result)))
        scanRoutine = nil
    elseif coroutine.status(scanRoutine) == "dead" then
        scanRoutine = nil
        eligibleIds, nextLevelIds, hardIds, leadsTo = result.found, result.next, result.hard, result.leads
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

--- Steps of quests in the log that have to wait, each once: the red ones, and what does not pay yet.
local function waitingActions()
    local waiting, listed = {}, {}
    for _, list in ipairs({ hardActions, ns.Verdict.Waiting() }) do
        for _, action in ipairs(list) do
            if not listed[action.questId] then
                listed[action.questId] = true
                waiting[#waiting + 1] = action
            end
        end
    end
    return waiting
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
    ns.Detours.Step()
    if ns.People.Restocked() then
        ns.Locations.StockChanged()
        ns.Candidates.InvalidateCache()
        Planner.MarkAllDirty()
    end
    ns.Town.Update(player, GetTime())
    ns.Weapons.Tick()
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
        view.route, view.finishing, view.nearby, view.nextZone, view.hearthAdvice = nil, nil, nil, nil, nil
        notify()
        return
    end

    if ns.Settings.Get("routeMode") then
        ranked = Planner.RouteEntries(player)
    else
        ranked = {}
    end
    view.route = ranked[1] and routePlan or nil
    view.finishing = view.route and ns.Style.Left() or nil
    view.nextZone = Planner.NextZone(player)
    view.nextZoneTravel = Planner.NextZoneTravel(player, view.nextZone)
    view.hearthAdvice = ns.Hearth.Advice(Planner.QuestArea(player, view.nextZone))
    if not ranked[1] then
        ranked = Planner.RankNearby(player)
    end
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
    view.nearby = ns.Settings.Get("routeMode") and ns.Nearby.List(player, ranked, waitingActions()) or nil
    if not pinnedKey and not view.route then
        applyHysteresis(ranked)
    end
    if ranked[1] and not onTaxi then
        -- The plan's hint is for the leg as it was planned. After a flight or a Hearthstone, or
        -- with a pinned stop, the way there from here is another one.
        ranked[1].away, ranked[1].flight = Planner.TravelFrom(player)(player, ranked[1].point)
    end
    currentKey = ranked[1] and ranked[1].action.key or nil
    local onFoot = not onTaxi and player or nil
    local atPlace, idle = ns.Headway.Sample(onFoot, ranked[1], GetTime())
    ns.Fights.At(onFoot, atPlace and ranked[1] or nil)
    ns.Timing.Sample(onFoot, ranked[1], GetTime(), atPlace, idle)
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

local middles = {} -- [uiMapId] = point, or false; always the same ones, for travel times are remembered by point

---@return table? point the middle of a zone
local function middleOf(uiMapId)
    if middles[uiMapId] == nil then
        local continent, wx, wy = ns.Zones.ToWorld(uiMapId, 50, 50)
        middles[uiMapId] = continent and { continent = continent, wx = wx, wy = wy, uiMapId = uiMapId } or false
    end
    return middles[uiMapId] or nil
end

--- Where the player will be questing: the next zone's middle when one is suggested, else here.
function Planner.QuestArea(player, nextZone)
    return nextZone and middleOf(nextZone.uiMapId) or player
end

--- The first other zone where the route has quests to do for a while.
---@param stops RouteStop[]
---@return table? zone { uiMapId, count, xp, planned = true }
local function zoneAhead(player, stops)
    local zones, order = {}, {}
    for _, stop in ipairs(stops) do
        local uiMapId = stop.point.uiMapId
        if uiMapId and uiMapId ~= player.uiMapId then
            local zone = zones[uiMapId]
            if not zone then
                zone = { uiMapId = uiMapId, count = 0, xp = 0, planned = true, stops = 0, quests = {} }
                zones[uiMapId], order[#order + 1] = zone, zone
            end
            zone.stops = zone.stops + 1
            if stop.kind == "objective" and not zone.quests[stop.quest] then
                zone.quests[stop.quest] = true
                zone.count, zone.xp = zone.count + 1, zone.xp + (stop.quest.xp or 0)
            end
        end
    end
    for _, zone in ipairs(order) do
        if zone.count > 0 and zone.stops >= Planner.STAY_STOPS then
            return zone
        end
    end
end

--- The zones with quests to pick up, by what there is to do for the time it takes to get there.
---@param zones table[] from Planner.ZoneTotals
---@param travel fun(a, b): number, table?
---@return table[] list of { zone, worth, point, how }, the best first; not the ones there is no way to
local function byWorth(player, zones, travel)
    local list = {}
    for _, zone in ipairs(zones) do
        local point = middleOf(zone.uiMapId)
        if point then
            local seconds, how = travel(player, point)
            if seconds < math.huge then
                list[#list + 1] = { zone = zone, point = point, how = how,
                    worth = zone.value * math.exp(-seconds / ns.Route.HORIZON) }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.worth ~= b.worth then
            return a.worth > b.worth
        end
        return a.zone.uiMapId < b.zone.uiMapId
    end)
    return list
end

--- Where to go after this zone. The route says so itself when it goes on to do quests somewhere else. When it
--- does not get that far and there is little left here, it is the zone with the most to do for the time it takes
--- to get there.
---@return table? zone { uiMapId, count, xp, planned = boolean? }
function Planner.NextZone(player)
    local ahead = routePlan and ns.Settings.Get("routeMode") and zoneAhead(player, routePlan.stops)
    if ahead then
        return ahead
    elseif scanRoutine or ns.Settings.Get("routeMode") and ns.Style.Left() then
        return nil -- not known yet, or there is still something to finish here
    end
    local others = {}
    for _, zone in ipairs(Planner.ZoneTotals()) do
        if zone.uiMapId == player.uiMapId and zone.count >= Planner.FEW_QUESTS then
            return nil
        elseif zone.uiMapId ~= player.uiMapId and zone.count >= Planner.NEXT_ZONE_MIN_QUESTS then
            others[#others + 1] = zone
        end
    end
    local best = byWorth(player, others, (Planner.TravelFrom(player)))[1]
    return best and best.zone
end

--- What the route may cross the sea for: the best zones on other continents, and where the player comes ashore.
---@return table? { ashore = point, zones = table<number, boolean> [uiMapId] = true }
local function overseas(player, travel)
    local others = {}
    for _, zone in ipairs(Planner.SEA_ZONES > 0 and Planner.ZoneTotals() or {}) do
        local middle = zone.count >= Planner.NEXT_ZONE_MIN_QUESTS and middleOf(zone.uiMapId)
        if middle and middle.continent ~= player.continent then
            others[#others + 1] = zone
        end
    end
    local best = byWorth(player, others, travel)
    local ashore = best[1] and ns.Travel.Ashore(best[1].how)
    if not ashore then
        return nil
    end
    local zones = {}
    for index = 1, math.min(#best, Planner.SEA_ZONES) do
        if best[index].point.continent == best[1].point.continent then
            zones[best[index].zone.uiMapId] = true
        end
    end
    return { ashore = ashore, zones = zones }
end

local function isExcluded(questId, key)
    if key then
        return ns.Settings.IsSkipped(key)
    end
    return ns.Settings.IsHidden(questId)
end

-- Which flight paths, boats and speeds there are changes seldom, so how long it takes from one place to the next
-- is remembered from plan to plan.
Planner.GROUND_SECONDS = 600 -- ... but not for ever, so what is no longer used goes
Planner.GROUND_SPEED_SHARE = 0.03 -- the speeds are learned, and small changes make no difference to a plan
local ground -- { nodes, edges, runSpeed, flySpeed, madeAt, between, forget, known, player }

local function isStill(speed, before)
    return math.abs(speed - before) <= before * Planner.GROUND_SPEED_SHARE
end

local function groundFor(nodes)
    local runSpeed, flySpeed, now, edges = ns.Route.RUN_SPEED, ns.Travel.FLY_SPEED, GetTime(), Planner.TransportEdges()
    if not ground or ground.nodes ~= nodes or ground.edges ~= edges or not isStill(runSpeed, ground.runSpeed)
        or not isStill(flySpeed, ground.flySpeed) or now - ground.madeAt > Planner.GROUND_SECONDS then
        ground = { nodes = nodes, edges = edges, runSpeed = runSpeed, flySpeed = flySpeed, madeAt = now, known = {} }
        ground.between, ground.forget = ns.Travel.New(nodes, runSpeed, flySpeed, nil, edges)
    end
    return ground
end

local NO_NODES = {}

--- The travel-time function for a player standing here, with everything they can use: known
--- flight paths, boats and the Hearthstone (see ns.Travel).
---@return fun(a: table, b: table): number, table? travel
---@return number? continentMap
---@return table known the travel times that are known already, for ns.Route
function Planner.TravelFrom(player)
    local continentMap = ns.Zones.ContinentMap(player.uiMapId)
    local here = groundFor(continentMap and ns.FlightPoints.KnownAnywhere(player.uiMapId, ns.PlayerState.state.faction)
        or NO_NODES)
    if here.player and here.player ~= player then
        here.forget(here.player)
    end
    here.player = player
    local hearth = ns.Hearth.TravelOption(player, GetTime())
    return hearth and ns.Travel.WithHearth(here.between, hearth) or here.between, continentMap, here.known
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

local compared = {} -- { sign, at, pace }: when the last plan was compared with new ones
local startOver = false -- the last plan was made for something else than what the player wants now

--- Something the last plan rests on was wrong: a new one, compared with all there is.
ns.Detours.OnNews(function()
    ground, compared = nil, {}
    Planner.MarkRouteDirty()
end)

--- What a quest is worth for its weapon has changed: the player has another one, or the game has told more.
ns.Weapons.OnChange(function(quicker)
    compared, logDirty = {}, true
    Planner.RebuildPickups()
    if quicker and ns.Fights then
        ns.Fights.Stronger(quicker)
    end
end)

--- Tells one set of quests and steps from another.
local function signOf(quests, level)
    local sum, stops = 0, 0
    for _, quest in ipairs(quests) do
        sum, stops = sum + quest.questId * #quest.stops, stops + #quest.stops
    end
    return ("%d:%d:%d:%d"):format(level, #quests, stops, sum)
end

-- What the route has turned away from while nothing was done: how often, and how long it stays away from it.
local turned = { times = {}, till = {} }
-- Where the player is going now, and what was the case when they set out or last got something done on the way.
local heading -- { key, point, from, yards = Movement.Yards(), done = signOfDone() }
-- The step they are to finish before the route leads anywhere else, and where they set out for it.
-- { key, title, kind, point, from, yards = Movement.Yards(), nearest = yards from it at best, seconds,
--   aside = { key, point, nearest }? of the stop beside the way they are leaving it for }
local goal

--- The player wants another kind of route (ns.Style): a new one, that owes nothing to the last.
function Planner.StartOver()
    compared, currentKey, goal, startOver, routeDirty, plansInARow = {}, nil, nil, true, true, 0
    Planner.Tick()
end

--- Tells how far the player is by the quest log: its quests, what is finished of them, and the level.
local function signOfDone()
    local sum, state = 0, ns.PlayerState.state
    for questId, quest in pairs(state.active) do
        local parts = 1
        for _, objective in ipairs(quest.objectives) do
            parts = parts + (objective.finished and 1 or 0)
        end
        sum = sum + questId * parts
    end
    return ("%d:%d"):format(state.level, sum)
end

--- What was turned away from no longer counts once something has been done.
---@return string done see signOfDone
local function forgetTurns()
    local done = signOfDone()
    if turned.done ~= done then
        turned = { done = done, times = {}, till = {} }
    end
    return done
end

--- Whether the player is on the way to the goal. Not before the first steps, for right after a turn-in there may be
--- something better to do. It is given up when they have been carried somewhere or have gone elsewhere, or when there
--- turns out to be a mountain in between.
---@param travel fun(a: table, b: table): number
local function hasSetOut(player, travel)
    if not goal or goal.kind == "farm" then
        return false
    end
    local walked = ns.Movement.Yards() - goal.yards
    if walked < Planner.SET_OUT_YARDS and goal.from.continent == player.continent then
        return false
    end
    local left = goal.point.continent == player.continent
        and ns.Util.Distance(player.wx, player.wy, goal.point.wx, goal.point.wy) or goal.nearest
    local seconds, astray = travel(player, goal.point), left - goal.nearest
    if goal.from.continent ~= player.continent
        or ns.Util.Distance(goal.from.wx, goal.from.wy, player.wx, player.wy) > walked + Planner.CARRIED_YARDS
        or astray > Planner.ASTRAY_YARDS and (seconds > goal.seconds or astray > 2 * Planner.ASTRAY_YARDS)
        or seconds > goal.seconds + Planner.LONGER_SECONDS then
        goal = nil
        return false
    end
    goal.nearest = math.min(goal.nearest, left)
    return true
end

--- Whether a stop lies right beside the way to a goal that is still far away.
local function isAside(player, stop, travel)
    if goal.point.continent == player.continent
        and ns.Util.Distance(player.wx, player.wy, goal.point.wx, goal.point.wy) <= Planner.CLOSE_YARDS then
        return false
    end
    local there = travel(player, stop.point)
    return there <= Planner.ASIDE_SECONDS
        and there + travel(stop.point, goal.point) - travel(player, goal.point) <= Planner.ASIDE_DETOUR
end

--- The plan with the stop beside the way first that the player is already leaving it for, if it is still there and
--- they have not passed it by.
local function stayAside(player, plan, options)
    if not goal.aside then
        return nil
    end
    local kept = ns.Route.StartWith(player, plan, goal.aside.key, options)
    local first = kept.stops[1]
    local there, left = options.travel(player, first.point), options.travel(player, goal.point)
    if ns.Together.Has(first.action, goal.aside.key) and there <= 2 * Planner.ASIDE_SECONDS
        and (left > Planner.ASIDE_SECONDS / 2 or there <= left) then
        return kept
    end
    goal.aside = nil
end

--- Leads to the step the player is on the way to until it is done, also when another one would now be the better
--- choice: an arrow that changes its mind on the way only confuses. New stops come after it.
---@param plan table
---@param options table for ns.Route
---@return table plan
---@return boolean held whether that settles what comes first
local function holdGoal(player, plan, options)
    local first = plan.stops[1]
    if not first or pinnedKey or not hasSetOut(player, options.travel) then
        return plan, false
    end
    local kept = ns.Route.StartWith(player, plan, goal.key, options)
    local stop = kept.stops[1]
    if not ns.Together.Has(stop.action, goal.key) then
        return plan, false -- done, or the route has no use for it any more
    end
    if stop.point.wx ~= goal.point.wx or stop.point.wy ~= goal.point.wy then
        if goal.nearest <= ns.Route.THERE_YARDS then
            goal = nil -- done here, and what there is left of it is somewhere else: that has to pay like the rest
            return plan, false
        end
        goal.point, goal.nearest, goal.seconds = stop.point, math.huge, options.travel(player, stop.point)
    end
    local aside = stayAside(player, plan, options)
    if not aside and not ns.Together.Has(first.action, goal.key) and isAside(player, first, options.travel) then
        aside, goal.aside = plan, { key = first.action.key, point = first.point, nearest = math.huge }
    end
    if aside then
        aside.stops[1].action.aside = goal.title
    end
    return aside or kept, true
end

--- Remembers what the player is to do first now, when that is another step than before.
local function setGoal(player, first, travel)
    if first and (not goal or not ns.Together.Has(first.action, goal.key)) then
        goal = { key = first.action.key, title = first.action.title, kind = first.kind, point = first.point,
            from = { continent = player.continent, wx = player.wx, wy = player.wy }, yards = ns.Movement.Yards(),
            nearest = math.huge, seconds = travel(player, first.point) }
    end
end

--- Keeps the route from turning back to what it has just turned away from. Which of two places is the better one
--- can change with every step, above all where the way leads round something: then the player runs to and fro.
---@param plan table
---@param options table for ns.Route
---@return table plan
local function holdCourse(player, plan, options)
    local done = forgetTurns()
    local first, now = plan.stops[1], GetTime()
    if not first or not currentKey or pinnedKey or ns.Together.Has(first.action, currentKey) then
        return plan
    end
    -- What is right here is worth going back for, but not again and again: the way there may lead round a cliff.
    local isHere = first.point.continent == player.continent
        and ns.Util.Distance(first.point.wx, first.point.wy, player.wx, player.wy) <= ns.Nearby.YARDS
        and (turned.times[first.action.key] or 0) < Planner.TURNS_NEARBY
    if now < (turned.till[first.action.key] or 0) and not isHere then
        plan = ns.Route.StartWith(player, plan, currentKey, options)
        if ns.Together.Has(plan.stops[1].action, currentKey) then
            return plan
        end
    end
    local times = (turned.times[currentKey] or 0) + 1
    turned.times[currentKey], turned.till[currentKey] = times, now + Planner.TURN_BACK_SECONDS * 2 ^ (times - 1)
    if heading and heading.key == currentKey and heading.done == done then
        ns.Detours.GaveUp(heading.from, heading.point, player, ns.Movement.Yards() - heading.yards)
    end
    return plan
end

--- The plan the player is to follow, and where that takes them.
local function keepCourse(player, plan, options)
    for _, stop in ipairs(plan.stops) do
        stop.action.aside = nil
    end
    local held
    plan, held = holdGoal(player, plan, options)
    if not held then
        plan = holdCourse(player, plan, options)
        setGoal(player, plan.stops[1], options.travel)
    end
    local first = plan.stops[1]
    if first and (not heading or heading.key ~= first.action.key or heading.done ~= turned.done) then
        heading = { key = first.action.key, point = first.point, yards = ns.Movement.Yards(), done = turned.done,
            from = { continent = player.continent, wx = player.wx, wy = player.wy } }
    end
    return plan
end

--- The quests, and the places of errands as if each were one.
local function appendErrands(quests, errands)
    local all = {}
    for index, quest in ipairs(quests) do
        all[index] = quest
    end
    for _, errand in ipairs(errands) do
        all[#all + 1] = { stops = { errand } }
    end
    return all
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
    local travel, continentMap, known = Planner.TravelFrom(player)
    local abroad = not shared and overseas(player, travel) or nil
    local function gather()
        local quests, _, left = ns.Candidates.RouteQuests(state, eligibleIds, player, {
            isExcluded = isExcluded,
            allowNew = true,
            eligibility = ns.PlayerState.EligibilityContext(),
            offers = extraOffers,
            nextLevel = nextLevel, leads = leadsTo, overseas = abroad,
            weight = ns.Group.Size() > 1 and ns.Group.Weight or nil,
            yield = yield,
        })
        ns.Style.Prepare(player, quests, travel)
        return quests, left
    end
    local quests, left = gather()
    -- The route only leaves the last plan for a clear gain. Whether there is one is worth looking into when
    -- there are other quests than last time, and now and then.
    local previous = not startOver and routePlan and routePlan.stops or nil
    startOver = false
    local sign = signOf(quests, state.level)
    local afresh = not previous or sign ~= compared.sign or GetTime() - compared.at >= Planner.COMPARE_SECONDS
    local options = { travel = travel, known = known, yield = yield, previous = previous,
        room = math.max(0, ns.PlayerState.state.maxQuests - ns.PlayerState.state.numQuests),
        pace = not afresh and compared.pace or nil,
        goal = not pinnedKey and hasSetOut(player, travel) and (goal.aside or goal) or nil,
        farms = shared and {} or Planner.Farms(player, travel, previous), farmFreely = ns.Farming.IsMeasured() }
    local plan = ns.Route.Plan(player, quests, options)
    if ns.Style.Settle(plan, quests, travel) then
        -- The next zone to finish is known now, so what there is in it comes first.
        quests, left = gather()
        afresh, options.previous, options.pace = true, plan.stops, nil
        plan = ns.Route.Plan(player, quests, options)
    end
    if afresh then
        compared = { sign = sign, at = GetTime(), pace = plan.pace }
    end
    for _, stop in ipairs(plan.stops) do
        if stop.kind == "farm" then
            local minutes = math.max(1, math.floor(stop.work / 60 + 0.5))
            stop.action.detail = stop.action.toLevel and L.FARM_TO_LEVEL:format(stop.action.toLevel, minutes)
                or L.FARM_AWHILE:format(minutes)
        end
    end
    ns.Verdict.Update(plan, quests, ns.Nearby.Pace(plan), travel, player)
    local busy = plan.underway -- in the middle of an escort, who does not wait for anything else
    if not busy then
        plan = ns.Route.DoHere(player, plan, ns.Nearby.YARDS, ns.Nearby.Room(plan),
            { travel = travel, known = known })
    end
    local errands = ns.Nearby.Judge(player, plan, { quests = quests, left = left, hard = hardOffers }, travel)
    if not busy then
        local now = GetTime()
        forgetTurns()
        for _, more in ipairs({ Planner.FlightPathErrands(player, continentMap, plan), ns.Dungeons.Errands() }) do
            for _, errand in ipairs(more) do
                errand.notFirst = not errand.near and now < (turned.till[errand.key] or 0)
                errands[#errands + 1] = errand
            end
        end
        plan = ns.Route.AddErrands(player, plan, errands, { travel = travel, known = known, yield = yield,
            keep = currentKey })
        plan = keepCourse(player, plan, { travel = travel, known = known })
        ns.Headway.Explain(plan.stops)
    end
    ns.Detours.Look(player, plan.stops, appendErrands(quests, errands), yield)
    plan = ns.Route.Join(player, plan, { travel = travel, known = known })
    ns.Group.ShareRoute(plan)
    return plan
end

local transportEdges

--- Boat, zeppelin and tram connections for the player's faction and race (built once).
function Planner.TransportEdges()
    if not transportEdges then
        local faction = ns.PlayerState.state.faction
        if not faction or not ns.Transports then
            return {}
        end
        transportEdges = ns.Travel.TransportEdges(ns.Transports.routes, faction, ns.Zones.ToWorld,
            ns.Transports.StopName, ns.PlayerState.state.raceId)
    end
    return transportEdges
end

--- The boat, zeppelin or tram that the route itself takes to its first stop in a zone. The way from here is another
--- one: the route may fly somewhere else first.
local function rideOnRoute(uiMapId)
    for index, entry in ipairs(ranked) do
        if entry.order and entry.point.uiMapId == uiMapId then
            local how = index > 1 and entry.flight -- the next step says itself how to get there
            return how and how.transport and how or nil
        end
    end
end

--- How to get to the next zone when it takes a boat, zeppelin or tram: { transport, from, to } or nil.
local nextZoneTravel = { key = nil, how = nil }
function Planner.NextZoneTravel(player, nextZone)
    if not nextZone then
        return nil
    elseif nextZone.planned then
        return rideOnRoute(nextZone.uiMapId)
    end
    local key = nextZone.uiMapId .. ":" .. player.continent
    if nextZoneTravel.key ~= key then
        local middle, how = middleOf(nextZone.uiMapId), nil
        if middle then
            local _, found = ns.Travel.New(ns.FlightPoints.KnownAnywhere(player.uiMapId, ns.PlayerState.state.faction),
                ns.Route.RUN_SPEED, ns.Travel.FLY_SPEED, nil, Planner.TransportEdges())(player, middle)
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
---@return table<number, number> stops [uiMapId] = how many the plan has there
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
    return zones, stops
end

--- Flight points worth learning: any the route passes close to (a detour of up to
--- FLIGHTPATH_DETOUR seconds), and with a bigger allowance those in the zones the player stays in.
--- In a zone the route has no business in, one that looks close may be behind the mountains between the two,
--- so it counts only when the way there can be known. While a zone is being finished, only its own count.
--- One right here comes before the route leaves, and so does a look at the flight master's map while we
--- only think that the player has the point (see ns.FlightPoints).
function Planner.FlightPathErrands(player, continentMap, plan)
    if not continentMap then
        return {}
    end
    local faction = ns.PlayerState.state.faction
    local stay, stops = zonesToStayIn(player, plan)
    local finishing = ns.Style.Left()
    local missing, closest, closestYards = {}, nil, nil
    for _, node in ipairs(ns.FlightPoints.Missing(continentMap, faction)) do
        if node.point == node then
            local mapId, x, y = ns.Zones.ToZoneMap(continentMap, node)
            node.point = { continent = node.continent, wx = node.wx, wy = node.wy, uiMapId = mapId, x = x, y = y }
        end
        local yards = node.point.continent == player.continent
            and ns.Util.Distance(node.point.wx, node.point.wy, player.wx, player.wy) or math.huge
        node.near = yards <= ns.Nearby.YARDS
        local wanted = not node.unsure
            and (not finishing or ns.Style.ZoneOf(node.point.uiMapId) == finishing.uiMapId)
        if node.near or wanted then
            missing[#missing + 1] = node
        end
        if wanted and (not closest or yards < closestYards) then
            closest, closestYards = node, yards
        end
    end
    -- Without a single one the whole route is on foot, so the closest is worth a longer way.
    local first = #ns.FlightPoints.Known(continentMap, faction) == 0 and closest or nil
    local errands = {}
    for _, node in ipairs(missing) do
        local key, uiMapId = "flightpath:" .. node.nodeID, node.point.uiMapId
        local onTheWay = node.near or node == first or stops[uiMapId] or stay[uiMapId] or uiMapId == player.uiMapId
            or uiMapId == continentMap -- nobody knows which zone it is in
            or ns.Detours.CanAsk()
        if onTheWay and not ns.Settings.IsHidden(key) and not ns.Settings.IsSkipped(key) then
            errands[#errands + 1] = {
                key = key, point = node.point, near = node.near and ns.Nearby.YARDS or nil,
                budget = (node == first or stay[uiMapId]) and Planner.FLIGHTPATH_LATER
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
    routeDirty, routePlannedAt, plansInARow = false, time(), plansInARow + 1
    routePlannedFrom = { continent = player.continent, wx = player.wx, wy = player.wy }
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
    local age = time() - routePlannedAt
    if age >= Planner.ROUTE_PAUSE_SECONDS then
        plansInARow = 0
    end
    local due = not routePlan or routeDirty and plansInARow < Planner.ROUTES_IN_A_ROW
        or age >= Planner.ROUTE_REPLAN_SECONDS
    if UnitOnTaxi("player") then
        due = false -- nothing to choose in the air, and the route would start from mid-flight
    end
    -- In a party one plans for all, and the others follow that route.
    local shared = ns.Group.Active() and not ns.Group.IsHost()
        and ns.Group.Plan(player, (Planner.TravelFrom(player)))
    if shared then
        routePlan, routeDirty = shared, true -- plan afresh when the others are gone
        ns.Nearby.Clear()
        ns.Verdict.Clear()
        ns.Style.Clear()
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
    currentKey, goal = key, nil
    Planner.Tick()
end

function Planner.Unpin()
    pin(nil)
    currentKey, goal = nil, nil -- let the best suggestion take over at once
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
        return text .. " " .. L.CMD_WHY_LEFT:format(ns.Nearby.Reason(questId) or ns.Style.Reason(questId)
            or L.CMD_WHY_OTHERS)
    end
    local reason = L[reasonKey] or reasonKey
    if value then
        reason = reason:format(value)
    end
    return L.CMD_WHY_NO:format(questId, name, reason)
end

--- The quests that can be picked up now, by the last scan.
---@return number[]
function Planner.PickupIds()
    return eligibleIds
end

--- Whether the route has a step.
---@param key string
---@return boolean
function Planner.IsOnRoute(key)
    for _, entry in ipairs(ranked) do
        if ns.Together.Has(entry.action, key) then
            return true
        end
    end
    return false
end

--- Whether the route goes to somebody to buy a thing, and it is still missing: the game's own log knows first.
---@return boolean
function Planner.BuysFrom(npcId, itemId)
    for _, entry in ipairs(ranked) do
        local point, action = entry.point, entry.action
        if point.sold and point.npcId == npcId and point.itemId == itemId then
            local objective = action.logIndex and (C_QuestLog.GetQuestObjectives(action.questId) or {})[action.logIndex]
            return not (objective and objective.finished)
        end
    end
    return false
end

--- Whether the last plan knew everything there is to know here. It judges the quests around the player, so one from
--- further back says nothing about those at hand.
local function isPlannedHere()
    if scanRoutine or pickupsDirty or logDirty then
        return false
    elseif not ns.Settings.Get("routeMode") or ns.Group.Active() and not ns.Group.IsHost() then
        return true -- nothing is planned here
    elseif not routePlan or routeRoutine or routeDirty then
        return false
    end
    local player = ns.Zones.GetPlayerPosition()
    if player and (player.continent ~= routePlannedFrom.continent or ns.Util.Distance(player.wx, player.wy,
        routePlannedFrom.wx, routePlannedFrom.wy) > ns.Nearby.YARDS) then
        routeDirty = true
        return false
    end
    return true
end

--- Whether the route has a use for a quest that somebody offers the player now.
---@param questId number
---@return boolean? wanted nil while that is being worked out; it is known after one of the next updates
function Planner.Wants(questId)
    if ns.Settings.Get("routeMode") and not routePlan then
        return nil -- the list has everything there is until the first route is ready
    elseif Planner.IsOnRoute("pickup:" .. questId) then
        return true
    elseif isPlannedHere() then
        return false
    end
    return nil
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
