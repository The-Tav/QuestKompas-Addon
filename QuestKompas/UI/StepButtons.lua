-- Two buttons beside the arrow: one uses the item the next step takes, one targets the creature or the
-- person it is about. They can have keys of their own, see Bindings.xml. What they do is in
-- Logic/StepHelp.lua.
--
-- The game only lets an addon use items and choose targets through its protected buttons, and those
-- cannot be moved, shown, hidden or given something else to do in combat. So everything about them waits
-- until the fight is over. A frame that a protected one is anchored to becomes protected as well, and
-- the arrow has to come and go in combat. So the buttons stand on the screen by themselves, at the
-- place where the arrow is, and are moved after it.

local _, ns = ...
local StepButtons = ns.NewModule("StepButtons")

local L, Theme, Util = ns.L, ns.Theme, ns.Util

StepButtons.CHECK_SECONDS = 0.2
StepButtons.SIZE = 34
StepButtons.ASIDE = 66             -- from the middle of the arrow to the middle of a button
StepButtons.NEAR_YARDS = 250       -- this close to the stop there is somebody to target
StepButtons.FAR_YARDS = 300        -- and from here there is not

local BINDING = "CLICK %s:LeftButton"

local item, target                 -- the buttons, once they could be made
local driver
local sinceCheck = math.huge
local near = false

--- The names the game's key bindings show. From ADDON_LOADED, before the game makes its list of them.
function StepButtons.NameKeys()
    _G.BINDING_HEADER_QUESTKOMPAS = L.TITLE
    _G["BINDING_NAME_" .. BINDING:format("QuestKompasItemButton")] = L.BINDING_ITEM
    _G["BINDING_NAME_" .. BINDING:format("QuestKompasTargetButton")] = L.BINDING_TARGET
end

--- Opens the game's key bindings at ours.
local function chooseKeys()
    local settings = _G.Settings
    if settings and settings.OpenToCategory and settings.KEYBINDINGS_CATEGORY_ID and not InCombatLockdown() then
        settings.OpenToCategory(settings.KEYBINDINGS_CATEGORY_ID, L.TITLE)
    end
end

local function openMenu(button)
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        chooseKeys()
        return
    end
    MenuUtil.CreateContextMenu(button, function(_, root)
        root:CreateTitle(L.TITLE)
        root:CreateButton(L.STEPBUTTON_CHOOSE, chooseKeys)
        root:CreateButton(L.STEPBUTTON_HIDE, function() ns.Settings.Set(button.setting, false) end)
    end)
end

---@return string? key as the game writes it, short
local function keyOf(button)
    local key = GetBindingKey(button.binding)
    return key and GetBindingText(key, true) or nil
end

local function showTooltip(button)
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    if button == item then
        GameTooltip:SetItemByID(button.itemId)
    else
        GameTooltip:SetText(L.TARGET_BUTTON, 1, 1, 1)
        for _, name in ipairs(button.names) do
            GameTooltip:AddLine(name)
        end
    end
    if keyOf(button) then
        GameTooltip:AddLine(L.STEPBUTTON_KEY:format(keyOf(button)))
    end
    GameTooltip:AddLine(Theme.Bright("hint", keyOf(button) and L.TOOLTIP_STEP or L.STEPBUTTON_MORE))
    GameTooltip:Show()
end

---@param setting string what turns it on and off
local function newButton(name, setting)
    local button = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
    button:SetSize(StepButtons.SIZE, StepButtons.SIZE)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(20) -- over the arrow, which takes clicks all around it
    button:SetClampedToScreen(true)
    button:RegisterForClicks("AnyDown", "AnyUp") -- the game picks the one the player has chosen for keys
    button.binding, button.setting = BINDING:format(name), setting
    button.slot = Theme.Slot(button)
    button:SetScript("PostClick", function(self, mouseButton, down)
        self.slot:SetState(down and "pressed" or self.hovered and "hover" or "normal")
        if mouseButton == "RightButton" and not down then
            openMenu(self)
        end
    end)
    button:SetScript("OnEnter", function(self)
        self.hovered = true
        self.slot:SetState("hover")
        showTooltip(self)
    end)
    button:SetScript("OnLeave", function(self)
        self.hovered = false
        self.slot:SetState("normal")
        GameTooltip_Hide()
    end)
    button:SetScript("OnHide", function(self)
        if self.hovered then
            self:GetScript("OnLeave")(self)
        end
    end)
    button:Hide()
    return button
