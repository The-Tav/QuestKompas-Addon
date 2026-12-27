-- How it goes with what the player is doing, against what the route reckoned with.
--
-- The route knows how many creatures there are, and for most things how often they drop. It does not know that
-- three others are killing them too, that they are slow to come back, or that this one thing hardly ever drops. So
-- it keeps count: so much should have been done by now, and so much is. A step that goes much slower than reckoned
-- gets the time that it takes instead, and when it does not pay any more at that rate the route goes on without it.
--
-- One bad run says little. The reckoning weighs as much as a few of the things the player is after, so it takes
-- minutes without luck before a step is judged, and it gets another chance when luck turns, or later: a place that
-- was crowded tonight need not be tomorrow.

local _, ns = ...
local Headway = ns.NewModule("Headway")

local L, Util = ns.L, ns.Util

Headway.TRUST = 3          -- the reckoning weighs as much as so many of the things
Headway.PACE_SECONDS = 600 -- ... but how fast the kills come is known after so long, however rare the thing is
Headway.IDLE_SECONDS = 15  -- without a step, the player is doing something else
Headway.REST_SECONDS = 40  -- ... unless there was a fight before that, for then they eat and drink
Headway.GAP_SECONDS = 120  -- longer than this between two looks was a loading screen or the like
Headway.HALF_SECONDS = 7200 -- what was seen counts for half after so long
Headway.WORTH_SAYING = 1.5 -- times slower, and the player is told why the route leaves a step
Headway.DEADLY = 2         -- so many deaths at a step are no accident

-- QuestKompasCharDB.headway: ["questId:index"] = { due, paid, got, have, at, unit }: how many there should have been by
-- the time spent, and by the XP that the kills have paid, how many there came, how many there were then, when that was,
-- and the seconds that one was reckoned to take, where the kills pay.
local saved = {}
local earned = 0 -- XP from kills since the last look
local last       -- { at, yards, busyTill, action }: the last look, and the step the player was at then
local doing      -- { key, title }: the step the player was at, last time they were at one
local deaths = {} -- [step key] = how many times the player died there since they logged in

function Headway.Initialize(savedTable)
    saved, last, doing, earned, deaths = savedTable, nil, nil, 0, {}
end

--- The player has killed something.
---@param xp number
function Headway.Earned(xp)
    earned = earned + xp
end

--- What a trial counts for now.
---@param have number how many there are now
---@return number due
---@return number paid
---@return number got
local function weigh(trial, have)
    local share = 0.5 ^ (math.max(0, time() - trial.at) / Headway.HALF_SECONDS)
    return trial.due * share, trial.paid * share, trial.got * share + math.max(0, have - trial.have)
end

--- How many times longer a step takes than the route reckoned, and how many times more its kills pay until then.
--- What does not drop takes more kills, and those pay too; what is not there to kill pays nothing.
---@param questId number
---@param index number of the objective in the log
---@param have number? how many there are now
---@return number slower 1 when it goes as it should, or better
---@return number richer from 1 up to that
function Headway.Factor(questId, index, have)
    local trial = saved[questId .. ":" .. index]
    if not trial then
        return 1, 1
    end
    local due, paid, got = weigh(trial, have or 0)
    -- Two things can be wrong: how long a kill takes, and how many it takes. Of a thing that one in fifty has, the
    -- second stays unknown for a long time, but every kill says something about the first. There is no most: what
    -- should take half a minute and has not come in an hour is not to be had by waiting a few minutes more.
    local trust = Headway.TRUST
    local pace = trial.unit and math.min(trust, Headway.PACE_SECONDS / trial.unit) or trust
    local kills = (trust + paid) / (trust + got)
    local slower = math.max(1, (pace + due) / (pace + paid) * kills)
    return slower, math.max(1, math.min(slower, kills))
end

