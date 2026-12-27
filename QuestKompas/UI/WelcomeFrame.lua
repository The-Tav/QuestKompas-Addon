-- The start window: what a new player gets to choose the first time (/qk setup opens it again). The language,
-- the theme, the play style, what the addon may do by itself, and whether to clean up the quest log.
--
-- Everything but the first and the last takes effect on the click, through the same settings as the options
-- panel, so the player sees a theme on the window, the arrow and this frame before they settle on it. Another
-- language takes a reload, and the window is back after it. There is nothing to undo and nothing to lose by
-- closing it.
--
-- It comes by itself once for each account, and never to those who used the addon before it existed. It
-- counts as seen when the player closes it, not when the game does: the film a new character begins with
-- closes every window.

local _, ns = ...
local WelcomeFrame = ns.NewModule("WelcomeFrame")

local L, Theme, Util = ns.L, ns.Theme, ns.Util
local metrics = Theme.metrics

local WIDTH = 300        -- of the text; the theme's margins come on top
local BUTTON_WIDTH = 120
local BUTTON_HEIGHT = 22 -- in a theme whose main window has no buttons
local ROW_SPACE = 4      -- over and under a label of more than one line
local FULL_LOG = 4       -- with fewer quests than this there is nothing to clean up
-- To the left of the middle, so the arrow and the window on the right can be seen while the look changes.
local PLACE = { "RIGHT", "CENTER", -120, 20 }

local frame
local film = false       -- one is running
local wantsCleanup = false

-- What there is to choose -----------------------------------------------------------------------------

--- One of several. `source` is a module with Keys() and Get(key), which gives { name, note }: names of texts.
local function oneOf(setting, source)
    local choices = {}
    for index, key in ipairs(source.Keys()) do
        local entry = source.Get(key)
        choices[index] = { part = "radio", label = L[entry.name], tooltip = L[entry.note],
            isOn = function() return ns.Settings.Get(setting) == key end,
            click = function() ns.Settings.Set(setting, key) end }
    end
    return choices
end

local function automatic()
    local choices = {}
    for index, spec in ipairs(ns.Commands.AUTOMATIC) do
        choices[index] = { part = "checkbox", label = L[spec.label], tooltip = L[spec.tooltip],
            isOn = function() return ns.Settings.Get(spec.key) end,
            click = function() ns.Settings.Set(spec.key, not ns.Settings.Get(spec.key)) end }
    end
    return choices
end

--- What to say about the quest log, and whether there is anything to do about it.
local function aboutLog()
    local toDrop, others = ns.Cleanup.Counts()
    if toDrop and toDrop > 0 then
        return (toDrop == 1 and L.WELCOME_CLEANUP_ONE or L.WELCOME_CLEANUP_SOME):format(toDrop), true
    elseif toDrop and others == 0 then
        return L.WELCOME_CLEANUP_NONE, false
    end
    return L.WELCOME_CLEANUP_MAYBE, true -- not worked out yet, or only quests that are better later
end

local function cleanup()
    return { { part = "checkbox", label = L.CLEANUP_TITLE, tooltip = L.WELCOME_CLEANUP_TT, about = aboutLog,
        isOn = function() return wantsCleanup end,
        click = function() wantsCleanup = not wantsCleanup end } }
end

--- The sections in the order they stand. `note` writes out what the chosen one means.
local function sections()
    return {
        { label = L.OPT_LANGUAGE, choices = oneOf("language", ns.Language) },
        { label = L.OPT_THEME, choices = oneOf("theme", Theme) },
        { label = L.OPT_STYLE, choices = oneOf("playStyle", ns.Style), note = true },
        { label = L.WELCOME_AUTOMATIC, choices = automatic() },
        { label = L.WELCOME_LOG, choices = cleanup(), onlyWithQuests = true },
    }
end

-- Building ----------------------------------------------------------------------------------------------

local function showTooltip(row)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetText(row.choice.label, 1, 1, 1, 1, true)
    GameTooltip:AddLine(row.choice.tooltip, 1, 0.82, 0, true)
    GameTooltip:Show()
end

