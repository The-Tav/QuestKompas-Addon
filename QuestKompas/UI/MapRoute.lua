-- The route on the world map: the way to walk as a line round hills and water, and a numbered pin
-- for every stop, with the discs the game itself puts on quests.
--
--   solid line     the real walking way (or a path the player has walked before)
--   dots           straight there; nobody has shown the way yet
--   dashes         a flight path, boat, zeppelin or tram
--
-- The piece to walk now is thicker, starts at the player and has small arrows running along it.
-- What comes later is fainter.
--
-- Everything is drawn on frames of our own on top of the map's canvas. The map itself is only
-- read, never written to: no data provider and no pins of the map's own, because those run our
-- values through the map's code, and in combat that ends in "blocked from an action".

local _, ns = ...
local MapRoute = ns.NewModule("MapRoute")

local L, Theme, Steps, Curve, Trail = ns.L, ns.Theme, ns.Steps, ns.Curve, ns.Trail

local LINE_LEVEL = "PIN_FRAME_LEVEL_DIG_SITE" -- above the explored-area art, below the points of interest
local PIN_LEVEL = "PIN_FRAME_LEVEL_WAYPOINT_LOCATION"

-- Sizes in screen units; the layers undo the map's zoom. How a line looks, the theme says
-- (Theme.Part("map")).
local DOT_NOW, DOT_LATER, DOT_GAP = 7, 5.5, 10
local DASH, DASH_GAP, LANDING = 9, 6, 10
local CHEVRON, CHEVRON_GAP, CHEVRON_SPEED = 15, 52, 26 -- speed in units per second
local PIN_NOW, PIN_LATER, SAME_SPOT = 26, 20, 11
local RIDE = 22                  -- the icon on a flight path or a boat's route
local BEND = 14                  -- how softly a corner is rounded
local STRAY = 1.5                -- how far the drawn line may lie from the real way
local REDRAW_SECONDS = 0.05      -- at most this often while zooming

MapRoute.UPDATE_SECONDS = 0.1

local host, lineLayer, liveLayer, pinLayer
local later, walking             -- texture pools: the route ahead, and the piece being walked
local pins = {}
local projection, shownMap, shownScale, shownWidth
local drawnVersion, drawnLive
local dirty, clock, sinceDraw = true, 0, 0
local highlighted             -- action key of the stop pointed at in the window or on the map
local chevronPath

-- Pools -------------------------------------------------------------------------------------

local function newPool(create)
    local pool = { items = {}, used = 0 }
    function pool:Next()
        self.used = self.used + 1
        local item = self.items[self.used]
        if not item then
            item = create()
            self.items[self.used] = item
        end
        item:Show()
        return item
    end
    function pool:Finish()
        for i = self.used + 1, #self.items do
            self.items[i]:Hide()
        end
    end
    return pool
end

--- What the theme says about a thing on the map.
local function look(name)
    return Theme.Part("map", name)
end

--- A piece of art the theme has for the maps.
local function mapArt(layer, drawLayer, name)
    return Theme.Art(layer, drawLayer, function() return look(name) end)
end

local function newPools(layer)
    local pools = {
        rims = newPool(function() return layer:CreateLine(nil, "BACKGROUND") end),
        lines = newPool(function() return layer:CreateLine(nil, "BORDER") end),
        dots = newPool(function() return mapArt(layer, "ARTWORK", "dot") end),
        chevrons = newPool(function() return mapArt(layer, "OVERLAY", "chevron") end),
        rides = newPool(function() return Theme.Icon(layer, "OVERLAY", "flightpath", RIDE) end),
    }
    function pools:Begin()
        self.rims.used, self.lines.used, self.dots.used, self.rides.used = 0, 0, 0, 0
    end
    function pools:Finish()
        self.rims:Finish()
        self.lines:Finish()
        self.dots:Finish()
        self.rides:Finish()
    end
    return pools
end

-- Drawing -----------------------------------------------------------------------------------

local mapWidth, mapHeight = 1, 1 -- the whole map in screen units at the zoom being drawn

local function segment(pools, layer, x1, y1, x2, y2, width, color, alpha)
    x1, y1, x2, y2 = Curve.Clip(x1, y1, x2, y2, mapWidth, mapHeight)
    if not x1 or (x1 == x2 and y1 == y2) then
        return
    end
    local rim, line = pools.rims:Next(), pools.lines:Next()
    local edge = look("rim")
    rim:SetColorTexture(edge[1], edge[2], edge[3], edge[4] * alpha)
    rim:SetThickness(width + look("rimWidth"))
    line:SetColorTexture(color[1], color[2], color[3], alpha)
    line:SetThickness(width)
    for _, stroke in ipairs({ rim, line }) do
        stroke:SetStartPoint("TOPLEFT", layer, x1, -y1)
        stroke:SetEndPoint("TOPLEFT", layer, x2, -y2)
    end
