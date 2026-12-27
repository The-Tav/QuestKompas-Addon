-- The Pixel theme: flat dark panes with lines one pixel thin, an outlined narrow font and the colour
-- of the player's class, for those who have such a UI already. The fields are explained in
-- UI/Themes/Classic.lua.

local _, ns = ...

local BLACK = { 0, 0, 0 }

--- A pane with a border of one pixel.
local function box(...)
    local layers = { ... }
    for _, edge in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        layers[#layers + 1] = { solid = true, color = BLACK, edge = edge, layer = "BORDER" }
    end
    return layers
end

ns.Theme.Register("pixel", {
    name = "THEME_PIXEL",
    note = "THEME_PIXEL_NOTE",
    difficulty = true,
    Prepare = function(self)
        local token = ns.PlayerState.state.classToken
        local color = token and C_ClassColor and C_ClassColor.GetClassColor(token)
        local accent = color and { color.r, color.g, color.b } or { 1, 0.82, 0 }
        self.colors.accent, self.colors.heading, self.colors.listLabel = accent, accent, accent
        self.colors.hudTitle = accent
        -- Bars carry white text, so the colour is toned down behind it.
        self.colors.xpBar = { accent[1] * 0.55, accent[2] * 0.55, accent[3] * 0.55 }
        self.colors.xpBarNext = { accent[1] * 0.28, accent[2] * 0.28, accent[3] * 0.28 }
    end,
    colors = {
        text = { 0.92, 0.92, 0.92 },
        textSecondary = { 0.85, 0.85, 0.85 },
        textMuted = { 0.62, 0.62, 0.62 },
        title = { 1, 0.82, 0 },
        warn = { 1, 0.50, 0.25 },
        done = { 0.35, 0.85, 0.35 },
        barText = { 1, 1, 1 },
        chart = { 0.27, 0.27, 0.27 },
        track = { 0.05, 0.05, 0.05 },
        hud = { 1, 1, 1 },
        background = { 0.10, 0.10, 0.10 },
        pane = { 0.14, 0.14, 0.14 },
        lit = { 0.22, 0.22, 0.22 },
    },
    metrics = {
        width = 290, padding = 4, bottom = 4, headerHeight = 21, headerButton = 16,
        inset = 6, insetTop = 6, gap = 6, lineGap = 2,
        stepIcon = 20, stepGap = 6, stepTop = 2,
        labelHeight = 13, labelGap = 3,
        rowHeight = 17, rowGap = 5, rowIcon = 14, numberSize = 13,
        barSpace = 4, barHeight = 14, barInset = 0, barTextY = 0,
        buttonSpace = 4, buttonHeight = 18, buttonGap = 4,
        toastPadding = 10,
    },
    fonts = {
        small = { object = "Number12Font_o1" },
        body = { object = "Number12Font_o1" },
        row = { object = "Number12Font_o1" },
        label = { object = "Number12Font_o1" },
        title = { object = "NumberFont_Outline_Med" },
        big = { object = "NumberFont_Outline_Large" },
        heading = { object = "Number12Font_o1" },
        bar = { object = "Number12Font_o1" },
        number = { object = "Number12Font_o1" },
        button = { object = "Number12Font_o1" },
        sign = { object = "NumberFont_Outline_Med" },
        hud = { object = "NumberFont_Outline_Med" },
    },
    header = { centered = true, titleX = 0, titleY = -11, closeX = -11, closeY = -11, collapseX = -26 },
    headerArt = false,
    headerButtonText = { normal = "textMuted", hover = "text" },
    buttonText = { normal = "text", hover = "accent", pressed = "accent", disabled = "textMuted" },
    surfaces = {
        window = box({ solid = true, color = "background", alpha = 0.92, fades = true }),
        toast = box({ solid = true, color = "background", alpha = 0.92 }),
        content = box({ solid = true, color = "pane" }),
        slot = {
            { solid = true, color = BLACK, pixels = -1, layer = "BACKGROUND", level = -1 },
            { solid = true, color = { 1, 1, 1, 0.20 }, layer = "ARTWORK", when = { hover = true, pressed = true } },
        },
        row = { { solid = true, color = "lit", when = { hover = true }, inset = { -5, -5, 0, 0 } } },
        button = box({ solid = true, color = "pane" },
            { solid = true, color = "lit", when = { hover = true, pressed = true } }),
        checkbox = box({ solid = true, color = "background" },
            { solid = true, color = "lit", when = { hover = true, checkedHover = true } },
            { solid = true, color = "accent", inset = 3, when = { checked = true, checkedHover = true } }),
        radio = {
            { file = "Dot", color = BLACK },
            { file = "Dot", color = "background", pixels = 1 },
            { file = "Dot", color = "lit", pixels = 1, when = { hover = true, checkedHover = true } },
            { file = "Dot", color = "accent", inset = 3, when = { checked = true, checkedHover = true } },
        },
    },
    divider = { solid = true, color = BLACK, reach = 6 },
    flash = { solid = true, alpha = 0.5 },
    numbers = {
        row = { color = "textMuted" },
        pin = { disc = { solid = true, color = { 0.10, 0.10, 0.10 } }, scale = 0.85, color = { 1, 1, 1 } },
        now = { disc = { solid = true, color = "xpBar" }, scale = 0.85, color = { 1, 1, 1 } },
    },
    map = { glow = { solid = true, color = { 1, 0.82, 0 } }, glowScale = 0.95 }, -- a line around the pin
    bars = {
        xp = { fill = { solid = true }, border = BLACK },
        chart = { fill = { solid = true }, border = BLACK },
    },
})
