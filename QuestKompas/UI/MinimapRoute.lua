-- The next stretch of the route as dots on the minimap, and the game's own icon for a stop that is
-- in sight. The dots lie still on the ground: the player walks past them. A place to farm has a ring
-- of dots around it, because it is an area and not a point.

local _, ns = ...
local MinimapRoute = ns.NewModule("MinimapRoute")

local Theme, Curve, Trail = ns.Theme, ns.Curve, ns.Trail

MinimapRoute.UPDATE_SECONDS = 0.05
MinimapRoute.STOPS = 3        -- how many stops ahead are shown

local DOT, DOT_GAP = 6, 10    -- in minimap units
local ICON = 16
local EDGE = 6                -- how far from the rim a dot fades out
local ARROW = 9               -- the player's own arrow stays free of dots

local frame
local dots, icons = {}, {}
local elapsed = 0
local inInstance = false

local function item(list, index, create)
    if not list[index] then
        list[index] = create()
    end
    list[index]:Show()
    return list[index]
end

local function hideFrom(list, first)
    for index = first, #list do
        list[index]:Hide()
    end
end

--- The minimap's reach in yards, and how far it is turned from north-up.
---@return number? radius, number? turn
local function view()
    local radius = C_Minimap and C_Minimap.GetViewRadius and C_Minimap.GetViewRadius()
    if not radius or radius <= 0 then
        return nil
    end
    if GetCVar("rotateMinimap") == "1" then
        return radius, GetPlayerFacing()
    end
    return radius, 0
end

local function square()
    return GetMinimapShape and GetMinimapShape() == "SQUARE" -- a convention among minimap addons
end

local function draw()
    local player = not UnitOnTaxi("player") and ns.Zones.GetPlayerPosition() or nil
    local radius, turn = view()
    local usedDots, usedIcons = 0, 0
    if player and radius and turn then
        local half = Minimap:GetWidth() / 2
        local perYard = half / radius
        local cos, sin = math.cos(turn), math.sin(turn)
        local isSquare = square()
        --- A world point in minimap units from the middle, right and up.
        local function place(point)
            local north, west = ns.Zones.Offset(player.uiMapId, player, point)
            if not north then
                return nil
            end
            local x, y = -west * perYard, north * perYard
            return x * cos + y * sin, y * cos - x * sin
        end
        local color = Theme.Part("map", "line")
        --- 1 well inside the minimap, 0 at its rim.
        local function visible(x, y)
            local out = isSquare and math.max(math.abs(x), math.abs(y)) or math.sqrt(x * x + y * y)
            return math.min(1, (half - 3 - out) / EDGE)
        end
        local function drawDot(x, y, strength)
            local alpha = visible(x, y)
            if alpha > 0 and x * x + y * y > ARROW * ARROW then
                usedDots = usedDots + 1
                local dot = item(dots, usedDots, function()
                    local texture = Theme.Art(frame, "ARTWORK", function() return Theme.Part("map", "dot") end)
                    texture:SetSize(DOT, DOT)
                    return texture
                end)
                dot:ClearAllPoints()
                dot:SetPoint("CENTER", frame, "CENTER", x, y)
                dot:SetVertexColor(color[1], color[2], color[3], alpha * strength)
            end
        end
        --- A ring of dots around a place to farm.
        local function drawArea(x, y)
            local reach = ns.Area.FARM_YARDS * perYard
            local count = math.max(8, math.floor(2 * math.pi * reach / DOT_GAP))
            for index = 1, count do
                local angle = index / count * 2 * math.pi - turn -- fixed to the ground while the map turns
                drawDot(x + reach * math.cos(angle), y + reach * math.sin(angle), 0.6)
            end
        end
        local pieces = Trail.Pieces(player, GetTime())
        for _, piece in ipairs(pieces) do
            if piece.stop > MinimapRoute.STOPS then
                break
            end
            if piece.mode == "walk" and piece.continent == player.continent then
                local line = {}
                for i = #piece.points, 1, -1 do -- counted from the far end, so the dots stay put
                    local x, y = place(piece.points[i])
                    if not x then
                        break
                    end
                    line[#line + 1] = { x, y }
                end
                local strength = (piece.live and 1 or 0.6) * (piece.known and 1 or 0.7)
                Curve.Walk(line, DOT_GAP, DOT_GAP, function(x, y)
                    drawDot(x, y, strength)
                end)
            end
        end
        for index, entry in ipairs(Trail.Stops()) do
            if index > MinimapRoute.STOPS then
                break
            end
            local x, y
            if entry.point.continent == player.continent then
                x, y = place(entry.point)
            end
            if x and entry.action.kind == "farm" then
                drawArea(x, y)
            end
            if x and visible(x, y) > 0.5 then
                usedIcons = usedIcons + 1
                local icon = item(icons, usedIcons, function()
                    return Theme.Icon(frame, "OVERLAY", "objective", ICON)
                end)
                Theme.SetIcon(icon, entry.action.kind)
                icon:ClearAllPoints()
                icon:SetPoint("CENTER", frame, "CENTER", x, y)
                icon:SetAlpha(index == 1 and 1 or 0.7)
            end
        end
    end
    hideFrom(dots, usedDots + 1)
    hideFrom(icons, usedIcons + 1)
end

function MinimapRoute.Create()
    if frame or not Minimap then
        return
    end
    frame = CreateFrame("Frame", "QuestKompasMinimapRoute", Minimap)
    frame:SetAllPoints()
    frame:SetFrameLevel(Minimap:GetFrameLevel() + 1)
    frame:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed >= MinimapRoute.UPDATE_SECONDS then
            elapsed = 0
            draw()
        end
    end)
    MinimapRoute.UpdateVisibility()
end

function MinimapRoute.UpdateVisibility()
    if frame then
        inInstance = IsInInstance()
        frame:SetShown(ns.Settings.Get("minimapRoute") == true and not inInstance)
    end
end

function MinimapRoute.Get()
    return frame
end
