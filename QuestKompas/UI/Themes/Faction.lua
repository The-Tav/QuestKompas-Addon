-- The Horde & Alliance theme: the frame, the background and the crest the game itself uses for your
-- side. The pieces lie on one sheet per side, so they are cut out by their place on it (in pixels).
-- The fields are explained in UI/Themes/Classic.lua.

local _, ns = ...
local L = ns.L

local SHEET = "Interface\\FrameGeneral\\UIFrame%s"
local PIXELS = 1024 -- the sheets are square

-- Where things are on each side's sheet: { left, right, top, bottom }; the strips along the top and
-- the bottom of a frame run across all of it.
local SIDES = {
    Horde = {
        corner = { 5, 168, 806, 969 }, top = { 123, 147 }, bottom = { 91, 115 }, edge = { 777, 976, 475, 578 },
        crest = { 398, 847, 150, 272, width = 166, height = 45, y = 32 },
        fill = { 0.07, 0.02, 0.01 },
    },
    Alliance = {
        corner = { 5, 168, 597, 760 }, top = { 36, 60 }, bottom = { 4, 28 }, edge = { 4, 203, 907, 1010 },
        crest = { 653, 960, 151, 286, width = 116, height = 51, y = 34 },
        fill = { 0.01, 0.03, 0.08 },
    },
    Neutral = {
        corner = { 5, 168, 597, 760 }, top = { 123, 147 }, bottom = { 91, 115 }, edge = { 4, 203, 851, 954 },
        fill = { 0.05, 0.03, 0.02 },
    },
}

local function cut(left, right, top, bottom, size)
    size = size or PIXELS
    return { left / size, right / size, top / size, bottom / size }
end

--- Eight pieces around a frame. The sheets have one corner, so the others are the same one turned.
---@param at table { left, right, top, bottom } of the corner in the top left
---@param strips table where the "TOP", "BOTTOM", "LEFT" and "RIGHT" strip are, and in which file
---@param size number the corner's size in UI units; thick: the thickness of the strips
local function frameAround(sheet, at, strips, size, thick, outside)
    local l, r, t, b = at[1], at[2], at[3], at[4]
    local layers = {
        { game = sheet, coords = cut(l, r, t, b), edge = "TOPLEFT" },
        { game = sheet, coords = cut(r, l, t, b), edge = "TOPRIGHT" },
        { game = sheet, coords = cut(l, r, b, t), edge = "BOTTOMLEFT" },
        { game = sheet, coords = cut(r, l, b, t), edge = "BOTTOMRIGHT" },
    }
    for _, layer in ipairs(layers) do
        layer.size, layer.inset, layer.layer, layer.level = size, -outside, "BORDER", 2
    end
    local along = size - outside
    for _, edge in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local flat = edge == "TOP" or edge == "BOTTOM"
        layers[#layers + 1] = { game = strips[edge].game or sheet, coords = strips[edge].coords, edge = edge,
            size = thick, layer = "BORDER", level = 1,
            inset = flat and { along, along, -outside, -outside } or { -outside, -outside, along, along } }
    end
    return layers
end

--- The thin frame in the side's colour, for the card and the level summary.
local function thinFrame(sheet, at)
    local l, r, t, b = at[1], at[2], at[3], at[4]
    local reach = 22 -- pixels of the rounded corner
    return frameAround(sheet, { l, l + reach, t, t + reach }, {
        TOP = { coords = cut(l + reach, r - reach, t, t + reach) },
        BOTTOM = { coords = cut(l + reach, r - reach, b - reach, b) },
        LEFT = { coords = cut(l, l + reach, t + reach, b - reach) },
        RIGHT = { coords = cut(r - reach, r, t + reach, b - reach) },
    }, 14, 14, 3)
end

