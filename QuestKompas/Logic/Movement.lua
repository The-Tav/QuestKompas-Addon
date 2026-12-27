-- Tells walking apart from being moved, so the addon only learns from the player's own steps.
--
-- On a boat, zeppelin or tram the position changes while the character stands still, and a drop
-- off a cliff can be walked in one direction only. Positions are sampled once a second, which is
-- too coarse to see either, so the character's own speed and falls are polled more often here.
--
-- The same two tell when the player runs and gets nowhere: against a wall, or up a slope that is too
-- steep.

local _, ns = ...
local Movement = ns.NewModule("Movement")

Movement.POLL_SECONDS = 0.2
Movement.DROP_SECONDS = 1     -- falling longer than a jump: a drop you cannot walk back up
Movement.SPEED_SLACK = 1.5    -- the polled speed can miss a short sprint
Movement.STILL_YARDS = 3      -- position noise while standing still
Movement.MAX_SPEED = 20       -- yards per second; the fastest mount runs 14, so more is not the player's own way
Movement.STUCK_SECONDS = 8    -- running this long ...
Movement.STUCK_YARDS = 12     -- ... without getting further than this from where it began: stuck

local maxSpeed    -- the character's own top speed since the last sample, nil when unknown
local fallingFor = 0
local last        -- { continent, wx, wy, time }
local ranFor = 0  -- seconds of running since the last sample
local yards = 0   -- how far the player has walked or ridden since logging in
local struggle    -- { continent, wx, wy, ran = seconds of running that have led nowhere from here }

function Movement.Reset()
    maxSpeed, fallingFor, last = nil, 0, nil
    ranFor, struggle = 0, nil
end

--- Restricted values cannot be compared by addons and would raise an error.
local function readable(value)
    return value ~= nil and not (issecretvalue and issecretvalue(value))
end

--- Runs every POLL_SECONDS.
---@return boolean dropped true while the player is falling further than a jump
function Movement.Poll()
    local speed = GetUnitSpeed and GetUnitSpeed("player")
    if readable(speed) then
        maxSpeed = math.max(maxSpeed or 0, speed)
        ranFor = ranFor + (speed > 0 and Movement.POLL_SECONDS or 0)
    end
    fallingFor = IsFalling and IsFalling("player") and fallingFor + Movement.POLL_SECONDS or 0
    return fallingFor >= Movement.DROP_SECONDS
end

--- Counts how long the player has been running without getting away from one place.
local function watchStruggle(player, ran)
    if ran == 0 or not struggle or struggle.continent ~= player.continent
        or ns.Util.Distance(struggle.wx, struggle.wy, player.wx, player.wy) > Movement.STUCK_YARDS then
        struggle = { continent = player.continent, wx = player.wx, wy = player.wy, ran = 0 }
    else
        struggle.ran = struggle.ran + ran
    end
end

--- Whether the player has been running for a while and is still in the same place. Says so once, and
--- then waits for as long again. In combat the game hides the speed, so then it is never true.
---@return boolean
function Movement.Stuck()
    if struggle and struggle.ran >= Movement.STUCK_SECONDS then
        struggle = nil
        return true
    end
    return false
end

--- How far the player has walked or ridden since logging in, boats and flights left out.
---@return number yards
function Movement.Yards()
    return yards
end

--- One position sample per planner tick.
---@param player table? { continent, wx, wy }
---@param now number seconds
---@return boolean walked false when something else moved the player since the last sample
function Movement.Sample(player, now)
    local before, speed, ran = last, maxSpeed, ranFor
    last = player and { continent = player.continent, wx = player.wx, wy = player.wy, time = now } or nil
    maxSpeed, ranFor = nil, 0
    if not player or UnitOnTaxi("player") or IsFlying("player") then
        struggle = nil
        return false
    end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then
        struggle = nil
        return false -- ghosts are faster and walk on water
    end
    watchStruggle(player, ran)
    if not before or before.continent ~= player.continent then
        return true
    end
    local moved = ns.Util.Distance(before.wx, before.wy, player.wx, player.wy)
    local walked = not speed or moved <= speed * Movement.SPEED_SLACK * (now - before.time) + Movement.STILL_YARDS
    if walked and moved <= Movement.MAX_SPEED * (now - before.time) then
        yards = yards + moved
    end
    return walked
end
