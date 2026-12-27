-- On the map that a flight master opens: a button that flies to where the route goes next, and a light
-- behind that flight point, so that nobody has to look for it among the others. Nothing is there when
-- the next step is no flight, or when the flight master does not fly there.
--
-- The player clicks; no flight is taken by itself.

local _, ns = ...
local FlightHelp = ns.NewModule("FlightHelp")

local L = ns.L

FlightHelp.CHECK_SECONDS = 0.2 -- the route is often planned anew when the map tells of flight paths
FlightHelp.LIGHT = 3           -- times the size of the flight point

local driver, button, mark
local sinceCheck = 0

--- The flight that the next step begins with, if it can be taken here.
---@return number? slot of the flight point on the open map
---@return table? entry the step
function FlightHelp.Wanted()
    local entry = ns.Settings.Get("flightHelp") and ns.Planner.GetTop()
    local how = entry and ns.Travel.FirstOf(entry.flight)
    local slot = how and how.to and not how.transport and ns.FlightPoints.Slot(how.to.nodeID)
    if slot then
        return slot, entry
    end
end

--- The game's own window: it has two, and picks by the map.
local function openWindow()
    for _, name in ipairs({ "FlightMapFrame", "TaxiFrame" }) do
        local window = _G[name]
        if window and window:IsShown() then
            return window
        end
    end
end

--- What the game shows for a flight point.
local function pinOf(window, slot)
    if not window.EnumeratePinsByTemplate then
        return _G["TaxiButton" .. slot]
    end
    for pin in window:EnumeratePinsByTemplate("FlightMap_FlightPointPinTemplate") do
        if pin.taxiNodeData and pin.taxiNodeData.slotIndex == slot then
            return pin
        end
    end
end

local function showTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText(self:GetText(), 1, 1, 1)
    GameTooltip:AddLine(L.FLIGHT_BUTTON_FOR:format(ns.Steps.Title(self.entry.action)))
    local cost = TaxiNodeCost(self.slot)
    if cost and cost > 0 then
        GameTooltip_AddMoneyLine(GameTooltip, cost)
    end
    GameTooltip:Show()
end

--- Both look like the game's own and are the same in every theme: they are in one of its windows.
local function create()
    button = CreateFrame("Button", nil, driver, "UIPanelButtonTemplate")
    button:SetHeight(22)
    button:SetScript("OnClick", function(self) TakeTaxiNode(self.slot) end)
    button:SetScript("OnEnter", showTooltip)
    button:SetScript("OnLeave", GameTooltip_Hide)
    button:SetScript("OnHide", function(self) -- a click closes the map
        if GameTooltip:IsOwned(self) then
            GameTooltip:Hide()
        end
    end)
    mark = CreateFrame("Frame", nil, driver)
    mark.light = mark:CreateTexture(nil, "BACKGROUND")
    mark.light:SetTexture("Interface\\WorldMap\\UI-QuestPoi-IconGlow")
    mark.light:SetBlendMode("ADD")
    mark.light:SetAllPoints()
end

--- Puts the light behind the flight point. The game gives its pins a new job whenever it draws the map.
local function light(pin)
    if mark.pin ~= pin then
        mark.pin = pin
        mark:SetParent(pin)
        mark:ClearAllPoints()
        mark:SetPoint("CENTER", pin)
    end
    mark:SetFrameLevel(math.max(pin:GetFrameLevel() - 1, 0))
    local size = math.max(pin:GetWidth(), pin:GetHeight()) * FlightHelp.LIGHT
    mark:SetSize(size, size)
end

local function refresh()
    local window = openWindow()
    local slot, entry = nil, nil
    if window then
        slot, entry = FlightHelp.Wanted()
    end
    if slot and not button then
        create()
    end
    if not button then
        return
    end
    button.slot, button.entry = slot, entry
    button:SetShown(slot ~= nil)
    local pin = slot and pinOf(window, slot)
    mark:SetShown(pin ~= nil)
    if not slot then
        return
    end
    if button.window ~= window then
        button.window = window
        button:SetParent(window.BorderFrame or window) -- the border lies over the map
        button:SetFrameLevel(button:GetParent():GetFrameLevel() + 20)
        button:ClearAllPoints()
        button:SetPoint("BOTTOM", window.ScrollContainer or window.InsetBg or window, "BOTTOM", 0, 14)
    end
    button:SetText(L.FLIGHT_BUTTON:format(ns.Travel.FirstOf(entry.flight).to.name))
    button:SetWidth(button:GetTextWidth() + 40)
    if pin then
        light(pin)
    end
end

--- A flight master's map was opened.
function FlightHelp.Open()
    if not driver then
        driver = CreateFrame("Frame", "QuestKompasFlightHelp", UIParent)
        driver:SetScript("OnUpdate", function(_, delta)
            sinceCheck = sinceCheck + delta
            if sinceCheck >= FlightHelp.CHECK_SECONDS then
                sinceCheck = 0
                refresh()
            end
        end)
    end
    sinceCheck = FlightHelp.CHECK_SECONDS -- the game's window may open after this
    driver:Show()
end

--- ... and closed.
function FlightHelp.Close()
    if driver then
        driver:Hide()
    end
    if button then
        button:Hide()
        mark:Hide()
    end
end
