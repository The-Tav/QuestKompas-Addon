-- Look and feel shared by every QuestKompas frame. This file is the machinery: it keeps the theme
-- in use, puts its art, fonts and colours on frames, and has the small widget builders. The themes
-- themselves are tables in UI/Themes/, one file each; UI/Themes/Classic.lua describes the fields.
--
-- The window is built like the game's own quest log: a sunken field with plain lines of text, icons
-- the player knows from the game, and a row of buttons under it. The icons are the game's own files
-- and the same in every theme.
--
-- The player can change theme at any time without a reload. So nothing outside this file remembers
-- a colour, a font or a size: whoever builds a frame asks for things by name ("textMuted",
-- "title", "content") and passes Theme.Dress a function that puts the look on. It runs at once and
-- again after every change.

local addonName, ns = ...
local Theme = ns.NewModule("Theme")

local L = ns.L

Theme.DEFAULT = "classic"

local MEDIA = "Interface\\AddOns\\" .. addonName .. "\\Media\\"
local FALLBACK_FONT = "GameFontNormalSmall"

--- What the theme in use says. The tables stay the same ones when the theme changes, only their
--- contents are replaced, so a file can keep a local reference.
Theme.colors = {}   -- name -> { r, g, b, a? }, 0-1
Theme.metrics = {}  -- sizes in UI units

local themes, order = {}, {}
local spec                     -- the theme in use
local dressers = {}

--- Colours for text on the game's own dark tooltips and over the world, the same in every theme.
local BRIGHT = {
    gold = { 1, 0.82, 0 },
    hint = { 0.10, 1, 0.10 },  -- what a click does, green as in the game's own tooltips
    warn = { 1, 0.50, 0.25 },
}

local function code(color)
    return ("|cff%02x%02x%02x"):format(color[1] * 255 + 0.5, color[2] * 255 + 0.5, color[3] * 255 + 0.5)
end

-- The themes ----------------------------------------------------------------------------------------

