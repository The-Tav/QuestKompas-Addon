-- Dungeons: when the quests the player has (or can pick up) for one make the trip pay.
--
-- A dungeon pays when a run, with the way there, gives at least the XP per hour the player makes
-- now. What a run gives is the XP of the quests done there plus the kills on the way. How long a run
-- takes and what its kills give is measured on the player's own runs. Until there is one, the two
-- numbers below are assumptions: neither QuestieDB nor the game says.
--
-- Dungeon quests have no place in the outside world, so the route cannot hold them. Their pick-ups
-- go into the route as errands once a dungeon is close to paying.

local _, ns = ...
local Dungeons = ns.NewModule("Dungeons")

local L = ns.L

Dungeons.RUN_SECONDS = 3600     -- a run, until one is measured
Dungeons.KILL_SHARE = 1 / 3     -- XP per hour from its kills, as a share of the player's own pace, ditto
Dungeons.TURNIN_SECONDS = 60    -- per quest, for handing it in afterwards
Dungeons.MIN_QUESTS = 2
Dungeons.KEEP_SHARE = 0.85      -- a tip on screen stays until the dungeon pays this much less than needed
Dungeons.UPDATE_SECONDS = 10
Dungeons.ERRAND_SECONDS = 180   -- detour worth making for a quest the tip needs
Dungeons.REENTER_SECONDS = 900  -- back inside within this time: still the same run
Dungeons.MIN_RUN_SECONDS = 900  -- shorter than this was not a run
Dungeons.LOADING_SECONDS = 60   -- a gap up to this long is a loading screen; the rest the player was not in the game
Dungeons.DISMISS_SECONDS = 7200

-- Not for leveling in a group of five: battlegrounds, raids, the tram and the PvP halls.
local NOT_DUNGEONS = { [1977] = true, [2159] = true, [2257] = true, [2597] = true, [2677] = true, [2717] = true,
    [2917] = true, [2918] = true, [3277] = true, [3358] = true, [3428] = true, [3429] = true, [3456] = true,
    [3457] = true, [16597] = true }

local byArea                    -- [areaId] = dungeon { id, name, entrances }, alternative ids too
local questCache = {}           -- [questId] = dungeon or false
local runs                      -- QuestKompasDB.dungeonRuns: [areaId] = { runs, seconds, share }
local run                       -- QuestKompasCharDB.dungeon: the run the player is on
local list, updatedAt = {}, -math.huge -- dungeons with quests for the player, best first
local tip, pace                 -- the one on screen; the player's XP per hour

---@param savedRuns table QuestKompasDB.dungeonRuns
---@param savedRun table QuestKompasCharDB.dungeon
function Dungeons.Initialize(savedRuns, savedRun)
    runs, run = savedRuns, savedRun
    list, tip, updatedAt = {}, nil, -math.huge
end

function Dungeons.InvalidateCache()
    wipe(questCache)
    byArea = nil
end

local function areas()
    if not byArea then
        byArea = {}
        for id, row in pairs(ns.Zones.Dungeons()) do
            if not NOT_DUNGEONS[id] then
                local dungeon = { id = id, name = ns.Zones.AreaName(id, row[1]), entrances = row[4] or {} }
                byArea[id] = dungeon
                for _, other in ipairs(row[2] or {}) do
                    byArea[other] = byArea[other] or dungeon
                end
            end
        end
    end
    return byArea
end

--- The dungeon all of a creature's spawns are in, nil when some are outside.
local function homeOf(npcId)
    local home
    for areaId in pairs(ns.Database.NpcSpawns(npcId) or {}) do
        local dungeon = areas()[areaId]
        if not dungeon or (home and home ~= dungeon) then
            return nil
        end
        home = dungeon
    end
    return home
end

--- The dungeon a quest is handed in in, nil for the many that end outside.
local function endsIn(record)
    for _, npcId in ipairs(record.finishedBy and record.finishedBy[1] or {}) do
        local dungeon = homeOf(npcId)
        if dungeon then
            return dungeon
        end
    end
    return nil
end

--- Reads the objectives and the turn-in: one without a place outside, and the dungeon it is in.
local function insideOf(record)
    local home = endsIn(record)
    local inside = home ~= nil
    for _, entry in ipairs(ns.Candidates.DatabaseObjectives(record)) do
        if #entry.points() == 0 then
            inside = true
            for _, npcId in ipairs(entry.npcIds and entry.npcIds() or {}) do
                home = home or homeOf(npcId)
            end
        end
    end
    return inside, home
