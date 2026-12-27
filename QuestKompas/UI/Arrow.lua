-- The direction arrow on screen: it turns to the next step, or along the way there: a walking route
-- (Logic/WalkMaps.lua) or a learned path (Logic/Paths.lua). It is green when you face the right way
-- and shades over yellow to red as you turn away. When there is nowhere to point (you are there, on
-- a flight, or meant to use the Hearthstone) an icon takes its place. For a quest whose creatures are
-- all over a camp, there is the whole camp (Logic/Area.lua): the arrow lets go and says what is left.
-- For somebody who walks around it leads along their round until the player has found them.
--
-- The arrow is a solid one seen a little from above. The game cannot turn such a thing, so
-- Media/Arrow.tga holds it drawn at FRAMES directions, and the nearest one is shown.

local _, ns = ...
local Arrow = ns.NewModule("Arrow")

local L, Theme, Steps, Util = ns.L, ns.Theme, ns.Steps, ns.Util

Arrow.UPDATE_SECONDS = 0.05
Arrow.PATH_SECONDS = 0.2    -- how often it looks where on the way the player is
Arrow.ARRIVED_YARDS = 8
Arrow.TALK_YARDS = 5        -- the same for somebody to talk to: only here does it work
Arrow.FLOOR_YARDS = 25      -- so much further to walk than it looks: the place is on another floor
Arrow.WIDTH, Arrow.HEIGHT = 80, 60 -- of the arrow on screen
Arrow.SWING = 14             -- how fast it swings when the player turns ...
Arrow.CALM = 3               -- ... and, much slower, when the way itself turns
Arrow.FRAMES = 108           -- directions on the sheet, counter-clockwise from straight ahead

-- The sheet, as in scripts/make_art.py: how many stand side by side, and the size of each in shares.
local COLUMNS, CELL_WIDTH, CELL_HEIGHT = 9, 112 / 1024, 84 / 1024
local SHEET = { file = "Arrow" }
local ICON_SIZE = 40
-- On course, roughly, and the wrong way. The same in every theme: they carry a meaning.
local ON, OFF, AWAY = { 0.20, 0.95, 0.15 }, { 1, 0.85, 0.05 }, { 1, 0.15, 0.10 }

local frame
local target          -- ranked entry the arrow points to
local aim             -- point to aim at now
local lead            -- where to look next: in an area that seems empty, or for somebody who walks around
local walkLeft        -- yards left along the walking route, nil when the arrow does not follow one
local pathSearchedAt = -math.huge
local elapsed = 0
local course          -- the bearing shown, on its way to that of the aim; nil for a new start
local courseAt = 0
local courseTo        -- the place it is for
local inCombat = false

--- Angle to turn the arrow texture: the target's bearing relative to where the player faces,
--- normalised to -pi..pi. Both angles are counter-clockwise from north, like SetRotation.
---@return number radians
function Arrow.Rotation(bearing, facing)
    local angle = (bearing - facing) % (2 * math.pi)
    if angle > math.pi then
        angle = angle - 2 * math.pi
    end
    return angle
end

--- Green when on course, shading over yellow to red the further the player turns away.
---@return table color
function Arrow.ColorFor(rotation)
    local off = math.deg(math.abs(rotation))
    local from, to, t = ON, OFF, (off - 25) / 40
    if t > 1 then
        from, to, t = OFF, AWAY, (off - 65) / 50
    end
    t = math.min(1, math.max(0, t))
    return { from[1] + (to[1] - from[1]) * t, from[2] + (to[2] - from[2]) * t, from[3] + (to[3] - from[3]) * t }
end

local function savePosition(self)
    local point, _, relativePoint, x, y = self:GetPoint(1)
    ns.Settings.Set("arrowPoint", { point, relativePoint, x, y })
end

local function restorePosition(self)
    local saved = ns.Settings.Get("arrowPoint")
    self:ClearAllPoints()
    if type(saved) == "table" and saved[1] then
        self:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
    else
        self:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
end

--- Where the player's corpse lies on their map, nil when they are not a ghost.
local function corpsePoint(player)
    if not (player and UnitIsGhost and UnitIsGhost("player") and C_DeathInfo and C_DeathInfo.GetCorpseMapPosition) then
        return nil
    end
    local position = C_DeathInfo.GetCorpseMapPosition(player.uiMapId)
    if not position then
        return nil
    end
    local x, y = position:GetXY()
    local continent, wx, wy = ns.Zones.ToWorld(player.uiMapId, x * 100, y * 100)
    return continent and { continent = continent, wx = wx, wy = wy } or nil
end

--- The frame on the sheet for a direction.
---@param rotation number radians, counter-clockwise from straight ahead
---@return number left, number right, number top, number bottom texture coordinates
function Arrow.FrameFor(rotation)
    local index = math.floor(rotation / (2 * math.pi) * Arrow.FRAMES + 0.5) % Arrow.FRAMES
    local left, top = index % COLUMNS * CELL_WIDTH, math.floor(index / COLUMNS) * CELL_HEIGHT
    return left, left + CELL_WIDTH, top, top + CELL_HEIGHT
