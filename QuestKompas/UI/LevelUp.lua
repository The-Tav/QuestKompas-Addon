-- A short summary when the player levels up: how long the level took, the pace and what it was made
-- of. It waits for the fight to end, goes away by itself, and opens the leveling stats when clicked.

local _, ns = ...
local LevelUp = ns.NewModule("LevelUp")

local L, Util, Theme, Diary = ns.L, ns.Util, ns.Theme, ns.Diary

LevelUp.SHOW_SECONDS = 14
LevelUp.FADE_SECONDS = 1

local WIDTH = 300

local frame
local left = 0   -- seconds until it is gone
local waiting    -- { level, record } while in combat

--- Text for the finished level: the main line, the counts, and the comparison with the level before.
---@return string time, string counts, string? compared
function LevelUp.Describe(level, record)
    local rate = Diary.RateOf(record)
    local time = L.LEVELUP_TOOK:format(level, Diary.Duration(record.seconds))
    if rate then
        time = time .. L.COMMA .. L.DIARY_RATE:format(Util.FormatNumber(rate))
    end
    if record.partial then
        return L.LEVELUP_PARTIAL:format(level), ns.DiaryFrame.CountsText(record), nil
    end
    local before
    for _, entry in ipairs(Diary.Levels()) do
        if entry.level == level - 1 and not entry.record.partial then
            before = Diary.RateOf(entry.record)
        end
    end
    local compared
    if rate and before and before > 0 then
        local change = math.floor((rate / before - 1) * 100 + 0.5)
        if change ~= 0 then
            compared = (change > 0 and L.LEVELUP_FASTER or L.LEVELUP_SLOWER):format(math.abs(change), level - 1)
        end
    end
    return time, ns.DiaryFrame.CountsText(record), compared
end

local function create()
    frame = CreateFrame("Button", "QuestKompasLevelUpFrame", UIParent, "BackdropTemplate")
    frame:SetWidth(WIDTH)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
    frame:SetFrameStrata("HIGH")
    frame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    frame.surface = Theme.Surface(frame, "toast")
    local function line(font, color)
        local text = Theme.Text(frame, font, color, "CENTER")
        Theme.Dress(function() text:SetWidth(WIDTH - 2 * Theme.metrics.toastPadding) end)
        text:SetWordWrap(true)
        return text
    end
    frame.title = line("big", "title")
    frame.time = line("small", "text")
    frame.counts = line("small", "textSecondary")
    frame.compared = line("small", "textMuted")

    frame:SetScript("OnClick", function(self, mouseButton)
        self:Hide()
        local diary = ns.DiaryFrame.Get()
        if mouseButton == "LeftButton" and not (diary and diary:IsShown()) then
            ns.DiaryFrame.Toggle()
        end
    end)
    frame:SetScript("OnEnter", function()
        left = math.max(left, LevelUp.SHOW_SECONDS / 2) -- being read
    end)
    frame:SetScript("OnUpdate", function(self, elapsed)
        left = left - elapsed
        self:SetAlpha(math.min(1, math.max(0, left / LevelUp.FADE_SECONDS)))
        if left <= 0 then
            self:Hide()
        end
    end)
    frame:Hide()
end

local function show(level, record)
    if not frame then
        create()
    end
    local time, counts, compared = LevelUp.Describe(level, record)
    frame.title:SetText(L.DIARY_LEVEL:format(level + 1))
    frame.time:SetText(time)
    frame.counts:SetText(counts)
    frame.compared:SetText(compared or "")
    local padding = Theme.metrics.toastPadding
    local y = padding
    for _, text in ipairs({ frame.title, frame.time, frame.counts, frame.compared }) do
        local shown = (text:GetText() or "") ~= ""
        text:SetShown(shown)
        if shown then
            text:ClearAllPoints()
            text:SetPoint("TOPLEFT", padding, -y)
            y = y + text:GetStringHeight() + 4
        end
    end
    frame:SetHeight(y - 4 + padding)
    left = LevelUp.SHOW_SECONDS
    frame:SetAlpha(1)
    frame:Show()
end

--- The player finished a level.
---@param level number the level that is done
---@param record table see ns.Diary
function LevelUp.Announce(level, record)
    if not ns.Settings.Get("levelSummary") then
        return
    end
    local time, counts = LevelUp.Describe(level, record)
    Util.Print(time .. L.COMMA .. counts)
    if InCombatLockdown() then
        waiting = { level = level, record = record }
    else
        show(level, record)
    end
end

function LevelUp.CombatEnded()
    if waiting then
        local done = waiting
        waiting = nil
        show(done.level, done.record)
    end
end

function LevelUp.Get()
    return frame
end
