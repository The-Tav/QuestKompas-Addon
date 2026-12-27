-- Options in the game's own settings window (Esc > Options > AddOns > QuestKompas), built on
-- Blizzard's Settings API so it looks and behaves like the rest of the game. The panel writes
-- straight into QuestKompasDB; every change is passed on through ns.Settings.NotifyChanged.

local addonName, ns = ...
local Options = ns.NewModule("Options")

local L = ns.L

local category

-- In the order they are shown. A `section` starts a new heading; a `range` makes it a slider and `choices` a list
-- to choose from: a module with Keys() and Get(key), which gives a name and a note. All words are names of texts in
-- Locales/, for the player's own choice of language is not known yet when this file loads.
local OPTIONS = {
    { section = "OPT_SECTION_LOOK" },
    { key = "language", label = "OPT_LANGUAGE", tooltip = "OPT_LANGUAGE_TT", choices = ns.Language },
    { key = "theme", label = "OPT_THEME", tooltip = "OPT_THEME_TT", choices = ns.Theme },
    { section = "OPT_SECTION_MAP" },
    { key = "mapRoute", label = "OPT_MAPROUTE", tooltip = "OPT_MAPROUTE_TT" },
    { key = "mapPins", label = "OPT_MAPPINS", tooltip = "OPT_MAPPINS_TT" },
    { key = "minimapRoute", label = "OPT_MINIMAPROUTE", tooltip = "OPT_MINIMAPROUTE_TT" },
    { section = "OPT_SECTION_ROUTE" },
    { key = "routeMode", label = "OPT_ROUTE", tooltip = "OPT_ROUTE_TT" },
    { key = "playStyle", label = "OPT_STYLE", tooltip = "OPT_STYLE_TT", choices = ns.Style },
    { key = "weaponQuests", label = "OPT_WEAPONQUESTS", tooltip = "OPT_WEAPONQUESTS_TT" },
    { key = "farming", label = "OPT_FARMING", tooltip = "OPT_FARMING_TT" },
    { key = "nearby", label = "OPT_NEARBY", tooltip = "OPT_NEARBY_TT" },
    { key = "walkMaps", label = "OPT_WALKMAPS", tooltip = "OPT_WALKMAPS_TT" },
    { key = "learnPaths", label = "OPT_LEARNPATHS", tooltip = "OPT_LEARNPATHS_TT" },
    { key = "flightHelp", label = "OPT_FLIGHTHELP", tooltip = "OPT_FLIGHTHELP_TT" },
    { section = "OPT_SECTION_COMPANY" },
    { key = "classQuests", label = "OPT_CLASSQUESTS", tooltip = "OPT_CLASSQUESTS_TT" },
    { key = "dungeons", label = "OPT_DUNGEONS", tooltip = "OPT_DUNGEONS_TT" },
    { key = "groupRoute", label = "OPT_GROUPROUTE", tooltip = "OPT_GROUPROUTE_TT" },
    { section = "OPT_SECTION_BAGS" },
    { key = "questItems", label = "OPT_QUESTITEMS", tooltip = "OPT_QUESTITEMS_TT" },
    { key = "questItemGuard", label = "OPT_QUESTITEMGUARD", tooltip = "OPT_QUESTITEMGUARD_TT" },
    { key = "autoSell", label = "OPT_AUTOSELL", tooltip = "OPT_AUTOSELL_TT" },
    { key = "autoRepair", label = "OPT_AUTOREPAIR", tooltip = "OPT_AUTOREPAIR_TT" },
    { section = "OPT_SECTION_QUESTS" },
    { key = "rewardMarks", label = "OPT_REWARDMARKS", tooltip = "OPT_REWARDMARKS_TT" },
    { key = "autoAccept", label = "OPT_AUTOACCEPT", tooltip = "OPT_AUTOACCEPT_TT" },
    { key = "autoTurnIn", label = "OPT_AUTOTURNIN", tooltip = "OPT_AUTOTURNIN_TT" },
    { section = "OPT_SECTION_TOWN" },
    { key = "town", label = "OPT_TOWN", tooltip = "OPT_TOWN_TT" },
    { key = "townSupplies", label = "OPT_TOWNSUPPLIES", tooltip = "OPT_TOWNSUPPLIES_TT" },
    { section = "OPT_SECTION_DIARY" },
    { key = "showPace", label = "OPT_SHOWPACE", tooltip = "OPT_SHOWPACE_TT" },
    { key = "levelSummary", label = "OPT_LEVELSUMMARY", tooltip = "OPT_LEVELSUMMARY_TT" },
    { section = "OPT_SECTION_ARROW" },
    { key = "showArrow", label = "OPT_SHOWARROW", tooltip = "OPT_SHOWARROW_TT" },
    { key = "arrowScale", label = "OPT_ARROWSCALE", tooltip = "OPT_ARROWSCALE_TT", range = true, percent = true },
    { key = "autoArrow", label = "OPT_AUTOARROW", tooltip = "OPT_AUTOARROW_TT" },
    { key = "itemButton", label = "OPT_ITEMBUTTON", tooltip = "OPT_ITEMBUTTON_TT" },
    { key = "targetButton", label = "OPT_TARGETBUTTON", tooltip = "OPT_TARGETBUTTON_TT" },
    { section = "OPT_SECTION_WINDOW" },
    { key = "shown", label = "OPT_SHOWN", tooltip = "OPT_SHOWN_TT" },
    { key = "compact", label = "OPT_COMPACT", tooltip = "OPT_COMPACT_TT" },
    { key = "alternatives", label = "OPT_ALTERNATIVES", tooltip = "OPT_ALTERNATIVES_TT", range = true },
    { key = "scale", label = "OPT_SCALE", tooltip = "OPT_SCALE_TT", range = true, percent = true },
    { key = "opacity", label = "OPT_OPACITY", tooltip = "OPT_OPACITY_TT", range = true, percent = true },
    { key = "locked", label = "OPT_LOCKED", tooltip = "OPT_LOCKED_TT" },
    { key = "hideInInstance", label = "OPT_HIDEININSTANCE", tooltip = "OPT_HIDEININSTANCE_TT" },
    { key = "fadeInCombat", label = "OPT_FADEINCOMBAT", tooltip = "OPT_FADEINCOMBAT_TT" },
    { key = "loginMessage", label = "OPT_LOGINMESSAGE", tooltip = "OPT_LOGINMESSAGE_TT" },
    { key = "updateNotice", label = "OPT_UPDATENOTICE", tooltip = "OPT_UPDATENOTICE_TT" },
}