end

--- Shows an icon instead of the arrow, or nothing at all.
local function showIcon(icon)
    frame.arrow:Hide()
    frame.rotation, course = nil, nil
    frame.icon:SetShown(icon ~= nil)
    if icon then
        Theme.SetIcon(frame.icon, icon)
    end
end

local function setText(distance, info)
    frame.distance:SetText(distance or "")
    frame.info:SetText(info or "")
end

--- The player is where the step is done: what is left to do there instead of a direction.
---@param who string? the one to find here
local function showArea(action, who)
    showIcon(action.kind)
    if who then
        setText(L.ARROW_AREA, who)
    elseif action.kind == "farm" then
        setText(L.ARROW_FARM, action.toLevel and L.ARROW_FARM_LEVEL:format(action.toLevel))
    else
        setText(L.ARROW_AREA, action.detail)
    end
end

--- How close the player has to be to a place for the arrow to let go.
local function reachOf(point)
    local isTalk = point.npcId and target and not ns.Together.IndexOf(target.action)
    return isTalk and Arrow.TALK_YARDS or Arrow.ARRIVED_YARDS
end

--- Lets the bearing shown follow the one to the aim, without haste: a bend in the way, or a few steps beside it,
--- is no reason for the arrow to jump. Another place to go to is.
---@return number bearing
local function steady(bearing, point, now)
    if courseTo and (courseTo.wx ~= point.wx or courseTo.wy ~= point.wy) then
        course = nil
    end
    courseTo = point
    if course then
        course = course + Arrow.Rotation(bearing, course) * (1 - math.exp(-(now - courseAt) * Arrow.CALM))
    end
    course, courseAt = course or bearing, now
    return course
end

--- Turns the arrow a bit further towards where it should be.
local function swing(delta)
    local share = 1 - math.exp(-delta * Arrow.SWING)
    if frame.rotation then
        local shown = frame.shownRotation
        if not shown or not frame.arrow:IsShown() then
            shown = frame.rotation -- just appeared: no swing from an old direction
        end
        shown = shown + Arrow.Rotation(frame.rotation, shown) * share
        frame.shownRotation = shown
        frame.arrow:SetTexCoord(Arrow.FrameFor(shown))
        frame.arrow:Show()
    end
end

local function update()
    if not frame or not frame:IsShown() then
        return
    end
    local player = ns.Zones.GetPlayerPosition()
    local corpse = corpsePoint(player)
    local how = not corpse and target and target.flight or nil
    if UnitOnTaxi("player") then
        showIcon("flightpath")
        setText(L.ARROW_ON_TAXI)
        return
    end
    if player and how and how.hearth then
        showIcon("hearth")
        setText(Steps.Travel(how))
        return
    end
    local point, via = corpse, false
    if not corpse and target then
        point, via = ns.Trail.NextPlace(player, target)
    end
    if not player or not point or point.continent ~= player.continent then
        showIcon()
        setText(point and L.ARROW_OTHER_CONTINENT)
        return
    end

    local now, who = GetTime(), nil
    if not corpse and not via then
        local here, spot
        here, spot, who = ns.Area.Look(target, player, now)
        if here and not spot then
            aim, lead = nil, nil -- a new search when the player leaves
            showArea(target.action, who)
            return
        end
        if spot ~= lead then
            aim, lead = nil, spot
        end
        point = spot or point
    end
    if corpse then
        aim, walkLeft, pathSearchedAt = corpse, nil, -math.huge -- a ghost can go straight there
    elseif not aim or now - pathSearchedAt >= Arrow.PATH_SECONDS then
        pathSearchedAt = now
        aim, walkLeft = nil, nil
        if ns.Settings.Get("walkMaps") then
            aim, walkLeft = ns.WalkMaps.NextPoint(player, point, now)
        end
        if not aim and ns.Settings.Get("learnPaths") then
            aim = ns.Paths.NextPoint(player, point, now)
        end
        aim = aim or point
    end

    local distance = Util.Distance(player.wx, player.wy, point.wx, point.wy)
    if distance <= reachOf(point) and (not walkLeft or walkLeft <= distance + Arrow.FLOOR_YARDS) then
        showIcon(via and Theme.RideIcon(ns.Travel.FirstOf(how)) or target and target.action.kind or "done")
        setText(via and Steps.Travel(how) or L.ARROW_ARRIVED)
        return
    end

    local text
    if not corpse and not walkLeft and ns.Settings.Get("walkMaps") and ns.WalkMaps.Searching(point) then
        text = L.ARROW_SEARCHING -- the straight line would name too few yards
    else
        distance = math.max(distance, walkLeft or 0)
        local minutes = distance / math.max(1, ns.Route.RUN_SPEED) / 60
        text = L.YARDS:format(Util.FormatNumber(math.floor(distance + 0.5)))
        if minutes >= 1 then
            text = text .. L.COMMA .. L.TIME_MINUTES:format(math.floor(minutes + 0.5))
        end
    end
    local info
    if corpse then
        info = L.ARROW_CORPSE
    elseif via then
        local ride = ns.Travel.FirstOf(how).transport
        info = ride and L.ARROW_TO_TRANSPORT:format(L["TRANSPORT_" .. ride]) or L.ARROW_TO_FLIGHT
    elseif lead then
        info = who and L.ARROW_WALKS:format(who) or L.ARROW_TO_MORE
    elseif walkLeft and ns.WalkMaps.Gap(point) then
        info = L.ARROW_GAP:format(math.floor(ns.WalkMaps.Gap(point) + 0.5))
    end
    setText(text, info)

    local facing = GetPlayerFacing()
    local bearing = ns.Zones.Bearing(player.uiMapId, player, aim)
    if not facing or not bearing then
        showIcon() -- the game hides facing in some places
        return
    end
    frame.rotation = Arrow.Rotation(steady(bearing, point, now), facing)
    frame.icon:Hide()
    local color = Arrow.ColorFor(frame.rotation)
    frame.arrow:SetVertexColor(color[1], color[2], color[3])