--- Puts layers under the ones of a frame.
local function under(frame, ...)
    local layers = { ... }
    for _, layer in ipairs(frame) do
        layers[#layers + 1] = layer
    end
    return layers
end

local theme = {
    name = L.THEME_FACTION,
    note = L.THEME_FACTION_NOTE,
    difficulty = true,
    colors = {
        text = { 1, 1, 1 },
        textSecondary = { 0.90, 0.88, 0.84 },
        textMuted = { 0.72, 0.70, 0.66 },
        title = { 1, 0.82, 0 },
        heading = { 1, 0.82, 0 },
        listLabel = { 1, 0.82, 0 },
        warn = { 1, 0.50, 0.25 },
        done = { 0.25, 1, 0.25 },
        barText = { 1, 1, 1 },
        xpBar = { 0.58, 0, 0.55 },
        xpBarNext = { 0, 0.39, 0.88, 0.75 },
        chart = { 0.16, 0.22, 0.60 },
        track = { 0, 0, 0, 0.65 },
        border = { 0.40, 0.33, 0.26 },
        hud = { 1, 1, 1 },
        hudTitle = { 1, 0.82, 0 },
    },
    metrics = {
        width = 336, padding = 17, bottom = 18, headerHeight = 38, headerButton = 20,
        inset = 10, insetTop = 9, gap = 8, lineGap = 3,
        stepIcon = 24, stepGap = 7, stepTop = 3,
        labelHeight = 14, labelGap = 3,
        rowHeight = 19, rowGap = 5, rowIcon = 16, numberSize = 16,
        barSpace = 7, barHeight = 14, barInset = 1, barTextY = 0,
        buttonSpace = 6, buttonHeight = 22, buttonGap = 1,
        toastPadding = 20,
    },
    fonts = {
        small = { object = "SystemFont_Shadow_Small2", shadow = true },
        body = { object = "SystemFont_Shadow_Small2", shadow = true },
        row = { object = "SystemFont_Shadow_Small2", shadow = true },
        label = { object = "SystemFont_Shadow_Small2", shadow = true },
        title = { object = "SystemFont_Shadow_Med1", shadow = true },
        big = { object = "SystemFont_Shadow_Large", shadow = true },
        heading = { object = "SystemFont_Shadow_Med2", shadow = true },
        bar = { object = "SystemFont_Shadow_Small", shadow = true },
        number = { object = "SystemFont_Shadow_Small", shadow = true },
        button = { object = "SystemFont_Shadow_Small2", shadow = true },
        sign = { object = "SystemFont_Shadow_Small2", shadow = true },
        hud = { object = "SystemFont_Shadow_Med1", shadow = true },
    },
    header = { centered = true, titleX = 0, titleY = -23, closeX = -25, closeY = -23, collapseX = -43 },
}

function theme:Prepare()
    local side = SIDES[ns.PlayerState.state.faction] and ns.PlayerState.state.faction or "Neutral"
    local own = SIDES[side]
    local sheet = SHEET:format(side)
    local thin = thinFrame(sheet, own.edge)
    self.surfaces = {
        window = under(frameAround(sheet, own.corner, {
            TOP = { coords = cut(0, 512, own.top[1], own.top[2]) },
            BOTTOM = { coords = cut(0, 512, own.bottom[1], own.bottom[2]) },
            LEFT = { game = sheet .. "Vertical", coords = { 5 / 64, 27 / 64, 0, 1 } },
            RIGHT = { game = sheet .. "Vertical", coords = { 37 / 64, 59 / 64, 0, 1 } },
        }, 82, 12, 3), { game = sheet .. "Background", tile = true, fades = true }),
        toast = under(thin, { game = sheet .. "Background", tile = true }),
        content = under(thin, { solid = true, color = own.fill, alpha = 0.85 }),
    }
    self.header.plate = own.crest and { game = sheet, coords = cut(unpack(own.crest)), width = own.crest.width,
        height = own.crest.height, y = own.crest.y } or nil
end

ns.Theme.Register("faction", theme)
