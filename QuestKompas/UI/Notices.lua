-- The window's notices: lines that are not steps of the route. Over the step the list of what to do
-- in town, under the stops quests right here that the route leaves out, a dungeon that pays and
-- what the party shares.
--
-- Each is a group: an optional heading, then rows with an icon, a title, a second line or a
-- distance, and a small button to put it away. A click on a row makes it the target.

local _, ns = ...
local Notices = ns.NewModule("Notices")

local L, Util, Theme, Steps = ns.L, ns.Util, ns.Theme, ns.Steps
local metrics = Theme.metrics

local CLOSE_SPACE = 18
local SECOND_LINE = 13 -- how much taller a row with two lines is, at least

local function createRow(group)
    local row = CreateFrame("Button", nil, group, "BackdropTemplate")
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.surface = Theme.Surface(row, "row")
    row.icon = Theme.Icon(row, "ARTWORK", "objective", 16)
    row.right = Theme.Text(row, "small", "textMuted", "RIGHT")
    row.title = Theme.Text(row, "row", "text")
    row.title:SetWordWrap(false)
    row.second = Theme.Text(row, "small", "textMuted")
    Theme.Dress(function()
        row:SetWidth(Theme.InnerWidth())
        row.icon:SetSize(metrics.rowIcon, metrics.rowIcon)
    end)
    row.close = Theme.HeaderButton(row, "dismiss", L.NOTICE_CLOSE, L.TOOLTIP_NOTICE_CLOSE, function()
        if row.notice and row.notice.onClose then
            row.notice.onClose()
        end
    end)
    row.close:SetPoint("TOPRIGHT", 3, 0)

    row:SetScript("OnEnter", function(self)
        local notice = self.notice
        self.surface:SetState(notice and notice.onClick and "hover" or "normal")
        if notice and notice.tooltip then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(notice.tooltipTitle or notice.title, 1, 0.82, 0, 1, true)
            for _, line in ipairs(notice.tooltip) do
                GameTooltip:AddLine(line, 1, 1, 1, true)
            end
            if notice.onClick then
                GameTooltip:AddLine(Theme.Bright("hint", L.TOOLTIP_ROW), 1, 1, 1, true)
            end
            GameTooltip:Show()
        end
    end)
    row:SetScript("OnLeave", function(self)
        self.surface:SetState("normal")
        GameTooltip_Hide()
    end)
    row:SetScript("OnClick", function(self, mouseButton)
        local notice = self.notice
        local action = notice and (mouseButton == "RightButton" and notice.onClose or notice.onClick)
        if action then
            action()
        end
    end)
    return row
end

local function fillRow(row, notice)
    row.notice = notice
    Theme.SetIcon(row.icon, notice.done and "done" or notice.icon)
    row.icon:ClearAllPoints()
    row.icon:SetPoint("TOPLEFT", 0, -(metrics.rowHeight - metrics.rowIcon) / 2)
    row.close:SetShown(notice.closable == true)
    local edge = notice.closable and -CLOSE_SPACE or 0
    row.right:SetText(notice.right or "")
    row.right:ClearAllPoints()
    row.right:SetPoint("RIGHT", row, "TOPRIGHT", edge, -metrics.rowHeight / 2)
    Theme.SetTextColor(row.title, notice.done and "textMuted" or "text")
    row.title:SetText(notice.title)
    row.title:ClearAllPoints()
    row.title:SetPoint("LEFT", row.icon, "RIGHT", metrics.rowGap, 0)
    row.title:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
    local height = metrics.rowHeight
    row.second:SetShown(notice.second ~= nil)
    if notice.second then
        local indent = metrics.rowIcon + metrics.rowGap
        row.second:SetWordWrap(notice.wraps == true)
        row.second:SetWidth(Theme.InnerWidth() - indent + edge)
        row.second:SetText(notice.second)
        row.second:ClearAllPoints()
        row.second:SetPoint("BOTTOMLEFT", indent, 3)
        local letters = Theme.TextHeight("small")
        local tall = notice.wraps and math.ceil(row.second:GetStringHeight()) or 0
        height = height + math.max(SECOND_LINE, 2 * letters - 11, tall > 1.5 * letters and tall or 0)
    end
    row:SetHeight(height)
end

--- A place in the window for notices.
---@param parent table frame
---@param label string? heading over the rows
---@param onClose function? puts the whole group away with an × in the heading
---@return table group with `Fill(notices)`; its height follows what is in it
function Notices.Group(parent, label, onClose)
    local group = CreateFrame("Frame", nil, parent)
    group:SetHeight(1)
    group.rows, group.count = {}, 0
    Theme.Dress(function() group:SetWidth(Theme.InnerWidth()) end)
    if label then
        group.label = Theme.Label(group, label)
        group.label:SetPoint("TOPLEFT")
        Theme.Dress(function() group.label:SetWidth(Theme.InnerWidth()) end)
        group.close = Theme.HeaderButton(group.label, "dismiss", L.NOTICE_CLOSE, L.TOOLTIP_TOWN_CLOSE, onClose)
        group.close:SetPoint("RIGHT", 3, 0)
    end

    ---@param notices table[] { title, icon, second?, wraps? (the second line, when it is long), right?, done?,
    ---                         tooltip = string[]?, onClick?, onClose?, closable? }
    function group:Fill(notices)
        self.count = #notices
        local y = label and metrics.labelHeight + metrics.labelGap or 0
        for index, notice in ipairs(notices) do
            local row = self.rows[index]
            if not row then
                row = createRow(self)
                self.rows[index] = row
            end
            fillRow(row, notice)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -y)
            row:Show()
            y = y + row:GetHeight()
        end
        for index = #notices + 1, #self.rows do
            self.rows[index]:Hide()
            self.rows[index].notice = nil
        end
        self:SetHeight(math.max(1, y))
    end
    return group
