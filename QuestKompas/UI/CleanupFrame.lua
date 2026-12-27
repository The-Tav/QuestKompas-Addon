-- The window for cleaning up the quest log (/qk cleanup): a list like the game's quest log with a box
-- to tick before each quest, why it is there, and one button. The quests come from Logic/Cleanup.lua.
-- The button asks with the game's own question box, which names the quests once more.

local _, ns = ...
local CleanupFrame = ns.NewModule("CleanupFrame")

local L, Theme, Cleanup = ns.L, ns.Theme, ns.Cleanup
local metrics = Theme.metrics

local WIDTH = 320        -- of the text; the theme's margins come on top
local LIST_HEIGHT = 400  -- at most; the rest is reached with the mouse wheel
local BUTTON_HEIGHT = 22 -- in a theme whose main window has no buttons
local NAMES = 12         -- quests named in the question box
local WHEEL_LINES = 2

local SECTIONS = { "drop", "later", "unknown" }

local frame
local list               -- from ns.Cleanup.List; nil until it can be said
local ticks = {}         -- [questId] = boolean: what the player chose, over the suggestion
local offset = 0         -- lines scrolled past

local function isTicked(row)
    local tick = ticks[row.questId]
    if tick == nil then
        return row.checked
    end
    return tick
end

--- The ticked quests, also those that are scrolled out of sight.
local function chosen()
    local rows = {}
    for _, section in ipairs(SECTIONS) do
        for _, row in ipairs(list and list[section] or {}) do
            if isTicked(row) then
                rows[#rows + 1] = row
            end
        end
    end
    return rows
end

local function titleOf(row)
    return ns.Steps.Title({ questId = row.questId, title = row.title })
end

-- Asking ------------------------------------------------------------------------------------------------

--- What the question box says: every quest by name, and the quest items that go with them.
---@param rows CleanupRow[]
---@param items string[]
---@return string
function CleanupFrame.Question(rows, items)
    local lines = { #rows == 1 and L.CLEANUP_ASK_ONE or L.CLEANUP_ASK:format(#rows), "" }
    local shown = #rows > NAMES and NAMES - 1 or #rows
    for index = 1, shown do
        lines[#lines + 1] = titleOf(rows[index])
    end
    if shown < #rows then
        lines[#lines + 1] = L.CLEANUP_ASK_MORE:format(#rows - shown)
    end
    if items[1] then
        lines[#lines + 1] = ""
        lines[#lines + 1] = L.CLEANUP_ASK_ITEMS:format(table.concat(items, L.COMMA))
    end
    return table.concat(lines, "\n")
end

local function ask()
    local rows, questIds = chosen(), {}
    for index, row in ipairs(rows) do
        questIds[index] = row.questId
    end
    if not rows[1] or ns.Abandon.IsBusy() then
        return
    end
    StaticPopup_ShowCustomGenericConfirmation({
        text = "%s", -- it is a format, and a quest may have a % in its name
        text_arg1 = CleanupFrame.Question(rows, ns.Abandon.ItemNames(questIds)),
        acceptText = L.CLEANUP_YES, cancelText = L.CLEANUP_NO,
        callback = function()
            Cleanup.Drop(rows, CleanupFrame.Refresh)
            CleanupFrame.Refresh()
        end,
    })
end

-- Building ------------------------------------------------------------------------------------------------

local function showTooltip(line)
    local row = line.row
    GameTooltip:SetOwner(line, "ANCHOR_RIGHT")
    GameTooltip:SetText(titleOf(row), 1, 0.82, 0, 1, true)
    GameTooltip:AddLine(row.reason, 1, 1, 1, true)
    for _, note in ipairs(row.notes) do
        GameTooltip:AddLine(Theme.Bright("warn", note), 1, 1, 1, true)
    end
    local entry = ns.PlayerState.state.active[row.questId]
    for _, objective in ipairs(entry and entry.objectives or {}) do
        GameTooltip:AddLine(objective.text, 0.8, 0.8, 0.8, true)
    end
    GameTooltip:AddLine(Theme.Bright("hint", isTicked(row) and L.CLEANUP_UNTICK or L.CLEANUP_TICK), 1, 1, 1, true)
    GameTooltip:Show()
end

--- A quest: the box, its name, and why it is here.
local function createRow()
    local line = CreateFrame("Button", nil, frame.content, "BackdropTemplate")
    line:RegisterForClicks("LeftButtonUp")
    line.surface = Theme.Surface(line, "row")
    line.box = Theme.CheckBox(line)
    line.title = Theme.Text(line, "row", "text")
    line.title:SetWordWrap(false)
    line.reason = Theme.Text(line, "small", "textMuted")
    line.reason:SetWordWrap(true)

    function line:Paint()
        self.surface:SetState(self.hovered and "hover" or "normal")
        self.box:Set(isTicked(self.row), self.hovered)
    end
    line:SetScript("OnEnter", function(self)
        self.hovered = true
        self:Paint()
        showTooltip(self)
    end)
    line:SetScript("OnLeave", function(self)
        self.hovered = false
        self:Paint()
        GameTooltip_Hide()
    end)
    line:SetScript("OnClick", function(self)
        ticks[self.row.questId] = not isTicked(self.row)
        CleanupFrame.Refresh()
        showTooltip(self)
    end)
    return line
end

local function showKept(owner)
    local kept = list and list.kept or {}
    if not kept[1] then
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(L.CLEANUP_KEPT_TT, 1, 0.82, 0, 1, true)
    for _, row in ipairs(kept) do
        GameTooltip:AddDoubleLine(titleOf(row), row.reason, 1, 1, 1, 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end

local function create()
    frame = Theme.Window("QuestKompasCleanupFrame", L.CLEANUP_TITLE, "cleanupPoint")
    local content = frame.content
    frame.intro = Theme.Text(content, "body", "textSecondary")
    frame.intro:SetWordWrap(true)
    frame.divider = Theme.Divider(content)
    frame.labels, frame.rows = {}, {}
    for _, section in ipairs(SECTIONS) do
        frame.labels[section] = Theme.Label(content, L["CLEANUP_LABEL_" .. section:upper()])
    end
    frame.more = Theme.Text(content, "small", "textMuted")
    frame.keptDivider = Theme.Divider(content)
    frame.kept = CreateFrame("Frame", nil, content)
    frame.kept:EnableMouse(true)
    frame.kept.text = Theme.Text(frame.kept, "small", "textMuted")
    frame.kept.text:SetPoint("LEFT")
    frame.kept:SetScript("OnEnter", showKept)
    frame.kept:SetScript("OnLeave", GameTooltip_Hide)
    frame.abandon = Theme.Button(frame, "", nil, ask)
    frame.close = Theme.Button(frame, L.CLEANUP_CLOSE, nil, function() frame:Hide() end)

    Theme.Dress(function()
        local height = metrics.buttonHeight > 0 and metrics.buttonHeight or BUTTON_HEIGHT
        local gap = math.max(1, metrics.buttonGap)
        local width = WIDTH + 2 * metrics.inset
        frame:SetWidth(width + 2 * metrics.padding)
        frame.buttonSpace = height + math.max(4, metrics.buttonSpace)
        content:SetPoint("BOTTOMRIGHT", -metrics.padding, metrics.bottom + frame.buttonSpace)
        -- In a theme without a frame around the field the buttons keep clear of the edge themselves.
        local edge = metrics.padding > 0 and metrics.padding or metrics.inset
        width = width + 2 * (metrics.padding - edge)
        for index, button in ipairs({ frame.abandon, frame.close }) do
            button:SetSize(index == 1 and (width - gap) * 0.62 or (width - gap) * 0.38, height)
            button:ClearAllPoints()
            button:SetPoint(index == 1 and "BOTTOMLEFT" or "BOTTOMRIGHT", index == 1 and edge or -edge, metrics.bottom)
        end
    end)

    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, offset - delta * WHEEL_LINES)
        CleanupFrame.Refresh()
    end)
    frame:Hide()
end

-- Showing ---------------------------------------------------------------------------------------------------

--- What stands in the list: a heading, then its quests, for each section that has any.
local function linesOf()
    local lines = {}
    for _, section in ipairs(SECTIONS) do
        local rows = list and list[section] or {}
        if rows[1] then
            lines[#lines + 1] = { label = section }
        end
        for _, row in ipairs(rows) do
            lines[#lines + 1] = { row = row }
        end
    end
    return lines
end

--- Fills a row and gives its height, which follows from how much there is to say.
local function fill(line, row)
    line.row = row
    local left = metrics.rowIcon + metrics.rowGap + 3
    line.title:SetText(ns.Steps.ColoredTitle({ questId = row.questId, title = row.title }))
    local reason = { row.reason }
    for _, note in ipairs(row.notes) do
        reason[#reason + 1] = Theme.Say("warn", note)
    end
    line.reason:SetWidth(WIDTH - left)
    line.reason:SetText(table.concat(reason, "\n"))
    line.box:ClearAllPoints()
    line.box:SetPoint("TOPLEFT", 0, -(metrics.rowHeight - metrics.rowIcon) / 2)
    line.title:ClearAllPoints()
    line.title:SetPoint("LEFT", line, "TOPLEFT", left, -metrics.rowHeight / 2)
    line.title:SetPoint("RIGHT", line, "TOPRIGHT", 0, -metrics.rowHeight / 2)
    line.reason:ClearAllPoints()
    line.reason:SetPoint("TOPLEFT", left, -(metrics.rowHeight - 2))
    local height = metrics.rowHeight + math.ceil(line.reason:GetStringHeight()) + 3
    line:SetSize(WIDTH, height)
    line:Paint()
    return height
end

local function introText()
    if ns.Abandon.IsBusy() then
        return L.CLEANUP_WORKING
    elseif not list then
        local party = ns.Group.Info(ns.Zones.GetPlayerPosition())
        if party and party.partners > 0 and party.host ~= "" then
            return L.CLEANUP_PARTY:format(party.host)
        end
        return ns.Settings.Get("routeMode") and L.CLEANUP_WAIT or L.CLEANUP_NO_ROUTE
    elseif not (list.drop[1] or list.later[1] or list.unknown[1]) then
        return L.CLEANUP_NOTHING
    end
    return L.CLEANUP_INTRO
end

--- Puts the lines from `offset` on under each other for as far as there is room. A heading waits until
--- there is room for a quest under it.
---@return number y the end of them
---@return number left how many quests did not fit
local function renderLines(lines, y)
    local top, used, left = y, 0, 0
    local heading, above -- the heading put down last while it has no quest yet, and where it began
    for _, label in pairs(frame.labels) do
        label:Hide()
    end
    for index = offset + 1, #lines do
        local line = lines[index]
        local region, height
        if line.label then
            region, height = frame.labels[line.label], metrics.labelHeight + metrics.labelGap
            region:SetWidth(WIDTH)
            heading, above = region, y
            y = y + (index > offset + 1 and metrics.gap or 0)
        else
            used = used + 1
            frame.rows[used] = frame.rows[used] or createRow()
            region = frame.rows[used]
            height = fill(region, line.row)
        end
        if y + height - top > LIST_HEIGHT then
            used = line.label and used or used - 1
            if heading then
                heading:Hide()
                y = above
            end
            for rest = index, #lines do
                left = left + (lines[rest].row and 1 or 0)
            end
            break
        end
        region:ClearAllPoints()
        region:SetPoint("TOPLEFT", metrics.inset, -y)
        region:Show()
        y = y + height
        if line.row then
            heading = nil
        end
    end
    for index = used + 1, #frame.rows do
        frame.rows[index]:Hide()
    end
    return y, left
end

local function divide(divider, shown, y)
    divider:SetShown(shown)
    if not shown then
        return y
    end
    divider:SetWidth(WIDTH + 2 * divider.reach)
    divider:ClearAllPoints()
    divider:SetPoint("LEFT", frame.content, "TOPLEFT", metrics.inset - divider.reach, -(y + metrics.gap))
    return y + 2 * metrics.gap
end

--- How far the list can be scrolled: until its last line shows.
local function clampOffset(lines)
    local height, first = 0, #lines
    while first > 0 do
        local line = lines[first]
        frame.probe = frame.probe or createRow()
        height = height + (line.label and metrics.labelHeight + metrics.labelGap + metrics.gap
            or fill(frame.probe, line.row))
        if height > LIST_HEIGHT then
            break
        end
        first = first - 1
    end
    if frame.probe then
        frame.probe:Hide()
    end
    offset = math.max(0, math.min(offset, first))
end

function CleanupFrame.Refresh()
    if not (frame and frame:IsShown()) then
        return
    end
    list = Cleanup.List()
    local lines, state = linesOf(), ns.PlayerState.state
    clampOffset(lines)

    local y = metrics.insetTop
    frame.intro:SetWidth(WIDTH)
    frame.intro:SetText(introText())
    frame.intro:ClearAllPoints()
    frame.intro:SetPoint("TOPLEFT", metrics.inset, -y)
    y = y + math.ceil(frame.intro:GetStringHeight())
    y = divide(frame.divider, lines[1] ~= nil, y)
    local left
    y, left = renderLines(lines, y)
    frame.more:SetShown(left > 0 or offset > 0)
    if left > 0 or offset > 0 then
        frame.more:SetText(left > 0 and L.CLEANUP_BELOW:format(left) or L.CLEANUP_ABOVE)
        frame.more:ClearAllPoints()
        frame.more:SetPoint("TOPLEFT", metrics.inset, -(y + metrics.lineGap))
        y = y + metrics.lineGap + math.ceil(frame.more:GetStringHeight())
    end
    y = divide(frame.keptDivider, true, y)
    local kept = list and #list.kept or 0
    frame.kept.text:SetText(L.CLEANUP_LOG:format(state.numQuests, state.maxQuests)
        .. (kept > 0 and lines[1] and " " .. (kept == 1 and L.CLEANUP_KEPT_ONE or L.CLEANUP_KEPT):format(kept) or ""))
    frame.kept:SetSize(WIDTH, metrics.rowHeight - 4)
    frame.kept:ClearAllPoints()
    frame.kept:SetPoint("TOPLEFT", metrics.inset, -y)
    y = y + metrics.rowHeight - 4

    local count = #chosen()
    frame.abandon.label:SetText(count == 0 and L.CLEANUP_BUTTON_NONE
        or (count == 1 and L.CLEANUP_BUTTON_ONE or L.CLEANUP_BUTTON):format(count))
    frame.abandon:SetEnabled(count > 0 and not ns.Abandon.IsBusy())
    frame.abandon:Refresh()
    frame:SetHeight(metrics.headerHeight + y + metrics.insetTop + frame.buttonSpace + metrics.bottom)
end

function CleanupFrame.Open()
    if not frame then
        create()
    end
    Cleanup.Offered() -- found it: no need to be told about it
    if not frame:IsShown() then
        ticks, offset = {}, 0
        frame:Show()
    end
    CleanupFrame.Refresh()
end

function CleanupFrame.Toggle()
    if frame and frame:IsShown() then
        frame:Hide()
    else
        CleanupFrame.Open()
    end
end

function CleanupFrame.Get()
    return frame
end
