-- The Parchment theme: the quest giver's window, black ink on the game's own quest parchment. The
-- fields are explained in UI/Themes/Classic.lua.

local _, ns = ...
local L = ns.L

local INK = { 0.10, 0.05, 0.02 }
local PAPER = { game = "Interface\\QuestFrame\\QuestBG", coords = { 2 / 512, 288 / 512, 8 / 512, 328 / 512 } }

local function framed(...)
    local layers = { ... }
    layers.backdrop = { edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 16,
        borderColor = { 0.55, 0.47, 0.36 } }
    return layers
end

ns.Theme.Register("parchment", {
    name = L.THEME_PARCHMENT,
    note = L.THEME_PARCHMENT_NOTE,
    difficulty = false, -- the game's yellow and green cannot be read on parchment
    colors = {
        text = { 0.18, 0.12, 0.06 },  -- what the game writes quest texts in
        textSecondary = { 0.18, 0.12, 0.06 },
        textMuted = { 0.23, 0.14, 0.07 },
        title = INK,
        heading = { 1, 0.82, 0 },
        listLabel = INK,
        warn = { 0.36, 0.03, 0.01 },
        done = { 1, 0.85, 0.45 },
        barText = { 1, 1, 1 },
        xpBar = { 0.58, 0, 0.55 },
        xpBarNext = { 0, 0.39, 0.88, 0.75 },
        chart = { 0.45, 0.22, 0.05 },
        track = { 0.10, 0.05, 0.02, 0.75 },
        border = { 0.42, 0.33, 0.22 },
        hud = { 1, 1, 1 },
        hudTitle = { 1, 0.82, 0 },
    },
    metrics = {
        width = 336, padding = 13, bottom = 14, headerHeight = 33, headerButton = 20,
        inset = 14, insetTop = 12, gap = 10, lineGap = 3,
        stepIcon = 24, stepGap = 7, stepTop = 1,
        labelHeight = 18, labelGap = 2,
        rowHeight = 19, rowGap = 5, rowIcon = 16, numberSize = 16,
        barSpace = 6, barHeight = 14, barInset = 2, barTextY = 0,
        buttonSpace = 5, buttonHeight = 22, buttonGap = 1,
        toastPadding = 24,
    },
    fonts = {
        small = { object = "SystemFont_Shadow_Small2" },
        body = { object = "SystemFont_Med1" },
        row = { object = "SystemFont_Med1" },
        label = { object = "Fancy14Font" },
        title = { object = "Fancy16Font" },
        big = { object = "Fancy20Font" },
        heading = { object = "SystemFont_Shadow_Med1", shadow = true },
        bar = { object = "SystemFont_Shadow_Small", shadow = true },
        number = { object = "SystemFont_Shadow_Small2" },
        button = { object = "SystemFont_Shadow_Small2", shadow = true },
        sign = { object = "SystemFont_Shadow_Small2" },
        hud = { object = "SystemFont_Shadow_Med1", shadow = true },
    },
    surfaces = {
        toast = framed({ game = PAPER.game, coords = PAPER.coords, inset = 3 }),
        content = framed({ game = PAPER.game, coords = PAPER.coords, inset = 3 }),
    },
    buttonText = { normal = "heading", hover = { 1, 1, 1 }, pressed = { 1, 1, 1 }, disabled = { 0.6, 0.6, 0.6 } },
    divider = { game = "Interface\\QuestFrame\\UI-HorizontalBreak", coords = { 20 / 256, 236 / 256, 5 / 32, 27 / 32 },
        height = 22, reach = -36 },
    numbers = { row = { color = "text" } },
})