--- Counts the time spent at a step.
---@param action table
---@param seconds number
---@param xp number from kills in that time
local function count(action, seconds, xp)
    -- Several things done in one place share the time by what is left of each.
    local parts, all, pay = {}, 0, 0
    for _, part in ipairs(action.parts or { action }) do
        local quest, index = ns.PlayerState.state.active[part.questId], ns.Together.IndexOf(part)
        local objective = quest and index and quest.objectives[index]
        local need = objective and not objective.finished and objective.numRequired
        if need and part.unitSeconds then
            local left = math.max(1, need - (objective.numFulfilled or 0))
            parts[#parts + 1] = { key = part.questId .. ":" .. index, left = left, have = objective.numFulfilled or 0,
                unit = (part.unitGain or 0) > 0 and part.unitSeconds or nil }
            all, pay = all + left * part.unitSeconds, pay + left * (part.unitGain or 0)
        end
    end
    for _, part in ipairs(parts) do
        local due, paid, got = 0, 0, 0
        if saved[part.key] then
            due, paid, got = weigh(saved[part.key], part.have)
        end
        saved[part.key] = { due = due + seconds * part.left / all, got = got, have = part.have, at = time(),
            unit = part.unit, paid = paid + (pay > 0 and xp * part.left / pay or 0) }
    end
end

--- The player died. Once at a step is mostly bad luck, and the route reckons with some of that. From the second time
--- on, what the deaths there cost is time spent on the step like the rest, and when it does not pay any more the route
--- goes on without it.
---@param seconds number what a death costs this player
function Headway.Died(seconds)
    if last and last.action then
        local key = last.action.key
        deaths[key] = (deaths[key] or 0) + 1
        if deaths[key] >= Headway.DEADLY then
            count(last.action, deaths[key] == Headway.DEADLY and seconds * Headway.DEADLY or seconds, 0)
        end
    end
end

--- One look per planner tick.
---@param player table? { continent, wx, wy }
---@param entry table? what the player is to do now, a ranked entry from ns.Planner
---@param now number seconds
---@return boolean atPlace the player is where the step is done, and it is one with things to count
---@return boolean idle nothing has happened for a while
function Headway.Sample(player, entry, now)
    local yards, before, xp = ns.Movement.Yards(), last, earned
    earned = 0
    local moved = not before or yards - before.yards >= ns.Movement.STILL_YARDS
    local busyTill = before and before.busyTill or 0
    if InCombatLockdown() then
        busyTill = now + Headway.REST_SECONDS
    elseif moved then
        busyTill = math.max(busyTill, now + Headway.IDLE_SECONDS)
    end
    last = { at = now, yards = moved and yards or before.yards, busyTill = busyTill }
    for key in pairs(saved) do
        if not ns.PlayerState.state.active[tonumber(key:match("^%d+"))] then
            saved[key] = nil
        end
    end
    local action, idle = entry and entry.action, now > busyTill
    if not player or not action or not action.unitSeconds or entry.point.continent ~= player.continent
        or Util.Distance(entry.point.wx, entry.point.wy, player.wx, player.wy) > ns.Area.AROUND_YARDS
        and not ns.Area.Look(entry, player, now) then
        return false, idle
    end
    last.action = action
    if before and before.action and before.action.key == action.key and now - before.at <= Headway.GAP_SECONDS
        and not idle then
        doing = { key = action.key, title = action.title, questId = action.questId }
        count(action, now - before.at, xp)
    end
    return true, idle
end

--- Says so when a new plan leaves out what the player was doing, because of how slowly it goes.
---@param stops RouteStop[]
function Headway.Explain(stops)
    local quest = doing and ns.PlayerState.state.active[doing.questId]
    local index = quest and ns.Together.IndexOf(doing)
    local objective = index and quest.objectives[index]
    if not objective or objective.finished
        or Headway.Factor(doing.questId, index, objective.numFulfilled) < Headway.WORTH_SAYING then
        return
    end
    for _, stop in ipairs(stops) do
        if ns.Together.Has(stop.action, doing.key) then
            return
        end
    end
    local deadly = (deaths[doing.key] or 0) >= Headway.DEADLY
    Util.Print((deadly and L.DEADLY_GOING or L.SLOW_GOING):format(doing.title or "?"))
    doing = nil
end
