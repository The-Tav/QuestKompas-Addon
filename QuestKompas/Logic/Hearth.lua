-- The Hearthstone: where it is bound, whether it is ready, and where to bind it.
--
-- The game tells an addon only the name of the bind place (GetBindLocation), not where it is.
-- So the place is learned from what the player does:
--   * binding at an innkeeper (HEARTHSTONE_BOUND): the player stands at the inn right then;
--   * using the Hearthstone: the first position after the teleport is the inn.
-- Until then it is the innkeeper in the area of that name: whoever bound it there has explored that area, and
-- the game names the explored areas at any place (Hearth.Find).
-- If the bind name changes without us seeing it, the learned place is dropped.
--
-- Innkeepers come from ns.Services, for the advice on where to bind.

local _, ns = ...
local Hearth = ns.NewModule("Hearth")

local Util = ns.Util

Hearth.ITEM_ID = 6948          -- Hearthstone
Hearth.CAST_SECONDS = 10
Hearth.LOAD_SECONDS = 15
Hearth.TELEPORT_YARDS = 300    -- a jump this big between two samples is a teleport
Hearth.RECENT_SECONDS = 120    -- the Hearthstone was used this recently when the teleport happened
Hearth.ADVICE_FAR = 1500       -- yards: a hearth this far from where you quest is in the wrong place
Hearth.ADVICE_NEAR = 800       -- yards: an inn this close to where you quest is a good place

local saved   -- QuestKompasCharDB.hearth
local last    -- last position sample
local learnedFrom -- when the Hearthstone was used that taught the place: one use, one place
local adviceCache -- { area, location, result }
local found       -- { bind, point = point? }: what Hearth.Find came up with for that name

---@param savedTable table QuestKompasCharDB.hearth
function Hearth.Initialize(savedTable)
    saved = savedTable
    last, learnedFrom, found = nil, nil, nil
end

local function remember(player)
    wipe(saved)
    saved.continent, saved.wx, saved.wy = player.continent, player.wx, player.wy
    saved.uiMapId, saved.x, saved.y = player.uiMapId, player.x, player.y
    saved.name = GetBindLocation and GetBindLocation() or nil
end

--- The innkeeper who stands in an area the player has explored and that has the name of the bind place.
---@return table? point { continent, wx, wy, uiMapId, x, y, name }; nil when there is none, or several
function Hearth.Find(bind)
    if not (C_MapExplorationInfo and C_Map.GetAreaInfo) then
        return nil
    end
    local inn
    for _, place in ipairs(ns.Services.All("innkeeper")) do
        local point = place.point
        local ok, areas = pcall(C_MapExplorationInfo.GetExploredAreaIDsAtPosition, point.uiMapId,
            CreateVector2D(point.x / 100, point.y / 100))
        for _, areaId in ipairs(ok and areas or {}) do
            if C_Map.GetAreaInfo(areaId) == bind then
                if inn and Util.Distance(inn.wx, inn.wy, point.wx, point.wy) > Hearth.TELEPORT_YARDS then
                    return nil
                end
                inn = inn or { continent = point.continent, wx = point.wx, wy = point.wy, uiMapId = point.uiMapId,
                    x = point.x, y = point.y, name = bind }
            end
        end
    end
    return inn
end

--- The bind place, or nil when unknown.
---@return table? point { continent, wx, wy, uiMapId, x, y, name }
function Hearth.Location()
    if not saved then
        return nil
    end
    local bind = GetBindLocation and GetBindLocation()
    if saved.continent and not (bind and saved.name and bind ~= saved.name) then
        return saved
    end
    if not bind or bind == "" or not ns.Services.IsReady() then
        return nil
    end
    if not found or found.bind ~= bind then
        found = { bind = bind, point = Hearth.Find(bind) }
    end
    return found.point
end

---@return number seconds until the Hearthstone can be used
function Hearth.CooldownLeft(now)
    local getCooldown = C_Container and C_Container.GetItemCooldown
    if not getCooldown then
        return 0
    end
    local start, duration = getCooldown(Hearth.ITEM_ID)
    if not start or not duration or duration <= 0 then
        return 0
    end
    return math.max(0, start + duration - now)
end

function Hearth.Ready(now)
    return Hearth.CooldownLeft(now) <= 0
end

--- The player bound the Hearthstone here (HEARTHSTONE_BOUND).
function Hearth.Bound(player)
    if saved and player then
        remember(player)
        adviceCache = nil
    end
end

--- One position sample per planner tick: notices the arrival after a Hearthstone teleport.
function Hearth.Sample(player, now)
    if not saved or not player then
        return -- keep the last sample through loading screens
    end
    if last then
        local jumped = player.continent ~= last.continent
            or Util.Distance(player.wx, player.wy, last.wx, last.wy) > Hearth.TELEPORT_YARDS
        if jumped then
            local getCooldown = C_Container and C_Container.GetItemCooldown
            local start, duration = 0, 0
            if getCooldown then
                start, duration = getCooldown(Hearth.ITEM_ID)
            end
            -- Only the first jump is the Hearthstone's. After it the player may take a tram or a portal.
            if duration and duration > 0 and start and start ~= learnedFrom
                and now - start >= 0 and now - start < Hearth.RECENT_SECONDS then
                remember(player)
                learnedFrom = start
                adviceCache = nil
            end
        end
    end
    last = player
end

--- Travel option for the route: the Hearthstone, usable once, from where the player stands.
---@return table? { point, from, name }
function Hearth.TravelOption(player, now)
    local location = Hearth.Location()
    if location and player and Hearth.Ready(now) then
        return { point = location, from = player, name = location.name }
    end
    return nil
end

--- Where to bind the Hearthstone, when it is bound far from `area` and an inn is close to it.
---@param area table? { continent, wx, wy } where the player will quest
---@return table? { name, npcName, point }
function Hearth.Advice(area)
    local location = Hearth.Location()
    if not area or not location or not ns.Services.IsReady() then
        return nil
    end
    local cached = adviceCache
    if cached and cached.location == location and cached.area.continent == area.continent
        and Util.Distance(cached.area.wx, cached.area.wy, area.wx, area.wy) < 100 then
        return cached.result
    end
    local result = Hearth.FindAdvice(area, location)
    adviceCache = { area = area, location = location, result = result }
    return result
end

function Hearth.FindAdvice(area, location)
    if location.continent == area.continent
        and Util.Distance(location.wx, location.wy, area.wx, area.wy) < Hearth.ADVICE_FAR then
        return nil
    end
    local inn, distance = ns.Services.Nearest("innkeeper", area)
    if not inn or distance > Hearth.ADVICE_NEAR then
        return nil
    end
    return { npcName = ns.Database.NpcName(inn.npcId), point = inn.point, zone = ns.Zones.MapName(inn.point.uiMapId) }
end

--- One line for /qk status.
function Hearth.Describe(now)
    local location = Hearth.Location()
    if not location then
        return ns.L.HEARTH_UNKNOWN
    end
    local left = Hearth.CooldownLeft(now or GetTime())
    local where = location.name or ns.Zones.MapName(location.uiMapId)
    if left > 0 then
        return ("%s, %s"):format(where, ns.L.HEARTH_COOLDOWN:format(math.ceil(left / 60)))
    end
    return ("%s, %s"):format(where, ns.L.HEARTH_READY)
end