end

--- The dungeon a quest is done in: something it asks for, or the one to hand it in to, has no place
--- outside, and the data files the quest under a dungeon or knows the creature to live in one.
---@param record table? quest record
---@return table? dungeon { id, name, entrances }
function Dungeons.Of(record)
    if not record then
        return nil
    end
    local cached = questCache[record.id]
    if cached == nil then
        local inside, home = insideOf(record)
        cached = inside and (areas()[record.zoneOrSort or 0] or home) or false
        questCache[record.id] = cached
    end
    return cached or nil
end

-- Runs ------------------------------------------------------------------------------------------

--- How long a run takes and what its kills give, from the player's own runs when there are any.
---@return number seconds, number killShare, boolean measured
function Dungeons.RunOf(areaId)
    local own = runs and runs[areaId]
    if own then
        return own.seconds, own.share, true
    end
    local count, seconds, share = 0, 0, 0
    for _, entry in pairs(runs or {}) do
        count, seconds, share = count + 1, seconds + entry.seconds, share + entry.share
    end
    if count == 0 then
        return Dungeons.RUN_SECONDS, Dungeons.KILL_SHARE, false
    end
    return seconds / count, share / count, true
end

--- Stores a run that is over.
local function finishRun()
    if run.instanceId and run.seconds >= Dungeons.MIN_RUN_SECONDS and run.areaId then
        local share = run.pace and run.pace > 0 and math.max(0, run.xp) / run.seconds * 3600 / run.pace
            or Dungeons.KILL_SHARE
        local before = runs[run.areaId]
        local count = before and before.runs or 0
        local weight = 1 / math.min(count + 1, 5) -- recent runs count more than old ones
        runs[run.areaId] = { runs = count + 1,
            seconds = (before and before.seconds or 0) * (1 - weight) + run.seconds * weight,
            share = (before and before.share or 0) * (1 - weight) + share * weight }
    end
    wipe(run)
end

--- The player is in the game. Whoever logs out in a dungeon is not on the run meanwhile.
---@param epoch number seconds from time()
function Dungeons.Tick(epoch)
    if run and run.instanceId and not run.leftAt then
        run.seenAt = epoch
    end
end

--- The player entered the world: into a dungeon, or out of one.
---@param epoch number seconds from time()
function Dungeons.WorldEntered(epoch)
    if not run then
        return
    end
    local inside, kind = IsInInstance()
    if run.instanceId and not run.leftAt then
        local left = math.min(epoch, math.max(run.enteredAt, run.seenAt or run.enteredAt) + Dungeons.LOADING_SECONDS)
        run.seconds = run.seconds + math.max(0, left - run.enteredAt)
        run.leftAt = left
    end
    if not (inside and kind == "party") then
        return
    end
    local instanceId = select(8, GetInstanceInfo())
    if run.instanceId and (run.instanceId ~= instanceId or epoch - run.leftAt > Dungeons.REENTER_SECONDS) then
        finishRun()
    end
    if not run.instanceId then
        run.instanceId, run.areaId = instanceId, ns.Zones.AreaOfInstance(instanceId)
        run.seconds, run.xp, run.pace = 0, 0, pace
    end
    run.enteredAt, run.seenAt, run.leftAt = epoch, epoch, nil
end

--- XP earned inside. What a quest pays is taken off again: it is counted with the quests.
---@param xp number negative for a quest's reward
function Dungeons.Earned(xp)
    if run and run.instanceId and not run.leftAt then
        run.xp = run.xp + xp
    end
end

-- What pays -------------------------------------------------------------------------------------

--- The nearest way in.
local function entranceOf(dungeon, player, travel)
    local best, bestSeconds
    for _, place in ipairs(dungeon.entrances) do
        local uiMapId = ns.Zones.UiMapForArea(place[1])
        local continent, wx, wy
        if uiMapId then
            continent, wx, wy = ns.Zones.ToWorld(uiMapId, place[2], place[3])
        end
        if continent then
            local point = { continent = continent, wx = wx, wy = wy, uiMapId = uiMapId, x = place[2], y = place[3] }
            local seconds = travel(player, point)
            if seconds < math.huge and (not bestSeconds or seconds < bestSeconds) then
                best, bestSeconds = point, seconds
            end
        end
    end
    return best, bestSeconds
end