local function percentFormatter(value)
    return ("%d%%"):format(math.floor(value * 100 + 0.5))
end

local function register(BlizzardSettings, spec, variableType)
    local account = ns.Settings.AccountTable()
    local setting = BlizzardSettings.RegisterAddOnSetting(category, addonName .. "_" .. spec.key, spec.key,
        account, variableType, L[spec.label], ns.Settings.Default(spec.key))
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
    BlizzardSettings.CreateSlider(category, setting, options, L[spec.tooltip])
end

local function addChoices(BlizzardSettings, spec)
    local setting = register(BlizzardSettings, spec, BlizzardSettings.VarType.String)
    BlizzardSettings.CreateDropdown(category, setting, function()
        local container = BlizzardSettings.CreateControlTextContainer()
        for _, key in ipairs(spec.choices.Keys()) do
            local choice = spec.choices.Get(key)
            container:Add(key, L[choice.name], L[choice.note])
        end
        return container:GetData()
    end, L[spec.tooltip])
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
                layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(L[spec.section]))
            end
        elseif spec.choices then
            addChoices(BlizzardSettings, spec)
        elseif spec.range then
            addSlider(BlizzardSettings, spec)
        else
            local setting = register(BlizzardSettings, spec, BlizzardSettings.VarType.Boolean)
            BlizzardSettings.CreateCheckbox(category, setting, L[spec.tooltip])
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
