-- The QuestKompas window, built like the game's own quest log: a field with lines of text in a
-- frame, and buttons under it.
--
--   header   name, collapse and close buttons; drag to move, right-click for the menu.
--   field    in a town: what to do there before leaving (UI/Notices.lua)
--            the next step: quest name in the colour of its level, and what to do in a sentence
--            the stops after it, with the same numbers as on the maps
--            a dungeon that pays, what the party shares, a full quest log, the next zone
--   bar      the player's XP with what the route adds, and when the next level comes; a click opens
--            the leveling stats.
--   buttons  Skip, Hide, Map; a right-click on the step has the same and more.
--
-- Compact mode is the header and the step alone. Sizes, fonts and art come from the theme
-- (UI/Theme.lua), the words from UI/Steps.lua. Layout is recomputed on every render from the real
-- text heights, so long quest names wrap instead of overflowing.

local _, ns = ...
local MainFrame = ns.NewModule("MainFrame")

local L, Util, Theme, Steps = ns.L, ns.Util, ns.Theme, ns.Steps
local metrics = Theme.metrics

local MAX_ROWS = 8
local MAX_OTHERS = 2 -- lines about other quests in the area; the route under the step has the rest
local COMBAT_ALPHA = 0.35
local FLASH_REACH = 5 -- how far the light behind a finished step goes beyond its words

local frame
local lastView
local lastTop            -- { action, point, level } of the step shown
local levelUpAt          -- index of the stop that takes the player to the next level
local inCombat = false

-- Helpers -------------------------------------------------------------------------------

