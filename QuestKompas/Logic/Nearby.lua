-- Quests on offer right where the player stands that the route leaves out. The route is the best
-- plan for the next while, so a quest that is handed in somewhere the plan does not get to is worth
-- nothing to it, even when the player stands in front of whoever gives it. This looks at those:
--
--   * One that pays on its own is taken along: picking it up costs a moment, and the route does the
--     rest when it comes that way. ns.Route.AddErrands puts it in before the route leaves.
--   * For any other there is a reason, and the window says it, so nothing on offer is passed over
--     without a word.

local _, ns = ...
local Nearby = ns.NewModule("Nearby")

local L, Util = ns.L, ns.Util

Nearby.YARDS = 100            -- how far away "here" goes
Nearby.JUDGE_YARDS = 400      -- looked at ahead, for the player walks on between two plans
Nearby.LOG_SPARE = 4          -- room in the quest log that is left for the quests of the route
Nearby.CARRY = 6              -- quests in the log that the route has no use for yet: no more are taken along
Nearby.SHARE = 0.25           -- what one has to pay by itself, as a share of the route's pace
Nearby.KEEP = 0.8             -- ... and a little less than that when it is on its way already
Nearby.DISMISS_SECONDS = 7200
Nearby.HARD_LEVELS = 10       -- a quest more levels above the player than this is not worth a word

-- Quests of a battleground say where they belong: Alterac Valley, Warsong Gulch, Arathi Basin and the
-- Darkspear Islands.
local BATTLEGROUNDS = { [2597] = true, [3277] = true, [3358] = true, [16606] = true }

local judged = {} -- { questId, key, action, point, reason = string?, last = boolean, tried = boolean }[]
local taken = {} -- [key] = true: taken along in the last plan
local tooHard = {} -- the first step of each red quest in the log, from ns.Candidates.FromQuestLog

local function yards(player, point)
    return point.continent == player.continent and Util.Distance(point.wx, point.wy, player.wx, player.wy)
        or math.huge
end

--- The most quests the route has in the log at once.
local function busiest(stops, held)
    local most = held
    for _, stop in ipairs(stops) do
        if stop.kind == "pickup" then
            held = held + 1
        elseif stop.kind == "turnin" then
            held = held - 1
        end
        most = math.max(most, held)
    end
    return most
end

--- How many quests more than the route's own there is room for in the log.
---@param plan table from ns.Route.Plan
---@return number
function Nearby.Room(plan)
    local state = ns.PlayerState.state
    return state.maxQuests - Nearby.LOG_SPARE - busiest(plan.stops, state.numQuests)
end

--- How many quests in the log the route has nothing to do for.
---@param planned table<number, boolean> the quests it does something for
local function carried(planned)
    local count = 0
    for questId in pairs(ns.PlayerState.state.activeSet) do
        count = count + (planned[questId] and 0 or 1)
    end
    return count
end

--- Seconds for the quest by itself, from its giver to where it is handed in.
local function tripSeconds(quest, travel)
    local seconds, previous = ns.Route.QUEST_OVERHEAD, nil
    for _, stop in ipairs(quest.stops) do
        seconds = seconds + (previous and travel(previous, stop.point) or 0)
            + (stop.work or ns.Route.WORK_SECONDS[stop.kind] or 0)
        previous = stop.point
    end
    return seconds
end

--- When there will be something to do for a quest that is taken along: the first of its stops in
--- another zone.
local function whenToDoIt(quest)
    local home = quest.stops[1].point.uiMapId
    for index = 2, #quest.stops do
        local stop = quest.stops[index]
        if stop.point.uiMapId ~= home then
            return (stop.kind == "turnin" and L.TAKE_TURNIN or L.TAKE_DO):format(ns.Zones.MapName(stop.point.uiMapId))
        end
    end
    return L.TAKE_ALONG
end

--- Why the route leaves a quest out that the player could do; nil when it is worth taking along.
---@param quest RouteQuest
---@param pace number XP per second of the route
---@param enough number the share of it that the quest has to pay by itself
---@return string? reason, number? share of the route's pace that it pays by itself
local function reasonAgainst(quest, record, pace, enough, travel, level)
    local dungeon = ns.Dungeons.Of(record)
    if dungeon then
        return L.NEARBY_DUNGEON:format(dungeon.name)
    elseif record and ns.Candidates.NeedsGroup(record, level) and ns.Group.EliteFactor() < 1 then
        return L.NEARBY_GROUP
    end
    local seconds = tripSeconds(quest, travel)
    local share = pace > 0 and quest.value / seconds / pace or 1
    if share < enough then
        if seconds == math.huge then
            return L.NEARBY_NO_WAY
        end
        return L.NEARBY_FAR:format(math.max(1, math.floor(seconds / 60 + 0.5)), Util.FormatNumber(quest.xp or 0))
    end
    return nil, share
