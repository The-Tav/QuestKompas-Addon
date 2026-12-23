-- Points Blizzard's own waypoint arrow at the best suggestion (no TomTom needed).

local _, ns = ...
local Waypoint = ns.NewModule("Waypoint")

local lastKey, lastMap, lastX, lastY

local function samePoint(point)
    return point.uiMapId == lastMap and point.x == lastX and point.y == lastY
end

--- Sets the user waypoint and super-tracks it, but only when the target changed.
---@param entry table? ranked entry from ns.Planner
function Waypoint.Update(entry)
    if not ns.Settings.Get("autoArrow") or not entry then
        return
    end
    -- Like our own arrow: the flight master or dock first, when the way there starts with one.
    local starts = entry.flight and entry.flight.from
    local point = ns.Trail.NextPlace(starts and ns.Zones.GetPlayerPosition() or nil, entry)
    if entry.action.key == lastKey and samePoint(point) then
        return
    end
    if not C_Map.CanSetUserWaypointOnMap(point.uiMapId) then
        return
    end
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(point.uiMapId, point.x / 100, point.y / 100))
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    lastKey, lastMap, lastX, lastY = entry.action.key, point.uiMapId, point.x, point.y
end

--- Removes our waypoint, e.g. when the arrow is switched off.
function Waypoint.Clear()
    if lastKey and C_Map.HasUserWaypoint() then
        C_Map.ClearUserWaypoint()
    end
    lastKey, lastMap, lastX, lastY = nil, nil, nil, nil
end
