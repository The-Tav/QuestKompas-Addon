-- What is worth knowing about the items a quest gives: which one sells for the most, and which weapon
-- hits harder than the one the player has (see ns.Weapons).
-- Nothing is chosen here, and what cannot be told for sure is left out.

local _, ns = ...
local Rewards = ns.NewModule("Rewards")

local Weapons = ns.Weapons

--- Whether an item is a weapon that hits clearly harder than the player's own.
---@param link string
---@return number? damage per second of the new one, nil when it is no better
---@return number? damage per second of the player's own, 0 without one
function Rewards.BetterWeapon(link)
    local kind, twoHands = Weapons.KindOf(link)
    if not kind or kind ~= Weapons.Kind() then
        return nil
    end
    local new, own = Weapons.Damage(link), Weapons.Worn(kind, twoHands)
    if new and own and new >= own * Weapons.CLEARLY and new > 0 then
        return new, own
    end
end

--- Which of some items a merchant pays the most for.
---@param items table[] { link, count }
---@return number? index nil when it is not one of them alone, or a price is not known yet
---@return boolean? wait a price is missing: ask again in a moment
function Rewards.BestPrice(items)
    local best, bestPrice, shared
    for index, item in ipairs(items) do
        local price = select(11, C_Item.GetItemInfo(item.link))
        if not price then
            return nil, true
        end
        price = price * (item.count or 1)
        if not bestPrice or price > bestPrice then
            best, bestPrice, shared = index, price, false
        elseif price == bestPrice then
            shared = true
        end
    end
    if #items < 2 or shared or bestPrice == 0 then
        return nil
    end
    return best
end