end

--- Why a quest cannot be planned at all.
---@param left string "UNKNOWN" | "OTHER", see ns.Candidates.RouteQuests
local function reasonItCannot(record, left, player)
    local dungeon = ns.Dungeons.Of(record)
    if left == "OTHER" then
        return L.NEARBY_OTHER
    elseif dungeon then
        return L.NEARBY_DUNGEON:format(dungeon.name)
    end
    -- Every step has a place, but one of them is across the sea.
    local places, away = { ns.Locations.ForQuestGivers(record.finishedBy) }, nil
    for _, objective in ipairs(ns.Candidates.DatabaseObjectives(record)) do
        places[#places + 1] = objective.points()
    end
    for _, points in ipairs(places) do
        if #points == 0 then
            return L.NEARBY_UNKNOWN
        elseif not ns.Scoring.NearestPoint(points, player) then
            away = away or points[1]
        end
    end
    return away and L.NEARBY_AWAY:format(ns.Zones.MapName(away.uiMapId)) or L.NEARBY_UNKNOWN
end

local function pickupOf(questId, record, name, point)
    return { key = "pickup:" .. questId, kind = "pickup", questId = questId,
        title = record and record.name or name or ("#" .. questId), detail = point.label,
        xp = record and ns.Candidates.QuestXp(record, ns.PlayerState.state.level) or 0 }
end

--- Goes through the quests on offer round the player that the plan does not pick up.
---@param player table position
---@param plan table from ns.Route.Plan
---@param offered table { quests = RouteQuest[] (what the plan could choose from),
---                       left = table<number, string> ([questId] = why it could not be planned at all),
---                       hard = QuestOffer[] (red quests; only `questId` when from QuestieDB) }
---@param travel fun(a, b): number seconds
---@return table[] errands for ns.Route.AddErrands: the ones to take along, and what can be handed in here
function Nearby.Judge(player, plan, offered, travel)
    judged = {}
    local state = ns.PlayerState.state
    local planned = {}
    for _, stop in ipairs(plan.stops) do
        planned[stop.action.questId] = true
    end
    local function add(questId, action, point, reason)
        local distance = yards(player, point)
        if distance > Nearby.JUDGE_YARDS or planned[questId] or state.activeSet[questId]
            or state.completed[questId] or ns.Settings.IsHidden(questId) or ns.Settings.IsSkipped(action.key) then
            return nil
        end
        local record = ns.Database.Quest(questId)
        local battleground = record ~= nil and BATTLEGROUNDS[record.zoneOrSort] == true
        local entry = { questId = questId, key = action.key, action = action, point = point,
            reason = battleground and L.NEARBY_BATTLEGROUND or reason, last = battleground,
            tried = distance <= Nearby.YARDS }
        judged[#judged + 1] = entry
        return entry
    end

    local seconds = plan.seconds + ns.Route.QUEST_OVERHEAD * plan.quests
    local pace = seconds > 0 and plan.earns / seconds or 0
    local wanted, errands = {}, {}
    for _, quest in ipairs(offered.quests) do
        local first = quest.stops[1]
        if first.kind == "turnin" and not planned[quest.questId] and yards(player, first.point) <= Nearby.YARDS then
            -- Done, and handing it in is all that is left: worth the few steps, however little it pays.
            errands[#errands + 1] = { key = first.action.key, point = first.point, budget = math.huge,
                near = Nearby.YARDS, action = first.action }
        end
        -- Not the ones that are not on offer yet: follow-ups and those of the next level.
        if first.kind == "pickup" and not quest.after and not quest.needXp
            and yards(player, first.point) <= Nearby.JUDGE_YARDS then
            local enough = Nearby.SHARE * (taken[first.action.key] and Nearby.KEEP or 1)
            local reason, share = reasonAgainst(quest, ns.Database.Quest(quest.questId), pace, enough, travel,
                state.level)
            local entry = add(quest.questId, first.action, first.point, reason)
            if entry and not entry.reason and entry.tried then
                entry.share, entry.quest = share, quest
                wanted[#wanted + 1] = entry
            end
        end
    end
    for questId, reason in pairs(offered.left) do
        local record = ns.Database.Quest(questId)
        local point = ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(record.startedBy), player)
        if point and yards(player, point) <= Nearby.JUDGE_YARDS then
            add(questId, pickupOf(questId, record, nil, point), point, reasonItCannot(record, reason, player))
        end
    end
    for _, offer in ipairs(offered.hard) do
        local record = ns.Database.Quest(offer.questId)
        local questLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, state.level)
        local point = questLevel <= state.level + Nearby.HARD_LEVELS
            and (ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(record.startedBy), player)
                or offer.uiMapId and ns.Offers.Point(offer))
        if point then
            add(offer.questId, pickupOf(offer.questId, record, offer.name, point), point,
                L.NEARBY_HARD:format(questLevel - ns.Eligibility.RED_LEVELS + 1))
        end
    end

    table.sort(wanted, function(a, b)
        if a.share ~= b.share then
            return a.share > b.share
        end
        return a.questId < b.questId
    end)
    local room, carry = Nearby.Room(plan), Nearby.CARRY - carried(planned)
    taken = {}
    for index, entry in ipairs(wanted) do
        if index > carry then
            entry.reason = L.NEARBY_ENOUGH
        elseif index <= room then
            entry.action.note, taken[entry.key] = whenToDoIt(entry.quest), true
            errands[#errands + 1] = { key = entry.key, point = entry.point, budget = math.huge, near = Nearby.YARDS,
                action = entry.action }
        else
            entry.reason = L.NEARBY_LOG
        end
    end
    return errands