--- XP per hour of a run with these quests, compared with the player's own pace: 1 is as good.
---@param xp number the quests' XP
---@param quests number
---@param travelSeconds number to the entrance, by way of any pick-ups
---@return number share
function Dungeons.Worth(xp, quests, travelSeconds, runSeconds, killShare, ownPace)
    local seconds = travelSeconds + runSeconds + quests * Dungeons.TURNIN_SECONDS
    return (xp + killShare * ownPace * runSeconds / 3600) / (ownPace * seconds / 3600)
end

--- Seconds to fetch the quests, always the nearest one next, and then go to the entrance. Quests
--- that cannot be reached are left out.
local function tour(player, pickups, entrance, travel)
    local pending, reached, seconds, here = {}, {}, 0, player
    for index, pickup in ipairs(pickups) do
        pending[index] = pickup
    end
    while #pending > 0 do
        local nearest, nearestSeconds
        for index, pickup in ipairs(pending) do
            local leg = travel(here, pickup.point)
            if leg < math.huge and (not nearest or leg < nearestSeconds) then
                nearest, nearestSeconds = index, leg
            end
        end
        if not nearest then
            break
        end
        local pickup = table.remove(pending, nearest)
        reached[#reached + 1] = pickup
        seconds, here = seconds + nearestSeconds + ns.Route.WORK_SECONDS.pickup, pickup.point
    end
    return reached, seconds + travel(here, entrance)
end

local function sumXp(quests)
    local xp = 0
    for _, quest in ipairs(quests) do
        xp = xp + quest.xp
    end
    return xp
end

--- The most that one of the better weapons these quests give is worth, for the player uses one.
---@param known number? what others are worth that they get as well
local function bestWeapon(quests, known)
    local best = known or 0
    for _, quest in ipairs(quests) do
        local reward = ns.Weapons.Of(quest.questId)
        best = math.max(best, reward and reward.worth or 0)
    end
    return best
end

local function collect(state, eligibleIds, player)
    local found = {}
    local function add(questId, xp, point)
        local record = ns.Database.Quest(questId)
        local dungeon = Dungeons.Of(record)
        if not dungeon or ns.Settings.IsHidden(questId) then
            return
        end
        local entry = found[dungeon.id]
        if not entry then
            entry = { dungeon = dungeon, held = {}, pickups = {} }
            found[dungeon.id] = entry
        end
        local quests = point and entry.pickups or entry.held
        quests[#quests + 1] = { questId = questId, xp = xp, point = point, record = record }
    end
    for questId, entry in pairs(state.active) do
        local record = not entry.failed and ns.Database.Quest(questId)
        if record and (not entry.ready or endsIn(record))
            and (record.questLevel or 0) < state.level + ns.Eligibility.RED_LEVELS then
            add(questId, entry.xp or ns.Candidates.QuestXp(record, state.level))
        end
    end
    for _, questId in ipairs(eligibleIds) do
        local record = ns.Database.Quest(questId)
        if record and not state.activeSet[questId] and not state.completed[questId] and Dungeons.Of(record) then
            local point = ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(record.startedBy), player)
            if point then
                add(questId, ns.Candidates.QuestXp(record, state.level), point)
            end
        end
    end
    return found
end

--- What one dungeon offers the player now.
---@return table? { dungeon, held, pickups, xp, worth, state = "pays" | "pickup" | nil, ... }
local function judge(entry, player, travel, ownPace)
    local entrance, direct = entranceOf(entry.dungeon, player, travel)
    if not entrance then
        return nil
    end
    local runSeconds, killShare, measured = Dungeons.RunOf(entry.dungeon.id)
    entry.key, entry.entrance = "dungeon:" .. entry.dungeon.id, entrance
    entry.runSeconds, entry.measured = runSeconds, measured
    local heldXp = sumXp(entry.held)
    entry.xp, entry.travelSeconds, entry.worth = heldXp, direct, 0
    if not ownPace or ownPace <= 0 then
        return entry
    end
    local needed = tip and tip.key == entry.key and Dungeons.KEEP_SHARE or 1
    entry.weapon = bestWeapon(entry.held)
    if #entry.held >= Dungeons.MIN_QUESTS then
        entry.worth = Dungeons.Worth(heldXp + entry.weapon, #entry.held, direct, runSeconds, killShare, ownPace)
    end
    if #entry.pickups > 0 then
        local reached, seconds = tour(player, entry.pickups, entrance, travel)
        local quests = #entry.held + #reached
        local all, weapon = heldXp + sumXp(reached), bestWeapon(reached, entry.weapon)
        local worth = quests >= Dungeons.MIN_QUESTS
            and Dungeons.Worth(all + weapon, quests, seconds, runSeconds, killShare, ownPace) or 0
        if #reached > 0 and worth > entry.worth then
            entry.xp, entry.travelSeconds, entry.worth, entry.fetch = all, seconds, worth, reached
            entry.weapon = weapon
        end
    end
    if entry.worth >= needed then
        entry.state = entry.fetch and "pickup" or "pays"
    end
    return entry
end

--- XP per hour to compare with: this level and the last one, else the last half hour, else what the
--- route promises.
local function ownPace(plan)
    return ns.Diary.LongPace() or ns.Diary.Pace()
        or plan and plan.seconds > 0 and plan.earns and plan.earns / plan.seconds * 3600 or nil
end

--- Looks at the dungeons again when it is time. Called once per planner tick.
---@param player table position
---@param eligibleIds number[] quests the player can pick up
---@param options table { travel = fun(): (fun(a, b): number), plan = table?, now = number, epoch = number }
function Dungeons.Update(player, eligibleIds, options)
    if run and run.leftAt and options.epoch - run.leftAt > Dungeons.REENTER_SECONDS then
        finishRun()
    end
    if not ns.Settings.Get("dungeons") then
        list, tip = {}, nil
        return
    end
    if options.now - updatedAt < Dungeons.UPDATE_SECONDS then
        return
    end
    updatedAt = options.now
    pace = ownPace(options.plan)
    local travel = options.travel()
    list = {}
    for _, entry in pairs(collect(ns.PlayerState.state, eligibleIds, player)) do
        list[#list + 1] = judge(entry, player, travel, pace)
    end
    table.sort(list, function(a, b)
        if a.worth ~= b.worth then
            return a.worth > b.worth
        end
        return a.dungeon.id < b.dungeon.id
    end)
    tip = nil
    for _, entry in ipairs(list) do
        if not tip and entry.state and not ns.Settings.IsHidden(entry.key) and not ns.Settings.IsSkipped(entry.key) then
            tip = entry
        end
    end
end

--- Forces a fresh look at the next tick, e.g. when the quest log changed.
function Dungeons.MarkDirty()
    updatedAt = -math.huge
end

---@return table? tip the dungeon worth going to now, see `judge`
function Dungeons.Tip()
    return tip
end

---@return table[] every dungeon with quests for the player, the best first
function Dungeons.List()
    return list
end

--- "4 quests, 6,800 XP, a better weapon, 60 min, bring a group"
function Dungeons.Describe(entry)
    local quests = #entry.held + (entry.fetch and #entry.fetch or 0)
    local parts = { (quests == 1 and L.DUNGEON_QUEST or L.DUNGEON_QUESTS):format(quests),
        L.XP_AMOUNT:format(ns.Util.FormatNumber(entry.xp)) }
    parts[#parts + 1] = (entry.weapon or 0) > 0 and L.DUNGEON_WEAPON or nil
    parts[#parts + 1] = L.TIME_MINUTES:format(math.floor((entry.runSeconds + entry.travelSeconds) / 60 + 0.5))
    parts[#parts + 1] = L.DUNGEON_GROUP
    return table.concat(parts, L.COMMA)
end

--- The entrance as a step, for a pinned dungeon.
---@param key string "dungeon:<areaId>"
---@return table? entry
function Dungeons.Entry(key, player)
    for _, found in ipairs(list) do
        if found.key == key and #found.held + #found.pickups > 0 then
            local point = found.entrance
            return { point = point, score = 0,
                distance = point.continent == player.continent
                    and ns.Util.Distance(point.wx, point.wy, player.wx, player.wy) or 0,
                action = { key = key, kind = "dungeon", questId = key, title = found.dungeon.name,
                    detail = Dungeons.Describe(found), xp = 0 } }
        end
    end
    return nil
end

--- Pick-ups the tip needs, for the route to pass by.
---@return table[] errands { key, point, budget, action }
function Dungeons.Errands()
    local errands = {}
    for _, pickup in ipairs(tip and tip.fetch or {}) do
        local key = "pickup:" .. pickup.questId
        if not ns.Settings.IsSkipped(key) and not ns.PlayerState.state.activeSet[pickup.questId] then
            errands[#errands + 1] = { key = key, point = pickup.point, budget = Dungeons.ERRAND_SECONDS,
                action = { key = key, kind = "pickup", questId = pickup.questId, title = pickup.record.name,
                    detail = pickup.point.label, xp = pickup.xp, dungeon = tip.dungeon.name } }
        end
    end
    return errands
end
