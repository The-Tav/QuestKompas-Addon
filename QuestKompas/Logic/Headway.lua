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
Headway.MOST = 6           -- times slower than reckoned
Headway.IDLE_SECONDS = 15  -- without a step or a fight, the player is doing something else
Headway.GAP_SECONDS = 120  -- longer than this between two looks was a loading screen or the like
Headway.HALF_SECONDS = 7200 -- what was seen counts for half after so long
Headway.WORTH_SAYING = 1.5 -- times slower, and the player is told why the route leaves a step

-- QuestKompasCharDB.headway: ["questId:index"] = { due, paid, got, have, at }: how many there should have been by the
-- time spent, and by the XP that the kills have paid, how many there came, how many there were then, and when that was.
local saved = {}
local earned = 0 -- XP from kills since the last look
local last       -- { at, yards, activeAt, key }: the last look, and the step the player was at then
local doing      -- { key, title }: the step the player was at, last time they were at one

function Headway.Initialize(savedTable)
    saved, last, doing, earned = savedTable, nil, nil, 0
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
    local slower = math.max(1, math.min(Headway.MOST, (Headway.TRUST + due) / (Headway.TRUST + got)))
    return slower, math.max(1, math.min(slower, (Headway.TRUST + paid) / (Headway.TRUST + got)))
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
            parts[#parts + 1] = { key = part.questId .. ":" .. index, left = left, have = objective.numFulfilled or 0 }
            all, pay = all + left * part.unitSeconds, pay + left * (part.unitGain or 0)
        end
    end
    for _, part in ipairs(parts) do
        local due, paid, got = 0, 0, 0
        if saved[part.key] then
            due, paid, got = weigh(saved[part.key], part.have)
        end
        saved[part.key] = { due = due + seconds * part.left / all, got = got, have = part.have, at = time(),
            paid = paid + (pay > 0 and xp * part.left / pay or 0) }
    end
end

--- One look per planner tick.
---@param player table? { continent, wx, wy }
---@param entry table? what the player is to do now, a ranked entry from ns.Planner
---@param now number seconds
function Headway.Sample(player, entry, now)
    local yards, before, xp = ns.Movement.Yards(), last, earned
    earned = 0
    local active = InCombatLockdown() or not before or yards - before.yards >= ns.Movement.STILL_YARDS
    last = { at = now, yards = active and yards or before.yards, activeAt = active and now or before.activeAt }
    for key in pairs(saved) do
        if not ns.PlayerState.state.active[tonumber(key:match("^%d+"))] then
            saved[key] = nil
        end
    end
    local action = entry and entry.action
    if not player or not action or not action.unitSeconds or entry.point.continent ~= player.continent
        or Util.Distance(entry.point.wx, entry.point.wy, player.wx, player.wy) > ns.Area.AROUND_YARDS
        and not ns.Area.Look(entry, player, now) then
        return
    end
    last.key = action.key
    if before and before.key == action.key and now - before.at <= Headway.GAP_SECONDS
        and now - last.activeAt <= Headway.IDLE_SECONDS then
        doing = { key = action.key, title = action.title, questId = action.questId }
        count(action, now - before.at, xp)
    end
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
    Util.Print(L.SLOW_GOING:format(doing.title or "?"))
    doing = nil
end
