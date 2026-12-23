-- Tells walking apart from being moved, so the addon only learns from the player's own steps.
--
-- On a boat, zeppelin or tram the position changes while the character stands still, and a drop
-- off a cliff can be walked in one direction only. Positions are sampled once a second, which is
-- too coarse to see either, so the character's own speed and falls are polled more often here.

local _, ns = ...
local Movement = ns.NewModule("Movement")

Movement.POLL_SECONDS = 0.2
Movement.DROP_SECONDS = 1     -- falling longer than a jump: a drop you cannot walk back up
Movement.SPEED_SLACK = 1.5    -- the polled speed can miss a short sprint
Movement.STILL_YARDS = 3      -- position noise while standing still

local maxSpeed    -- the character's own top speed since the last sample, nil when unknown
local fallingFor = 0
local last        -- { continent, wx, wy, time }

function Movement.Reset()
    maxSpeed, fallingFor, last = nil, 0, nil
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
    end
    fallingFor = IsFalling and IsFalling("player") and fallingFor + Movement.POLL_SECONDS or 0
    return fallingFor >= Movement.DROP_SECONDS
end

--- One position sample per planner tick.
---@param player table? { continent, wx, wy }
---@param now number seconds
---@return boolean walked false when something else moved the player since the last sample
function Movement.Sample(player, now)
    local before, speed = last, maxSpeed
    last = player and { continent = player.continent, wx = player.wx, wy = player.wy, time = now } or nil
    maxSpeed = nil
    if not player or UnitOnTaxi("player") or IsFlying("player") then
        return false
    end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then
        return false -- ghosts are faster and walk on water
    end
    if not before or before.continent ~= player.continent or not speed then
        return true
    end
    local moved = ns.Util.Distance(before.wx, before.wy, player.wx, player.wy)
    return moved <= speed * Movement.SPEED_SLACK * (now - before.time) + Movement.STILL_YARDS
end
