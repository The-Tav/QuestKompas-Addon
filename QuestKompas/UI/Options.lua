-- Options in the game's own settings window (Esc > Options > AddOns > QuestKompas), built on
-- Blizzard's Settings API so it looks and behaves like the rest of the game. The panel writes
-- straight into QuestKompasDB; every change is passed on through ns.Settings.NotifyChanged.

local addonName, ns = ...
local Options = ns.NewModule("Options")

local L = ns.L

local category

-- In the order they are shown. A `section` starts a new heading; a `range` makes it a slider and
-- `themes` the list of themes.
local OPTIONS = {
    { section = L.OPT_SECTION_LOOK },
    { key = "theme", label = L.OPT_THEME, tooltip = L.OPT_THEME_TT, themes = true },
    { section = L.OPT_SECTION_MAP },
    { key = "mapRoute", label = L.OPT_MAPROUTE, tooltip = L.OPT_MAPROUTE_TT },
    { key = "mapPins", label = L.OPT_MAPPINS, tooltip = L.OPT_MAPPINS_TT },
    { key = "minimapRoute", label = L.OPT_MINIMAPROUTE, tooltip = L.OPT_MINIMAPROUTE_TT },
    { section = L.OPT_SECTION_ROUTE },
    { key = "routeMode", label = L.OPT_ROUTE, tooltip = L.OPT_ROUTE_TT },
    { key = "farming", label = L.OPT_FARMING, tooltip = L.OPT_FARMING_TT },
    { key = "nearby", label = L.OPT_NEARBY, tooltip = L.OPT_NEARBY_TT },
    { key = "walkMaps", label = L.OPT_WALKMAPS, tooltip = L.OPT_WALKMAPS_TT },
    { key = "learnPaths", label = L.OPT_LEARNPATHS, tooltip = L.OPT_LEARNPATHS_TT },
    { key = "flightHelp", label = L.OPT_FLIGHTHELP, tooltip = L.OPT_FLIGHTHELP_TT },
    { section = L.OPT_SECTION_COMPANY },
    { key = "classQuests", label = L.OPT_CLASSQUESTS, tooltip = L.OPT_CLASSQUESTS_TT },
    { key = "dungeons", label = L.OPT_DUNGEONS, tooltip = L.OPT_DUNGEONS_TT },
    { key = "groupRoute", label = L.OPT_GROUPROUTE, tooltip = L.OPT_GROUPROUTE_TT },
    { section = L.OPT_SECTION_BAGS },
    { key = "questItems", label = L.OPT_QUESTITEMS, tooltip = L.OPT_QUESTITEMS_TT },
    { key = "questItemGuard", label = L.OPT_QUESTITEMGUARD, tooltip = L.OPT_QUESTITEMGUARD_TT },
    { key = "autoSell", label = L.OPT_AUTOSELL, tooltip = L.OPT_AUTOSELL_TT },
    { key = "autoRepair", label = L.OPT_AUTOREPAIR, tooltip = L.OPT_AUTOREPAIR_TT },
    { section = L.OPT_SECTION_QUESTS },
    { key = "rewardMarks", label = L.OPT_REWARDMARKS, tooltip = L.OPT_REWARDMARKS_TT },
    { key = "autoAccept", label = L.OPT_AUTOACCEPT, tooltip = L.OPT_AUTOACCEPT_TT },
    { key = "autoTurnIn", label = L.OPT_AUTOTURNIN, tooltip = L.OPT_AUTOTURNIN_TT },
    { section = L.OPT_SECTION_TOWN },
    { key = "town", label = L.OPT_TOWN, tooltip = L.OPT_TOWN_TT },
    { key = "townSupplies", label = L.OPT_TOWNSUPPLIES, tooltip = L.OPT_TOWNSUPPLIES_TT },
    { section = L.OPT_SECTION_DIARY },
    { key = "showPace", label = L.OPT_SHOWPACE, tooltip = L.OPT_SHOWPACE_TT },
    { key = "levelSummary", label = L.OPT_LEVELSUMMARY, tooltip = L.OPT_LEVELSUMMARY_TT },
    { section = L.OPT_SECTION_ARROW },
    { key = "showArrow", label = L.OPT_SHOWARROW, tooltip = L.OPT_SHOWARROW_TT },
    { key = "arrowScale", label = L.OPT_ARROWSCALE, tooltip = L.OPT_ARROWSCALE_TT, range = true, percent = true },
    { key = "autoArrow", label = L.OPT_AUTOARROW, tooltip = L.OPT_AUTOARROW_TT },
    { key = "itemButton", label = L.OPT_ITEMBUTTON, tooltip = L.OPT_ITEMBUTTON_TT },
    { key = "targetButton", label = L.OPT_TARGETBUTTON, tooltip = L.OPT_TARGETBUTTON_TT },
    { section = L.OPT_SECTION_WINDOW },
    { key = "shown", label = L.OPT_SHOWN, tooltip = L.OPT_SHOWN_TT },
    { key = "compact", label = L.OPT_COMPACT, tooltip = L.OPT_COMPACT_TT },
    { key = "alternatives", label = L.OPT_ALTERNATIVES, tooltip = L.OPT_ALTERNATIVES_TT, range = true },
    { key = "scale", label = L.OPT_SCALE, tooltip = L.OPT_SCALE_TT, range = true, percent = true },
    { key = "opacity", label = L.OPT_OPACITY, tooltip = L.OPT_OPACITY_TT, range = true, percent = true },
    { key = "locked", label = L.OPT_LOCKED, tooltip = L.OPT_LOCKED_TT },
    { key = "hideInInstance", label = L.OPT_HIDEININSTANCE, tooltip = L.OPT_HIDEININSTANCE_TT },
    { key = "fadeInCombat", label = L.OPT_FADEINCOMBAT, tooltip = L.OPT_FADEINCOMBAT_TT },
    { key = "loginMessage", label = L.OPT_LOGINMESSAGE, tooltip = L.OPT_LOGINMESSAGE_TT },
    { key = "updateNotice", label = L.OPT_UPDATENOTICE, tooltip = L.OPT_UPDATENOTICE_TT },
}

