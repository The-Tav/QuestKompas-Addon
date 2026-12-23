-- Learns how this player actually plays, so the route's time estimates fit them:
--   * moving speed: sampled every tick while moving (not on a flight path)
--   * seconds per kill or item: the time between progress steps on a quest objective
--   * seconds from one kill to the next at one place, rests included: what farming is judged by
--   * XP per kill, against the Classic rule: Forever's own numbers show up here
-- All are kept as slow moving averages in the account SavedVariables and fed into ns.Route.

local _, ns = ...
local Learning = ns.NewModule("Learning")

Learning.ALPHA_SPEED = 0.05
Learning.ALPHA_UNIT = 0.15
Learning.SPEED_RANGE = { 3, 40 }    -- yards per second worth learning from (walk to fast mount)
Learning.TAXI_RANGE = { 10, 80 }    -- yards per second on a flight path
Learning.UNIT_RANGE = { 2, 120 }    -- seconds per unit; longer gaps are breaks, not work
Learning.ALPHA_KILL = 0.1
Learning.KILL_RANGE = { 0.2, 4 }    -- of the Classic XP; outside it, it was a quest or a discovery
Learning.ALPHA_PACE = 0.05
Learning.PACE_SECONDS = 120         -- longer than this between two kills is a break
Learning.PACE_YARDS = 100           -- further than this between two kills is travel
Learning.TURN_IN_SECONDS = 3        -- XP this soon after a turn-in is the quest's
Learning.LIMITS = { runSpeed = { 5, 30 }, secondsPerUnit = { 4, 60 },
    secondsPerKill = { 4, 90 }, flySpeed = { 10, 80 } }

local stats
local lastPosition, lastPositionTime
local progress = {} -- ["questId:index"] = { fulfilled, time }

--- Exponential moving average; the first sample replaces the default.
function Learning.Ema(current, sample, alpha, samples)
    if (samples or 0) == 0 then
        return sample
    end
    return current + alpha * (sample - current)
end

local function clamp(value, range)
    return math.min(range[2], math.max(range[1], value))
end

local function apply()
    ns.Route.RUN_SPEED = clamp(stats.runSpeed, Learning.LIMITS.runSpeed)
    ns.Route.SECONDS_PER_UNIT = clamp(stats.secondsPerUnit, Learning.LIMITS.secondsPerUnit)
    ns.Xp.KILL_FACTOR = clamp(stats.killFactor, Learning.KILL_RANGE)
    ns.Farming.SECONDS_PER_KILL = clamp(stats.secondsPerKill, Learning.LIMITS.secondsPerKill)
    ns.Travel.FLY_SPEED = clamp(stats.flySpeed, Learning.LIMITS.flySpeed)
end

---@param saved table the account SavedVariables' stats table
function Learning.Initialize(saved)
    stats = saved
    stats.runSpeed = stats.runSpeed or ns.Route.RUN_SPEED
    stats.secondsPerUnit = stats.secondsPerUnit or ns.Route.SECONDS_PER_UNIT
    stats.speedSamples = stats.speedSamples or 0
    stats.unitSamples = stats.unitSamples or 0
    stats.flySpeed = stats.flySpeed or ns.Travel.FLY_SPEED
    stats.flySamples = stats.flySamples or 0
    stats.killFactor = stats.killFactor or 1
    stats.killSamples = stats.killSamples or 0
    stats.secondsPerKill = stats.secondsPerKill or ns.Farming.SECONDS_PER_KILL
    stats.paceSamples = stats.paceSamples or 0
    apply()
end

--- One position sample per planner tick.
---@param player table? { continent, wx, wy }
---@param now number seconds (GetTime)
---@param onTaxi boolean
---@param walked boolean? false when something else moved the player, e.g. a boat (ns.Movement)
function Learning.SamplePosition(player, now, onTaxi, walked)
    if not stats then
        return
    end
    if walked == false and not onTaxi then
        player = nil
    end
    if player and lastPosition and player.continent == lastPosition.continent then
        local seconds = now - lastPositionTime
        if seconds > 0 and seconds < 5 then
            local speed = ns.Util.Distance(player.wx, player.wy, lastPosition.wx, lastPosition.wy) / seconds
            if onTaxi then
                if speed >= Learning.TAXI_RANGE[1] and speed <= Learning.TAXI_RANGE[2] then
                    stats.flySpeed = Learning.Ema(stats.flySpeed, speed, Learning.ALPHA_SPEED, stats.flySamples)
                    stats.flySamples = stats.flySamples + 1
                    apply()
                end
            elseif speed >= Learning.SPEED_RANGE[1] and speed <= Learning.SPEED_RANGE[2] then
                stats.runSpeed = Learning.Ema(stats.runSpeed, speed, Learning.ALPHA_SPEED, stats.speedSamples)
                stats.speedSamples = stats.speedSamples + 1
                apply()
            end
        end
    end
    lastPosition, lastPositionTime = player, now
