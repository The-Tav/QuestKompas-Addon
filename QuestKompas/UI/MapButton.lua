-- A small button on the world map: left-click turns the walking route on or off, right-click has
-- the rest. Its tooltip explains what the lines mean.

local _, ns = ...
local MapButton = ns.NewModule("MapButton")

local L, Theme = ns.L, ns.Theme

local button

local function toggle(key)
    ns.Settings.Set(key, not ns.Settings.Get(key))
end

local function showTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(L.MAPBUTTON_TITLE, 1, 0.82, 0)
    GameTooltip:AddLine(L.MAPBUTTON_LEGEND_WALK, 1, 1, 1, true)
    GameTooltip:AddLine(L.MAPBUTTON_LEGEND_DOTS, 1, 1, 1, true)
    GameTooltip:AddLine(L.MAPBUTTON_LEGEND_RIDE, 1, 1, 1, true)
    if not ns.WalkMaps.Available() then
        GameTooltip:AddLine(Theme.Bright("warn", L.MAPBUTTON_NO_WALKMAPS), 1, 1, 1, true)
    end
    GameTooltip:AddLine(Theme.Bright("hint", ns.Settings.Get("mapRoute") and L.MAPBUTTON_HIDE or L.MAPBUTTON_SHOW))
    GameTooltip:AddLine(Theme.Bright("hint", L.MAPBUTTON_MENU))
    GameTooltip:Show()
end

local function openMenu(self)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        ns.Options.Open()
        return
    end
    MenuUtil.CreateContextMenu(self, function(_, root)
        root:CreateTitle(L.TITLE)
        for _, item in ipairs({ { "mapRoute", L.OPT_MAPROUTE }, { "mapPins", L.OPT_MAPPINS },
            { "minimapRoute", L.OPT_MINIMAPROUTE } }) do
            root:CreateCheckbox(item[2], function() return ns.Settings.Get(item[1]) == true end,
                function() toggle(item[1]) end)
        end
        root:CreateDivider()
        root:CreateButton(L.MENU_OPTIONS, function() ns.Options.Open() end)
    end)
end

function MapButton.Create()
    if button then
        return button
    end
    button = CreateFrame("Button", "QuestKompasMapButton", WorldMapFrame)
    button:SetSize(32, 32)
    button:SetFrameStrata("HIGH")
    -- Under the game's own map pin button in the top left corner.
    button:SetPoint("TOPLEFT", WorldMapFrame:GetCanvasContainer(), "TOPLEFT", 5, -38)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    -- Built like the round buttons at the game's minimap, and the same in every theme.
    local back = button:CreateTexture(nil, "BACKGROUND")
    back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    back:SetSize(26, 26)
    back:SetPoint("CENTER")
    button.icon = Theme.Icon(button, "ARTWORK", "addon", 18)
    button.icon:SetPoint("CENTER")
    local border = button:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT")
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight", "ADD")

    button:SetScript("OnEnter", showTooltip)
    button:SetScript("OnLeave", GameTooltip_Hide)
    button:SetScript("OnClick", function(self, mouseButton)
        if mouseButton == "RightButton" then
            GameTooltip:Hide()
            openMenu(self)
        else
            toggle("mapRoute")
            showTooltip(self)
        end
    end)
    MapButton.Refresh()
    return button
end

--- Grey while the route is off.
function MapButton.Refresh()
    if not button then
        return
    end
    local on = ns.Settings.Get("mapRoute")
    button.icon:SetDesaturated(not on)
    button.icon:SetAlpha(on and 1 or 0.6)
end

function MapButton.Get()
    return button
end