local function companionText(companions)
    if not companions or companions.total == 0 then
        return nil
    end
    local parts = {}
    if companions.turnin > 0 then
        parts[#parts + 1] = L.ALSO_TURNIN:format(companions.turnin)
    end
    if companions.pickup > 0 then
        parts[#parts + 1] = L.ALSO_PICKUP:format(companions.pickup)
    end
    return L.ALSO_HERE:format(table.concat(parts, L.COMMA))
end

--- What can be done for other quests while the player is in the area of the step.
local function othersText(others)
    local lines = {}
    for index = 1, math.min(#(others or {}), MAX_OTHERS) do
        lines[index] = L.ALSO_HERE:format(Steps.InOneLine(others[index].action))
    end
    return table.concat(lines, "\n")
end

local function playerMapId()
    local player = ns.Zones.GetPlayerPosition()
    return player and player.uiMapId
end

local function savePosition(self)
    local point, _, relativePoint, x, y = self:GetPoint(1)
    ns.Settings.Set("framePoint", { point, relativePoint, x, y })
end

local function restorePosition(self)
    local saved = ns.Settings.Get("framePoint")
    self:ClearAllPoints()
    if type(saved) == "table" and saved[1] then
        self:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
    else
        self:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -260, -220)
    end
end

local function openMap()
    local top = lastView and lastView.ranked[1]
    if not top then
        return
    end
    if InCombatLockdown() then
        Util.Print(L.MAP_IN_COMBAT)
        return
    end
    OpenWorldMap(top.point.uiMapId)
end

-- Context menu ----------------------------------------------------------------------------

local function toggleSetting(key)
    return function()
        ns.Settings.Set(key, not ns.Settings.Get(key))
    end
end

local function isSetting(key)
    return function()
        return ns.Settings.Get(key) == true
    end
end

--- A list in the menu to choose one of.
---@param choices table module with Keys() and Get(key), which gives the name of its text
local function addChoices(menu, name, setting, choices)
    local list = menu:CreateButton(name)
    for _, key in ipairs(choices.Keys()) do
        list:CreateRadio(L[choices.Get(key).name], function() return ns.Settings.Get(setting) == key end,
            function() ns.Settings.Set(setting, key) end)
    end
    return list
end

--- How long to stay in a zone, and which one it is about: the player may have come to another in the meantime.
local function addStyle(menu)
    local list = addChoices(menu, L.MENU_STYLE, "playStyle", ns.Style)
    local here = ns.Style.OfferHere(playerMapId())
    if here then
        list:CreateDivider()
        list:CreateButton(L.STYLE_HERE:format(ns.Zones.MapName(here)), ns.Style.FinishHere)
    end
end

--- What QuestKompas does by itself at quest givers and merchants.
local function addAutomatic(menu)
    local automatic = menu:CreateButton(L.MENU_AUTOMATIC)
    for _, spec in ipairs(ns.Commands.AUTOMATIC) do
        automatic:CreateCheckbox(L[spec.label], isSetting(spec.key), toggleSetting(spec.key))
    end
end

local function addStep(menu)
    if not (lastView and lastView.ranked[1]) then
        return
    end
    menu:CreateButton(L.BUTTON_SKIP, function() ns.Planner.SkipTop() end)
    menu:CreateButton(L.BUTTON_HIDE, function() ns.Planner.HideTopQuest() end)
    menu:CreateButton(L.BUTTON_MAP, openMap)
    if ns.Planner.GetPinnedKey() then
        menu:CreateButton(L.MENU_UNPIN, function() ns.Planner.Unpin() end)
    end
    menu:CreateDivider()
end

--- The menu for the window and the arrow. What can be done with the step comes first.
function MainFrame.OpenMenu(owner)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        return
    end
    MenuUtil.CreateContextMenu(owner or frame, function(_, root)
        root:CreateTitle(L.TITLE)
        addStep(root)
        root:CreateCheckbox(L.MENU_ROUTE, isSetting("routeMode"), toggleSetting("routeMode"))
        addStyle(root)
        root:CreateCheckbox(L.OPT_MAPROUTE, isSetting("mapRoute"), toggleSetting("mapRoute"))
        root:CreateCheckbox(L.OPT_MINIMAPROUTE, isSetting("minimapRoute"), toggleSetting("minimapRoute"))
        root:CreateCheckbox(L.MENU_SHOWARROW, isSetting("showArrow"), toggleSetting("showArrow"))
        root:CreateCheckbox(L.MENU_ARROW, isSetting("autoArrow"), function() ns.Commands.ToggleArrow() end)
        root:CreateCheckbox(L.MENU_COMPACT, isSetting("compact"), toggleSetting("compact"))
        root:CreateCheckbox(L.MENU_LOCK, isSetting("locked"), toggleSetting("locked"))
        root:CreateDivider()
        addAutomatic(root)
        addChoices(root, L.MENU_THEME, "theme", Theme)
        root:CreateButton(L.MENU_DIARY, function() ns.DiaryFrame.Toggle() end)
        root:CreateButton(L.MENU_CLEANUP, function() ns.CleanupFrame.Open() end)
        root:CreateButton(L.MENU_RESET, function() ns.Commands.Handle("reset") end)
        root:CreateButton(L.MENU_OPTIONS, function() ns.Options.Open() end)
        root:CreateButton(L.MENU_CLOSE, function() MainFrame.SetShown(false) end)
    end)
end

-- Construction ----------------------------------------------------------------------------

local function createHeader()
    local header = Theme.Header(frame, L.TITLE, L.MENU_CLOSE, L.TOOLTIP_CLOSE, function()
        MainFrame.SetShown(false)
    end)
    header:SetScript("OnDragStart", function()
        if not ns.Settings.Get("locked") then
            frame:StartMoving()
        end
    end)
    header:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        savePosition(frame)
    end)
    header:SetScript("OnMouseUp", function(self, mouseButton)
        if mouseButton == "RightButton" then
            MainFrame.OpenMenu(self)
        end
    end)
    header:SetScript("OnEnter", function(self) Theme.ShowTooltip(self, L.TITLE, L.TOOLTIP_HEADER) end)
    header:SetScript("OnLeave", GameTooltip_Hide)

    header.collapse = Theme.HeaderButton(header, "collapse", L.MENU_COMPACT, L.TOOLTIP_COLLAPSE,
        toggleSetting("compact"))
    Theme.Dress(function()
        local look = Theme.Part("header")
        header.collapse:ClearAllPoints()
        header.collapse:SetPoint("CENTER", header, "TOPRIGHT", look.collapseX, look.closeY)
    end)
    return header
end

--- The next step: icon, name and distance on the first line, and what to do under it.
local function createStep()
    local step = CreateFrame("Button", nil, frame.content, "BackdropTemplate")
    step:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    step.surface = Theme.Surface(step, "row")
    step.flash = Theme.Art(step, "ARTWORK", function() return Theme.Part("flash") end, "done")
    step.flashAnimation = Theme.FlashAnimation(step.flash, 0.75, 0.9)

    step.icon = Theme.Icon(step, "ARTWORK", "addon", 24)
    step.distance = Theme.Text(step, "small", "textSecondary", "RIGHT")
    step.title = Theme.Text(step, "title", "title")
    step.sentence = Theme.Text(step, "body", "text")
    step.notes = Theme.Text(step, "small", "textMuted")
    for _, text in ipairs({ step.title, step.sentence, step.notes }) do
        text:SetWordWrap(true)
        -- Widths must be set before the first text arrives, or the first height read is unwrapped.
        text:SetWidth(Theme.InnerWidth() - 60)
    end
    Theme.Dress(function()
        step:SetWidth(Theme.InnerWidth())
        step.icon:SetSize(metrics.stepIcon, metrics.stepIcon)
        local reach = math.min(FLASH_REACH, metrics.gap, metrics.insetTop) -- the room there is
        step.flash:ClearAllPoints()
        step.flash:SetPoint("TOPLEFT", -reach, reach)
        step.flash:SetPoint("BOTTOMRIGHT", reach, -reach)
    end)

    step:SetScript("OnEnter", function(self)
        local top = lastView and lastView.ranked[1]
        if top then
            Steps.ShowTooltip(self, top, lastView.pinnedKey and L.TOOLTIP_UNPIN or L.TOOLTIP_STEP, playerMapId())
        end
    end)
    step:SetScript("OnLeave", GameTooltip_Hide)
    step:SetScript("OnClick", function(self, mouseButton)
        if mouseButton == "RightButton" then
            GameTooltip_Hide()
            MainFrame.OpenMenu(self)
        elseif ns.Planner.GetPinnedKey() then
            ns.Planner.Unpin()
        end
    end)
    return step
end

local function createButtons()
    local buttons = {
        skip = Theme.Button(frame, L.BUTTON_SKIP, L.TOOLTIP_SKIP, function() ns.Planner.SkipTop() end),
        hide = Theme.Button(frame, L.BUTTON_HIDE, L.TOOLTIP_HIDE, function() ns.Planner.HideTopQuest() end),
        map = Theme.Button(frame, L.BUTTON_MAP, L.TOOLTIP_MAP, openMap),
    }
    buttons.order = { buttons.skip, buttons.hide, buttons.map }
    Theme.Dress(function()
        local count = #buttons.order
        local width = metrics.width - 2 * metrics.padding
        for _, button in ipairs(buttons.order) do
            button:SetWidth((width - metrics.buttonGap * (count - 1)) / count)
        end
    end)
    return buttons
end

local function createRow(index)
    local row = CreateFrame("Button", nil, frame.content, "BackdropTemplate")
    row:RegisterForClicks("LeftButtonUp")
    row.index = index
    row.surface = Theme.Surface(row, "row")

    row.number = Theme.Number(row, 16, "row")
    row.icon = Theme.Icon(row, "ARTWORK", "objective", 14)
    row.distance = Theme.Text(row, "small", "textMuted", "RIGHT")
    row.distance:SetPoint("RIGHT")
    row.level = Theme.Text(row, "small", "text", "RIGHT")
    row.title = Theme.Text(row, "row", "title")
    row.title:SetWordWrap(false)

    Theme.Dress(function()
        row:SetSize(Theme.InnerWidth(), metrics.rowHeight)
        row.icon:SetSize(metrics.rowIcon, metrics.rowIcon)
        row.number:ClearAllPoints()
        row.number:SetPoint("LEFT")
    end)

    row:SetScript("OnEnter", function(self)
        self.surface:SetState("hover")
        if self.entry then
            ns.MapRoute.Highlight(self.entry.action.key)
            Steps.ShowTooltip(self, self.entry, L.TOOLTIP_ROW, playerMapId())
        end
    end)
    row:SetScript("OnLeave", function(self)
        self.surface:SetState("normal")
        ns.MapRoute.Highlight(nil)
        GameTooltip_Hide()
    end)
    row:SetScript("OnClick", function(self)
        if self.entry then
            ns.MapRoute.Highlight(nil)
            ns.Planner.Pin(self.entry.action.key)
        end
    end)
    return row
end

--- The XP bar, with "Level 10, 85%" at the left and "Level 11 in 11 min" at the right.
local function createXp()
    local xp = CreateFrame("Button", nil, frame)
    xp:RegisterForClicks("LeftButtonUp")
    xp.bar = Theme.Bar(xp, "xp", "xpBar")
    xp.bar:SetPoint("TOPLEFT")
    local top = CreateFrame("Frame", nil, xp) -- the words lie over the bar
    top:SetAllPoints()
    xp.level = Theme.Text(top, "bar", "barText")
    xp.next = Theme.Text(top, "bar", "barText", "RIGHT")
    Theme.Dress(function()
        local width, height = metrics.width - 2 * metrics.padding - 2 * metrics.barInset, metrics.barHeight
        xp:SetSize(width, height)
        xp.bar:SetBarSize(width, height)
        xp.level:SetPoint("LEFT", 5, metrics.barTextY)
        xp.next:SetPoint("RIGHT", -5, metrics.barTextY)
    end)
    xp:SetScript("OnEnter", function(self)
        local pace = ns.Diary.Pace()
        Theme.ShowTooltip(self, pace and L.DIARY_RATE:format(Util.FormatNumber(pace)) or L.DIARY_TITLE, L.TOOLTIP_PACE)
    end)
    xp:SetScript("OnLeave", GameTooltip_Hide)
    xp:SetScript("OnClick", function() ns.DiaryFrame.Toggle() end)
    return xp
end

function MainFrame.Create()
    if frame then
        return frame
    end
    frame = CreateFrame("Frame", "QuestKompasFrame", UIParent, "BackdropTemplate")
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame.surface = Theme.Surface(frame, "window")
    frame.content = CreateFrame("Frame", nil, frame, "BackdropTemplate")
    frame.content.surface = Theme.Surface(frame.content, "content")
    Theme.Dress(function()
        frame:SetSize(metrics.width, 120)
        frame.content:SetWidth(metrics.width - 2 * metrics.padding)
        frame.content:ClearAllPoints()
        frame.content:SetPoint("TOPLEFT", metrics.padding, -metrics.headerHeight)
    end)

    frame.header = createHeader()
    frame.town = ns.Notices.Group(frame.content, L.TOWN_LABEL, function()
        ns.Town.Dismiss()
        ns.Planner.Tick()
    end)
    frame.town.divider = Theme.Divider(frame.content)
    frame.step = createStep()

    frame.divider = Theme.Divider(frame.content)
    frame.label = Theme.Label(frame.content)
    Theme.Dress(function() frame.label:SetWidth(Theme.InnerWidth()) end)
    frame.rows = {}
    frame.visibleRows = 0
    for index = 1, MAX_ROWS do
        frame.rows[index] = createRow(index)
    end

    frame.notices = ns.Notices.Group(frame.content)
    frame.notices.divider = Theme.Divider(frame.content)
    frame.footer = Theme.Text(frame.content, "small", "textMuted")
    frame.footer:SetWordWrap(true)
    Theme.Dress(function() frame.footer:SetWidth(Theme.InnerWidth()) end)

    frame.xp = createXp()
    frame.buttons = createButtons()

    restorePosition(frame)
    MainFrame.ApplySettings()
    return frame
end

-- Layout ----------------------------------------------------------------------------------

local function textHeight(fontString)
    local text = fontString:GetText()
    if not text or text == "" then
        return 0
    end
    return fontString:GetStringHeight()
end

---@return number height
local function layoutStep(compact)
    local step = frame.step
    local left = metrics.stepIcon + metrics.stepGap
    local right = math.max(step.distance:GetStringWidth(), 1) + 8
    step.icon:ClearAllPoints()
    step.icon:SetPoint("TOPLEFT")
    step.title:ClearAllPoints()
    step.title:SetPoint("TOPLEFT", left, -metrics.stepTop)
    step.title:SetWidth(Theme.InnerWidth() - left - right)
    step.title:SetWordWrap(not compact)
    step.distance:ClearAllPoints()
    step.distance:SetPoint("TOPRIGHT", 0, -metrics.stepTop - 1)
    local y = metrics.stepTop + textHeight(step.title)
    for _, text in ipairs({ step.sentence, step.notes }) do
        local height = not compact and textHeight(text) or 0
        text:SetShown(height > 0)
        if height > 0 then
            text:ClearAllPoints()
            text:SetPoint("TOPLEFT", left, -y - metrics.lineGap)
            text:SetWidth(Theme.InnerWidth() - left)
            y = y + metrics.lineGap + textHeight(text)
        end
    end
    step:SetHeight(math.max(y, metrics.stepIcon))
    return step:GetHeight()
end

local function layout()
    local compact = ns.Settings.Get("compact")
    local gap = metrics.gap
    local y = metrics.insetTop
    --- Puts a region under the one before when it has something to show.
    local function add(region, height, space)
        region:SetShown(height > 0)
        if height > 0 then
            y = y + (space or 0)
            region:ClearAllPoints()
            region:SetPoint("TOPLEFT", frame.content, "TOPLEFT", metrics.inset, -y)
            y = y + height
        end
    end
    --- A line across the field, with the same room over and under it.
    local function divide(divider, shown)
        divider:SetShown(shown)
        if shown then
            divider:ClearAllPoints()
            divider:SetPoint("LEFT", frame.content, "TOPLEFT", metrics.inset - divider.reach, -(y + gap))
            y = y + 2 * gap
        end
    end

    local showTown = not compact and frame.town.count > 0
    add(frame.town, showTown and frame.town:GetHeight() or 0)
    divide(frame.town.divider, showTown)
    add(frame.step, layoutStep(compact))

    local rows = compact and 0 or frame.visibleRows
    divide(frame.divider, rows > 0)
    add(frame.label, rows > 0 and metrics.labelHeight or 0)
    for index = 1, MAX_ROWS do
        add(frame.rows[index], index <= rows and metrics.rowHeight or 0, index == 1 and metrics.labelGap or 0)
    end

    local notices = not compact and frame.notices.count > 0
    local footer = compact and 0 or textHeight(frame.footer)
    divide(frame.notices.divider, notices or footer > 0)
    add(frame.notices, notices and frame.notices:GetHeight() or 0)
    add(frame.footer, footer, notices and metrics.lineGap or 0)
    frame.content:SetHeight(y + metrics.insetTop)

    -- Under the field.
    y = metrics.headerHeight + frame.content:GetHeight()
    frame.xp:SetShown(not compact)
    if not compact then
        y = y + metrics.barSpace
        frame.xp:ClearAllPoints()
        frame.xp:SetPoint("TOPLEFT", metrics.padding + metrics.barInset, -y)
        y = y + metrics.barHeight
    end
    local buttons = not compact and metrics.buttonHeight > 0
    if buttons then
        y = y + metrics.buttonSpace
    end
    local x = metrics.padding
    for _, button in ipairs(frame.buttons.order) do
        button:SetShown(buttons)
        button:ClearAllPoints()
        button:SetPoint("TOPLEFT", x, -y)
        x = x + button:GetWidth() + metrics.buttonGap
    end
    frame:SetHeight(y + (buttons and metrics.buttonHeight or 0) + metrics.bottom)
end

-- Rendering -------------------------------------------------------------------------------

local function renderXp()
    local state, xp = ns.PlayerState.state, frame.xp
    local progress = ns.PlayerState.LevelProgress()
    local max = state.level >= state.maxLevel
    xp.level:SetText(max and L.LEVEL_MAX:format(state.level)
        or L.LEVEL_PROGRESS:format(state.level, math.floor(progress * 100)))
    xp.bar:SetShare(max and 1 or progress)
    local route = lastView and lastView.route
    xp.bar:SetNext(max and 0 or progress + ns.PlayerState.LevelShare(route and route.xp or 0))
    local left = not max and ns.Settings.Get("showPace") == true and ns.Diary.TimeToLevel()
    xp.next:SetText(left and L.PACE_NEXT:format(state.level + 1, ns.Diary.Duration(left)) or "")
    frame.header.collapse:SetGlyph(ns.Settings.Get("compact") and "expand" or "collapse")
end

--- Whether the step that was shown is done, or only replaced by a better one.
local function wasDone()
    local state, action = ns.PlayerState.state, lastTop.action
    if action.kind == "farm" then
        return state.level > lastTop.level
    elseif action.key:find("^town:") then
        return ns.Town.IsDone(action.kind)
    elseif action.kind == "flightpath" then
        return ns.FlightPoints.Has(tonumber(action.key:match("%d+$"))) == true
    elseif state.completed[action.questId] then
        return true
    elseif action.kind == "pickup" then
        return state.activeSet[action.questId] == true
    end
    local quest = action.kind == "objective" and state.active[action.questId]
    if not quest then
        return false
    end
    local done = true
    for _, part in ipairs(action.parts or { action }) do
        local objective = quest.objectives[ns.Together.IndexOf(part)]
        done = done and objective ~= nil and objective.finished == true
    end
    return quest.ready == true or done
end

--- A short green flash when a step was done.
local function celebrate(top)
    if lastTop and lastTop.action.key ~= (top and top.action.key) and frame:IsShown() and wasDone() then
        frame.step.flashAnimation:Restart()
    end
    lastTop = top and { action = top.action, point = top.point, level = ns.PlayerState.state.level } or nil
end

local function renderStep(view)
    local step = frame.step
    local top = view.ranked[1]
    celebrate(top)
    if not top then
        Theme.SetIcon(step.icon, "addon")
        step.distance:SetText("")
        step.title:SetText(Theme.Say("text", view.status or L.STATUS_NOTHING))
        step.sentence:SetText("")
        step.notes:SetText("")
        return
    end
    local action = top.action
    Theme.SetIcon(step.icon, action.kind)
    step.distance:SetText(Steps.Distance(top, not top.flight and ns.Zones.GetPlayerPosition() or nil))
    step.title:SetText(Steps.ColoredTitle(action))
    step.sentence:SetText(Steps.Sentence(top, playerMapId()))
    local notes = {}
    local function note(text)
        if text and text ~= "" then
            notes[#notes + 1] = text
        end
    end
    note(top.flight and Steps.Travel(top.flight))
    note(Steps.Notes(top, Theme.Say))
    note(ns.Tips.For(action))
    note(companionText(view.companions))
    note(othersText(view.others))
    note(levelUpAt == 1 and action.kind == "turnin" and L.LEVEL_UP_HERE:format(ns.PlayerState.state.level + 1))
    note(view.pinnedKey == action.key and L.PINNED)
    step.notes:SetText(table.concat(notes, "\n"))
end

--- Which stop takes the player to the next level: a turn-in, or farming until then. Kills on the
--- way come on top, so it can happen sooner.
---@return number? index in the ranked list
function MainFrame.LevelUpAt(view)
    local state = ns.PlayerState.state
    if not view.route or state.level >= state.maxLevel or state.xpMax <= 0 then
        return nil
    end
    local xp = state.xp
    for index, entry in ipairs(view.ranked) do
        local action = entry.action
        if action.kind == "farm" and action.toLevel then
            return index
        elseif action.kind == "turnin" or action.kind == "farm" then
            xp = xp + (action.xp or 0)
            if xp >= state.xpMax then
                return index
            end
        end
    end
    return nil
end

--- What stands at the right of a row: how to get there from the stop before.
local function legText(entry, onRoute)
    if not onRoute then
        return Steps.Distance(entry)
    end
    if entry.flight then
        return Steps.Ride(entry.flight)
    end
    local yards = math.floor((entry.leg or 0) + 0.5)
    return yards > 0 and L.YARDS:format(Util.FormatNumber(yards)) or "" -- the same place as the stop before
end

--- Right to left: the way there, a new level, and what is left goes to the name.
local function layoutRow(row, number, newLevel)
    row.number:SetShown(number ~= nil)
    if number then
        row.number:Set(number, metrics.numberSize)
    end
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", number and metrics.numberSize + metrics.rowGap or 0, 0)
    local edge = row.distance
    row.level:SetShown(newLevel ~= nil)
    if newLevel then
        row.level:SetText(L.LEVEL_MAX:format(newLevel))
        row.level:ClearAllPoints()
        row.level:SetPoint("RIGHT", row.distance, "LEFT", (row.distance:GetText() or "") ~= "" and -8 or 0, 0)
        edge = row.level
    end
    row.title:ClearAllPoints()
    row.title:SetPoint("LEFT", row.icon, "RIGHT", metrics.rowGap, 0)
    row.title:SetPoint("RIGHT", edge, "LEFT", -6, 0)
end

local function renderRows(view)
    local wanted = math.min(ns.Settings.Get("alternatives") or 3, MAX_ROWS)
    local count = 0
    for index = 2, #view.ranked do
        if count >= wanted then
            break
        end
        count = count + 1
        local entry = view.ranked[index]
        local action = entry.action
        local row = frame.rows[count]
        local onRoute = view.route ~= nil and entry.order ~= nil
        row.entry = entry
        Theme.SetIcon(row.icon, action.kind)
        row.title:SetText(Steps.ColoredTitle(action))
        row.distance:SetText(action.needLevel and L.NEEDS_LEVEL:format(action.needLevel) or legText(entry, onRoute))
        layoutRow(row, onRoute and entry.order or nil,
            onRoute and levelUpAt == index and ns.PlayerState.state.level + 1 or nil)
    end
    for index = count + 1, MAX_ROWS do
        frame.rows[index].entry = nil
    end
    frame.visibleRows = count
    local route = view.route
    frame.label.text:SetText(route and L.LIST_ROUTE or L.LIST_NEXT)
    frame.label.info:SetText(route and L.LIST_ROUTE_INFO:format(#route.stops,
        math.max(1, math.floor(route.seconds / 60 + 0.5))) or "")
end

local function renderFooter(view)
    local lines = {}
    if view.logFull then
        local state = ns.PlayerState.state
        lines[#lines + 1] = Theme.Say("warn", L.STATUS_LOG_FULL:format(state.numQuests, state.maxQuests))
            .. (ns.Cleanup.FindsAny() and " " .. L.STATUS_LOG_CLEANUP or "")
    end
    if view.finishing then
        lines[#lines + 1] = L.STYLE_LEFT:format(view.finishing.name, view.finishing.count)
    end
    if view.nextZone then
        local zone = view.nextZone
        local text = zone.planned and L.NEXT_ZONE_PLANNED or L.NEXT_ZONE
        lines[#lines + 1] = text:format(ns.Zones.MapName(zone.uiMapId), zone.count, Util.FormatNumber(zone.xp))
        if view.nextZoneTravel then
            lines[#lines + 1] = Steps.Travel(view.nextZoneTravel)
        end
    end
    if view.hearthAdvice then
        local advice = view.hearthAdvice
        lines[#lines + 1] = L.HEARTH_ADVICE:format(advice.npcName or "?", advice.zone or "?")
    end
    if view.unknown and view.unknown > 0 then
        lines[#lines + 1] = L.STATUS_UNKNOWN_LOCATIONS:format(view.unknown)
    end
    frame.footer:SetText(table.concat(lines, "\n"))
end

local function renderNotices(view)
    frame.town:Fill(ns.Notices.Town(view.town))
    local notices = ns.Notices.Nearby(view.nearby)
    if not ns.WelcomeFrame.IsOpen() then -- else it is said there
        notices[#notices + 1] = ns.Notices.Cleanup(ns.Cleanup.Offer())
    end
    notices[#notices + 1] = ns.Notices.Dungeon(view.dungeon)
    notices[#notices + 1] = ns.Notices.Party(view.group)
    frame.notices:Fill(notices)
end

---@param view table from ns.Planner (see Planner.OnUpdate)
function MainFrame.Render(view)
    lastView = view
    if not frame then
        return
    end
    for _, button in ipairs(frame.buttons.order) do
        button:SetEnabled(view.ranked[1] ~= nil)
    end
    levelUpAt = MainFrame.LevelUpAt(view)

    renderStep(view)
    renderRows(view)
    renderNotices(view)
    renderFooter(view)
    renderXp()
    layout()
end

--- Re-renders with the last view, e.g. after a setting changed.
function MainFrame.Refresh()
    if frame and lastView then
        MainFrame.Render(lastView)
    elseif frame then
        renderXp()
    end
end

-- Visibility and settings -------------------------------------------------------------------

function MainFrame.UpdateVisibility()
    if not frame then
        return
    end
    local wanted = ns.Settings.Get("shown") == true
    if wanted and ns.Settings.Get("hideInInstance") then
        local inInstance, instanceType = IsInInstance()
        if inInstance and instanceType ~= "none" then
            wanted = false
        end
    end
    frame:SetShown(wanted)
    frame:SetAlpha((inCombat and ns.Settings.Get("fadeInCombat")) and COMBAT_ALPHA or 1)
end

function MainFrame.SetCombat(active)
    inCombat = active and true or false
    MainFrame.UpdateVisibility()
end

--- Applies every window setting. Cheap enough to call on any change.
function MainFrame.ApplySettings()
    if not frame then
        return
    end
    local opacity = ns.Settings.Get("opacity") or 0.92
    frame.surface:SetOpacity(opacity)
    frame:SetScale(ns.Settings.Get("scale") or 1)
    MainFrame.UpdateVisibility()
    MainFrame.Refresh()
end

function MainFrame.SetShown(shown)
    ns.Settings.Set("shown", shown and true or false)
end

function MainFrame.Toggle()
    MainFrame.SetShown(not (frame and frame:IsShown()))
end

function MainFrame.Get()
    return frame
end