end

--- Compares the quest log with the last look and learns from objectives that moved forward.
---@param active table ns.PlayerState.state.active
---@param now number seconds (GetTime)
function Learning.SampleQuestLog(active, now)
    if not stats then
        return
    end
    local seen = {}
    for questId, entry in pairs(active) do
        for index, objective in ipairs(entry.objectives or {}) do
            local key = questId .. ":" .. index
            seen[key] = true
            local fulfilled = objective.numFulfilled or 0
            local last = progress[key]
            if last and fulfilled > last.fulfilled then
                local perUnit = (now - last.time) / (fulfilled - last.fulfilled)
                if perUnit >= Learning.UNIT_RANGE[1] and perUnit <= Learning.UNIT_RANGE[2] then
                    stats.secondsPerUnit = Learning.Ema(stats.secondsPerUnit, perUnit, Learning.ALPHA_UNIT,
                        stats.unitSamples)
                    stats.unitSamples = stats.unitSamples + 1
                    apply()
                end
            end
            if not last or fulfilled ~= last.fulfilled then
                progress[key] = { fulfilled = fulfilled, time = now }
            end
        end
    end
    for key in pairs(progress) do
        if not seen[key] then
            progress[key] = nil
        end
    end
end

local turnedInAt = -math.huge
local lastKill -- { now, position }

--- The time since the last kill, when it was made close by and there was no break in between.
--- Two kills in one fight count too (0 seconds for the second), or groups would look slow.
local function samplePace(now)
    local seconds = lastKill and now - lastKill.now
    if seconds and seconds <= Learning.PACE_SECONDS and lastPosition and lastKill.position
        and lastPosition.continent == lastKill.position.continent
        and ns.Util.Distance(lastPosition.wx, lastPosition.wy, lastKill.position.wx, lastKill.position.wy)
            <= Learning.PACE_YARDS then
        -- A plain average at first, so the first kills weigh the same.
        local alpha = math.max(Learning.ALPHA_PACE, 1 / (stats.paceSamples + 1))
        stats.secondsPerKill = stats.secondsPerKill + alpha * (seconds - stats.secondsPerKill)
        stats.paceSamples = stats.paceSamples + 1
    end
    lastKill = { now = now, position = lastPosition }
end

function Learning.TurnedIn(now)
    turnedInAt = now
end

--- What a step of the XP bar is as a kill: its share of the Classic XP for one, or nil when it is
--- too much or too little, or came with a turn-in.
---@return number? factor
function Learning.KillFactorOf(gained, level, now, restFactor)
    if gained <= 0 or now - turnedInAt < Learning.TURN_IN_SECONDS then
        return nil
    end
    local factor = gained / (restFactor or 1) / ns.Xp.KillBase(level)
    return factor >= Learning.KILL_RANGE[1] and factor <= Learning.KILL_RANGE[2] and factor or nil
end

--- The XP bar moved within a level. A small step away from a turn-in is a kill.
---@param gained number
---@param level number
---@param now number seconds (GetTime)
---@param restFactor number? what rested XP multiplied this kill by
function Learning.SampleXp(gained, level, now, restFactor)
    local factor = stats and Learning.KillFactorOf(gained, level, now, restFactor)
    if factor then
        stats.killFactor = Learning.Ema(stats.killFactor, factor, Learning.ALPHA_KILL, stats.killSamples)
        stats.killSamples = stats.killSamples + 1
        samplePace(now)
        apply()
    end
end

---@return table? stats { runSpeed, secondsPerUnit, speedSamples, unitSamples }
function Learning.Stats()
    return stats
end
