-- What the steps of the route take the player, against what the route reckoned with.
--
-- At every look the route has a number of seconds for the step the player is at: the way there, and what is left to
-- do. What that number goes down by between two looks is the time the route thinks went by, and the clock says how
-- much did. Both are kept for the walking, for the talk with those who give and take quests, and for all of it
-- together. The first two correct the route, so that it reckons with the player's own way of getting about: fights
-- on the road, detours round a hill, quests that are read before they are taken. The last one says how far the
-- route can be trusted, and is shown to the player.
--
-- What is not the route's doing is left out: standing still, and walking off to do something else. Boats and flights
-- take the time they take.

local _, ns = ...
local Timing = ns.NewModule("Timing")

local Util = ns.Util

Timing.TALK_YARDS = 15       -- this close to somebody the player is with them
Timing.TALK_MOST = 60        -- seconds; more than that with one person is not about the quest
Timing.LEG_LEAST = 10        -- seconds; a shorter walk says nothing
Timing.LEG_MOST = 3          -- times what was reckoned; beyond that the player was off to something else
Timing.WALK_TRUST = 600      -- the route's own reckoning weighs as much as so many seconds of walking
Timing.WALK_MEMORY = 5400
Timing.WALK_LIMITS = { 0.9, 1.6 }
Timing.TALK_TRUST = 10       -- ... or so many talks
Timing.TALK_MEMORY = 60
Timing.TALK_LIMITS = { 3, 30 }
Timing.REPORT_SECONDS = 1200  -- on the route, before Timing.Report says anything
Timing.REPORT_MEMORY = 14400  -- about the last hours

-- QuestKompasCharDB.timing = { walk = { due, took }, talk = { due, took }, all = { due, took, xp } }; the talks' `due`
-- is how many there were, the others are seconds.
local saved
local last -- { action, at, away, work, phase = "walk" | "talk" | "work" | "ride", riding, dead }: the last look
local leg  -- { due, took }: the walk under way
local step -- { due, took, xp, talk }: all of the step so far
local earned = 0 -- XP since the last look
local usual = {} -- seconds for a talk before anything is measured

local function clamp(value, range)
    return math.min(range[2], math.max(range[1], value))
end

---@param savedTable table QuestKompasCharDB.timing
function Timing.Initialize(savedTable)
    saved = savedTable
    for _, key in ipairs({ "walk", "talk", "all" }) do
        saved[key] = saved[key] or { due = 0, took = 0 }
    end
    saved.all.xp = saved.all.xp or 0
    last, leg, step, earned = nil, nil, nil, 0
    usual.pickup = usual.pickup or ns.Route.WORK_SECONDS.pickup
    usual.turnin = usual.turnin or ns.Route.WORK_SECONDS.turnin
    Timing.Apply()
end

--- How many times longer getting somewhere takes than the distance and the player's speed say.
---@return number
function Timing.Walking()
    if not saved then
        return 1
    end
    return clamp((Timing.WALK_TRUST + saved.walk.took) / (Timing.WALK_TRUST + saved.walk.due), Timing.WALK_LIMITS)
end

--- Seconds with somebody who gives or takes a quest.
local function talking(kind)
    return clamp((Timing.TALK_TRUST * usual[kind] + saved.talk.took) / (Timing.TALK_TRUST + saved.talk.due),
        Timing.TALK_LIMITS)
end

function Timing.Apply()
    for kind in pairs(usual) do
        ns.Route.WORK_SECONDS[kind] = talking(kind)
    end
end

--- Adds to a sum, and lets what was seen long ago fade.
---@param size number how much there is in it now
local function fade(sum, size, memory)
    if size > memory then
        for key, value in pairs(sum) do
            sum[key] = value * memory / size
        end
    end
end

local function add(sum, due, took)
    sum.due, sum.took = sum.due + due, sum.took + took
end

local function endLeg()
    if leg and leg.due >= Timing.LEG_LEAST then
        local took = math.min(leg.took, Timing.LEG_MOST * leg.due)
        add(saved.walk, leg.due, took)
        fade(saved.walk, saved.walk.took, Timing.WALK_MEMORY)
        step.took = step.took - (leg.took - took)
    end
    leg = nil
end

local function endStep()
    add(saved.all, math.max(0, step.due), math.max(0, step.took))
    saved.all.xp = saved.all.xp + step.xp
    fade(saved.all, saved.all.took, Timing.REPORT_MEMORY)
    step = nil
end

--- Whether a step is done, and not only left.
local function isDone(action)
    local state = ns.PlayerState.state
    if action.kind == "pickup" then
        return state.activeSet[action.questId] == true
    elseif action.kind == "turnin" then
        return state.active[action.questId] == nil
    elseif action.kind == "flightpath" then
        return ns.FlightPoints.Has(tonumber(action.key:match("%d+"))) == true
    end
    for _, part in ipairs(action.parts or { action }) do
        local quest, index = state.active[part.questId], ns.Together.IndexOf(part)
        local objective = quest and index and quest.objectives[index]
        if quest and not quest.ready and not (objective and objective.finished) then
            return false
        end
    end
    return true
end