local function createRow(choice)
    local row = CreateFrame("Button", nil, frame.content, "BackdropTemplate")
    row:RegisterForClicks("LeftButtonUp")
    row.choice = choice
    row.surface = Theme.Surface(row, "row")
    row.box = Theme.CheckBox(row, choice.part)
    row.title = Theme.Text(row, "row", "text")
    row.title:SetWordWrap(true)
    row.title:SetText(choice.label)
    if choice.about then
        row.about = Theme.Text(row, "small", "textMuted")
        row.about:SetWordWrap(true)
    end

    function row:Paint()
        self.surface:SetState(self.hovered and "hover" or "normal")
        self.box:Set(choice.isOn() == true, self.hovered)
    end
    row:SetScript("OnEnter", function(self)
        self.hovered = true
        self:Paint()
        showTooltip(self)
    end)
    row:SetScript("OnLeave", function(self)
        self.hovered = false
        self:Paint()
        GameTooltip_Hide()
    end)
    row:SetScript("OnClick", function()
        choice.click()
        WelcomeFrame.Refresh()
    end)
    return row
end

local function createSection(section)
    section.heading = Theme.Label(frame.content, section.label)
    section.rows = {}
    for index, choice in ipairs(section.choices) do
        section.rows[index] = createRow(choice)
    end
    if section.note then
        section.text = Theme.Text(frame.content, "small", "textMuted")
        section.text:SetWordWrap(true)
    end
    return section
end

--- The player closed the window, one way or another.
local function closed()
    GameTooltip_Hide()
    if frame.hasQuests and ns.Cleanup.Offer() then
        ns.Cleanup.Offered() -- it was said here, so the main window need not say it again
    end
    ns.MainFrame.Refresh()
    if not ns.Settings.Get("welcomed") then
        ns.Settings.Set("welcomed", true)
        Util.Print(L.WELCOME_AGAIN)
    end
end

local function done()
    local clean = wantsCleanup and frame.hasQuests
    frame:Hide()
    if clean then
        ns.CleanupFrame.Open()
    end
end

local function create()
    frame = Theme.Window("QuestKompasWelcomeFrame", L.WELCOME_TITLE, "welcomePoint", PLACE)
    frame.intro = Theme.Text(frame.content, "body", "textSecondary")
    frame.intro:SetWordWrap(true)
    frame.intro:SetText(L.WELCOME_INTRO)
    frame.sections = sections()
    for _, section in ipairs(frame.sections) do
        section.divider = Theme.Divider(frame.content)
        createSection(section)
    end
    frame.done = Theme.Button(frame, L.WELCOME_DONE, nil, done)

    Theme.Dress(function()
        local height = metrics.buttonHeight > 0 and metrics.buttonHeight or BUTTON_HEIGHT
        frame:SetWidth(WIDTH + 2 * (metrics.inset + metrics.padding))
        frame.buttonSpace = height + math.max(4, metrics.buttonSpace)
        frame.content:SetPoint("BOTTOMRIGHT", -metrics.padding, metrics.bottom + frame.buttonSpace)
        frame.done:SetSize(BUTTON_WIDTH, height)
        frame.done:ClearAllPoints()
        frame.done:SetPoint("BOTTOM", 0, metrics.bottom)
    end)

    frame:Hide()
    frame:SetScript("OnHide", function(self)
        if self:IsShown() then
            return -- the whole interface was hidden, and this comes back with it
        end
        C_Timer.After(0, function() -- by then we have heard of the film, if it was that
            if not film and not self:IsShown() then
                closed()
            end
        end)
    end)
end

-- Showing --------------------------------------------------------------------------------------------------

local function heightOf(text)
    return math.ceil(text:GetStringHeight())
end

--- How high a text has to be for any of the things it may say, so that nothing below it moves when it
--- changes: the button would jump away from under the mouse.
local function highest(text, words)
    local height = 0
    for _, line in ipairs(words) do
        text:SetText(line)
        height = math.max(height, heightOf(text))
    end
    return height
end

