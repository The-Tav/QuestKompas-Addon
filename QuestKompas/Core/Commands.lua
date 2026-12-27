-- Slash commands: /qk and /questkompas.

local _, ns = ...
local Commands = ns.NewModule("Commands")

local L, Util = ns.L, ns.Util

--- The waypoint itself follows the setting through the Settings.OnChange wiring in Events.
function Commands.ToggleArrow()
    local enabled = not ns.Settings.Get("autoArrow")
    ns.Settings.Set("autoArrow", enabled)
    Util.Print(enabled and L.CMD_ARROW_ON or L.CMD_ARROW_OFF)
end

local function toggleLock()
    local locked = not ns.Settings.Get("locked")
    ns.Settings.Set("locked", locked)
    Util.Print(locked and L.CMD_LOCKED or L.CMD_UNLOCKED)
end

local function printStatus()
    local state = ns.PlayerState.state
    local summary = ns.Planner.Summary()
    local player = ns.Zones.GetPlayerPosition()
    Util.Print(L.STATUS_LINE_PLAYER:format(
        ns.version, state.level, Util.Count(state.completed), Util.Count(state.active)))
    Util.Print(L.STATUS_LINE_CANDIDATES:format(
        summary.logActions, summary.pickups, summary.scanning and L.STATUS_SCANNING or "", summary.unknown))
    Util.Print(L.STATUS_LINE_OFFERS:format(summary.gameOffers))
    Util.Print(L.STATUS_LINE_QUESTIE:format(ns.PlayerState.HasQuestie() and L.YES or L.NO))
    local stats = ns.Learning.Stats()
    if stats then
        Util.Print(L.STATUS_LINE_LEARNED:format(
            ns.Route.RUN_SPEED, stats.speedSamples, ns.Route.SECONDS_PER_UNIT, stats.thingSamples,
            ns.Effort.KILLS_PER_ITEM, stats.dropSamples))
        Util.Print(L.STATUS_LINE_FARMING:format(ns.Farming.SECONDS_PER_KILL, stats.paceSamples or 0,
            ns.Farming.MIN_KILLS))
    end
    Util.Print(L.STATUS_LINE_FLIGHTS:format(ns.FlightPoints.Count()))
    if ns.Hearth then
        Util.Print(L.STATUS_LINE_HEARTH:format(ns.Hearth.Describe(GetTime())))
    end
    if player then
        Util.Print(L.STATUS_LINE_POSITION:format(
            ns.Zones.MapName(player.uiMapId), player.uiMapId, player.x, player.y))
        if C_QuestLine and C_QuestLine.GetAvailableQuestLines then
            local lines = C_QuestLine.GetAvailableQuestLines(player.uiMapId)
            Util.Print(L.STATUS_LINE_GAME_OFFERS:format(lines and #lines or 0))
        end
    else
        Util.Print(L.STATUS_NO_POSITION)
    end
end

local function report()
    local player = ns.Zones.GetPlayerPosition()
    local findings = ns.Report.Collect(player and player.uiMapId)
    if #findings == 0 then
        Util.Print(L.REPORT_NONE)
        return
    end
    Util.Print(L.REPORT_HEADER:format(#findings))
    local limit = 15
    for index = 1, math.min(limit, #findings) do
        local finding = findings[index]
        local text = L["REPORT_" .. finding.issue]
        if finding.issue == ns.Report.ISSUE_REJECTED then
            text = text:format(L[finding.detail] or finding.detail)
        elseif finding.issue == ns.Report.ISSUE_NO_OBJECTIVE then
            text = text:format(finding.detail or "?")
        end
        if finding.x then
            text = text .. L.REPORT_AT:format(finding.x, finding.y)
        end
        Util.Print(("%d %s: %s"):format(finding.questId, finding.name or "?", text))
    end
    if #findings > limit then
        Util.Print(L.REPORT_MORE:format(#findings - limit))
    end
    local saved = ns.Settings.Get("report")
    ns.Report.Save(saved, findings, time())
    Util.Print(L.REPORT_SAVED:format(Util.Count(saved)))
end

local function zones()
    local list = ns.Planner.ZoneTotals()
    if #list == 0 then
        Util.Print(L.ZONES_NONE)
        return
    end
    Util.Print(L.ZONES_HEADER)
    for index = 1, math.min(6, #list) do
        local zone = list[index]
        Util.Print(L.ZONES_LINE:format(ns.Zones.MapName(zone.uiMapId), zone.count, Util.FormatNumber(zone.xp)))
    end
end

local function toggleRoute()
    local enabled = not ns.Settings.Get("routeMode")
    ns.Settings.Set("routeMode", enabled)
    Util.Print(enabled and L.CMD_ROUTE_ON or L.CMD_ROUTE_OFF)
end

local function toggleMapRoute()
    local enabled = not ns.Settings.Get("mapRoute")
    ns.Settings.Set("mapRoute", enabled)
    Util.Print(enabled and L.CMD_MAP_ON or L.CMD_MAP_OFF)
end

local function toggleDirectionArrow()
    local enabled = not ns.Settings.Get("showArrow")
    ns.Settings.Set("showArrow", enabled)
    Util.Print(enabled and L.CMD_SHOWARROW_ON or L.CMD_SHOWARROW_OFF)
end

local function paths()
    Util.Print(L.CMD_PATHS:format(ns.Paths.CellCount(), ns.Paths.MAX_CELLS,
        ns.Settings.Get("learnPaths") and L.ON or L.OFF))
end

local function dungeons()
    local list = ns.Dungeons.List()
    if #list == 0 then
        Util.Print(L.DUNGEONS_NONE)
        return
    end
    Util.Print(L.DUNGEONS_HEADER)
    for _, entry in ipairs(list) do
        local line = L.DUNGEONS_LINE:format(entry.dungeon.name, #entry.held, #entry.pickups,
            Util.FormatNumber(entry.xp))
        if entry.worth > 0 then
            line = line .. L.DUNGEONS_LINE_WORTH:format(math.floor(entry.worth * 100 + 0.5))
        end
        Util.Print(line)
    end
end

local function group()
    local info = ns.Group.Info(ns.Zones.GetPlayerPosition())
    if not ns.Settings.Get("groupRoute") then
        Util.Print(L.CMD_GROUP_OFF)
    elseif not info then
        Util.Print(L.CMD_GROUP_ALONE)
    elseif info.partners == 0 then
        Util.Print(L.CMD_GROUP_NOBODY:format(info.names))
    else
        Util.Print(L.CMD_GROUP_SHARED:format(info.names, info.host == "" and L.YOU or info.host, info.shared))
    end
end

local function diary()
    ns.DiaryFrame.Toggle()
end

local function cleanup()
    ns.CleanupFrame.Toggle()
end

local function reset()
    ns.Settings.ResetHiddenAndSkipped()
    ns.Cleanup.Forget()
    ns.Planner.MarkAllDirty()
    ns.Planner.Tick()
    Util.Print(L.CMD_RESET)
end

local function why(argument)
    local questId = tonumber(argument)
    if not questId then
        Util.Print(L.CMD_WHY_USAGE)
        return
    end
    Util.Print(ns.Planner.Explain(questId))
end

--- What can be done by itself, in the order the menu and "/qk auto" show it.
Commands.AUTOMATIC = {
    { name = "accept", key = "autoAccept", label = L.OPT_AUTOACCEPT },
    { name = "turnin", key = "autoTurnIn", label = L.OPT_AUTOTURNIN },
    { name = "sell", key = "autoSell", label = L.OPT_AUTOSELL },
    { name = "repair", key = "autoRepair", label = L.OPT_AUTOREPAIR },
}

--- "/qk auto" lists what is on, "/qk auto repair" switches one of them.
local function automatic(argument)
    for _, spec in ipairs(Commands.AUTOMATIC) do
        if spec.name == argument:lower() then
            local enabled = not ns.Settings.Get(spec.key)
            ns.Settings.Set(spec.key, enabled)
            Util.Print(L.CMD_AUTO_SET:format(spec.label, enabled and L.ON or L.OFF))
            return
        end
    end
    Util.Print(L.CMD_AUTO_LIST)
    for _, spec in ipairs(Commands.AUTOMATIC) do
        Util.Print(("  %s: %s, %s"):format(spec.name, spec.label, ns.Settings.Get(spec.key) and L.ON or L.OFF))
    end
end

local function openOptions()
    ns.Options.Open()
end

local function toggleCompact()
    ns.Settings.Set("compact", not ns.Settings.Get("compact"))
end

--- "/qk theme" lists the themes, "/qk theme parchment" changes to one.
local function theme(argument)
    local Theme = ns.Theme
    local key = argument ~= "" and Theme.Find(argument)
    if key then
        ns.Settings.Set("theme", key)
        Util.Print(L.CMD_THEME_SET:format(Theme.Get(key).name))
        return
    end
    Util.Print(L.CMD_THEME_LIST)
    for _, name in ipairs(Theme.Keys()) do
        local entry = Theme.Get(name)
        Util.Print(("  %s%s: %s"):format(entry.name, name == Theme.Current() and L.CMD_THEME_NOW or "", entry.note))
    end
end

local function toggleDebug()
    local enabled = not ns.Settings.Get("debug")
    ns.Settings.Set("debug", enabled)
    Util.Print(enabled and L.CMD_DEBUG_ON or L.CMD_DEBUG_OFF)
end

--- Two lines in the chat at login: which version this is, and the commands worth knowing.
function Commands.Greet()
    local gold = function(text) return ns.Theme.Bright("gold", text) end
    print(gold(L.LOGIN_NAME) .. " " .. (ns.version:find("^%d") and "v" or "") .. ns.version)
    print((L.LOGIN_COMMANDS:gsub("/qk ?%l*", gold)))
end

-- English names; the Danish ones from earlier versions still work.
local handlers = {
    [""] = function() ns.MainFrame.Toggle() end,
    arrow = toggleDirectionArrow, retning = toggleDirectionArrow,
    waypoint = Commands.ToggleArrow, pil = Commands.ToggleArrow,
    route = toggleRoute, rute = toggleRoute,
    map = toggleMapRoute, kort = toggleMapRoute,
    stats = diary, diary = diary, dagbog = diary,
    cleanup = cleanup, clean = cleanup, tidy = cleanup, ryd = cleanup, oprydning = cleanup,
    dungeons = dungeons, dungeon = dungeons,
    group = group, gruppe = group,
    compact = toggleCompact, kompakt = toggleCompact,
    lock = toggleLock, ["lås"] = toggleLock, laas = toggleLock,
    auto = automatic, automatic = automatic, automatisk = automatic,
    options = openOptions, indstillinger = openOptions,
    theme = theme, themes = theme, tema = theme,
    reset = reset, nulstil = reset,
    why = why, hvorfor = why,
    zones = zones, zoner = zones,
    paths = paths, stier = paths,
    report = report, rapport = report,
    status = printStatus,
    debug = toggleDebug,
}

local function printHelp()
    for _, line in ipairs(L.CMD_HELP) do
        Util.Print(line)
    end
end

function Commands.Handle(input)
    if ns.disabled then
        Util.Print(ns.disabledReason or L.STARTUP_FAILED)
        return
    end
    if ns.startupError then
        Util.Print(L.STARTUP_FAILED .. " " .. tostring(ns.startupError))
    end
    local command, argument = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    command = (command or ""):lower()
    local handler = handlers[command]
    if handler then
        handler(argument)
    else
        printHelp()
    end
end

-- Registered as the file loads, not at ADDON_LOADED, so /qk answers even when start-up
-- fails: then it says what went wrong instead of the client's "unknown command".
SLASH_QUESTKOMPAS1 = "/qk"
SLASH_QUESTKOMPAS2 = "/questkompas"
SlashCmdList.QUESTKOMPAS = Commands.Handle

-- Addon compartment (the addon button by the minimap). The TOC names these globals.
function QuestKompas_OnAddonCompartmentClick(_, mouseButton)
    if ns.disabled then
        return
    end
    if mouseButton == "RightButton" then
        ns.Options.Open()
    else
        ns.MainFrame.Toggle()
    end
end

function QuestKompas_OnAddonCompartmentEnter(_, button)
    GameTooltip:SetOwner(button, "ANCHOR_LEFT")
    GameTooltip:SetText(L.TITLE, 1, 1, 1)
    GameTooltip:AddLine(L.COMPARTMENT_LEFT, 0.8, 0.8, 0.8)
    GameTooltip:AddLine(L.COMPARTMENT_RIGHT, 0.8, 0.8, 0.8)
    GameTooltip:Show()
end

function QuestKompas_OnAddonCompartmentLeave()
    GameTooltip:Hide()
end