end

function Arrow.Create()
    if frame then
        return frame
    end
    frame = CreateFrame("Frame", "QuestKompasArrowFrame", UIParent)
    frame:SetSize(200, Arrow.HEIGHT + 50)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if not ns.Settings.Get("locked") then
            self:StartMoving()
        end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        savePosition(self)
    end)
    frame:SetScript("OnMouseUp", function(_, mouseButton)
        if mouseButton == "RightButton" then
            ns.MainFrame.OpenMenu(frame)
        end
    end)
    frame:SetScript("OnEnter", function(self)
        Theme.ShowTooltip(self, L.ARROW_TITLE, L.ARROW_TOOLTIP)
    end)
    frame:SetScript("OnLeave", GameTooltip_Hide)

    frame.arrow = frame:CreateTexture(nil, "ARTWORK")
    Theme.SetArt(frame.arrow, SHEET)
    frame.arrow:SetSize(Arrow.WIDTH, Arrow.HEIGHT)
    frame.arrow:SetPoint("TOP")
    frame.arrow:Hide()
    frame.icon = Theme.Icon(frame, "ARTWORK", "done", ICON_SIZE)
    frame.icon:SetPoint("CENTER", frame, "TOP", 0, -Arrow.HEIGHT / 2)
    frame.icon:Hide()

    frame.title = Theme.Text(frame, "hud", "hudTitle", "CENTER")
    frame.title:SetPoint("TOP", frame, "TOP", 0, -Arrow.HEIGHT - 2)
    frame.title:SetWidth(200)
    frame.title:SetWordWrap(false)
    frame.distance = Theme.Text(frame, "hud", "hud", "CENTER")
    frame.distance:SetPoint("TOP", frame.title, "BOTTOM", 0, -2)
    frame.info = Theme.Text(frame, "hud", "hud", "CENTER")
    frame.info:SetPoint("TOP", frame.distance, "BOTTOM", 0, -2)

    frame:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed >= Arrow.UPDATE_SECONDS then
            elapsed = 0
            update()
        end
        swing(delta)
    end)
    restorePosition(frame)
    Arrow.ApplySettings()
    return frame
end

--- The step to point at: the planner's top entry.
function Arrow.SetTarget(entry)
    local oldKey = target and target.action.key
    target = entry
    if not entry or entry.action.key ~= oldKey then
        aim, course, pathSearchedAt = nil, nil, -math.huge
    end
    if frame then
        if entry then
            frame.title:SetText(entry.action.title)
        else
            frame.title:SetText("")
        end
        Arrow.UpdateVisibility()
        update()
    end
end

function Arrow.UpdateVisibility()
    if not frame then
        return
    end
    local wanted = ns.Settings.Get("showArrow") == true and target ~= nil
    if wanted and ns.Settings.Get("hideInInstance") then
        local inInstance, instanceType = IsInInstance()
        if inInstance and instanceType ~= "none" then
            wanted = false
        end
    end
    -- One arrow at a time: when Shortest Path Forever leads somewhere the player chose, its arrow does.
    frame:SetShown(wanted and not ns.WalkMaps.Leading())
    frame:SetAlpha((inCombat and ns.Settings.Get("fadeInCombat")) and 0.35 or 1)
end

function Arrow.SetCombat(active)
    inCombat = active and true or false
    Arrow.UpdateVisibility()
end

function Arrow.ApplySettings()
    if not frame then
        return
    end
    frame:SetScale(ns.Settings.Get("arrowScale") or 1)
    Arrow.UpdateVisibility()
end

function Arrow.Get()
    return frame
end