end

--- Nothing is known any more, for example because another player plans the route.
function Nearby.Clear()
    judged = {}
end

local function distanceOf(entry, player)
    local distance = yards(player, entry.point)
    return distance < math.huge and distance or 0
end

--- The nearest place for a red quest in the log, as an entry for the list and for the window's step.
---@return table? entry nil when there is none on this continent
local function heldEntry(action, player)
    local point, distance = ns.Scoring.NearestPoint(action.points, player)
    return point and { key = action.key, questId = action.questId, action = action, point = point, score = 0,
        distance = distance, reason = L.NEARBY_HARD:format(action.fromLevel) } or nil
end

--- The quests here that the route leaves out, each with the reason; the closest first, and those of
--- battlegrounds last. That is the ones on offer round the player, and the red ones in the log that
--- are done in this zone.
---@param player table position
---@param ranked table[] the steps that are shown anyway
---@param held table[]? red quests in the log, from ns.Candidates.FromQuestLog
---@return table[] entries { key, action, point, distance, reason }
function Nearby.List(player, ranked, held)
    tooHard = held or {}
    local found = {}
    if not ns.Settings.Get("nearby") then
        return found
    end
    local shown = {}
    for _, entry in ipairs(ranked) do
        shown[entry.action.key] = true
    end
    local tip = ns.Dungeons.Tip()
    for _, quest in ipairs(tip and tip.fetch or {}) do
        shown["pickup:" .. quest.questId] = true -- the line about the dungeon has them
    end
    for _, action in ipairs(tooHard) do
        local entry = not shown[action.key] and not ns.Settings.IsHidden(action.questId)
            and not ns.Settings.IsSkipped("nearby:" .. action.questId) and heldEntry(action, player)
        if entry and entry.point.uiMapId == player.uiMapId then
            found[#found + 1] = entry
        end
    end
    local state = ns.PlayerState.state
    -- The window says so when the log is full.
    for _, entry in ipairs(ns.PlayerState.IsQuestLogFull() and {} or judged) do
        if yards(player, entry.point) <= Nearby.YARDS and not shown[entry.key] and not state.activeSet[entry.questId]
            and not state.completed[entry.questId] and not ns.Settings.IsHidden(entry.questId) then
            if not entry.reason then
                -- One to take along that was too far off when the route was planned.
                if not entry.tried then
                    entry.tried = true
                    ns.Planner.MarkRouteDirty()
                end
            elseif not ns.Settings.IsSkipped("nearby:" .. entry.questId) then
                found[#found + 1] = { key = entry.key, questId = entry.questId, action = entry.action,
                    point = entry.point, reason = entry.reason, last = entry.last or nil,
                    distance = distanceOf(entry, player) }
            end
        end
    end
    table.sort(found, function(a, b)
        if a.last ~= b.last then
            return b.last == true
        elseif a.distance ~= b.distance then
            return a.distance < b.distance
        end
        return a.questId < b.questId
    end)
    return found
end

--- Why the route leaves out a quest here; nil when it does not, or when it is somewhere else.
---@return string?
function Nearby.Reason(questId)
    for _, entry in ipairs(judged) do
        if entry.questId == questId then
            return entry.reason
        end
    end
    return nil
end

--- Puts a line about a quest here away for a while. The route may still pick it up later.
function Nearby.Dismiss(questId)
    ns.Settings.Skip("nearby:" .. questId, Nearby.DISMISS_SECONDS)
end

--- A quest here as a step, when the player wants it all the same.
---@param key string "pickup:<questId>", or the objective of a red quest in the log
---@return table? entry
function Nearby.Entry(key, player)
    for _, action in ipairs(tooHard) do
        if action.key == key then
            return heldEntry(action, player)
        end
    end
    local state = ns.PlayerState.state
    for _, entry in ipairs(judged) do
        if entry.key == key and not state.activeSet[entry.questId] and not state.completed[entry.questId] then
            return { point = entry.point, score = 0, distance = distanceOf(entry, player), action = entry.action }
        end
    end
    return nil
end