local function percentFormatter(value)
    return ("%d%%"):format(math.floor(value * 100 + 0.5))
end

local function register(BlizzardSettings, spec, variableType)
    local account = ns.Settings.AccountTable()
    local setting = BlizzardSettings.RegisterAddOnSetting(category, addonName .. "_" .. spec.key, spec.key,
        account, variableType, spec.label, ns.Settings.Default(spec.key))
    setting:SetValueChangedCallback(function()
        ns.Settings.NotifyChanged(spec.key)
    end)
    return setting
end

local function addSlider(BlizzardSettings, spec)
    local range = ns.Settings.RANGES[spec.key]
    local setting = register(BlizzardSettings, spec, BlizzardSettings.VarType.Number)
    local options = BlizzardSettings.CreateSliderOptions(range[1], range[2], range[3])
    if MinimalSliderWithSteppersMixin then
        options:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right, spec.percent and percentFormatter
            or function(value) return tostring(math.floor(value + 0.5)) end)
    end
    BlizzardSettings.CreateSlider(category, setting, options, spec.tooltip)
end

local function addThemes(BlizzardSettings, spec)
    local setting = register(BlizzardSettings, spec, BlizzardSettings.VarType.String)
    BlizzardSettings.CreateDropdown(category, setting, function()
        local container = BlizzardSettings.CreateControlTextContainer()
        for _, key in ipairs(ns.Theme.Keys()) do
            local theme = ns.Theme.Get(key)
            container:Add(key, theme.name, theme.note)
        end
        return container:GetData()
    end, spec.tooltip)
end

--- Builds the panel. Called once, after the SavedVariables are loaded.
function Options.Register()
    local BlizzardSettings = _G.Settings
    if category or not (BlizzardSettings and BlizzardSettings.RegisterVerticalLayoutCategory) then
        return
    end
    local layout
    category, layout = BlizzardSettings.RegisterVerticalLayoutCategory(L.TITLE)

    for _, spec in ipairs(OPTIONS) do
        if spec.section then
            if layout and CreateSettingsListSectionHeaderInitializer then
                layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(spec.section))
            end
        elseif spec.themes then
            addThemes(BlizzardSettings, spec)
        elseif spec.range then
            addSlider(BlizzardSettings, spec)
        else
            local setting = register(BlizzardSettings, spec, BlizzardSettings.VarType.Boolean)
            BlizzardSettings.CreateCheckbox(category, setting, spec.tooltip)
        end
    end
    BlizzardSettings.RegisterAddOnCategory(category)
end

function Options.Open()
    local BlizzardSettings = _G.Settings
    if category and BlizzardSettings and BlizzardSettings.OpenToCategory then
        BlizzardSettings.OpenToCategory(category:GetID())
    end
end
