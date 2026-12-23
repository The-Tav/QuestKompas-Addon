-- The Quest Tracker theme: text straight on the screen with the header, the red buttons and the
-- numbers of the game's own list of objectives. It has no buttons of its own: a right-click on the
-- step has them. The fields are explained in UI/Themes/Classic.lua.

local _, ns = ...
local L = ns.L

local SHEET = "Interface\\QuestFrame\\QuestTracker" -- 512 x 256

local function cut(left, right, top, bottom)
    return { left / 512, right / 512, top / 256, bottom / 256 }
end

local function button(left, top)
    return { game = SHEET, coords = cut(left, left + 20, top, top + 20) }
end

local HEADER = { game = SHEET, coords = cut(10, 283, 127, 159), edge = "TOP", size = 32, layer = "BORDER" }

ns.Theme.Register("tracker", {
    name = L.THEME_TRACKER,
    note = L.THEME_TRACKER_NOTE,
    difficulty = true,
    colors = {
        text = { 0.80, 0.80, 0.80 }, -- as the game writes objectives
        textSecondary = { 0.80, 0.80, 0.80 },
        textMuted = { 0.66, 0.66, 0.66 },
        title = { 1, 0.82, 0 },
        heading = { 1, 0.82, 0 },
        listLabel = { 1, 0.82, 0 },
        warn = { 1, 0.50, 0.25 },
        done = { 0.25, 1, 0.25 },
        barText = { 1, 1, 1 },
        xpBar = { 0.58, 0, 0.55 },
        xpBarNext = { 0, 0.39, 0.88, 0.75 },
        chart = { 0.16, 0.22, 0.60 },
        track = { 0.04, 0.07, 0.18, 0.8 },
        border = { 0.40, 0.40, 0.42 },
        hud = { 1, 1, 1 },
        hudTitle = { 1, 0.82, 0 },
    },
    metrics = {
        width = 292, padding = 0, bottom = 8, headerHeight = 32, headerButton = 18,
        inset = 14, insetTop = 5, gap = 5, lineGap = 2,
        stepIcon = 20, stepGap = 6, stepTop = 1,
        labelHeight = 24, labelGap = 3,
        rowHeight = 19, rowGap = 5, rowIcon = 15, numberSize = 16,
        barSpace = 4, barHeight = 13, barInset = 14, barTextY = 0,
        buttonSpace = 0, buttonHeight = 0, buttonGap = 0,
        toastPadding = 14,
    },
    fonts = {
        small = { object = "SystemFont_Shadow_Small2", shadow = true },
        body = { object = "SystemFont_Shadow_Small2", shadow = true },
        row = { object = "SystemFont_Shadow_Small2", shadow = true },
        label = { object = "SystemFont_Shadow_Med1", shadow = true },
        title = { object = "SystemFont_Shadow_Med1", shadow = true },
        big = { object = "SystemFont_Shadow_Large", shadow = true },
        heading = { object = "SystemFont_Shadow_Med2", shadow = true },
        bar = { object = "SystemFont_Shadow_Small", shadow = true },
        number = { object = "SystemFont_Shadow_Small", shadow = true },
        button = { object = "SystemFont_Shadow_Small2", shadow = true },
        sign = { object = "SystemFont_Shadow_Small2", shadow = true },
        hud = { object = "SystemFont_Shadow_Med1", shadow = true },
    },
    header = { titleX = 20, titleY = -15, closeX = -16, closeY = -15, collapseX = -36 },
    headerArt = {
        close = { size = 24, normal = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Up" },
            pressed = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Down" } },
        dismiss = { size = 20, normal = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Up" },
            pressed = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Down" } },
        collapse = { size = 18, normal = button(479, 30), pressed = button(457, 61) },
        expand = { size = 18, normal = button(477, 61), pressed = button(457, 82) },
    },
    surfaces = {
        window = { HEADER },
        panel = { { solid = true, color = { 0, 0, 0, 0.55 } }, HEADER },
        toast = {
            { game = SHEET, coords = cut(20, 283, 170, 187) },
            { game = SHEET, coords = cut(20, 283, 167, 170), edge = "TOP", size = 3 },
            { game = SHEET, coords = cut(20, 283, 187, 191), edge = "BOTTOM", size = 4 },
        },
        content = {},
        label = { { game = SHEET, coords = cut(20, 283, 167, 191), inset = { -8, -8, 0, 0 } } },
        row = { { solid = true, color = { 1, 1, 1, 0.08 }, when = { hover = true }, inset = { -4, -4, 0, 0 } } },
    },
    divider = { solid = true, color = { 0, 0, 0, 0 }, height = 1 }, -- the headings are enough
})
