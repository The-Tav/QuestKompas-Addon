-- Puts the game's own waypoint on the next step, for players who want it. Off by default: the arrow
-- (UI/Arrow.lua) leads there already, and the addon Shortest Path Forever starts a journey with a second
-- arrow and a second line on the map whenever a waypoint is set.
--
-- There is only one waypoint in the game, and it belongs to the player. Ours is remembered, so that it
-- is the only one this file ever moves or removes.

local _, ns = ...
local Waypoint = ns.NewModule("Waypoint")

Waypoint.TIDY_SECONDS = 60 -- how long to look for the waypoint an older version left behind

local ours       -- { map, x, y } of the waypoint we set, 0-1; in the character's SavedVariables
local lastKey    -- action key it was set for
local tidySince

---@param saved table QuestKompasCharDB.waypoint
function Waypoint.Initialize(saved)
    ours, lastKey, tidySince = saved, nil, nil
end

local function forget()
    ours.map, ours.x, ours.y, lastKey = nil, nil, nil, nil
end

local function isPoint(map, x, y, point)
    return ns.WalkMaps.IsPlace(map, x, y, point)
end

--- Whether a place on a map is where we put the waypoint.
local function isOurs(map, x, y)
    local continent, wx, wy
    if ours.map then
        continent, wx, wy = ns.Zones.WorldOf(ours.map, ours.x * 100, ours.y * 100)
    end
    return continent ~= nil and isPoint(map, x, y, { continent = continent, wx = wx, wy = wy })
end

local function current()
    local point = C_Map.HasUserWaypoint() and C_Map.GetUserWaypoint()
    if point and point.position then
        return point.uiMapID, point.position.x, point.position.y
    end
end

--- Whether the waypoint is free to use: nothing is there, or only what we put there. Shortest Path
--- Forever moves it along the way of the journey it started, so its goal counts too.
local function isFree()
    local map, x, y = current()
    if not map or isOurs(map, x, y) then
        return true
    end
    local goal = ns.WalkMaps.JourneyGoal()
    return goal ~= nil and isOurs(goal.map, goal.x, goal.y)
end

--- Sets the user waypoint and super-tracks it, but only when the target changed. Like our own arrow it
--- goes to the flight master or dock first, when the way there starts with one, and is gone while the
--- player is in the middle of the step's area.
---@param entry table? ranked entry from ns.Planner
function Waypoint.Update(entry)
    if not ns.Settings.Get("autoArrow") or not entry then
        return
    end
    local player = ns.Zones.GetPlayerPosition()
    local point, via = ns.Trail.NextPlace(player, entry)
    if player and not via then
        local here, lead = ns.Area.Look(entry, player, GetTime())
        if here and not lead then
            Waypoint.Clear()
            return
        end
        point = lead or point
    end
    local x, y = point.x / 100, point.y / 100
    if entry.action.key == lastKey and point.uiMapId == ours.map and x == ours.x and y == ours.y then
        return
    end
    if not C_Map.CanSetUserWaypointOnMap(point.uiMapId) or not isFree() then
        return
    end
    lastKey, ours.map, ours.x, ours.y = entry.action.key, point.uiMapId, x, y
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(point.uiMapId, x, y))
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
end

--- Removes our waypoint, e.g. when the setting is switched off, and the journey it started.
---@return boolean done false when something of ours is left, because the player is in combat
function Waypoint.Clear()
    if not ours or not ours.map then
        return true
    end
    -- The journey first: when it ends, the waypoint from before it is put back.
    local goal = ns.WalkMaps.JourneyGoal()
    if goal and isOurs(goal.map, goal.x, goal.y) and not ns.WalkMaps.EndJourney(goal) then
        return false
    end
    local map, x, y = current()
    if map and isOurs(map, x, y) then
        C_Map.ClearUserWaypoint()
    end
    forget()
    return true
end

--- Up to 1.7.1 the waypoint was always set and never remembered. The first time after that, one that
--- stands exactly on a stop of the route is ours: with the setting off it goes, and so does the
--- journey it started. Any other is the player's own and stays.
---@param entries table[] ranked entries
---@param now number seconds
function Waypoint.Tidy(entries, now)
    if not ours or not ours.tidy or not entries[1] then
        return
    end
    tidySince = tidySince or now
    local places = {}
    local map, x, y = current()
    if map then
        places[#places + 1] = { map = map, x = x, y = y }
    end
    places[#places + 1] = ns.WalkMaps.JourneyGoal()
    for _, place in ipairs(places) do
        for _, entry in ipairs(entries) do
            local how = ns.Travel.FirstOf(entry.flight)
            local from = how and how.from
            if isPoint(place.map, place.x, place.y, entry.point)
                or from and isPoint(place.map, place.x, place.y, from) then
                ours.map, ours.x, ours.y = place.map, place.x, place.y
                if not ns.Settings.Get("autoArrow") then
                    Waypoint.Clear() -- in combat it is tried again
                end
                break
            end
        end
    end
    if now - tidySince >= Waypoint.TIDY_SECONDS then
        ours.tidy = nil
    end
end