end

-- What there is to say --------------------------------------------------------------------------

---@param rows table[]? from ns.Town.List
---@return table[] notices
function Notices.Town(rows)
    local notices = {}
    for index, row in ipairs(rows or {}) do
        local tooltip = {}
        if row.npcName then
            tooltip[1] = L.STEP_TALK_TO:format(row.npcName)
        end
        local note = Steps.Notes(row.entry, Theme.Bright)
        if note ~= "" then
            tooltip[#tooltip + 1] = note
        end
        tooltip[#tooltip + 1] = row.tooltip
        local right
        if not row.done then
            right = ns.Area.Round(row.entry) and L.WALKS_SHORT
                or L.YARDS:format(Util.FormatNumber(row.entry.distance))
        end
        notices[index] = { title = row.title, icon = row.kind, done = row.done == true,
            right = right, tooltip = tooltip,
            onClick = not row.done and function() ns.Planner.Pin(row.key) end or nil }
    end
    return notices
end

Notices.NEARBY_ROWS = 2 -- more quests than this share one row

--- Quests right here that the route leaves out, and why.
---@param entries table[]? from ns.Nearby.List
---@return table[] notices
function Notices.Nearby(entries)
    local notices, names, lines = {}, {}, {}
    local function dismiss()
        for _, entry in ipairs(entries) do
            ns.Nearby.Dismiss(entry.questId)
        end
        ns.Planner.Tick()
    end
    if entries and #entries > Notices.NEARBY_ROWS then
        for index, entry in ipairs(entries) do
            names[index] = Steps.Title(entry.action)
            lines[index] = L.NEARBY_LINE:format(names[index], entry.reason)
        end
        notices[1] = { title = L.NEARBY_MORE:format(#entries), icon = "pickup", second = table.concat(names, L.COMMA),
            tooltip = lines, closable = true, onClose = dismiss }
        return notices
    end
    for index, entry in ipairs(entries or {}) do
        local action = entry.action
        notices[index] = { title = Steps.ColoredTitle(action), tooltipTitle = Steps.Title(action), icon = action.kind,
            second = entry.reason, closable = true,
            tooltip = { Steps.Sentence(entry, entry.point.uiMapId), entry.reason, (Steps.Xp(action)) },
            onClick = function() ns.Planner.Pin(entry.key) end,
            onClose = function()
                ns.Nearby.Dismiss(entry.questId)
                ns.Planner.Tick()
            end }
    end
    return notices
end

--- The one offer to clean up the quest log.
---@param count number? from ns.Cleanup.Offer
---@return table? notice
function Notices.Cleanup(count)
    if not count then
        return nil
    end
    return { title = L.CLEANUP_OFFER:format(count), icon = "log", second = L.CLEANUP_OFFER_SECOND,
        tooltipTitle = L.CLEANUP_TITLE, tooltip = { L.CLEANUP_OFFER_TT }, closable = true,
        onClick = ns.CleanupFrame.Open,
        onClose = function()
            ns.Cleanup.Offered()
            ns.MainFrame.Refresh()
        end }
end

---@param tip table? from ns.Dungeons.Tip
---@return table? notice
function Notices.Dungeon(tip)
    if not tip then
        return nil
    end
    local names = {}
    for _, quest in ipairs(tip.held) do
        names[#names + 1] = quest.record.name
    end
    for _, quest in ipairs(tip.fetch or {}) do
        names[#names + 1] = L.DUNGEON_FETCH:format(quest.record.name)
    end
    names[#names + 1] = tip.measured and L.DUNGEON_MEASURED or L.DUNGEON_ASSUMED
    local fetch = tip.fetch and #tip.fetch or 0
    return { title = fetch > 0 and (fetch == 1 and L.DUNGEON_ALMOST_ONE or L.DUNGEON_ALMOST)
            :format(tip.dungeon.name, fetch) or L.DUNGEON_PAYS:format(tip.dungeon.name),
        tooltipTitle = tip.dungeon.name, icon = "dungeon", second = ns.Dungeons.Describe(tip), wraps = true,
        tooltip = names, closable = true,
        onClick = function() ns.Planner.Pin(tip.key) end,
        onClose = function()
            ns.Settings.Skip(tip.key, ns.Dungeons.DISMISS_SECONDS)
            ns.Dungeons.MarkDirty()
            ns.Planner.MarkRouteDirty()
            ns.Planner.Tick()
        end }
end

---@param info table? from ns.Group.Info
---@return table? notice nil when alone, and when there is nothing in common to tell about
function Notices.Party(info)
    if not info or (info.partners == 0 and info.shared == 0) then
        return nil
    end
    local common = (info.shared == 1 and L.GROUP_COMMON_ONE or L.GROUP_COMMON):format(info.shared)
    local tooltip
    if info.partners == 0 then
        tooltip = { L.GROUP_TT_ALONE }
    else
        tooltip = { info.host == "" and L.GROUP_TT_HOST or L.GROUP_TT_GUEST:format(info.host) }
    end
    if info.share then
        tooltip[#tooltip + 1] = L.GROUP_SHARE:format(info.share.title, info.share.name)
    end
    return { title = info.partners > 0 and L.GROUP_ROUTE:format(info.names) or L.GROUP_WITH:format(info.names),
        icon = "group", second = info.share
            and L.GROUP_SHARE:format(info.share.title, info.share.name) or common, wraps = true,
        right = info.yards and L.YARDS:format(Util.FormatNumber(info.yards)) or nil, tooltip = tooltip }
end
