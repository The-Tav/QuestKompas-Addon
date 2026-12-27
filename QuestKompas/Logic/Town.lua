-- The town checklist: what is worth doing while the player is in a town anyway, before the route
-- leads on. New skills at the class trainer, repair, grey items to sell, food, drink and ammunition.
--
-- A thing is on the list when the player needs it and someone here can provide it. It is ticked off
-- when the need is gone, whoever took care of it. A town is not marked in the data: the player is in
-- one when such an NPC is close by, or stands in the same city (a map of its own that is far smaller
-- than a zone).
--
-- Of those here, the list leads to one who stays in one place rather than one who walks around, and
-- to one who has both food and drink when both are needed (ns.Services.Choose).

local _, ns = ...
local Town = ns.NewModule("Town")

local L = ns.L

Town.NEAR_YARDS = 150       -- an NPC this close counts as "here"
Town.LEAVE_YARDS = 250      -- ... and stays on the list until the player is this far away
Town.CITY_YARDS = 2000      -- a map narrower than this is a city; the smallest zones are wider
Town.READ_SECONDS = 2       -- between two looks at the bags and the spell book
Town.DONE_SECONDS = 15      -- how long a finished list stays
Town.REPAIR_BELOW = 0.6     -- the most worn item is down to this share
Town.SELL_STACKS = 4        -- grey items worth a trip to a vendor
Town.FREE_SLOTS = 4         -- or this few empty bag slots
Town.FOOD = 5
Town.DRINK = 5
Town.AMMO = 200
Town.TRAINER_LEVELS = 2     -- what a trainer could not teach is brought up again after this many levels

local BAGS = 4              -- the backpack is bag 0
local GEAR_SLOTS = 18
local AMMO_SLOT = 0
local SHOT = 3              -- subclass of a projectile, see Enum.ItemClass
local CLASS_WARRIOR, CLASS_ROGUE, CLASS_MAGE = 1, 4, 8

-- In the order they are listed. `service` is who to see for it (ns.Services); for ammunition see
-- serviceOf.
local TASKS = {
    { kind = "train", service = "trainer" },
    { kind = "repair", service = "repair" },
    { kind = "sell", service = "vendor" },
    { kind = "food", service = "food" },
    { kind = "drink", service = "drink" },
    { kind = "ammo", service = "arrows" },
}

local saved                 -- QuestKompasCharDB.town
local needs = {}            -- [kind] = { title, tooltip? }
local dirty, readAt = true, -math.huge
local visit                 -- { rows = { [kind] = row }, dismissed, doneAt }

---@param savedTable table QuestKompasCharDB.town
function Town.Initialize(savedTable)
    saved = savedTable
    saved.seen = saved.seen or {} -- [spell] = level at which a trainer did not teach it
    saved.carries = saved.carries or {} -- [kind of supplies] = true once the character has had it
    needs, dirty, readAt, visit = {}, true, -math.huge, nil
end

--- Bags, gear, spells or level changed.
function Town.MarkDirty()
    dirty = true
end

local secret = ns.Util.IsSecret

-- What the player needs -------------------------------------------------------------------------

