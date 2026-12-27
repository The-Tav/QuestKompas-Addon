-- At a merchant: sells the grey items, repairs, and takes back what a quest still needs.
--
-- Selling and repairing are off until the player turns them on. Taking back is on: when something a
-- quest in the log needs, or something that begins a quest, has just been sold, whoever or whatever
-- sold it, it is bought back for the same money. Selling it once more during the same visit goes
-- through, so the player always has the last word. What a later quest asks for is only pointed out.
--
-- Holding Shift while opening the merchant leaves everything alone for that visit.
--
-- It also looks at what there is to buy. A merchant with only a few of a thing can be sold out: then it is not in
-- the window at all, and the route has to go on instead of pointing at them for ever.

local _, ns = ...
local Merchant = ns.NewModule("Merchant")

local L, Util = ns.L, ns.Util

Merchant.STEP_SECONDS = 0.3    -- between two looks at the bags while selling
Merchant.BATCH = 6             -- items sold per step; the server refuses too many at once
Merchant.PATIENCE_STEPS = 10   -- give up after this many steps in which nothing was sold
Merchant.SETTLE_SECONDS = 0.4  -- after a sale, until the bags show it
Merchant.BOUGHT_SECONDS = 2    -- after the player bought something, until the quest log and the route know

local LAST_BAG = 5             -- the backpack is bag 0, the reagent bag 5
local POOR = 0
local BUYBACK_SLOTS = 12

local visit                    -- everything about the merchant that is open now; nil when none is

--- "[Linen Cloth]" as the game links it, or the plain name.
local function linkOf(itemId)
    local name, link
    if C_Item and C_Item.GetItemInfo then
        name, link = C_Item.GetItemInfo(itemId)
    end
    return link or name or ns.Database.ItemName(itemId) or "?"
end

-- Selling -------------------------------------------------------------------------------------------

--- Bags the player has told the game not to sell junk from.
local function isSpared(bag)
    local container = C_Container
    if bag == 0 then
        return container.GetBackpackSellJunkDisabled ~= nil and container.GetBackpackSellJunkDisabled() == true
    end
    local flags = Enum and Enum.BagSlotFlags
    return container.GetBagSlotFlag ~= nil and flags ~= nil and flags.ExcludeJunkSell ~= nil
        and container.GetBagSlotFlag(bag, flags.ExcludeJunkSell) == true
end

--- Whether an item in the bags is grey, can be sold and is of no use to any quest.
---@param info table from C_Container.GetContainerItemInfo
---@return boolean
function Merchant.IsJunk(info)
    return info.quality == POOR and not info.hasNoValue and not ns.QuestItems.IsQuestKind(info.itemID)
        and not ns.QuestItems.Reason(info.itemID, info.itemName)
end

local function eachJunk(visitItem)
    for bag = 0, LAST_BAG do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        if slots > 0 and not isSpared(bag) then
            for slot = 1, slots do
                local info = C_Container.GetContainerItemInfo(bag, slot)
                if info and info.itemID and Merchant.IsJunk(info) then
                    visitItem(bag, slot, info)
                end
            end
        end
    end
end

local function isOpen(this)
    return visit == this and (MerchantFrame == nil or MerchantFrame:IsShown())
end

local function repair(this)
    if this.repaired or not ns.Settings.Get("autoRepair") or not CanMerchantRepair() then
        return
    end
    local cost, needed = GetRepairAllCost()
    this.repairCost = nil
    if not needed or not cost or cost <= 0 then
        return
    end
    if cost > GetMoney() then
        this.repairCost = cost -- perhaps after the grey items are sold
        return
    end
    RepairAllItems()
    this.repaired = cost
end

