-- What is worth knowing about the items a quest gives: which one sells for the most, and which weapon
-- hits harder than the one the player has. While leveling a new weapon does more than any other item.
-- Nothing is chosen here, and what cannot be told for sure is left out.

local _, ns = ...
local Rewards = ns.NewModule("Rewards")

Rewards.CLEARLY = 1.05 -- a weapon has to hit this much harder to be worth a mark

local DAMAGE = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT"
local WEAPON, WAND = 2, 19 -- item class and subclass
local MAIN_HAND, OFF_HAND, RANGED = 16, 17, 18

-- Which weapon a class kills with. A druid does it in a form, where the weapon's damage does not count.
local FIGHTS_WITH = { WARRIOR = "melee", PALADIN = "melee", SHAMAN = "melee", ROGUE = "melee",
    HUNTER = "ranged", MAGE = "wand", PRIEST = "wand", WARLOCK = "wand" }

-- Where an item is worn. An off hand weapon is left out: it does not replace what the player hits with.
local KINDS = { INVTYPE_WEAPON = "melee", INVTYPE_WEAPONMAINHAND = "melee", INVTYPE_2HWEAPON = "melee",
    INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged" }

---@return string? kind "melee", "ranged" or "wand"
---@return boolean? twoHands
local function weaponKind(link)
    local _, _, _, where, _, class, subclass = C_Item.GetItemInfoInstant(link)
    if class ~= WEAPON or not KINDS[where] then
        return nil
    end
    return subclass == WAND and "wand" or KINDS[where], where == "INVTYPE_2HWEAPON"
end

--- Damage per second as the game's tooltip has it; nil when the game has not loaded the item.
local function damage(link)
    local stats = C_Item.GetItemStats(link)
    local value = stats and stats[DAMAGE]
    return type(value) == "number" and value or nil
end

--- What the player does with the weapon that a new one would replace.
---@return number? damage per second, 0 without a weapon; nil when that cannot be told
local function current(kind, twoHands)
    local link = GetInventoryItemLink("player", kind == "melee" and MAIN_HAND or RANGED)
    if not link then
        return GetInventoryItemID("player", kind == "melee" and MAIN_HAND or RANGED) and nil or 0
    end
    local own = damage(link)
    local other = own and twoHands and GetInventoryItemLink("player", OFF_HAND)
    if other and KINDS[select(4, C_Item.GetItemInfoInstant(other))] then
        local second = damage(other)
        return second and own + second / 2 -- the off hand hits half as hard
    end
    return own
end

--- Whether an item is a weapon that hits clearly harder than the player's own.
---@param link string
---@return number? damage per second of the new one, nil when it is no better
---@return number? damage per second of the player's own, 0 without one
function Rewards.BetterWeapon(link)
    local kind, twoHands = weaponKind(link)
    if not kind or FIGHTS_WITH[ns.PlayerState.state.classToken] ~= kind then
        return nil
    end
    local new, own = damage(link), current(kind, twoHands)
    if new and own and new >= own * Rewards.CLEARLY and new > 0 then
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