---@param key string saved in the settings; never change it
---@param theme table see UI/Themes/Classic.lua
function Theme.Register(key, theme)
    theme.key = key
    themes[key] = theme
    order[#order + 1] = key
end

---@return string[] keys in the order they are offered
function Theme.Keys()
    return order
end

---@return table? the theme's own table
function Theme.Get(key)
    return themes[key]
end

---@return string key of the theme in use
function Theme.Current()
    return spec and spec.key
end

--- The whole name or the start of it, as typed after /qk theme.
---@return string? key
function Theme.Find(text)
    text = ns.Util.Lower(text)
    for _, key in ipairs(order) do
        local name = ns.Util.Lower(L[themes[key].name])
        if key == text or name:find(text, 1, true) == 1 or key:find(text, 1, true) == 1 then
            return key
        end
    end
end

local function replace(target, source)
    for key in pairs(target) do
        target[key] = nil
    end
    for key, value in pairs(source) do
        target[key] = value
    end
end

--- Puts a theme on everything that exists, and on everything made from now on. Also for the theme in
--- use, when the size of a pixel changed.
---@param key string? an unknown key gives the default theme
function Theme.Apply(key)
    spec = themes[key] or themes[Theme.DEFAULT]
    if spec.Prepare then
        spec:Prepare() -- colours that depend on the character
    end
    replace(Theme.colors, spec.colors)
    replace(Theme.metrics, spec.metrics)
    for _, dress in ipairs(dressers) do
        dress()
    end
end

--- Runs `dress` now and after every change of theme.
function Theme.Dress(dress)
    dressers[#dressers + 1] = dress
    dress()
end

--- The width of the text in the main window, inside its field.
function Theme.InnerWidth()
    return Theme.metrics.width - 2 * (Theme.metrics.padding + Theme.metrics.inset)
end

--- What the theme says about a part of the UI, e.g. Theme.Part("header"), or about a piece of it, e.g.
--- Theme.Part("surfaces", "button"). What a theme leaves out is as in Classic; `false` means that it
--- has none.
function Theme.Part(name, piece)
    local own, base = spec[name], themes[Theme.DEFAULT][name]
    if own == nil then
        own = base
    end
    if piece == nil then
        return own
    end
    if own and own[piece] ~= nil then
        return own[piece]
    end
    return own and base[piece]
end

-- Colours --------------------------------------------------------------------------------------------

---@param color string|table a name in Theme.colors, or { r, g, b, a? }
local function resolve(color)
    return type(color) == "table" and color or Theme.colors[color] or Theme.colors.text
end

--- Text in a colour of the theme, for our own windows.
---@param color string|table name in Theme.colors, or { r, g, b }
function Theme.Say(color, text)
    return code(resolve(color)) .. text .. "|r"
end

--- Text for a tooltip or over the world, where the background is not the theme's.
---@param name string a name in BRIGHT
function Theme.Bright(name, text)
    return code(BRIGHT[name]) .. text .. "|r"
end

-- The colours the game gives a quest's name by its level (QuestDifficultyColors), and from how many
-- levels above the player each is used. Below the last one a quest is grey.
local DIFFICULTY = {
    { 5, { 1, 0.10, 0.10 } },
    { 3, { 1, 0.50, 0.25 } },
    { -4, { 1, 0.82, 0 } },
}
local EASY, GREY = { 0.25, 0.75, 0.25 }, { 0.50, 0.50, 0.50 }

--- The colour of a quest's name by its level, like in the game's quest log.
---@param level number? of the quest; nil for what is not a quest
---@return table { r, g, b }
function Theme.DifficultyColor(level)
    local state = ns.PlayerState.state
    local above = (level or state.level) - state.level
    for _, step in ipairs(DIFFICULTY) do
        if above >= step[1] then
            return step[2]
        end
    end
    return -above <= state.trivialRange and EASY or GREY
end

--- The same for our own windows; a theme on light paper writes all names in ink instead.
function Theme.QuestColor(level)
    return Theme.Part("difficulty") and Theme.DifficultyColor(level) or Theme.colors.title
end

-- Textures ----------------------------------------------------------------------------------------------

---@param color string|table
---@param alpha number? overrides the colour's own
function Theme.Paint(texture, color, alpha)
    color = resolve(color)
    texture:SetColorTexture(color[1], color[2], color[3], alpha or color[4] or 1)
end

function Theme.Tint(texture, color, alpha)
    color = resolve(color)
    texture:SetVertexColor(color[1], color[2], color[3], alpha or color[4] or 1)
end

function Theme.SetTextColor(fontString, color)
    color = resolve(color)
    fontString:SetTextColor(color[1], color[2], color[3], color[4] or 1)
end

--- Puts a piece of art on a texture. A piece is one of
---   { file = "Dot" }                    from Media/, drawn by scripts/make_art.py
---   { game = "Interface\\..." }         a file of the game
---   { solid = true }                    plain colour
--- with any of: color and alpha, coords = { left, right, top, bottom }, slice = margin (the corners
--- keep their size), tile = true (repeated, not stretched), blend = "ADD", grey = true (colour removed first).
---@param color string|table? overrides the piece's own colour
function Theme.SetArt(texture, art, color)
    color = resolve(color or art.color or { 1, 1, 1 })
    local at = art.coords
    texture:ClearTextureSlice()
    texture:SetTexCoord(at and at[1] or 0, at and at[2] or 1, at and at[3] or 0, at and at[4] or 1)
    if art.solid then
        texture:SetColorTexture(1, 1, 1, 1)
    else
        local wrap = art.tile and "REPEAT" or nil
        texture:SetTexture(art.game or MEDIA .. art.file, wrap, wrap)
        if art.slice then
            texture:SetTextureSliceMargins(art.slice, art.slice, art.slice, art.slice)
        end
    end
    texture:SetHorizTile(art.tile == true)
    texture:SetVertTile(art.tile == true)
    texture:SetBlendMode(art.blend or "BLEND")
    texture:SetDesaturated(art.grey == true)
    texture:SetVertexColor(color[1], color[2], color[3], art.alpha or color[4] or 1)
end

--- A texture with a piece of art that the theme chooses.
---@param choose fun(): table the piece, asked again when the theme changes
function Theme.Art(parent, layer, choose, color)
    local texture = parent:CreateTexture(nil, layer)
    Theme.Dress(function() Theme.SetArt(texture, choose(), color) end)
    return texture
end

-- Icons --------------------------------------------------------------------------------------------------

--- A square on one of the game's icon sheets: `size` pixels wide, at x and y pixels.
local function at(file, width, height, size, x, y)
    return { game = file, coords = { x / width, (x + size) / width, y / height, (y + size) / height } }
end

--- The minimap's own icons: column and row on their sheet.
local function minimap(column, row)
    return at("Interface\\Minimap\\ObjectIcons", 256, 256, 32, column * 32, row * 32)
end

local TRACKING = "Interface\\Minimap\\Tracking\\"

-- What each icon is. They are the ones the player already knows the meaning of.
local ICONS = {
    turnin = minimap(2, 1),        -- the yellow question mark
    pickup = minimap(1, 1),        -- the yellow exclamation mark
    objective = at("Interface\\QuestFrame\\QuestTypeIcons", 128, 64, 18, 36, 18), -- crossed swords
    farm = minimap(7, 6),          -- the skull
    target = { game = "Interface\\Icons\\Ability_Hunter_SniperShot", coords = { 0.08, 0.92, 0.08, 0.92 } },
    flightpath = minimap(4, 2),    -- the winged boot
    boat = at("Interface\\Minimap\\POIIcons", 256, 512, 18, 90, 180), -- the anchor
    portal = { game = "Interface\\Icons\\Spell_Arcane_PortalStormWind", coords = { 0.08, 0.92, 0.08, 0.92 } },
    hearth = minimap(6, 2),        -- the Hearthstone
    dungeon = { game = "Interface\\Minimap\\Dungeon" },
    train = minimap(3, 2),
    repair = { game = TRACKING .. "Repair" },
    sell = minimap(0, 2),
    food = minimap(5, 2),
    ammo = { game = TRACKING .. "Ammunition" },
    log = { game = "Interface\\Icons\\INV_Misc_Book_08", coords = { 0.08, 0.92, 0.08, 0.92 } }, -- the quest log's book
    group = at("Interface\\QuestFrame\\QuestTypeIcons", 128, 64, 18, 18, 18),
    done = { game = "Interface\\RaidFrame\\ReadyCheck-Ready" },
    addon = { game = "Interface\\Icons\\INV_Misc_Map02", coords = { 0.08, 0.92, 0.08, 0.92 } },
}
ICONS.drink = ICONS.food

---@param icon string a key of ICONS; kinds of steps are names of icons too
function Theme.SetIcon(texture, icon)
    Theme.SetArt(texture, ICONS[icon] or ICONS.objective)
end

---@return table texture
function Theme.Icon(parent, layer, icon, size)
    local texture = parent:CreateTexture(nil, layer)
    texture:SetSize(size, size)
    Theme.SetIcon(texture, icon)
    return texture
end

--- The icon for a leg that is not walked, from ns.Travel or as the mode of a piece of the way.
---@param how table|string|nil
---@return string? icon
function Theme.RideIcon(how)
    local mode = type(how) == "table" and (how.hearth and "hearth" or how.transport or "fly") or how
    if not mode then
        return nil
    end
    return mode == "fly" and "flightpath" or (mode == "hearth" or mode == "portal") and mode or "boat"
end

-- Surfaces ------------------------------------------------------------------------------------------------

--- One pixel of the screen in the frame's own units, so a thin line is never blurred or lost.
local function pixel(frame)
    return PixelUtil and PixelUtil.GetNearestPixelSize(1, frame:GetEffectiveScale(), 1) or 1
end

-- The corners that hold a layer: the whole frame, a strip along one edge, or a square in a corner.
local CORNERS = {
    ALL = { "TOPLEFT", "BOTTOMRIGHT" },
    TOP = { "TOPLEFT", "TOPRIGHT" },
    BOTTOM = { "BOTTOMLEFT", "BOTTOMRIGHT" },
    LEFT = { "TOPLEFT", "BOTTOMLEFT" },
    RIGHT = { "TOPRIGHT", "BOTTOMRIGHT" },
    TOPLEFT = { "TOPLEFT" },
    TOPRIGHT = { "TOPRIGHT" },
    BOTTOMLEFT = { "BOTTOMLEFT" },
    BOTTOMRIGHT = { "BOTTOMRIGHT" },
}

--- Gives a frame the background and border of a part of the theme. The part is a list of layers,
--- drawn in order, and may have a `backdrop` in the game's own format under them. The frame must be
--- made with the "BackdropTemplate". A layer is a piece of art (Theme.SetArt) with
---   inset = n or { left, right, top, bottom }   how far inside the frame; negative is outside
---   pixels = n                                  the same in pixels of the screen, for thin lines
---   edge = "TOP", size = n                      only a strip along that edge, this thick (one pixel
---                                               when left out), or with "TOPLEFT" a square there
---   layer, level                                draw layer, "BACKGROUND" when left out
---   fades = true                                follows the player's setting for the background
---   when = { state = true, ... }                only in these states ("normal" is the plain one)
---@param part string name of the part
---@param other string? the part to use when the theme says nothing about the first
---@return table surface
function Theme.Surface(frame, part, other)
    local surface = { textures = {}, state = "normal", opacity = 1 }

    local function layers()
        return Theme.Part("surfaces", part) or other and Theme.Part("surfaces", other) or {}
    end

    local function color()
        for index, layer in ipairs(layers()) do
            local texture = surface.textures[index]
            local alpha = layer.alpha or resolve(layer.color or { 1, 1, 1 })[4] or 1
            Theme.Tint(texture, layer.color or { 1, 1, 1 }, alpha * (layer.fades and surface.opacity or 1))
            texture:SetShown(not layer.when or layer.when[surface.state] == true)
        end
        local backdrop = layers().backdrop
        if backdrop then
            local back, edge = resolve(backdrop.color or { 1, 1, 1 }), resolve(backdrop.borderColor or { 1, 1, 1 })
            frame:SetBackdropColor(back[1], back[2], back[3], (back[4] or 1) * surface.opacity)
            frame:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or 1)
        end
    end

    function surface:SetOpacity(opacity)
        self.opacity = opacity
        color()
    end

    function surface:SetState(state)
        if self.state ~= state then
            self.state = state
            color()
        end
    end

    Theme.Dress(function()
        local list = layers()
        frame:SetBackdrop(list.backdrop)
        for index, layer in ipairs(list) do
            local texture = surface.textures[index]
            if not texture then
                texture = frame:CreateTexture(nil, "BACKGROUND")
                surface.textures[index] = texture
            end
            Theme.SetArt(texture, layer)
            texture:SetDrawLayer(layer.layer or "BACKGROUND", layer.level or math.min(index, 7))
            texture:ClearAllPoints()
            local inset = layer.pixels and layer.pixels * pixel(frame) or layer.inset or 0
            local left, right, top, bottom = inset, inset, inset, inset
            if type(inset) == "table" then
                left, right, top, bottom = inset[1], inset[2], inset[3], inset[4]
            end
            local offsets = { TOPLEFT = { left, -top }, TOPRIGHT = { -right, -top },
                BOTTOMLEFT = { left, bottom }, BOTTOMRIGHT = { -right, bottom } }
            for _, corner in ipairs(CORNERS[layer.edge or "ALL"]) do
                texture:SetPoint(corner, offsets[corner][1], offsets[corner][2])
            end
            if layer.edge then -- where a strip runs from corner to corner, the anchors win
                local size = layer.size or pixel(frame)
                texture:SetSize(size, size)
            end
        end
        color()
        for index = #list + 1, #surface.textures do
            surface.textures[index]:Hide()
        end
    end)
    return surface
end

-- Text ------------------------------------------------------------------------------------------------------

-- The game's font objects have a font and a size of their own for each alphabet (Blizzard_Fonts_Shared), and in Chinese
-- the small ones are up to half as big again: 15 where English has 10. Our lines and bars have no room for that, so
-- there another object of the game stands in, one of 13. In Pixel's font the client for simplified Chinese has the
-- letters of English only.
local STAND_INS = {
    zhCN = { SystemFont_Shadow_Small = "SystemFont_Shadow_Small2", Number12Font_o1 = "SystemFont_Outline_Small" },
    zhTW = { SystemFont_Shadow_Small = "SystemFont_Med1", SystemFont_Shadow_Small2 = "SystemFont_Med1",
        Number12Font_o1 = "SystemFont_Outline_Small" },
}
local standIns = STAND_INS[ns.locale] or {}

--- The game's font object for a role in the theme.
---@param font string a name in the theme's `fonts`
local function fontObject(font)
    local name = Theme.Part("fonts", font).object
    return _G[standIns[name] or name] or _G[FALLBACK_FONT]
end

--- How tall the letters of a role are.
---@param font string a name in the theme's `fonts`
---@return number
function Theme.TextHeight(font)
    local _, height = fontObject(font):GetFont()
    return height or 11
end

---@param font string a name in the theme's `fonts`
---@param color string|table? "text" when left out
function Theme.Text(parent, font, color, justify)
    local text = parent:CreateFontString(nil, "OVERLAY")
    Theme.Dress(function()
        text:SetFontObject(fontObject(font))
        local shadow = Theme.Part("fonts", font).shadow
        text:SetShadowColor(0, 0, 0, shadow and (shadow == true and 1 or shadow) or 0)
        text:SetShadowOffset(1, -1)
        Theme.SetTextColor(text, color or "text")
        text:SetJustifyH(justify or "LEFT") -- a font object can bring its own
    end)
    return text
end

--- A heading in a window: the words, something about it to the right, and what the theme puts behind.
---@return table label with `text` and `info`
function Theme.Label(parent, words)
    local label = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    label.surface = Theme.Surface(label, "label")
    label.text = Theme.Text(label, "label", "listLabel")
    label.text:SetText(words or "")
    label.info = Theme.Text(label, "small", "textMuted", "RIGHT")
    label.info:SetPoint("RIGHT")
    Theme.Dress(function()
        label:SetHeight(Theme.metrics.labelHeight)
        label.text:ClearAllPoints()
        label.text:SetPoint("LEFT", Theme.metrics.labelX or 0, 0)
    end)
    return label
end

--- A line across a window's field.
---@return table texture; `reach` is how far it goes beyond the text at each side
function Theme.Divider(parent)
    local divider = parent:CreateTexture(nil, "ARTWORK")
    Theme.Dress(function()
        local art = Theme.Part("divider")
        divider.reach = art.reach or 0
        Theme.SetArt(divider, art)
        divider:SetSize(Theme.InnerWidth() + 2 * divider.reach, art.height or pixel(parent))
    end)
    return divider
end

-- Numbers ---------------------------------------------------------------------------------------------------

--- The number of a stop, the same in the list and on the map.
---@param where string "row", "pin" or "now" (the stop to go to first)
function Theme.Number(parent, size, where)
    local number = CreateFrame("Frame", nil, parent)
    number.disc = number:CreateTexture(nil, "BORDER")
    number.disc:SetPoint("CENTER")
    number.text = Theme.Text(number, "number", "text", "CENTER")
    number.text:SetPoint("CENTER", 0.5, 0)

    local function paint()
        local look = Theme.Part("numbers", where)
        number:SetSize(size, size)
        number.disc:SetShown(look.disc ~= nil)
        if look.disc then
            Theme.SetArt(number.disc, look.disc)
            number.disc:SetSize(size * look.scale, size * look.scale) -- the art has room around it
        end
        Theme.SetTextColor(number.text, look.color)
    end

    ---@param text number|string
    ---@param newSize number?
    ---@param newWhere string?
    function number:Set(text, newSize, newWhere)
        size, where = newSize or size, newWhere or where
        self.text:SetText(text)
        paint()
    end

    Theme.Dress(paint)
    return number
end

-- Bars ---------------------------------------------------------------------------------------------------------

--- A bar that shows a share, with room for a second, fainter stretch. Its owner sets the size with
--- SetBarSize.
---@param part string "xp" or "chart"
---@param color string|table colour of the fill
function Theme.Bar(parent, part, color)
    local bar = CreateFrame("Frame", nil, parent)
    bar.track = bar:CreateTexture(nil, "BACKGROUND")
    bar.track:SetAllPoints()
    bar.next = bar:CreateTexture(nil, "BORDER")
    bar.fill = bar:CreateTexture(nil, "ARTWORK")
    bar.edges = {}
    for index, edge in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local line = bar:CreateTexture(nil, "OVERLAY")
        bar.edges[index] = line
        if edge == "TOP" or edge == "BOTTOM" then
            line:SetPoint(edge .. "LEFT", -1, edge == "TOP" and 1 or -1)
            line:SetPoint(edge .. "RIGHT", 1, edge == "TOP" and 1 or -1)
            line:SetHeight(1)
        else
            line:SetPoint("TOP" .. edge, edge == "LEFT" and -1 or 1, 0)
            line:SetPoint("BOTTOM" .. edge, edge == "LEFT" and -1 or 1, 0)
            line:SetWidth(1)
        end
    end
    for _, stretch in ipairs({ bar.next, bar.fill }) do
        stretch:SetPoint("TOPLEFT")
        stretch:SetPoint("BOTTOMLEFT")
    end
    bar.share, bar.nextShare = 0, 0

    local function fit(texture, share)
        texture:SetWidth(math.max(0.01, bar:GetWidth() * math.min(1, share)))
        texture:SetShown(share > 0.003)
    end

    function bar:SetBarSize(width, height)
        self:SetSize(width, height)
        fit(self.fill, self.share)
        fit(self.next, self.nextShare)
    end

    function bar:SetShare(share)
        self.share = share
        fit(self.fill, share)
    end

    --- How far the fainter stretch reaches, counted from the left end too.
    function bar:SetNext(share)
        self.nextShare = share
        fit(self.next, share)
    end

    function bar:SetColor(newColor)
        color = newColor
        Theme.Tint(self.fill, color)
    end

    Theme.Dress(function()
        local style = Theme.Part("bars", part)
        Theme.SetArt(bar.track, { solid = true }, "track")
        Theme.SetArt(bar.fill, style.fill, color)
        Theme.SetArt(bar.next, style.fill, "xpBarNext")
        for _, line in ipairs(bar.edges) do
            line:SetShown(style.border ~= nil)
            if style.border then
                Theme.Paint(line, style.border)
            end
        end
        fit(bar.fill, bar.share)
        fit(bar.next, bar.nextShare)
    end)
    return bar
end

-- Animations ------------------------------------------------------------------------------------

--- Lets a region light up and fade out again when played.
---@return table animation group
function Theme.FlashAnimation(region, from, seconds)
    local group = region:CreateAnimationGroup()
    local alpha = group:CreateAnimation("Alpha")
    alpha:SetFromAlpha(from)
    alpha:SetToAlpha(0)
    alpha:SetDuration(seconds)
    alpha:SetSmoothing("OUT")
    group:SetToFinalAlpha(true)
    region:SetAlpha(0)
    return group
end

-- Buttons ------------------------------------------------------------------------------------------

local function showTooltip(owner, title, body)
    GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    GameTooltip:SetText(title, 1, 1, 1, 1, true)
    if body then
        GameTooltip:AddLine(body, 1, 0.82, 0, true) -- as on the game's own buttons
    end
    GameTooltip:Show()
end
Theme.ShowTooltip = showTooltip

--- The states of a button: "disabled", "pressed", "hover", "active" (switched on) and "normal".
local function addStates(button, surface, labelColors)
    function button:Refresh()
        local state = not self:IsEnabled() and "disabled" or self.pressed and "pressed"
            or self.hovered and "hover" or self.active and "active" or "normal"
        surface:SetState(state)
        local colors = labelColors()
        Theme.SetTextColor(self.label, colors[state] or colors.normal)
        self.label:SetPoint("CENTER", state == "pressed" and 1 or 0, state == "pressed" and -1 or 0)
    end
    button:SetScript("OnMouseDown", function(self)
        self.pressed = true
        self:Refresh()
    end)
    button:SetScript("OnMouseUp", function(self)
        self.pressed = false
        self:Refresh()
    end)
    button:SetScript("OnEnable", function(self) self:Refresh() end)
    button:SetScript("OnDisable", function(self) self:Refresh() end)
end

---@param tooltip string?
---@param onClick fun(self: table, mouseButton: string)
function Theme.Button(parent, text, tooltip, onClick)
    local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
    button:RegisterForClicks("LeftButtonUp")
    button.surface = Theme.Surface(button, "button")
    button.label = Theme.Text(button, "button", "text", "CENTER")
    button.label:SetText(text)
    addStates(button, button.surface, function() return Theme.Part("buttonText") end)

    function button:SetActive(active)
        self.active = active and true or false
        self:Refresh()
    end

    button:SetScript("OnEnter", function(self)
        self.hovered = true
        self:Refresh()
        if tooltip then
            showTooltip(self, text, tooltip)
        end
    end)
    button:SetScript("OnLeave", function(self)
        self.hovered, self.pressed = false, false
        self:Refresh()
        GameTooltip_Hide()
    end)
    button:SetScript("OnClick", onClick)
    Theme.Dress(function()
        button:SetHeight(Theme.metrics.buttonHeight)
        button:Refresh()
    end)
    return button
end

--- A box to tick, like those of the game's own lists. It only shows how things are; the click belongs to
--- the row it stands in.
---@param part string? "checkbox" when left out, or "radio" where only one of several can be chosen
function Theme.CheckBox(parent, part)
    local box = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    box.surface = Theme.Surface(box, part or "checkbox")

    ---@param checked boolean
    ---@param hovered boolean?
    function box:Set(checked, hovered)
        self.checked = checked
        self.surface:SetState(checked and (hovered and "checkedHover" or "checked") or hovered and "hover" or "normal")
    end

    Theme.Dress(function() box:SetSize(Theme.metrics.rowIcon, Theme.metrics.rowIcon) end)
    return box
end

local GLYPHS = { close = "×", collapse = "–", expand = "+", dismiss = "×" }

--- A small square button for the header (collapse, close) or a line to put away.
---@param kind string "close", "collapse" or "dismiss"; a theme can have art for it, else it is a sign
function Theme.HeaderButton(parent, kind, tooltipTitle, tooltip, onClick)
    local button = CreateFrame("Button", nil, parent, "BackdropTemplate")
    button:RegisterForClicks("LeftButtonUp")
    button.fill = Theme.Surface(button, "headerButton")
    button.art = button:CreateTexture(nil, "ARTWORK")
    button.art:SetPoint("CENTER")
    button.shine = button:CreateTexture(nil, "HIGHLIGHT")
    button.shine:SetPoint("CENTER")
    button.label = Theme.Text(button, "sign", "textMuted", "CENTER")
    addStates(button, button.fill, function() return Theme.Part("headerButtonText") end)

    local function dress()
        local all = Theme.Part("headerArt") or {}
        local art = all[kind]
        button:SetSize(Theme.metrics.headerButton, Theme.metrics.headerButton)
        button.label:SetText(GLYPHS[kind])
        button.label:SetShown(art == nil)
        button.art:SetShown(art ~= nil)
        button.shine:SetShown(art ~= nil and all.shine ~= nil)
        if art then
            Theme.SetArt(button.art, button.pressed and art.pressed or art.normal)
            button.art:SetSize(art.size, art.size)
            if all.shine then
                Theme.SetArt(button.shine, all.shine)
                button.shine:SetSize(art.size, art.size)
            end
        end
        button:Refresh()
    end
    for _, script in ipairs({ "OnMouseDown", "OnMouseUp" }) do
        button:SetScript(script, function(self)
            self.pressed = script == "OnMouseDown"
            dress()
        end)
    end
    button:SetScript("OnEnter", function(self)
        self.hovered = true
        self:Refresh()
        showTooltip(self, tooltipTitle, tooltip)
    end)
    button:SetScript("OnLeave", function(self)
        self.hovered, self.pressed = false, false
        dress()
        GameTooltip_Hide()
    end)
    button:SetScript("OnClick", onClick)

    --- Shows another sign, e.g. "expand" for "collapse".
    function button:SetGlyph(newKind)
        if kind ~= newKind then
            kind = newKind
            dress()
        end
    end

    Theme.Dress(dress)
    return button
end

-- Slots ------------------------------------------------------------------------------------------------

--- The look of the game's own action buttons for a button: an icon in a frame, how many there are and the
--- key it has. The button may be a protected one, which an addon cannot touch in combat. So all of this
--- stands on a frame of its own.
---@return table slot with SetIcon, SetCount, SetKey, SetCooldown and SetState ("normal", "hover", "pressed")
function Theme.Slot(button)
    local slot = CreateFrame("Frame", nil, button, "BackdropTemplate")
    slot:SetAllPoints()
    slot.icon = slot:CreateTexture(nil, "BACKGROUND")
    slot.icon:SetAllPoints()
    slot.surface = Theme.Surface(slot, "slot")
    slot.cooldown = CreateFrame("Cooldown", nil, slot, "CooldownFrameTemplate")
    slot.cooldown:SetAllPoints()
    slot.signs = CreateFrame("Frame", nil, slot) -- over the shade of the cooldown
    slot.signs:SetAllPoints()
    slot.signs:SetFrameLevel(slot.cooldown:GetFrameLevel() + 1)
    slot.count = Theme.Text(slot.signs, "bar", "hud", "RIGHT")
    slot.count:SetPoint("BOTTOMRIGHT", -1, 2)
    slot.key = Theme.Text(slot.signs, "bar", "hud", "RIGHT")
    slot.key:SetPoint("TOPRIGHT", -1, -2)

    ---@param icon string|number a name in ICONS, or a file of the game
    function slot:SetIcon(icon)
        Theme.SetArt(self.icon, ICONS[icon] or { game = icon, coords = { 0.08, 0.92, 0.08, 0.92 } })
    end

    ---@param count number? nothing is written for one
    function slot:SetCount(count)
        self.count:SetText(count and count > 1 and count or "")
    end

    ---@param key string? as the game writes it on its own buttons
    function slot:SetKey(key)
        self.key:SetText(key or "")
    end

    function slot:SetCooldown(start, duration)
        if duration > 0 then
            self.cooldown:SetCooldown(start, duration)
        else
            self.cooldown:Clear()
        end
    end

    function slot:SetState(state)
        self.surface:SetState(state)
    end
    return slot
end

-- Windows ---------------------------------------------------------------------------------------------

--- The top of a window: name and close button, laid out as the theme wants it.
---@param onClose fun()
---@param closeTooltip string
function Theme.Header(window, title, closeTitle, closeTooltip, onClose)
    local header = CreateFrame("Frame", nil, window)
    header:SetPoint("TOPLEFT")
    header:SetPoint("TOPRIGHT")
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")

    header.plate = header:CreateTexture(nil, "ARTWORK")
    header.title = Theme.Text(header, "heading", "heading")
    header.title:SetText(title)
    header.close = Theme.HeaderButton(header, "close", closeTitle, closeTooltip, onClose)

    Theme.Dress(function()
        local look, metrics = Theme.Part("header"), Theme.metrics
        header:SetHeight(metrics.headerHeight)
        header.plate:SetShown(look.plate ~= nil)
        window:SetClampRectInsets(0, 0, look.plate and look.plate.y or 0, 0) -- keeps the plate on the screen too
        if look.plate then
            Theme.SetArt(header.plate, look.plate)
            local needed = look.plate.room and header.title:GetStringWidth() / look.plate.room or 0
            header.plate:SetSize(math.max(look.plate.width, needed), look.plate.height)
            header.plate:ClearAllPoints()
            header.plate:SetPoint("TOP", look.plate.x or 0, look.plate.y or 0)
        end
        header.title:ClearAllPoints()
        if look.centered then
            header.title:SetPoint("CENTER", header, "TOP", look.titleX, look.titleY)
        else
            header.title:SetPoint("LEFT", header, "TOPLEFT", look.titleX, look.titleY)
        end
        header.close:ClearAllPoints()
        header.close:SetPoint("CENTER", header, "TOPRIGHT", look.closeX, look.closeY)
    end)
    return header
end

--- A window of its own with our header and a field for its `content`. Drag the header to move it; Esc closes it.
---@param name string global frame name
---@param pointKey string account setting that remembers where it stands
---@param place table? { point, relativePoint, x, y } until the player moves it; the middle when left out
function Theme.Window(name, title, pointKey, place)
    local window = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    window:SetFrameStrata("HIGH")
    window:SetClampedToScreen(true)
    window:SetMovable(true)
    window:EnableMouse(true)
    window.surface = Theme.Surface(window, "panel", "window")
    window.content = CreateFrame("Frame", nil, window, "BackdropTemplate")
    window.content.surface = Theme.Surface(window.content, "content")
    Theme.Dress(function()
        window.content:ClearAllPoints()
        window.content:SetPoint("TOPLEFT", Theme.metrics.padding, -Theme.metrics.headerHeight)
        window.content:SetPoint("BOTTOMRIGHT", -Theme.metrics.padding, Theme.metrics.bottom)
    end)
    local saved = ns.Settings.Get(pointKey)
    place = type(saved) == "table" and saved[1] and saved or place or { "CENTER", "CENTER", 0, 0 }
    window:SetPoint(place[1], UIParent, place[2], place[3], place[4])

    local header = Theme.Header(window, title, title, L.TOOLTIP_CLOSE_WINDOW, function() window:Hide() end)
    header:SetScript("OnDragStart", function() window:StartMoving() end)
    header:SetScript("OnDragStop", function()
        window:StopMovingOrSizing()
        local point, _, relativePoint, x, y = window:GetPoint(1)
        ns.Settings.Set(pointKey, { point, relativePoint, x, y })
    end)
    window.header = header

    if UISpecialFrames then
        UISpecialFrames[#UISpecialFrames + 1] = name -- Esc closes it
    end
    return window
end
