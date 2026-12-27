-- The leveling stats (/qk stats): plain lines for the pace now, what was measured of the player's own fights and
-- ways next to what the route began with, and a bar per level for the time it took, like the bars of the game's
-- skill window. Reads everything from Logic/Diary.lua, Logic/Timing.lua and Logic/Fights.lua.

local _, ns = ...
local DiaryFrame = ns.NewModule("DiaryFrame")

local L, Util, Theme, Diary = ns.L, ns.Util, ns.Theme, ns.Diary
local metrics = Theme.metrics

local WIDTH = 290 -- of the text; the theme's margins come on top
local ROWS = 10
local REFRESH_SECONDS = 1

local frame
local offset = 0 -- levels scrolled past

local function rateText(rate)
    return rate and L.DIARY_RATE:format(Util.FormatNumber(rate)) or L.DIARY_UNKNOWN
end

--- "23 quests, 186 kills, 2 deaths"
function DiaryFrame.CountsText(record)
    local function count(number, one, many)
        return (number == 1 and one or many):format(Util.FormatNumber(number))
    end
    local parts = { count(record.quests, L.DIARY_QUEST, L.DIARY_QUESTS),
        count(record.kills, L.DIARY_KILL, L.DIARY_KILLS) }
    if record.deaths > 0 then
        parts[#parts + 1] = count(record.deaths, L.DIARY_DEATH, L.DIARY_DEATHS)
    end
    return table.concat(parts, L.COMMA)
end

--- "1 h 3 min (6,190 XP/h)"
local function timeText(record)
    local time, rate = Diary.Duration(record.seconds), Diary.RateOf(record)
    return rate and L.DIARY_TIME_RATE:format(time, rateText(rate)) or time
end

--- A line with what it is at the left and the number at the right.
local function createLine()
    local line = CreateFrame("Frame", nil, frame.content)
    line:EnableMouse(true)
    line.name = Theme.Text(line, "body", "textSecondary")
    line.name:SetPoint("LEFT")
    line.value = Theme.Text(line, "body", "text", "RIGHT")
    line.value:SetPoint("RIGHT")
    line:SetScript("OnEnter", function(self)
        if self.tooltip then
            Theme.ShowTooltip(self, self.name:GetText(), self.tooltip)
        end
    end)
    line:SetScript("OnLeave", GameTooltip_Hide)

    function line:Fill(name, value, tooltip)
        self.name:SetText(name)
        self.value:SetText(value)
        self.tooltip = tooltip
    end
    return line
end

local function showLevelTooltip(row)
    local entry = row.entry
    if not entry then
        return
    end
    local record = entry.record
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(L.DIARY_LEVEL:format(entry.level), 1, 0.82, 0)
    GameTooltip:AddLine(timeText(record), 1, 1, 1)
    GameTooltip:AddLine(DiaryFrame.CountsText(record), 0.8, 0.8, 0.8)
    if record.xp > 0 then
        GameTooltip:AddLine(L.DIARY_QUEST_SHARE:format(math.min(100, record.questXp / record.xp * 100)), 0.8, 0.8, 0.8)
    end
    if record.partial then
        GameTooltip:AddLine(Theme.Bright("warn", L.DIARY_PARTIAL), 1, 1, 1, true)
    end
    GameTooltip:Show()
end

--- A level: the bar is its time next to the longest one shown.
local function createRow()
    local row = CreateFrame("Frame", nil, frame.content)
    row:EnableMouse(true)
    row.bar = Theme.Bar(row, "chart", "chart")
    row.bar:SetPoint("LEFT")
    local top = CreateFrame("Frame", nil, row) -- the words lie over the bar
    top:SetAllPoints()
    row.name = Theme.Text(top, "bar", "barText")
    row.time = Theme.Text(top, "bar", "barText", "RIGHT")
    row:SetScript("OnEnter", showLevelTooltip)
    row:SetScript("OnLeave", GameTooltip_Hide)
    return row
end

local function create()
    frame = Theme.Window("QuestKompasDiaryFrame", L.DIARY_TITLE, "diaryPoint")
    frame.order = {}
    local content = frame.content
    frame.lines = {}
    for index, names in ipairs({ { "pace", "next", "session" }, { "route", "fight", "deaths", "ways" } }) do
        frame.order[index] = {}
        for place, name in ipairs(names) do
            frame.lines[name] = createLine()
            frame.order[index][place] = frame.lines[name]
        end
    end
    frame.headings = {}
    for index, text in ipairs({ L.DIARY_MEASURED, L.DIARY_LEVELS }) do
        frame.headings[index] = { divider = Theme.Divider(content), label = Theme.Label(content, text) }
    end
    frame.rows = {}
    for index = 1, ROWS do
        frame.rows[index] = createRow()
    end

    Theme.Dress(function()
        local y = metrics.insetTop
        local function put(region, height)
            region:ClearAllPoints()
            region:SetPoint("TOPLEFT", metrics.inset, -y)
            y = y + height
        end
        local barHeight = metrics.rowHeight - 3
        frame:SetWidth(WIDTH + 2 * (metrics.padding + metrics.inset))
        for index, lines in ipairs(frame.order) do
            for _, line in ipairs(lines) do
                line:SetSize(WIDTH, metrics.rowHeight - 1)
                put(line, metrics.rowHeight - 1)
            end
            local divider, label = frame.headings[index].divider, frame.headings[index].label
            divider:SetWidth(WIDTH + 2 * divider.reach)
            divider:ClearAllPoints()
            divider:SetPoint("LEFT", content, "TOPLEFT", metrics.inset - divider.reach, -(y + metrics.gap))
            y = y + 2 * metrics.gap
            label:SetWidth(WIDTH)
            put(label, metrics.labelHeight + metrics.labelGap)
        end
        frame.rowsTop = y
        for _, row in ipairs(frame.rows) do
            row:SetSize(WIDTH, metrics.rowHeight)
            row.bar:SetBarSize(WIDTH, barHeight)
            row.name:SetPoint("LEFT", 5, metrics.barTextY)
            row.time:SetPoint("RIGHT", -5, metrics.barTextY)
            put(row, metrics.rowHeight)
        end
    end)

    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta
        DiaryFrame.Refresh()
    end)
    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, seconds)
        elapsed = elapsed + seconds
        if elapsed >= REFRESH_SECONDS then
            elapsed = 0
            DiaryFrame.Refresh()
        end
    end)
    frame:Hide()