end

local function dotAt(pools, layer, x, y, size, color, alpha)
    if x >= 0 and y >= 0 and x <= mapWidth and y <= mapHeight then
        local dot = pools.dots:Next()
        dot:SetSize(size, size)
        dot:ClearAllPoints()
        dot:SetPoint("CENTER", layer, "TOPLEFT", x, -y)
        dot:SetVertexColor(color[1], color[2], color[3], alpha)
    end
end

local function dotted(pools, layer, points, size, color, alpha)
    Curve.Walk(points, DOT_GAP, DOT_GAP / 2, function(x, y)
        dotAt(pools, layer, x, y, size, color, alpha)
    end)
end

local function onScreen(points)
    local out = {}
    for i, point in ipairs(points) do
        local x, y = projection.At(point.wx, point.wy)
        out[i] = { x * mapWidth, y * mapHeight }
    end
    return out
end

--- The nearest stops stand out; what comes much later is only a hint of where things go.
local function fade(stop)
    return stop == 1 and 1 or math.max(0.4, 0.95 - 0.07 * (stop - 1))
end

local function drawPiece(pools, layer, piece)
    if piece.continent ~= projection.continent then
        return
    end
    local stop = Trail.Stops()[piece.stop]
    local pointedAt = highlighted and stop and stop.action.key == highlighted
    local current = piece.stop == 1
    local alpha = pointedAt and 1 or fade(piece.stop)
    local points = onScreen(piece.points)
    if piece.mode ~= "walk" then
        local bow = Curve.Bow(points[1], points[2], 0.12)
        Curve.Dashes(bow, DASH, DASH_GAP, function(x1, y1, x2, y2)
            segment(pools, layer, x1, y1, x2, y2, look("later"), look("ride"), alpha)
        end)
        for _, landing in ipairs({ bow[1], bow[#bow] }) do -- the flight masters or docks
            dotAt(pools, layer, landing[1], landing[2], LANDING, look("ride"), alpha)
        end
        local middle = bow[11]
        if Curve.Length(bow) > 60 and middle[1] > 0 and middle[1] < mapWidth
            and middle[2] > 0 and middle[2] < mapHeight then
            local icon = pools.rides:Next()
            icon:ClearAllPoints()
            icon:SetPoint("CENTER", layer, "TOPLEFT", middle[1], -middle[2])
            Theme.SetIcon(icon, Theme.RideIcon(piece.mode))
            icon:SetAlpha(alpha)
        end
        return
    end
    local color = look("line")
    local line = Curve.Round(Curve.Simplify(points, STRAY), BEND)
    if piece.known then
        local width = (current or pointedAt) and look("now") or look("later")
        Curve.Strokes(line, width + look("rimWidth"), function(x1, y1, x2, y2)
            segment(pools, layer, x1, y1, x2, y2, width, color, alpha)
        end)
    else
        dotted(pools, layer, line, (current or pointedAt) and DOT_NOW or DOT_LATER, color, alpha)
    end
    if piece.live and piece.known then
        chevronPath = line
    end
end

--- Small arrows that run along the piece being walked, so the eye sees which way it goes.
local function moveChevrons()
    local pool = walking.chevrons
    pool.used = 0
    if chevronPath and Curve.Length(chevronPath) > CHEVRON_GAP then
        Curve.Walk(chevronPath, CHEVRON_GAP, (clock * CHEVRON_SPEED) % CHEVRON_GAP, function(x, y, ux, uy)
            if x >= 0 and y >= 0 and x <= mapWidth and y <= mapHeight then
                local chevron = pool:Next()
                chevron:SetSize(CHEVRON, CHEVRON)
                chevron:ClearAllPoints()
                chevron:SetPoint("CENTER", liveLayer, "TOPLEFT", x, -y)
                chevron:SetRotation(math.atan2(-ux, -uy))
            end
        end)
    end
    pool:Finish()
end

local function drawLive(pieces)
    walking:Begin()
    chevronPath = nil
    if projection and ns.Settings.Get("mapRoute") then
        for _, piece in ipairs(pieces) do
            if piece.live then
                drawPiece(walking, liveLayer, piece)
            end
        end
    end
    walking:Finish()
end

-- Stops -------------------------------------------------------------------------------------

local function showPinTooltip(pin)
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    for index, entry in ipairs(pin.group) do
        local action = entry.action
        local text = ("%d. %s"):format(entry.order or index, Steps.Title(action))
        if index == 1 then
            GameTooltip:SetText(text, 1, 0.82, 0, 1, true)
        else
            GameTooltip:AddLine(text, 1, 0.82, 0, true)
        end
        local sentence = Steps.Sentence(entry, entry.point.uiMapId)
        if sentence ~= "" then
            GameTooltip:AddLine(sentence, 1, 1, 1, true)
        end
        local tip = ns.Tips.For(action)
        if tip then
            GameTooltip:AddLine(tip, 0.8, 0.8, 0.8, true)
        end
    end
    GameTooltip:AddLine(Theme.Bright("hint", pin.isTarget and ns.Planner.GetPinnedKey() and L.TOOLTIP_UNPIN
        or not pin.isTarget and L.TOOLTIP_ROW or L.TOOLTIP_CURRENT), 1, 1, 1, true)
    GameTooltip:Show()
end

--- A right-click on a pin zooms the map out, like on the map's own pins. The switch for that is
--- off limits in combat, so a pin made in combat gets it at the first redraw afterwards.
local function letRightClickThrough(pin)
    if not pin.passes and not InCombatLockdown() then
        pin:SetPassThroughButtons("RightButton")
        pin.passes = true
    end
end

local function newPin()
    local pin = CreateFrame("Button", nil, pinLayer)
    pin:RegisterForClicks("LeftButtonUp")
    pin.glow = mapArt(pin, "BACKGROUND", "glow")
    pin.glow:SetPoint("CENTER")
    pin.area = mapArt(pin, "BACKGROUND", "area") -- how far around a place to farm reaches
    pin.area:SetPoint("CENTER")
    pin.area:SetDrawLayer("BACKGROUND", -1)
    pin.behind = Theme.Number(pin, PIN_LATER, "pin") -- another disc under it: more than one stop here
    pin.number = Theme.Number(pin, PIN_LATER, "pin")
    pin.number:SetPoint("CENTER")
    pin.behind:SetPoint("CENTER", 4, -2)
    pin.number:SetFrameLevel(pin:GetFrameLevel() + 2)
    pin.behind:SetFrameLevel(pin:GetFrameLevel() + 1)
    pin:SetScript("OnEnter", function(self)
        MapRoute.Highlight(self.group[1].action.key)
        showPinTooltip(self)
    end)
    pin:SetScript("OnLeave", function()
        MapRoute.Highlight(nil)
        GameTooltip:Hide()
    end)
    pin:SetScript("OnClick", function(self)
        GameTooltip:Hide()
        if not self.isTarget then
            ns.Planner.Pin(self.group[1].action.key)
        elseif ns.Planner.GetPinnedKey() then
            ns.Planner.Unpin()
        end
    end)
    return pin
end

--- Stops as groups that fall on the same spot at this zoom, each with its place on the screen.
local function groupStops()
    local groups = {}
    for index, entry in ipairs(Trail.Stops()) do
        local point = entry.point
        if point.continent == projection.continent then
            local x, y = projection.At(point.wx, point.wy)
            if x >= 0 and x <= 1 and y >= 0 and y <= 1 then
                x, y = x * mapWidth, y * mapHeight
                local home
                for _, group in ipairs(groups) do
                    if math.abs(group.x - x) < SAME_SPOT and math.abs(group.y - y) < SAME_SPOT then
                        home = group
                        break
                    end
                end
                if not home then
                    home = { x = x, y = y, first = index }
                    groups[#groups + 1] = home
                end
                home[#home + 1] = entry
            end
        end
    end
    return groups
end

--- Shows how far a place to farm reaches, when that is more than the pin covers at this zoom.
local function drawArea(pin, size)
    local farm
    for _, entry in ipairs(pin.group) do
        farm = farm or entry.action.kind == "farm" and entry.point
    end
    local across = 0
    if farm then
        local x1, y1 = projection.At(farm.wx, farm.wy)
        local x2, y2 = projection.At(farm.wx + 2 * ns.Area.FARM_YARDS, farm.wy)
        across = math.sqrt(((x2 - x1) * mapWidth) ^ 2 + ((y2 - y1) * mapHeight) ^ 2)
    end
    pin.area:SetShown(across > size)
    if across > size then
        pin.area:SetSize(across, across)
        Theme.Tint(pin.area, look("line"), 0.85)
    end
end

local function drawStops()
    local groups = projection and ns.Settings.Get("mapPins") and groupStops() or {}
    local glowScale = look("glowScale")
    for index, group in ipairs(groups) do
        local pin = pins[index]
        if not pin then
            pin = newPin()
            pins[index] = pin
        end
        letRightClickThrough(pin)
        local entry = group[1]
        local current = group.first == 1
        local pointedAt = highlighted == entry.action.key
        local size = (current and PIN_NOW or PIN_LATER) + (pointedAt and 6 or 0)
        pin.group, pin.isTarget = group, current
        pin:SetSize(size, size)
        pin:SetPoint("CENTER", pinLayer, "TOPLEFT", group.x, -group.y)
        pin:SetFrameLevel(pinLayer:GetFrameLevel() + (current and 10 or 1))
        pin.number:Set(entry.order or group.first, size, current and "now" or "pin")
        pin.behind:Set("", size)
        pin.behind:SetShown(#group > 1)
        pin.glow:SetSize(size * glowScale, size * glowScale)
        pin.glow:SetShown(current or pointedAt)
        drawArea(pin, size)
        pin:Show()
    end
    for index = #groups + 1, #pins do
        pins[index]:Hide()
    end
end

-- Following the map ---------------------------------------------------------------------------

local function levelOf(map, name)
    local manager = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
    return manager and manager:GetValidFrameLevel(name) or host:GetParent():GetFrameLevel() + 100
end

--- Undoes the map's zoom, so a line is as thick and a pin as big at every zoom.
local function fitLayers(map)
    for _, layer in ipairs({ lineLayer, liveLayer, pinLayer }) do
        layer:SetScale(1 / shownScale)
    end
    mapWidth, mapHeight = shownWidth * shownScale, host:GetHeight() * shownScale
    lineLayer:SetFrameLevel(levelOf(map, LINE_LEVEL))
    liveLayer:SetFrameLevel(levelOf(map, LINE_LEVEL) + 1)
    pinLayer:SetFrameLevel(levelOf(map, PIN_LEVEL))
end

local function wanted()
    return ns.Settings.Get("mapPins") or ns.Settings.Get("mapRoute")
end

local function draw(map, pieces)
    fitLayers(map)
    later:Begin()
    if projection and ns.Settings.Get("mapRoute") then
        for index = #pieces, 1, -1 do -- the next steps on top of the later ones
            if not pieces[index].live then
                drawPiece(later, lineLayer, pieces[index])
            end
        end
    end
    later:Finish()
    drawLive(pieces)
    drawStops()
end

local sinceUpdate = math.huge
local pieces = {}

local function onUpdate(_, elapsed)
    local map = WorldMapFrame
    local mapId, scale, width = map:GetMapID(), map:GetCanvasScale(), host:GetWidth()
    if not mapId or not scale or scale <= 0 or not width or width <= 0 then
        return
    end
    clock, sinceDraw, sinceUpdate = clock + elapsed, sinceDraw + elapsed, sinceUpdate + elapsed
    if mapId ~= shownMap or width ~= shownWidth then
        projection = ns.Zones.Projection(mapId)
        dirty, sinceDraw = true, math.huge
    elseif scale ~= shownScale then
        dirty = true
    end
    if not wanted() then
        shownMap = nil -- draw afresh when it is turned on again
        return
    end
    local version, live = drawnVersion, drawnLive
    if sinceUpdate >= MapRoute.UPDATE_SECONDS then
        sinceUpdate = 0
        local player = not UnitOnTaxi("player") and ns.Zones.GetPlayerPosition() or nil
        pieces, version, live = Trail.Pieces(player, GetTime())
    end
    if version ~= drawnVersion then
        dirty = true
    end
    if dirty and sinceDraw >= REDRAW_SECONDS then
        shownMap, shownScale, shownWidth = mapId, scale, width
        draw(map, pieces)
        dirty, sinceDraw = false, 0
    elseif live ~= drawnLive then
        drawLive(pieces)
    end
    drawnVersion, drawnLive = version, live
    moveChevrons()
end

--- Puts the layers on the world map. Safe to call more than once; the map can load after us.
function MapRoute.Initialize()
    if host or not (WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame:GetCanvas()) then
        return
    end
    local canvas = WorldMapFrame:GetCanvas()
    host = CreateFrame("Frame", "QuestKompasMapRoute", canvas)
    host:SetAllPoints()
    local function layer()
        local frame = CreateFrame("Frame", nil, host)
        frame:SetPoint("TOPLEFT", host, "TOPLEFT")
        frame:SetSize(1, 1)
        return frame
    end
    lineLayer, liveLayer, pinLayer = layer(), layer(), layer()
    later, walking = newPools(lineLayer), newPools(liveLayer)
    host:SetScript("OnUpdate", onUpdate)
    MapRoute.ApplySettings()
    ns.MapButton.Create()
end

--- Marks one stop and the way to it, from the list in the window or the pin itself.
---@param key string? action key, nil to stop
function MapRoute.Highlight(key)
    if highlighted ~= key then
        highlighted, dirty = key, true
    end
end

--- After a setting changed: hidden when nothing is wanted, else drawn again at the next frame.
function MapRoute.ApplySettings()
    if host then
        for _, layer in ipairs({ lineLayer, liveLayer, pinLayer }) do
            layer:SetShown(wanted() and true or false)
        end
        dirty = true
    end
end

--- After the theme changed: the lines take their colours when they are drawn.
function MapRoute.Redraw()
    dirty = true
end

--- For the tests: what is on the map now.
function MapRoute.Drawn()
    return { pins = pins, later = later, now = walking, host = host }
end