end

--- Gives a button something to do; only out of combat.
---@param kind string? the type of a protected button, nil for nothing
local function assign(button, kind, attribute, value)
    if button.kind ~= kind or button.value ~= value then
        button.kind, button.value = kind, value
        button:SetAttribute(attribute, value)
        button:SetAttribute("type1", kind) -- the left button and the key; the right one is ours
    end
end

local function inInstance()
    local inside, kind = IsInInstance()
    return inside and kind ~= "none"
end

--- Whether the player is where the creatures or people of a step are. Somebody who walks around can be
--- anywhere on their round, and targeting them is the quickest way to find them.
local function isNear(entry)
    local player = ns.Zones.GetPlayerPosition()
    if not player then
        return false
    end
    local limit = near and StepButtons.FAR_YARDS or StepButtons.NEAR_YARDS
    local place, onTheWay = ns.Trail.NextPlace(player, entry)
    for _, spot in ipairs(not onTheWay and ns.Area.Round(entry) or { place }) do
        if spot.continent == player.continent
            and Util.Distance(player.wx, player.wy, spot.wx, spot.wy) <= limit then
            return true
        end
    end
    return not onTheWay and ns.Area.Look(entry, player, GetTime())
end

local function showCooldown()
    local start, duration = C_Container.GetItemCooldown(item.itemId)
    if start and not (issecretvalue and (issecretvalue(start) or issecretvalue(duration))) then
        item.slot:SetCooldown(start, duration)
    end
end

--- What the buttons do and whether they are there; only out of combat.
local function refresh()
    local entry = ns.Planner.GetTop()
    if ns.Settings.Get("hideInInstance") and inInstance() then
        entry = nil
    end
    local arrow = ns.Settings.Get("showArrow") == true -- without it only their keys are left

    local itemId, count
    if entry and ns.Settings.Get("itemButton") then
        itemId, count = ns.StepHelp.Item(entry)
    end
    assign(item, itemId and "item" or nil, "item", itemId and "item:" .. itemId or nil)
    if itemId then
        if itemId ~= item.itemId then
            item.slot:SetIcon(C_Item.GetItemIconByID(itemId) or "addon")
        end
        item.itemId = itemId
        item.slot:SetCount(count)
        item.slot:SetKey(keyOf(item))
        showCooldown()
    end
    item:SetShown(arrow and itemId ~= nil)

    local names = entry and ns.Settings.Get("targetButton") and ns.StepHelp.Names(entry) or {}
    local macro = ns.StepHelp.Macro(names)
    assign(target, macro and "macro" or nil, "macrotext", macro)
    near = macro ~= nil and arrow and isNear(entry)
    if near then
        target.names = names
        target.slot:SetKey(keyOf(target))
    end
    target:SetShown(near)
end

--- Puts the buttons where the arrow is now; only out of combat.
local function place()
    local arrow = ns.Arrow.Get()
    local x, top = arrow:GetCenter(), arrow:GetTop()
    local scale = arrow:GetScale()
    if not x or not top or (x == driver.x and top == driver.top and scale == driver.scale) then
        return
    end
    driver.x, driver.top, driver.scale = x, top, scale
    for side, button in pairs({ [-1] = target, [1] = item }) do
        button:SetScale(scale)
        button:ClearAllPoints()
        button:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x + side * StepButtons.ASIDE, top - ns.Arrow.HEIGHT / 2)
    end
end

local function onUpdate(_, delta)
    sinceCheck = sinceCheck + delta
    if InCombatLockdown() then
        if sinceCheck >= StepButtons.CHECK_SECONDS and item and item:IsShown() then
            sinceCheck = 0
            showCooldown()
        end
        return
    end
    if not item then
        item = newButton("QuestKompasItemButton", "itemButton")
        target = newButton("QuestKompasTargetButton", "targetButton")
        target.slot:SetIcon("target")
    end
    place()
    if sinceCheck >= StepButtons.CHECK_SECONDS then
        sinceCheck = 0
        refresh()
    end
end

function StepButtons.Create()
    if not driver then
        driver = CreateFrame("Frame", "QuestKompasStepButtons", UIParent)
        driver:SetScript("OnUpdate", onUpdate)
    end
end

--- Looks again right away, e.g. after a change of the settings.
function StepButtons.Refresh()
    sinceCheck = math.huge
end