--- One line for all of it, when it is done.
local function report(this)
    if this.reported then
        return
    end
    this.reported = true
    local said = {}
    if this.sold > 0 then
        local money = ns.Town.Money(this.earned)
        said[#said + 1] = this.sold == 1 and L.MERCHANT_SOLD_ONE:format(money)
            or L.MERCHANT_SOLD:format(this.sold, money)
    end
    if this.repaired then
        said[#said + 1] = L.MERCHANT_REPAIRED:format(ns.Town.Money(this.repaired))
    elseif this.repairCost then
        said[#said + 1] = L.MERCHANT_REPAIR_POOR:format(ns.Town.Money(this.repairCost))
    end
    if #said > 0 then
        Util.Print(table.concat(said, " "))
    end
end

local function finish(this)
    repair(this)
    report(this)
end

--- Sells a few, waits for the server and looks again, until no grey item is left.
local function sellStep(this)
    if not isOpen(this) then
        return
    end
    if not ns.QuestItems.IsReady() then -- right after login: what quests need is still being read
        C_Timer.After(Merchant.STEP_SECONDS, function() sellStep(this) end)
        return
    end
    for key, item in pairs(this.selling) do
        local info = C_Container.GetContainerItemInfo(item.bag, item.slot)
        if not info or info.itemID ~= item.itemId then
            this.selling[key] = nil
            this.sold, this.earned, this.idle = this.sold + 1, this.earned + item.value, 0
        elseif not info.isLocked then
            this.selling[key] = nil -- refused; it is tried again below
        end
    end
    local sent, left = 0, next(this.selling) ~= nil
    this.idle = this.idle + 1
    if this.idle <= Merchant.PATIENCE_STEPS then
        eachJunk(function(bag, slot, info)
            left = true
            local key = bag .. ":" .. slot
            if sent < Merchant.BATCH and not info.isLocked and not this.selling[key] and not InCombatLockdown() then
                local price = select(11, C_Item.GetItemInfo(info.itemID)) or 0
                this.selling[key] = { bag = bag, slot = slot, itemId = info.itemID,
                    value = price * (info.stackCount or 1) }
                sent = sent + 1
                C_Container.UseContainerItem(bag, slot) -- sells, for as long as the merchant is open
            end
        end)
    else
        left = false
    end
    if left then
        C_Timer.After(Merchant.STEP_SECONDS, function() sellStep(this) end)
    else
        finish(this)
    end
end

-- Taking back ---------------------------------------------------------------------------------------

--- What the merchant can give back, the last thing sold last.
local function readBuyback()
    local list = {}
    for index = 1, GetNumBuybackItems() or 0 do
        local itemId = C_MerchantFrame.GetBuybackItemID(index)
        local _, _, _, count = GetBuybackItemInfo(index)
        list[index] = { itemId = itemId, count = count or 1 }
    end
    return list
end

local function same(a, b)
    return a and b and a.itemId == b.itemId and a.count == b.count
end

--- What was added to the end of the list. The game keeps the last twelve, so then the first ones fall out.
---@return table[] added
function Merchant.Added(before, after)
    if #after < #before then
        return {} -- something was bought back
    end
    for shift = 0, #before >= BUYBACK_SLOTS and #before or 0 do
        local fits = true
        for index = 1, #before - shift do
            if not same(before[index + shift], after[index]) then
                fits = false
                break
            end
        end
        if fits then
            local added = {}
            for index = #before - shift + 1, #after do
                added[#added + 1] = after[index]
            end
            return added
        end
    end
    return {}
end

--- How many of each item there are in the bags.
local function countItems()
    local counts = {}
    for bag = 0, LAST_BAG do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.itemID then
                counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
            end
        end
    end
    return counts
end

--- Whether the bags still hold as many as the quests in the log ask for.
local function hasEnough(itemId, name, left)
    local required = ns.QuestItems.Required(itemId, name)
    return required ~= nil and left >= required
end

---@return boolean bought false when the merchant no longer has it, or it costs more than the player has now
local function takeBack(sale)
    for index = GetNumBuybackItems() or 0, 1, -1 do
        if C_MerchantFrame.GetBuybackItemID(index) == sale.itemId then
            local price = select(3, GetBuybackItemInfo(index)) or 0
            if price > GetMoney() then
                return false
            end
            BuybackItem(index)
            return true
        end
    end
    return false
end

--- Something was sold a moment ago: does a quest want it?
local function check(this, sale)
    local itemId = sale.itemId
    if not itemId or this.allowed[itemId] or not isOpen(this) or not ns.Settings.Get("questItemGuard") then
        return
    end
    if not ns.QuestItems.IsReady() then
        C_Timer.After(Merchant.SETTLE_SECONDS, function() check(this, sale) end)
        return
    end
    -- What was sold on an earlier visit can turn up in the list late. Only what has left the bags since
    -- this one began counts.
    local left = countItems()[itemId] or 0
    if left >= (this.counts[itemId] or 0) then
        return
    end
    this.counts[itemId] = left
    local name = C_Item.GetItemInfo and C_Item.GetItemInfo(itemId) or nil
    local reason = ns.QuestItems.Reason(itemId, name)
    if not reason or (reason == "now" and hasEnough(itemId, name, left)) then
        return
    end
    this.allowed[itemId] = true -- said once per visit, and after that the player knows
    local need = reason == "now" and ns.QuestItems.Now(itemId, name)[1]
        or reason == "later" and ns.QuestItems.Later(itemId)[1] or nil
    if reason ~= "later" and takeBack(sale) then
        Util.Print(need and L.MERCHANT_TOOK_BACK:format(linkOf(itemId), ns.Steps.Title(need))
            or L.MERCHANT_TOOK_BACK_STARTS:format(linkOf(itemId)))
    else
        Util.Print(need and L.MERCHANT_LATER:format(linkOf(itemId), ns.Steps.Title(need))
            or L.MERCHANT_LATER_STARTS:format(linkOf(itemId)))
    end
end

-- What there is to buy ------------------------------------------------------------------------------

--- The open merchant's goods.
---@return table<number, number>? stock [itemId] = how many there are, -1 for any number; nil while the game is
---  still loading some of them
local function readStock()
    local stock, count = {}, GetMerchantNumItems() or 0
    for index = 1, count do
        local itemId, info = GetMerchantItemID(index), C_MerchantFrame.GetItemInfo(index)
        if not itemId or not info or not info.name then
            return nil
        end
        local before = stock[itemId]
        stock[itemId] = (before == -1 or info.numAvailable == -1) and -1 or (before or 0) + info.numAvailable
    end
    return count > 0 and stock or nil
end

local function lookAtStock(npcId, looks)
    if Util.NpcId("npc") ~= npcId then
        return
    end
    local stock = readStock()
    if not stock then
        if looks > 1 then
            C_Timer.After(ns.People.LOOK_SECONDS, function() lookAtStock(npcId, looks - 1) end)
        end
        return
    end
    local gone, changed = ns.People.SeeStock(npcId, ns.Locations.BoughtFrom(npcId), stock)
    for _, itemId in ipairs(gone) do
        if ns.Planner.BuysFrom(npcId, itemId) then
            -- Whatever is not bound can be had from other players, too.
            local isBound = (select(14, C_Item.GetItemInfo(itemId)) or 1) ~= 0
            Util.Print((isBound and L.SOLD_OUT or L.SOLD_OUT_AUCTION):format(ns.People.Name(npcId) or "?",
                linkOf(itemId)))
        end
    end
    if changed then
        ns.Locations.StockChanged()
        ns.Candidates.InvalidateCache()
        ns.Planner.MarkAllDirty()
    end
end

--- Looks for what quests ask for among the goods of the open merchant.
local function seeStock()
    local npcId = Util.NpcId("npc")
    if npcId and #ns.Locations.BoughtFrom(npcId) > 0 and C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        lookAtStock(npcId, ns.People.LOOKS)
    end
end

-- Events --------------------------------------------------------------------------------------------

function Merchant.Opened()
    seeStock()
    if visit or IsShiftKeyDown() then
        return
    end
    local this = { allowed = {}, selling = {}, sold = 0, earned = 0, idle = 0, buyback = readBuyback(),
        counts = countItems() }
    visit = this
    repair(this)
    if ns.Settings.Get("autoSell") then
        C_Timer.After(Merchant.STEP_SECONDS, function() sellStep(this) end) -- the window opens first
    else
        finish(this)
    end
end

function Merchant.Closed()
    local this = visit
    visit = nil
    if this then
        report(this)
    end
end

--- The merchant's list changed: something was sold or bought back.
function Merchant.Updated()
    C_Timer.After(Merchant.BOUGHT_SECONDS, seeStock)
    local this = visit
    if not this then
        return
    end
    local list = readBuyback()
    local added = Merchant.Added(this.buyback, list)
    this.buyback = list
    for _, sale in ipairs(added) do
        C_Timer.After(Merchant.SETTLE_SECONDS, function() check(this, sale) end)
    end
end
