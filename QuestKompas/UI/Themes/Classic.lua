-- The Classic theme: the game's own dialog frame and red buttons with a sunken field for the text, so
-- the window looks like it came with the game. All art is the game's, in WoW since 2004 and still used
-- by its own windows.
--
-- A theme is a table with these fields; tests/spec/themes_spec.lua checks them. Every theme has the
-- colors, metrics and fonts in full. Anything else that a theme leaves out is as here, also a single
-- surface, bar, number or piece of the map, and `false` means that it has none.
--
--   name, note     names of texts in Locales/, shown in the options and by /qk theme
--   Prepare        function run before the theme is used: colours that depend on the player
--   colors         by name; { r, g, b, a? } with 0-1
--   difficulty     quest names have the game's colour for their level; false on light paper
--   metrics        sizes and distances in UI units. `padding` is from the window's edge to the field,
--                  `inset` and `insetTop` from there to the text; buttonHeight 0 means no buttons
--   fonts          by role: { object = the game's font object, shadow = true or its strength }
--   header         where things stand at the top; see Theme.Header
--   headerArt      art for the small buttons, else they are signs
--   headerButtonText, buttonText     the colour of the words in each state
--   surfaces       backgrounds and borders by part: window, content (the field), toast, row, label,
--                  button, headerButton, checkbox, radio (one of several), and panel for the other windows
--                  when they are not to look like `window`; see Theme.Surface
--   divider        the line across the field: art with a height and its reach beyond the text
--   flash          art that lights up when a step was done
--   numbers        the number of a stop in the list ("row"), on the map ("pin") and for the next one
--                  ("now"): colour of the text, and a disc under it with its scale
--   bars           xp and chart: fill and border
--   map            the lines on the world map and the dots on the minimap
-- One more surface, `slot`, is the frame of an action button; see Theme.Slot.

local _, ns = ...

local BUTTON = { 0, 0.625, 0, 0.6875 } -- the part of the file the button fills
local STONE = "Interface\\FrameGeneral\\UI-Background-Rock"
local BAR = "Interface\\TargetingFrame\\UI-StatusBar"
local DISCS = "Interface\\WorldMap\\UI-QuestPoi-NumberIcons"
local RADIO = "Interface\\Buttons\\UI-RadioButton"
local HIGHLIGHT = "Interface\\QuestFrame\\UI-QuestTitleHighlight"

-- The discs the game puts on quests on its map: 32 pixels wide, with room around.
local RED_DISC = { game = DISCS, coords = { 0.125, 0.25, 0.875, 1 } }
local GOLD_DISC = { game = DISCS, coords = { 0.125, 0.25, 0.375, 0.5 } }
local DISC_SCALE = 1.55

local function dialog(border)
    return { backdrop = { bgFile = STONE, edgeFile = "Interface\\DialogFrame\\" .. border,
        tile = true, tileEdge = true, tileSize = 256, edgeSize = 28,
        insets = { left = 9, right = 10, top = 10, bottom = 9 } } }
end

ns.Theme.Register("classic", {
    name = "THEME_CLASSIC",
    note = "THEME_CLASSIC_NOTE",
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
        xpBar = { 0.58, 0, 0.55 },             -- the game's own XP bar
        xpBarNext = { 0, 0.39, 0.88, 0.75 },   -- and its rested stretch
        chart = { 0.16, 0.22, 0.60 },          -- the bars of the skill window
        track = { 0, 0, 0, 0.60 },
        border = { 0.42, 0.38, 0.32 },
        hud = { 1, 1, 1 },
        hudTitle = { 1, 0.82, 0 },
    },
    metrics = {
        width = 330, padding = 13, bottom = 14, headerHeight = 33, headerButton = 20,
        inset = 10, insetTop = 9, gap = 8, lineGap = 3,
        stepIcon = 24, stepGap = 7, stepTop = 3,
        labelHeight = 14, labelGap = 3,
        rowHeight = 19, rowGap = 5, rowIcon = 16, numberSize = 16,
        barSpace = 6, barHeight = 14, barInset = 2, barTextY = 0,
        buttonSpace = 5, buttonHeight = 22, buttonGap = 1,
        toastPadding = 20,
    },
    fonts = {
        small = { object = "SystemFont_Shadow_Small2", shadow = true },
        body = { object = "SystemFont_Shadow_Small2", shadow = true },
        row = { object = "SystemFont_Shadow_Small2", shadow = true },
        label = { object = "SystemFont_Shadow_Small2", shadow = true },
        title = { object = "SystemFont_Shadow_Med1", shadow = true },
        big = { object = "SystemFont_Shadow_Large", shadow = true },
        heading = { object = "SystemFont_Shadow_Med1", shadow = true },
        bar = { object = "SystemFont_Shadow_Small", shadow = true },
        number = { object = "SystemFont_Shadow_Small", shadow = true },
        button = { object = "SystemFont_Shadow_Small2", shadow = true },
        sign = { object = "SystemFont_Shadow_Small2", shadow = true },
        hud = { object = "SystemFont_Shadow_Med1", shadow = true },
    },
    header = {
        plate = { game = "Interface\\DialogFrame\\UI-DialogBox-Header", width = 250, height = 62, y = 14,
            room = 0.41 }, -- the share of the width with room for words; a longer title makes it wider
        centered = true, titleX = 0, titleY = -4, closeX = -20, closeY = -20, collapseX = -38,
    },
    headerArt = {
        close = { size = 26, normal = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Up" },
            pressed = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Down" } },
        dismiss = { size = 20, normal = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Up" },
            pressed = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Down" } },
        collapse = { size = 26, normal = { game = "Interface\\Buttons\\UI-Panel-CollapseButton-Up" },
            pressed = { game = "Interface\\Buttons\\UI-Panel-CollapseButton-Down" } },
        expand = { size = 26, normal = { game = "Interface\\Buttons\\UI-Panel-ExpandButton-Up" },
            pressed = { game = "Interface\\Buttons\\UI-Panel-ExpandButton-Down" } },
        shine = { game = "Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight", blend = "ADD" },
    },
    headerButtonText = { normal = "textMuted", hover = "title" },
    buttonText = { normal = "title", hover = "text", pressed = "text", disabled = "textMuted" },
    surfaces = {
        window = dialog("UI-DialogBox-Border"),
        toast = dialog("UI-DialogBox-Border"),
        content = { backdrop = { bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 }, color = { 0.03, 0.02, 0.01, 0.80 },
            borderColor = { 0.60, 0.56, 0.50 } } },
        slot = { -- the file has room around the frame
            { game = "Interface\\Buttons\\UI-Quickslot2", inset = -13, layer = "ARTWORK" },
            { game = "Interface\\Buttons\\ButtonHilight-Square", blend = "ADD", layer = "ARTWORK",
                when = { hover = true } },
            { game = "Interface\\Buttons\\UI-Quickslot-Depress", layer = "ARTWORK", when = { pressed = true } },
        },
        label = {},
        row = { { game = HIGHLIGHT, blend = "ADD", alpha = 0.7, when = { hover = true }, inset = { -4, -4, 0, 0 } } },
        button = {
            { game = "Interface\\Buttons\\UI-Panel-Button-Up", coords = BUTTON,
                when = { normal = true, hover = true } },
            { game = "Interface\\Buttons\\UI-Panel-Button-Down", coords = BUTTON, when = { pressed = true } },
            { game = "Interface\\Buttons\\UI-Panel-Button-Disabled", coords = BUTTON, when = { disabled = true } },
            { game = "Interface\\Buttons\\UI-Panel-Button-Highlight", coords = BUTTON, blend = "ADD",
                when = { hover = true } },
        },
        headerButton = {},
        checkbox = { -- the file has room around the box
            { game = "Interface\\Buttons\\UI-CheckBox-Up", inset = -4 },
            { game = "Interface\\Buttons\\UI-CheckBox-Highlight", inset = -4, blend = "ADD",
                when = { hover = true, checkedHover = true } },
            { game = "Interface\\Buttons\\UI-CheckBox-Check", inset = -4,
                when = { checked = true, checkedHover = true } },
        },
        radio = { -- the ring, the dot and the light on one file
            { game = RADIO, coords = { 0, 0.25, 0, 1 } },
            { game = RADIO, coords = { 0.25, 0.5, 0, 1 }, when = { checked = true, checkedHover = true } },
            { game = RADIO, coords = { 0.5, 0.75, 0, 1 }, blend = "ADD",
                when = { hover = true, checkedHover = true } },
        },
    },
    divider = { game = "Interface\\ClassTrainerFrame\\UI-ClassTrainer-HorizontalBar",
        coords = { 0.06, 1, 2 / 64, 11 / 64 }, height = 7, reach = 6 },
    flash = { game = "Interface\\QuestFrame\\UI-QuestLogTitleHighlight", blend = "ADD" },
    numbers = {
        row = { disc = RED_DISC, scale = DISC_SCALE, color = "title" },
        pin = { disc = RED_DISC, scale = DISC_SCALE, color = { 1, 0.82, 0 } },
        now = { disc = GOLD_DISC, scale = DISC_SCALE, color = { 0.12, 0.05, 0 } },
    },
    bars = {
        xp = { fill = { game = BAR }, border = "border" },
        chart = { fill = { game = BAR }, border = "border" },
    },
    map = {
        line = { 1, 0.82, 0 }, ride = { 0.80, 0.90, 1 }, rim = { 0.10, 0.05, 0.02, 0.8 }, rimWidth = 2.5,
        now = 4, later = 2.5,
        dot = { file = "Dot" }, chevron = { file = "Chevron", color = { 1, 0.95, 0.75 } }, area = { file = "Area" },
        glow = { game = "Interface\\WorldMap\\UI-QuestPoi-IconGlow", blend = "ADD" }, glowScale = 2,
    },
})
