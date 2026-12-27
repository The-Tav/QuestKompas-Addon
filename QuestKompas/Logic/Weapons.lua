-- What a better weapon is worth to the route. While leveling no other item makes as much of a difference: every
-- fight from then on is shorter. So a quest that gives one counts for its XP and for the time it saves later, put
-- into XP so that ns.Route can compare it with other quests.
--
--   * A fight takes as long as it takes to do the damage. Part of that comes from the weapon and the rest from the
--     class: strength, spells, a pet (FIGHTS_WITH). Twice the weapon is not twice as fast.
--   * It does not last. Sooner or later the player finds another one anyway (KEEPS), so what counts is only how
--     long this one is ahead, and by how much.
--   * What is saved is time in fights (FIGHTING), and that time gives XP at the pace the player has. The pace is
--     in both, so it cancels out: 5 % less time in all for a level is worth 5 % of the XP of that level.
--
-- A player uses one weapon, so of several in one route only the best counts; ns.Route sees to that. Which reward
-- to take is left to the player (UI/RewardMarks.lua marks the better weapon in the game's own window).

local _, ns = ...
local Weapons = ns.NewModule("Weapons")

Weapons.CLEARLY = 1.05   -- a weapon has to hit this much harder than the player's own to be worth a word
Weapons.FIGHTING = 0.5   -- share of the time that goes to fights and the rest after them, until it is measured
Weapons.LEVELS = 10      -- as far ahead as is looked
Weapons.KEEPS = 0.8      -- how often a player goes a level without finding a weapon like the others have
Weapons.TRUST = 0.7      -- how much of all this the route counts on, for none of it is certain
Weapons.SCAN_BUDGET_MS = 2

local DAMAGE = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT"
local WEAPON, WAND = 2, 19 -- item class and subclass
local MAIN_HAND, OFF_HAND, RANGED = 16, 17, 18
local LAST_BAG = 4

-- What a class kills with, and the share of its damage that comes from the weapon. The shares are assumptions, from
-- attack power, the hits that go by weapon damage, and spells. A druid fights in a form, where the weapon's damage
-- does not count.
local FIGHTS_WITH = {
    WARRIOR = { kind = "melee", share = 0.55 }, PALADIN = { kind = "melee", share = 0.5 },
    SHAMAN = { kind = "melee", share = 0.5 }, ROGUE = { kind = "melee", share = 0.6 },
    HUNTER = { kind = "ranged", share = 0.4 }, PRIEST = { kind = "wand", share = 0.45 },
    WARLOCK = { kind = "wand", share = 0.3 }, MAGE = { kind = "wand", share = 0.2 },
}

-- Where an item is worn. An off hand weapon is left out: it does not replace what the player hits with.
local KINDS = { INVTYPE_WEAPON = "melee", INVTYPE_WEAPONMAINHAND = "melee", INVTYPE_2HWEAPON = "melee",
    INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged" }

-- The damage per second of what players carry: a good weapon (green) of a few levels ago. A straight line fits those
-- within a tenth. For melee it is a two-handed one, or two that are not.
local USUAL_LAG = 3
local USUAL = { melee = { 0.5, 0.84 }, ranged = { 0.6, 0.49 }, wand = { 2.9, 0.88 } }
local USUAL_LEAST = 1.5 -- what a new character begins with

-- The skill it takes for each subclass of weapon.
local SKILLS = { [0] = 44, [1] = 172, [2] = 45, [3] = 46, [4] = 54, [5] = 160, [6] = 229, [7] = 43, [8] = 55,
    [10] = 136, [13] = 162, [15] = 173, [16] = 176, [18] = 226, [19] = 228 }

local rewards            -- [questId] = itemId[]: the weapons each quest gives, once read
local routine, scanFrame
local facts = {}         -- [itemId] = { kind, twoHands, subclass, damage, level }, false when it is of no use
local asked = {}         -- [itemId] = true while the game loads it
local silent = 0         -- weapons the game did not say the damage of
local own                -- what the player has, see look(); nil when it has to be looked at again
local seen               -- the same as it was last told to the listeners
local listeners = {}

-- What the game says about a weapon ------------------------------------------------------

---@param link string|number an item link or an item id
---@return string? kind "melee", "ranged" or "wand"
---@return boolean? twoHands
---@return number? subclass
function Weapons.KindOf(link)
    local _, _, _, where, _, class, subclass = C_Item.GetItemInfoInstant(link)
    if class ~= WEAPON or not KINDS[where] then
        return nil
    end
    return subclass == WAND and "wand" or KINDS[where], where == "INVTYPE_2HWEAPON", subclass
end

--- "(12.1 damage per second)" in the player's language, as a pattern that finds the number.
local function damagePattern()
    local template = DPS_TEMPLATE
    if type(template) ~= "string" or not template:find("%%[%d%.%$]*[sfd]") then
        return nil
    end
    local before, after = template:match("^(.-)%%[%d%.%$]*[sfd](.*)$")
    local function plain(text)
        return (text:gsub("%%%%", "%%"):gsub("%p", "%%%0"))
    end
    return plain(before) .. "([%d%.,]+)" .. plain(after)
end

--- The same number from the game's tooltip, for a client that does not list it among the item's stats.
local function damageInTooltip(link)
    local pattern = damagePattern()
    local data = pattern and C_TooltipInfo and C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(link)
    for _, line in ipairs(data and data.lines or {}) do
        local text = line.leftText
        if type(text) == "string" and not (issecretvalue and issecretvalue(text)) then
            local number = text:match(pattern)
            if number then
                return tonumber((number:gsub(",", ".")))
            end
        end
    end
end

--- Damage per second as the game's tooltip has it.
---@param link string an item link, or "item:123"
---@return number? damage nil when the game does not say, for example because it has not loaded the item
---@return string? source "stats" | "tooltip"
function Weapons.Damage(link)
    local stats = C_Item.GetItemStats and C_Item.GetItemStats(link)
    local value = type(stats) == "table" and stats[DAMAGE]
    if type(value) == "number" and value > 0 then
        return value, "stats"
    end
    value = damageInTooltip(link)
    return value, value and "tooltip" or nil
end

--- What the player's class kills with.
---@return string? kind nil when the weapon makes no difference
function Weapons.Kind()
    local fights = FIGHTS_WITH[ns.PlayerState.state.classToken]
    return fights and fights.kind
end

--- What the other hand adds, when there is a weapon in it: it hits half as hard.
---@return number? damage 0 when there is none, nil when that cannot be told
local function otherHand()
    local link = GetInventoryItemLink("player", OFF_HAND)
    if not link or not KINDS[select(4, C_Item.GetItemInfoInstant(link))] then
        return 0
    end
    local damage = Weapons.Damage(link)
    return damage and damage / 2
end

--- What the player hits with now, where a new weapon would go.
---@param twoHands boolean? the new one takes both hands, so the other hand counts too
---@return number? damage per second, 0 without a weapon; nil when that cannot be told
function Weapons.Worn(kind, twoHands)
    local slot = kind == "melee" and MAIN_HAND or RANGED
    local link = GetInventoryItemLink("player", slot)
    if not link then
        return GetInventoryItemID("player", slot) and nil or 0
    end
    local damage = Weapons.Damage(link)
    local other = kind == "melee" and twoHands and otherHand() or 0
    if not damage or not other then
        return nil
    end
    return damage + other
end

-- What the player has, and can use ---------------------------------------------------------

--- Tells whoever wants to know that weapons count for something else now.
---@param quicker number? the player has taken up a better one: what fights take now, as a share of before
local function tell(quicker)
    for _, callback in ipairs(listeners) do
        callback(quicker)
    end
end

--- The listener gets a share when the player has taken up a better weapon (0.8: fights take a fifth less).
---@param callback fun(quicker: number?)
function Weapons.OnChange(callback)
    listeners[#listeners + 1] = callback
end

--- Whether the player can use an item, now or when they have the level for it.
---@param level number that it takes
local function isUsable(itemId, subclass, level)
    if level <= ns.PlayerState.state.level and C_PlayerInfo and C_PlayerInfo.CanUseItem then
        return C_PlayerInfo.CanUseItem(itemId) == true
    end
    local skill = SKILLS[subclass]
    return skill ~= nil and C_SkillInfo ~= nil and C_SkillInfo.GetSkillLineInfoByID(skill) ~= nil
end

--- What there is to know about a weapon. Asks the game for it when it is not loaded yet.
---@return table? fact { kind, twoHands, subclass, damage, level }, nil when it is of no use, or not known yet
local function factOf(itemId)
    local fact = facts[itemId]
    if fact == nil then
        local kind, twoHands, subclass = Weapons.KindOf(itemId)
        if not kind or kind ~= Weapons.Kind() then
            facts[itemId] = false
            return nil
        end
        local damage = Weapons.Damage("item:" .. itemId)
        if not damage then
            if not asked[itemId] and C_Item.RequestLoadItemDataByID then
                asked[itemId] = true
                C_Item.RequestLoadItemDataByID(itemId)
            end
            return nil
        end
        asked[itemId] = nil
        fact = { kind = kind, twoHands = twoHands, subclass = subclass, damage = damage,
            level = ns.Database.ItemRequiredLevel(itemId) }
        facts[itemId] = fact
    end
    return fact or nil
end

--- The game has loaded an item, or cannot.
function Weapons.Loaded(itemId, success)
    if asked[itemId] then
        asked[itemId] = nil
        if success and factOf(itemId) then
            own = nil -- it may be in the bags
            tell()
        elseif facts[itemId] == nil then
            facts[itemId] = false
            silent = silent + 1
        end
    end
end

--- What a weapon does in the player's hands.
local function inHand(fact, other)
    return fact.damage + (fact.twoHands and 0 or other)
end

--- The best the player has: in the hands, and in the bags for what they have not put on yet.
---@return table? own { worn, best, other, later = { damage, level }? }, nil when it cannot be told
local function look()
    local kind = Weapons.Kind()
    local worn = kind and Weapons.Worn(kind, true)
    if not worn then
        return nil
    end
    local mine = { worn = worn, best = worn, other = 0 }
    local main = kind == "melee" and GetInventoryItemLink("player", MAIN_HAND)
    if main and not select(2, Weapons.KindOf(main)) then
        mine.other = otherHand() or 0
    end
    for bag = 0, C_Container and LAST_BAG or -1 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            local fact = info and info.itemID and factOf(info.itemID)
            if fact and isUsable(info.itemID, fact.subclass, fact.level) then
                local damage = inHand(fact, mine.other)
                if fact.level <= ns.PlayerState.state.level then
                    mine.best = math.max(mine.best, damage)
                elseif damage > (mine.later and mine.later.damage or 0) then
                    mine.later = { damage = damage, level = fact.level }
                end
            end
        end
    end
    return mine
end

--- What the player wears, carries or can use may have changed.
function Weapons.MarkDirty()
    own = nil
end

local function mine()
    if not own then
        own = look()
    end
    return own
end

--- Looks whether the player has another weapon than before. Called every second.
function Weapons.Tick()
    if own or not Weapons.Kind() then
        return
    end
    local now, before = mine(), seen
    if not now then
        return
    end
    seen = now
    if not before then
        tell()
    elseif now.worn ~= before.worn or now.best ~= before.best or now.other ~= before.other
        or (now.later and now.later.damage) ~= (before.later and before.later.damage) then
        local share = Weapons.FightShare(now.worn, before.worn, ns.PlayerState.state.level)
        tell(share < 1 and share or nil)
    end
end

-- What a better one is worth ---------------------------------------------------------------

--- The damage per second that players of a level usually have.
local function usualDamage(kind, level)
    local line = USUAL[kind]
    return math.max(USUAL_LEAST, line[1] + line[2] * (level - USUAL_LAG))
end

--- What a fight takes with one weapon, as a share of what it takes with another.
---@param new number damage per second
---@param old number
---@return number share below 1 when the new one is better, 1 when it is not
function Weapons.FightShare(new, old, level)
    local fights = FIGHTS_WITH[ns.PlayerState.state.classToken]
    if not fights or new <= old then
        return 1
    end
    local rest = usualDamage(fights.kind, level) * (1 - fights.share) / fights.share
    return (old + rest) / (new + rest)
end

--- The XP that a weapon is worth to the player: what the time it saves would give.
---@param damage number per second
---@param from number the level it takes
local function worthOf(damage, from)
    local state, have, kind = ns.PlayerState.state, mine(), Weapons.Kind()
    local fighting = ns.Fights and ns.Fights.Share() or Weapons.FIGHTING
    local total, keeps = 0, 1
    for level = state.level, math.min(state.level + Weapons.LEVELS, state.maxLevel - 1) do
        if level >= from then
            local old = have.later and level >= have.later.level and math.max(have.best, have.later.damage) or have.best
            local usual = usualDamage(kind, level)
            local saved = keeps * (1 - Weapons.FightShare(damage, old, level))
                + (1 - keeps) * (1 - Weapons.FightShare(math.max(damage, usual), math.max(old, usual), level))
            local xp = level == state.level and state.xpMax - state.xp
                or state.xpMax * ns.Xp.ToNext(level) / ns.Xp.ToNext(state.level)
            total = total + xp * saved
        end
        keeps = keeps * Weapons.KEEPS
    end
    return total * fighting * Weapons.TRUST
end

--- Reads which quests give weapons that the player's class kills with: once, spread over frames.
local function prepare()
    if rewards or routine then
        return
    end
    local kind = Weapons.Kind()
    routine = coroutine.create(function()
        local deadline = debugprofilestop() + Weapons.SCAN_BUDGET_MS
        return ns.Database.RewardsOf(function(itemId)
            return Weapons.KindOf(itemId) == kind
        end, function()
            if debugprofilestop() > deadline then
                coroutine.yield()
                deadline = debugprofilestop() + Weapons.SCAN_BUDGET_MS
            end
        end)
    end)
    scanFrame = scanFrame or CreateFrame("Frame")
    scanFrame:SetScript("OnUpdate", function(self)
        local ok, result = coroutine.resume(routine)
        if ok and coroutine.status(routine) ~= "dead" then
            return
        end
        self:SetScript("OnUpdate", nil)
        routine, rewards = nil, ok and result or {}
        if not ok then
            ns.Util.Debug("Reading the weapons that quests give failed: " .. tostring(result))
        end
        tell()
    end)
end

--- What the game says a quest in the log gives.
---@return number[]? itemIds nil when it does not say
local function rewardsInLog(questId)
    if not ns.PlayerState.state.activeSet[questId] then
        return nil
    end
    local itemIds
    local function add(count, info)
        for index = 1, count and info and count(questId) or 0 do
            local itemId = select(6, info(index, questId))
            if type(itemId) == "number" and itemId > 0 then
                itemIds = itemIds or {}
                itemIds[#itemIds + 1] = itemId
            end
        end
    end
    add(GetNumQuestLogRewards, GetQuestLogRewardInfo)
    add(GetNumQuestLogChoices, GetQuestLogChoiceInfo)
    return itemIds
end

---@class WeaponReward
---@field worth number XP
---@field damage number per second
---@field own number the player's own, 0 without one
---@field itemId number

--- The weapon among what a quest gives that helps the player most.
---@param questId number
---@return WeaponReward? reward nil when it gives none that is clearly better than their own
function Weapons.Of(questId)
    if not ns.Settings.Get("weaponQuests") or not Weapons.Kind() then
        return nil
    end
    prepare()
    local itemIds = rewardsInLog(questId) or rewards and rewards[questId]
    local have = itemIds and mine()
    if not have then
        return nil
    end
    local best
    for _, itemId in ipairs(itemIds) do
        local fact = factOf(itemId)
        if fact and isUsable(itemId, fact.subclass, fact.level) then
            local damage = inHand(fact, have.other)
            if damage >= have.best * Weapons.CLEARLY then
                local worth = worthOf(damage, fact.level)
                if worth > 0 and (not best or worth > best.worth) then
                    best = { worth = worth, damage = damage, own = have.best, itemId = itemId }
                end
            end
        end
    end
    return best
end

--- QuestieDB's data changed.
function Weapons.InvalidateCache()
    rewards, routine, silent = nil, nil, 0
    wipe(facts)
    wipe(asked)
    if scanFrame then
        scanFrame:SetScript("OnUpdate", nil)
    end
end

--- For /qk report: whether the game says what the player's weapon does, and where that is from.
---@return string? kind nil when the class does not kill with one
---@return number? damage 0 without a weapon, nil when the game does not say
---@return string? source "stats" | "tooltip"
---@return number known other weapons the game has answered for
---@return number silent and those it has not
function Weapons.Check()
    local kind = Weapons.Kind()
    local link = kind and GetInventoryItemLink("player", kind == "melee" and MAIN_HAND or RANGED)
    local damage, source = kind and 0 or nil, nil
    if link then
        damage, source = Weapons.Damage(link)
    end
    local known = 0
    for _, fact in pairs(facts) do
        known = known + (fact and 1 or 0)
    end
    return kind, damage, source, known, silent
end