end

local function renderLines()
    local state, lines = ns.PlayerState.state, frame.lines
    local pace, left, session = Diary.Pace(), Diary.TimeToLevel(), Diary.Session()
    lines.pace:Fill(L.DIARY_PACE, pace and Util.FormatNumber(pace) or L.DIARY_UNKNOWN, L.DIARY_PACE_TT)
    if state.level >= state.maxLevel then
        lines.next:Fill(L.LEVEL_MAX:format(state.level), "")
    else
        lines.next:Fill(L.DIARY_NEXT:format(state.level + 1), left and Diary.Duration(left) or L.DIARY_UNKNOWN)
    end
    lines.session:Fill(L.DIARY_SESSION, session and Diary.Duration(session.seconds) or L.DIARY_UNKNOWN)
end

--- What was measured, next to what the route reckoned with.
local function renderMeasured()
    local lines, Timing, Fights = frame.lines, ns.Timing, ns.Fights
    local time, fights = Timing.Report(), Fights.Report()
    if time then
        lines.route:Fill(L.DIARY_ROUTE,
            L.DIARY_OF_PLAN:format(Util.FormatNumber(time.real), Util.FormatNumber(time.planned)),
            L.DIARY_ROUTE_TT:format(Diary.Duration(time.due), Diary.Duration(time.took)))
    else
        lines.route:Fill(L.DIARY_ROUTE, L.DIARY_UNKNOWN, L.DIARY_ROUTE_WAIT:format(Timing.REPORT_SECONDS / 60,
            math.floor(Timing.Measured() / 60)))
    end
    local fight = fights.party and L.DIARY_FIGHT_PARTY or L.DIARY_FIGHT
    if Fights.IsMeasured() then
        lines.fight:Fill(fight, L.DIARY_FIGHT_SECONDS:format(fights.seconds + 0.5, Fights.USUAL_SECONDS),
            L.DIARY_FIGHT_TT:format(fights.timed, Fights.USUAL_SECONDS))
    else
        lines.fight:Fill(fight, L.DIARY_UNKNOWN, L.DIARY_FIGHT_WAIT:format(Fights.USUAL_SECONDS, fights.timed,
            Fights.MIN_KILLS))
    end
    lines.deaths:Fill(L.DIARY_DEATHS_LINE, L.DIARY_DEATHS_IN:format(fights.died, fights.kills),
        L.DIARY_DEATHS_TT:format(1 / fights.deathChance + 0.5, 1 / fights.usualChance + 0.5,
            Diary.Duration(fights.deathSeconds)))
    if Timing.Walks() < Timing.WALK_TRUST then
        lines.ways:Fill(L.DIARY_WAYS, L.DIARY_UNKNOWN, L.DIARY_WAYS_WAIT:format(Timing.WALK_TRUST / 60,
            math.floor(Timing.Walks() / 60)))
    else
        local longer = math.floor((Timing.Walking() - 1) * 100 + 0.5)
        lines.ways:Fill(L.DIARY_WAYS, longer == 0 and L.DIARY_WAYS_SAME
            or (longer > 0 and L.DIARY_WAYS_LONGER or L.DIARY_WAYS_SHORTER):format(math.abs(longer)),
            L.DIARY_WAYS_TT:format(ns.Route.WORK_SECONDS.pickup + 0.5))
    end
end

local function renderLevels()
    local levels = Diary.Levels()
    offset = math.max(0, math.min(offset, #levels - ROWS))
    local longest, shown = 1, 0
    for index = 1, ROWS do
        local entry = levels[index + offset]
        longest = entry and math.max(longest, entry.record.seconds) or longest
    end
    for index, row in ipairs(frame.rows) do
        local entry = levels[index + offset]
        row.entry = entry
        row:SetShown(entry ~= nil)
        if entry then
            shown = index
            row.name:SetText(L.DIARY_LEVEL:format(entry.level) .. (entry.record.partial and "*" or ""))
            row.time:SetText(timeText(entry.record))
            row.bar:SetColor(entry.current and "xpBar" or "chart")
            row.bar:SetShare(math.max(0.01, entry.record.seconds / longest))
        end
    end
    frame:SetHeight(metrics.headerHeight + frame.rowsTop + math.max(1, shown) * metrics.rowHeight + metrics.insetTop
        + metrics.bottom)
end

function DiaryFrame.Refresh()
    if frame and frame:IsShown() then
        renderLines()
        renderMeasured()
        renderLevels()
    end
end

function DiaryFrame.Toggle()
    if not frame then
        create()
    end
    frame:SetShown(not frame:IsShown())
    offset = 0
    DiaryFrame.Refresh()
end

function DiaryFrame.Get()
    return frame
end