--- What is left to do at a step.
---@return table? work { [part's key] = { units, seconds = for each of them } }, nil when nobody knows
local function workLeft(action)
    if action.kind ~= "objective" then
        local seconds = action.kind == "flightpath" and 0 or ns.Route.WORK_SECONDS[action.kind]
        return seconds and { [action.key] = { units = 1, seconds = seconds } }
    end
    local work = {}
    for _, part in ipairs(action.parts or { action }) do
        local quest, index = ns.PlayerState.state.active[part.questId], ns.Together.IndexOf(part)
        local objective = quest and index and quest.objectives[index]
        local over = not quest or quest.ready or objective and objective.finished
        if part.unitSeconds and objective and objective.numRequired then
            work[part.key] = { seconds = part.unitSeconds * (part.slower or 1),
                units = over and 0 or math.max(0, objective.numRequired - (objective.numFulfilled or 0)) }
        elseif part.seconds then
            work[part.key] = { seconds = part.seconds, units = over and 0 or 1 }
        else
            return nil
        end
    end
    return work
end

--- The seconds that the route had reckoned for what has been done since the last look.
---@param now table? work left now, nil when all of it is done
local function workDone(before, now)
    local seconds = 0
    for key, part in pairs(before) do
        seconds = seconds + math.max(0, part.units - (now and now[key] and now[key].units or 0)) * part.seconds
    end
    return seconds
end

---@param before table? the last look
local function phaseOf(player, entry, atPlace, before)
    local action = entry.action
    if not player or entry.flight then
        return "ride"
    end
    local yards = Util.Distance(player.wx, player.wy, entry.point.wx, entry.point.wy)
    if action.kind == "pickup" or action.kind == "turnin" then
        return yards <= Timing.TALK_YARDS and "talk" or "walk"
    elseif action.kind == "flightpath" then
        return yards <= Timing.TALK_YARDS and "work" or "walk"
    elseif action.seconds then
        -- Somebody who is brought to safety walks away from where it began, and the player with them.
        local begun = before and before.phase == "work" and before.action.key == action.key
        return (begun or yards <= ns.Area.AROUND_YARDS) and "work" or "walk"
    end
    return atPlace and "work" or "walk"
end

--- What the last look comes to, now that the next one is here.
---@param before table the last look
---@param after table? this one, when it is of the same step
---@param done boolean the step is done
---@param seconds number between the two
---@param idle boolean
local function count(before, after, done, seconds, idle)
    step = step or { due = 0, took = 0, xp = 0, talk = 0 }
    local spent = (not idle or before.riding or before.dead) and seconds or 0
    if before.phase == "talk" then
        spent = math.min(seconds, math.max(0, Timing.TALK_MOST - step.talk)) -- whoever reads a quest stands still
    end
    step.took, step.xp = step.took + spent, step.xp + earned
    if before.phase == "ride" then
        step.due = step.due + spent -- nothing to learn, but it belongs to the time on the route
    elseif after and after.phase ~= "ride" then
        step.due = step.due + before.away - after.away
    elseif done then
        step.due = step.due + before.away
    end
    if after or done then
        step.due = step.due + workDone(before.work, after and after.work)
    end
    if before.phase == "talk" then
        step.talk = step.talk + spent
    elseif before.dead or after and after.dead then
        leg = nil -- running back as a ghost is what a death costs, not what walking takes
    elseif before.phase == "walk" and after and after.phase ~= "ride" then
        leg = leg or { due = 0, took = 0 }
        leg.due, leg.took = leg.due + (before.away - after.away) / Timing.Walking(), leg.took + spent
    end
end

--- One look per planner tick.
---@param player table? { continent, wx, wy }, nil on a flight
---@param entry table? what the player is to do now, with `away` = the seconds it takes to get there
---@param now number seconds
---@param atPlace boolean where the step is done (see ns.Headway)
---@param idle boolean the player has been standing still
function Timing.Sample(player, entry, now, atPlace, idle)
    local before, action = last, entry and entry.action
    last = nil
    if not saved then
        return
    end
    local work = action and workLeft(action)
    local phase = work and phaseOf(player, entry, atPlace, before)
    if phase == "ride" or phase and entry.away and entry.away < math.huge
        and entry.point.continent == player.continent then
        last = { action = action, at = now, away = phase == "walk" and entry.away or 0, work = work, phase = phase,
            riding = player == nil, dead = UnitIsDeadOrGhost("player") }
    end
    if not before or now - before.at > ns.Headway.GAP_SECONDS then
        leg, step, earned = nil, nil, 0
        return
    end
    local after = last and last.action.key == before.action.key and last or nil
    local done = not after and isDone(before.action)
    count(before, after, done, now - before.at, idle)
    earned = 0
    if not after or after.phase ~= "walk" then
        endLeg()
    end
    if not after then
        if done and before.phase == "talk" then
            add(saved.talk, 1, step.talk)
            fade(saved.talk, saved.talk.due, Timing.TALK_MEMORY)
            Timing.Apply()
        end
        endStep()
    end
end

--- The XP bar moved.
---@param xp number
function Timing.Earned(xp)
    earned = earned + xp
end

--- How the route's reckoning holds, over the last hours on the route.
---@return table? report { due, took (seconds), planned, real (XP per hour of the steps that were done: by the time the
---                        route had reckoned for them, and by the time they took) }, nil until enough is measured
function Timing.Report()
    local all = saved and saved.all
    if not all or all.took < Timing.REPORT_SECONDS or all.due <= 0 then
        return nil
    end
    return { due = all.due, took = all.took, planned = all.xp / all.due * 3600, real = all.xp / all.took * 3600 }
end

--- How much has been measured so far.
---@return number seconds
function Timing.Measured()
    return saved and saved.all.took or 0
end

---@return number seconds of walking that were measured
function Timing.Walks()
    return saved and saved.walk.took or 0
end