--- Fills a row and gives its height.
local function fill(row)
    local left = metrics.rowIcon + metrics.rowGap + 3
    row.title:SetWidth(WIDTH - left)
    local words = heightOf(row.title)
    local titleHeight = words > metrics.rowHeight and words + ROW_SPACE or metrics.rowHeight
    row.box:ClearAllPoints()
    row.box:SetPoint("TOPLEFT", 0, -(metrics.rowHeight - metrics.rowIcon) / 2)
    row.title:ClearAllPoints()
    row.title:SetPoint("LEFT", row, "TOPLEFT", left, -titleHeight / 2)
    local height = titleHeight
    if row.about then
        local about, isUseful = row.choice.about()
        row.about:SetWidth(WIDTH - left)
        height = titleHeight - 2 + highest(row.about, { L.WELCOME_CLEANUP_ONE:format(1),
            L.WELCOME_CLEANUP_SOME:format(25), L.WELCOME_CLEANUP_MAYBE, L.WELCOME_CLEANUP_NONE }) + 3
        row.about:SetText(about)
        row.about:ClearAllPoints()
        -- With nothing to do there is no box to tick, only the words.
        row.about:SetPoint("TOPLEFT", isUseful and left or 0, isUseful and -(titleHeight - 2) or -2)
        row.box:SetShown(isUseful)
        row.title:SetShown(isUseful)
        row:SetEnabled(isUseful)
        wantsCleanup = wantsCleanup and isUseful
    end
    row:SetSize(WIDTH, height)
    row:Paint()
    return height
end

local function put(region, y)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", metrics.inset, -y)
end

--- Lays out a section from y on and gives where it ends.
local function render(section, shown, y)
    section.divider:SetShown(shown)
    section.heading:SetShown(shown)
    for _, row in ipairs(section.rows) do
        row:SetShown(shown)
    end
    if not shown then
        return y
    end
    local reach = section.divider.reach
    section.divider:SetWidth(WIDTH + 2 * reach)
    section.divider:ClearAllPoints()
    section.divider:SetPoint("LEFT", frame.content, "TOPLEFT", metrics.inset - reach, -(y + metrics.gap))
    y = y + 2 * metrics.gap
    section.heading:SetWidth(WIDTH)
    put(section.heading, y)
    y = y + metrics.labelHeight + metrics.labelGap
    local notes, chosen = {}, nil
    for index, row in ipairs(section.rows) do
        local height = fill(row)
        put(row, y)
        y = y + height
        notes[index] = row.choice.tooltip
        chosen = row.choice.isOn() and row.choice or chosen
    end
    if section.text then
        section.text:SetWidth(WIDTH)
        y = y + metrics.lineGap
        put(section.text, y)
        y = y + highest(section.text, notes)
        section.text:SetText(chosen and chosen.tooltip or "")
    end
    return y
end

function WelcomeFrame.Refresh()
    if not WelcomeFrame.IsOpen() then
        return
    end
    -- Right after the login the quest log can still be on its way.
    frame.hasQuests = frame.hasQuests or ns.PlayerState.state.numQuests >= FULL_LOG
    local y = metrics.insetTop
    frame.intro:SetWidth(WIDTH)
    put(frame.intro, y)
    y = y + heightOf(frame.intro)
    for _, section in ipairs(frame.sections) do
        y = render(section, frame.hasQuests or not section.onlyWithQuests, y)
    end
    frame:SetHeight(metrics.headerHeight + y + metrics.insetTop + frame.buttonSpace + metrics.bottom)
end

function WelcomeFrame.IsOpen()
    return frame ~= nil and frame:IsShown()
end

function WelcomeFrame.Open()
    if not frame then
        create()
    end
    if not frame:IsShown() then
        wantsCleanup, frame.hasQuests = false, false
        frame:Show()
    end
    WelcomeFrame.Refresh()
    ns.MainFrame.Refresh() -- it leaves the quest log to this one
end

--- The interface is about to be loaded again: the window comes back after it if it is open now.
function WelcomeFrame.ComeBack()
    if WelcomeFrame.IsOpen() then
        ns.Settings.Set("welcomed", false)
    end
end

function WelcomeFrame.Toggle()
    if WelcomeFrame.IsOpen() then
        frame:Hide()
    else
        WelcomeFrame.Open()
    end
end

--- Opens the window for somebody who has not seen it, when they have a moment for it.
function WelcomeFrame.Offer()
    if not ns.Settings.Get("welcomed") and not film and not InCombatLockdown() and not IsInInstance() then
        WelcomeFrame.Open()
    end
end

---@param running boolean
function WelcomeFrame.SetFilm(running)
    film = running
    if not running then
        WelcomeFrame.Offer()
    end
end
