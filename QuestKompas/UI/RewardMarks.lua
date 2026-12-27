-- Marks on the rewards in the game's quest window: a coin on the one that sells for the most, when
-- the player has to choose, and a green arrow on a weapon that hits harder than their own. The
-- tooltip says it in words. Choosing is left to the player.
--
-- The window is the game's. It is only read: our marks hang on its buttons, and nothing is written to
-- them.

local _, ns = ...
local RewardMarks = ns.NewModule("RewardMarks")

local L, Theme, Rewards, Util = ns.L, ns.Theme, ns.Rewards, ns.Util

RewardMarks.TRIES = 10 -- while the game loads the items
RewardMarks.TRY_SECONDS = 0.3

-- The coin from the game's own window for rolling on loot; the arrow is the game's too, upside down.
local COIN = { file = "Interface\\Buttons\\UI-GroupLoot-Coin-Up", size = 20, corner = "BOTTOMLEFT", x = -5, y = -4 }
local ARROW = { file = "Interface\\Buttons\\UI-MicroStream-Green", size = 22, corner = "TOPLEFT", x = -6, y = 6,
    coords = { 0, 1, 1, 0 } }

local marks = {}      -- [reward button] = { coin, arrow, sells, new, own }
local attempt = 0     -- raised by each look, so that an old one stops asking

local function newMark(button, look)
    local mark = button:CreateTexture(nil, "OVERLAY", nil, 7)
    mark:SetTexture(look.file)
    mark:SetSize(look.size, look.size)
    mark:SetPoint(look.corner, button.Icon, look.corner, look.x, look.y)
    if look.coords then
        mark:SetTexCoord(unpack(look.coords))
    end
    mark:Hide()
    return mark
end

--- Says under the game's tooltip what the marks mean.
local function explain(button)
    local mark = marks[button]
    if not mark.sells and not mark.new or not button:IsShown() then
        return
    end
    if mark.new and mark.own > 0 then
        GameTooltip:AddLine(Theme.Bright("hint", L.REWARD_WEAPON:format(Util.FormatDecimal(mark.new, 1),
            Util.FormatDecimal(mark.own, 1))), 1, 1, 1, true)
    elseif mark.new then
        GameTooltip:AddLine(Theme.Bright("hint", L.REWARD_FIRST_WEAPON:format(Util.FormatDecimal(mark.new, 1))),
            1, 1, 1, true)
    end
    if mark.sells then
        GameTooltip:AddLine(Theme.Bright("gold", L.REWARD_SELLS), 1, 1, 1, true)
    end
    GameTooltip:Show()
end

local function markFor(button)
    local mark = marks[button]
    if not mark then
        mark = { coin = newMark(button, COIN), arrow = newMark(button, ARROW) }
        marks[button] = mark
        button:HookScript("OnEnter", explain)
    end
    return mark
end

--- The items in the window, and those the player chooses from.
---@return table[] items { button, link, count, usable }
---@return table[] choices
local function shownItems()
    local items, choices = {}, {}
    for _, button in ipairs(QuestInfoRewardsFrame.RewardButtons) do
        local kind = button:IsShown() and button.objectType == "item" and button.type
        local link = (kind == "choice" or kind == "reward") and GetQuestItemLink(kind, button:GetID())
        if link then
            local _, _, count, _, usable = GetQuestItemInfo(kind, button:GetID())
            local item = { button = button, link = link, count = count, usable = usable }
            items[#items + 1] = item
            if kind == "choice" then
                choices[#choices + 1] = item
            end
        end
    end
    return items, choices
end

local function clear()
    for _, mark in pairs(marks) do
        mark.sells, mark.new, mark.own = nil, nil, nil
        mark.coin:Hide()
        mark.arrow:Hide()
    end
end

local function look(tries)
    clear()
    if not ns.Settings.Get("rewardMarks") or not QuestInfoRewardsFrame:IsVisible() or QuestInfoFrame.questLog then
        return
    end
    local items, choices = shownItems()
    for _, item in ipairs(items) do
        local new, own = nil, nil
        if item.usable then
            new, own = Rewards.BetterWeapon(item.link)
        end
        if new then
            local mark = markFor(item.button)
            mark.new, mark.own = new, own
            mark.arrow:Show()
        end
    end
    local best, wait = Rewards.BestPrice(choices)
    if best then
        local mark = markFor(choices[best].button)
        mark.sells = true
        mark.coin:Show()
    elseif wait and tries > 1 then
        local mine = attempt
        C_Timer.After(RewardMarks.TRY_SECONDS, function()
            if mine == attempt then
                look(tries - 1)
            end
        end)
    end
end

--- Looks at the quest window once the game is done with it.
function RewardMarks.Refresh()
    if not QuestInfoRewardsFrame then
        return
    end
    attempt = attempt + 1
    local mine = attempt
    C_Timer.After(0, function()
        if mine == attempt then
            look(RewardMarks.TRIES)
        end
    end)
end

--- Hooks the game's quest window. Safe to call more than once.
function RewardMarks.Initialize()
    if not RewardMarks.hooked and QuestInfo_Display and QuestInfoRewardsFrame then
        RewardMarks.hooked = true
        hooksecurefunc("QuestInfo_Display", RewardMarks.Refresh)
        hooksecurefunc("QuestInfo_ShowRewards", RewardMarks.Refresh) -- only called by name for a change
    end
end