--- Skills of the player's class that can be learned now but are not. The game's own spell book lists
--- the skills to come, with their levels.
---@return table[]? missing { id, name }, nil when the client does not list them
local function missingSkills(level)
    local book, types, banks = C_SpellBook, Enum and Enum.SpellBookItemType, Enum and Enum.SpellBookSpellBank
    if not (book and book.GetNumSpellBookSkillLines and book.GetSpellBookItemLevelLearned and types and banks) then
        return nil
    end
    local listed, missing, known = false, {}, {}
    for line = 1, book.GetNumSpellBookSkillLines() or 0 do
        local info = book.GetSpellBookSkillLineInfo(line)
        if info and not info.shouldHide and not info.offSpecID then
            for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
                local item = book.GetSpellBookItemInfo(slot, banks.Player)
                if item and item.itemType == types.FutureSpell and not item.isOffSpec then
                    listed = true
                    local at = book.GetSpellBookItemLevelLearned(slot, banks.Player)
                    if at and at > 0 and at <= level and not known[item.actionID] then
                        known[item.actionID] = true
                        missing[#missing + 1] = { id = item.actionID, name = item.name }
                    end
                end
            end
        end
    end
    return listed and missing or nil
end

local function needTraining(level)
    local missing = missingSkills(level)
    if not missing then
        -- The client does not say. What is known is when the player last saw the trainer.
        if saved.trainedAt and level >= saved.trainedAt + Town.TRAINER_LEVELS then
            return { title = L.TOWN_TRAIN_SINCE:format(saved.trainedAt) }
        end
        return nil
    end
    local names = {}
    for _, skill in ipairs(missing) do
        local seen = saved.seen[skill.id]
        if not seen or level >= seen + Town.TRAINER_LEVELS then
            names[#names + 1] = skill.name
        end
    end
    if #names == 0 then
        return nil
    end
    return { title = #names == 1 and L.TOWN_TRAIN_ONE or L.TOWN_TRAIN:format(#names),
        tooltip = table.concat(names, L.COMMA, 1, math.min(#names, 8)) .. (#names > 8 and " ..." or "") }
end

local function needRepair()
    if not GetInventoryItemDurability then
        return nil
    end
    local lowest
    for slot = 1, GEAR_SLOTS do
        local now, max = GetInventoryItemDurability(slot)
        if now and max and not secret(now) and max > 0 then
            lowest = math.min(lowest or 1, now / max)
        end
    end
    if not lowest or lowest > Town.REPAIR_BELOW then
        return nil
    end
    return { title = lowest > 0 and L.TOWN_REPAIR:format(lowest * 100) or L.TOWN_REPAIR_BROKEN }
end

--- "1g 24s 50c", with the letters the game has for them in the player's language.
function Town.Money(copper)
    local gold, silver = math.floor(copper / 10000), math.floor(copper / 100) % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = gold .. (GOLD_AMOUNT_SYMBOL or "g") end
    if silver > 0 then parts[#parts + 1] = silver .. (SILVER_AMOUNT_SYMBOL or "s") end
    if copper % 100 > 0 or #parts == 0 then parts[#parts + 1] = copper % 100 .. (COPPER_AMOUNT_SYMBOL or "c") end
    return table.concat(parts, " ")
end

--- One look through the bags.
---@return table? bags { junk = stacks, value = copper, free = slots, food, drink = counts }
local function readBags()
    local container = C_Container
    if not (container and container.GetContainerNumSlots and container.GetContainerItemInfo) then
        return nil
    end
    local item = C_Item
    local bags = { junk = 0, value = 0, free = 0, slots = 0, food = 0, drink = 0 }
    for bag = 0, BAGS do
        local slots = container.GetContainerNumSlots(bag) or 0
        bags.slots = bags.slots + slots
        local free, family = container.GetContainerNumFreeSlots(bag)
        if free and (family or 0) == 0 then -- a quiver has no room for loot
            bags.free = bags.free + free
        end
        for slot = 1, slots do
            local info = container.GetContainerItemInfo(bag, slot)
            if info and info.itemID then
                if ns.Merchant.IsJunk(info) then
                    local price = item and item.GetItemInfo and select(11, item.GetItemInfo(info.itemID)) or 0
                    bags.junk, bags.value = bags.junk + 1, bags.value + price * (info.stackCount or 1)
                end
                local supply = ns.People.SupplyKind(info.itemID)
                if supply == "food" or supply == "drink" then
                    bags[supply] = bags[supply] + (info.stackCount or 1)
                elseif supply then
                    saved.ammoKind = supply == "shots" and SHOT or nil
                end
            end
        end
    end
    return bags.slots > 0 and bags or nil
end

local function needSelling(bags)
    if bags.junk >= Town.SELL_STACKS or (bags.junk > 0 and bags.free <= Town.FREE_SLOTS) then
        local title = bags.junk == 1 and L.TOWN_SELL_ONE or L.TOWN_SELL:format(bags.junk)
        return { title = bags.value > 0 and ("%s (%s)"):format(title, Town.Money(bags.value)) or title }
    elseif bags.free <= Town.FREE_SLOTS then
        return { title = L.TOWN_BAGS:format(bags.free) }
    end
end

--- Running low on something. Only for what has been seen on the character before: then it is certain
--- that the addon can tell it when it is there.
---@param like string? another kind that is told in the same way, so seeing that will do
local function needSupply(kind, count, wanted, some, none, like)
    if count > 0 then
        saved.carries[kind] = true
    end
    if count >= wanted or not (saved.carries[kind] or like and saved.carries[like]) then
        return nil
    end
    return { title = count > 0 and some:format(count) or none }
end

local function readNeeds()
    local state = ns.PlayerState.state
    local found = { train = needTraining(state.level), repair = needRepair() }
    local bags = readBags()
    if bags then
        found.sell = needSelling(bags)
        if ns.Settings.Get("townSupplies") then
            local class = state.classId
            if class ~= CLASS_MAGE then -- mages make their own
                found.food = needSupply("food", bags.food, Town.FOOD, L.TOWN_FOOD, L.TOWN_FOOD_NONE, "drink")
                if class ~= CLASS_WARRIOR and class ~= CLASS_ROGUE then
                    found.drink = needSupply("drink", bags.drink, Town.DRINK, L.TOWN_DRINK, L.TOWN_DRINK_NONE,
                        "food")
                end
            end
        end
    end
    if ns.Settings.Get("townSupplies") and UnitUsesAmmo and GetInventoryItemCount then
        local uses = UnitUsesAmmo("player")
        local count = GetInventoryItemCount("player", AMMO_SLOT)
        if not secret(uses) and uses and count and not secret(count) then
            found.ammo = needSupply("ammo", count, Town.AMMO, L.TOWN_AMMO, L.TOWN_AMMO_NONE)
        end
    end
    return found
end

-- At the trainer --------------------------------------------------------------------------------

local atTrainer = false

--- Whether the open window is the player's class trainer, not one for a profession or weapons.
local function isClassTrainer(level)
    local npcId = ns.Util.NpcId("npc")
    if npcId and ns.Services.Is("trainer", npcId) then
        return true
    end
    -- Not in the data: it is the one that teaches something the player is missing.
    local missing = {}
    for _, skill in ipairs(missingSkills(level) or {}) do
        missing[skill.name] = true
    end
    for index = 1, GetNumTrainerServices and GetNumTrainerServices() or 0 do
        if missing[(GetTrainerServiceInfo(index))] then
            return true
        end
    end
    return false
end

function Town.TrainerOpened()
    atTrainer = isClassTrainer(ns.PlayerState.state.level)
end

--- What is still missing after a visit is too expensive or taught elsewhere, by a quest for
--- example. It is not brought up again for a while.
function Town.TrainerClosed()
    if not atTrainer or not saved then
        return
    end
    atTrainer = false
    local level = ns.PlayerState.state.level
    saved.trainedAt = level
    for _, skill in ipairs(missingSkills(level) or {}) do
        saved.seen[skill.id] = level
    end
    dirty = true
end

-- Where the player is ---------------------------------------------------------------------------

local cityCache = {} -- [uiMapId] = boolean

--- A city has a map of its own, much smaller than a zone's.
local function isCity(uiMapId)
    local city = cityCache[uiMapId]
    if city == nil then
        local width = ns.Zones.MapWidth(uiMapId)
        city = width ~= nil and width <= Town.CITY_YARDS
        cityCache[uiMapId] = city
    end
    return city
end

local function hidden(kind)
    local key = "town:" .. kind
    return ns.Settings.IsHidden(key) or ns.Settings.IsSkipped(key)
end

--- Who to see: ammunition depends on what the character shoots with.
local function serviceOf(task)
    return task.kind == "ammo" and saved.ammoKind == SHOT and "shots" or task.service
end

-- Food and drink are bought together when somebody has both.
local PAIR = { food = "drink", drink = "food" }
local ALSO = { food = "TOWN_ALSO_FOOD", drink = "TOWN_ALSO_DRINK" }

--- Who here to see for a task.
---@param isAllowed (fun(place: table, yards: number): boolean)?
---@return table? place, number? yards see ns.Services.Choose
local function choose(task, player, isAllowed)
    local other = PAIR[task.kind]
    return ns.Services.Choose(serviceOf(task), other and needs[other] and not hidden(other) and other or nil, player,
        isAllowed)
end

local function rowFor(task, place, distance)
    local need, key, other = needs[task.kind], "town:" .. task.kind, PAIR[task.kind]
    local npcName = place.point.label
    return { kind = task.kind, key = key, title = need.title, tooltip = need.tooltip, npcName = npcName,
        entry = { point = place.point, distance = distance, score = 0, action = { key = key, kind = task.kind,
            questId = key, title = need.title, detail = npcName, xp = 0,
            note = other and ns.Services.Is(other, place.npcId) and L[ALSO[other]] or nil } } }
end

--- One look per planner tick.
---@param player table? position
---@param now number seconds (GetTime)
function Town.Update(player, now)
    if not saved or not ns.Settings.Get("town") or not player or UnitOnTaxi("player") then
        visit = nil
        return
    end
    if dirty and now - readAt >= Town.READ_SECONDS then
        dirty, readAt = false, now
        needs = readNeeds()
    end
    local rows, any, open = visit and visit.rows or {}, false, false
    for _, task in ipairs(TASKS) do
        local kind, row = task.kind, rows[task.kind]
        if hidden(kind) then
            rows[kind] = nil
        elseif needs[kind] or row then
            local limit = row and Town.LEAVE_YARDS or Town.NEAR_YARDS
            local place, distance = choose(task, player, function(one, yards)
                return yards <= limit or (one.point.uiMapId == player.uiMapId and isCity(player.uiMapId))
            end)
            if not place then
                rows[kind] = nil
            elseif needs[kind] then
                rows[kind], any, open = rowFor(task, place, distance), true, true
            else
                row.done, any = true, true
            end
        end
    end
    if not any then
        visit = nil
        return
    end
    visit = visit or { rows = rows }
    visit.doneAt = not open and (visit.doneAt or now) or nil
    visit.over = visit.doneAt ~= nil and now - visit.doneAt > Town.DONE_SECONDS
end

--- The checklist to show, nil when there is nothing to do here.
---@return table[]? rows { kind, key, title, tooltip?, npcName, entry, done? }
function Town.List()
    if not visit or visit.dismissed or visit.over then
        return nil
    end
    local list = {}
    for _, task in ipairs(TASKS) do
        list[#list + 1] = visit.rows[task.kind]
    end
    return list
end

--- Not now: hides the list until the next town.
function Town.Dismiss()
    if visit then
        visit.dismissed = true
    end
end

--- The step for a pinned task, wherever the player is, while it is still needed.
---@param key string e.g. "town:repair"
---@return table? entry
function Town.Entry(key, player)
    for _, task in ipairs(TASKS) do
        if key == "town:" .. task.kind and needs[task.kind] and not hidden(task.kind) then
            local place, distance = choose(task, player)
            return place and rowFor(task, place, distance).entry or nil
        end
    end
    return nil
end

--- Whether a task from the list was taken care of.
function Town.IsDone(kind)
    return needs[kind] == nil
end
