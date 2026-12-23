-- Marks the items in the bags that a quest needs, and says in their tooltip which one.
--
-- The game draws a yellow frame round its own quest items, with a "!" when the item begins a quest.
-- The same frame goes round the ordinary things a quest in the log asks for. What a later quest will
-- ask for gets the one with the "!" in grey, for a quest that is still to come. (A plain grey frame
-- would not be seen: the game puts one round every common item.) What the game has marked itself is
-- left as it is.
--
-- The bags are the game's own. They are only read: our frames hang on the buttons, but nothing is
-- written to them, and we look only after the game has put the items in place.

local _, ns = ...
local BagMarks = ns.NewModule("BagMarks")

local L, Theme, Steps, QuestItems = ns.L, ns.Theme, ns.Steps, ns.QuestItems

BagMarks.QUESTS = 3 -- named in a tooltip; the rest are counted

-- The place and size of the game's own mark, see ContainerFrameItemButtonTemplate.
local WIDTH, HEIGHT = 37, 38
local BORDER, BANG = "Interface\\ContainerFrame\\UI-Icon-QuestBorder", "Interface\\ContainerFrame\\UI-Icon-QuestBang"
local ART = { now = BORDER, starts = BANG, later = BANG }

local marks = setmetatable({}, { __mode = "k" }) -- [item button] = texture
local bags -- the game's bag windows, once hooked

local function markFor(button)
    local mark = marks[button]
    if not mark then
        mark = button:CreateTexture(nil, "OVERLAY", nil, 2)
        mark:SetSize(WIDTH, HEIGHT)
        mark:SetPoint("TOP")
        marks[button] = mark
    end
    return mark
end

--- Whether the item in a slot gets a mark, and which.
---@return string? reason a key of ART
local function reasonFor(bag, slot)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if not info or not info.itemID then
        return nil
    end
    local quest = C_Container.GetContainerItemQuestInfo(bag, slot)
    if quest and (quest.isQuestItem or quest.questID) then
        return nil -- the game marks it
    end
    return QuestItems.Reason(info.itemID, info.itemName)
end

local function update(bagFrame)
    local on = ns.Settings.Get("questItems")
    for _, button in bagFrame:EnumerateValidItems() do
        local reason = on and reasonFor(button:GetBagID(), button:GetID()) or nil
        if reason then
            local mark = markFor(button)
            mark:SetTexture(ART[reason])
            mark:SetDesaturated(reason == "later")
            mark:Show()
        elseif marks[button] then
            marks[button]:Hide()
        end
    end
end

--- Looks at the open bags again, e.g. when the quest log changed.
function BagMarks.Refresh()
    for _, bagFrame in ipairs(bags or {}) do
        if bagFrame:IsShown() then
            update(bagFrame)
        end
    end
end

-- Tooltip -------------------------------------------------------------------------------------------

local function addLines(tooltip, needs, text)
    for index = 1, math.min(#needs, BagMarks.QUESTS) do
        local need = needs[index]
        local title = Theme.Say(Theme.DifficultyColor(Steps.Level(need)), Steps.Title(need))
        if need.have and need.count and need.count > 0 then
            title = L.ITEM_COUNT:format(title, need.have, need.count)
        end
        tooltip:AddLine(text:format(title), 1, 1, 1, true)
    end
    if #needs > BagMarks.QUESTS then
        tooltip:AddLine(L.ITEM_MORE:format(#needs - BagMarks.QUESTS), 1, 1, 1, true)
    end
end

--- Adds which quests need the item a tooltip is about.
function BagMarks.Describe(tooltip, itemId)
    if not ns.Settings.Get("questItems") or type(itemId) ~= "number" then
        return
    end
    local needs = QuestItems.Now(itemId, C_Item.GetItemInfo and C_Item.GetItemInfo(itemId) or nil)
    if needs then
        addLines(tooltip, needs, L.ITEM_NEEDED)
        return
    end
    needs = QuestItems.Later(itemId)
    if needs then
        addLines(tooltip, needs, L.ITEM_NEEDED_LATER)
    end
end

--- Hooks the game's bags and tooltips. Safe to call more than once.
function BagMarks.Initialize()
    if bags then
        return
    end
    bags = {}
    if ContainerFrameCombinedBags then
        bags[1] = ContainerFrameCombinedBags
    end
    for _, bagFrame in ipairs(ContainerFrameContainer and ContainerFrameContainer.ContainerFrames or {}) do
        bags[#bags + 1] = bagFrame
    end
    for _, bagFrame in ipairs(bags) do
        if bagFrame.UpdateItems and bagFrame.EnumerateValidItems then
            hooksecurefunc(bagFrame, "UpdateItems", update)
        end
    end
    if TooltipDataProcessor and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
            local itemId = data and data.id
            if itemId and not (issecretvalue and issecretvalue(itemId)) then
                BagMarks.Describe(tooltip, itemId)
            end
        end)
    end
    QuestItems.OnChange(BagMarks.Refresh)
end
