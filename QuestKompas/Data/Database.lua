-- The only file that talks to QuestieDB. Everything else reads quest facts through this
-- adapter, which keeps the dependency in one place and lets the tests swap in fake data.
-- QuestieDB semantics worth remembering (docs/api.md "Nil and empty semantics"):
--   * numeric fields read 0, never nil, for a quest that exists
--   * empty tables read nil, except startedBy, finishedBy and objectives, which read {}
--   * every table read is a fresh copy we own
--   * names and texts are in the player's language; GetRaw has them in English, not cached

local _, ns = ...
local Database = ns.NewModule("Database")

local QUEST_FIELDS = {
    "name", "startedBy", "finishedBy", "requiredLevel", "questLevel", "requiredRaces",
    "requiredClasses", "objectives", "triggerEnd", "preQuestGroup", "preQuestSingle",
    "exclusiveTo", "nextQuestInChain", "parentQuest", "breadcrumbForQuestId", "breadcrumbs",
    "disabledByQuest", "availableUntilCompleted", "availableStartingWith", "requiredSkill",
    "requiredMinRep", "requiredSpell", "requiredSpecialization", "requiredMaxLevel",
    "specialFlags", "extraObjectives", "requiredRanks", "childQuests", "zoneOrSort", "objectivesText",
}

local questCache = {}
local nameCache = { Npc = {}, Object = {}, Item = {} }
local englishCache = { Npc = {}, Object = {}, Item = {} }
local xpTable
local dropLists        -- { usual, looted, corrections }: QuestieDB's drop chances
local dropCache = {}   -- [itemId] = { [npcId] = chance }
local sourceCache = {} -- [itemId] = { npcIds?, objectIds? }

local function lib()
    return ns.LibQuestieDB
end

function Database.IsReady()
    return lib() ~= nil
end

--- Drops everything cached from QuestieDB, for example after another addon published corrections.
function Database.InvalidateCache()
    wipe(questCache)
    for entity, cache in pairs(nameCache) do
        wipe(cache)
        wipe(englishCache[entity])
    end
    xpTable, dropLists = nil, nil
    wipe(dropCache)
    wipe(sourceCache)
end

---@return number[] ascending quest ids, shared and read-only
function Database.AllQuestIds()
    return lib().Quest.GetAllIds()
end

---@param questId number
---@return boolean
function Database.QuestExists(questId)
    return lib().Quest.Exists(questId) == true
end

--- Cheap single-field reads used to pre-filter thousands of quests before building full records.
function Database.QuestRequiredLevel(questId)
    return lib().Quest.requiredLevel(questId)
end

function Database.QuestLevel(questId)
    return lib().Quest.questLevel(questId)
end

---@return number mask 0 for a quest every class can take
function Database.QuestClasses(questId)
    local classes = lib().Quest.requiredClasses
    return classes and classes(questId) or 0
end

--- Full record of the fields QuestKompas uses, cached for the session.
---@param questId number
---@return table? record keyed by field name, nil for an unknown quest
function Database.Quest(questId)
    local cached = questCache[questId]
    if cached ~= nil then
        return cached or nil
    end
    local values = lib().Quest.GetAll(questId, QUEST_FIELDS)
    if not values then
        questCache[questId] = false
        return nil
    end
    local record = { id = questId }
    for index = 1, #QUEST_FIELDS do
        record[QUEST_FIELDS[index]] = values[index]
    end
    questCache[questId] = record
    return record
end

local GIVER_FIELDS = { "startedBy", "finishedBy" }

--- Whoever gives a quest or takes it back. Not cached: this is asked once for each completed quest.
---@return number[] npcIds
function Database.QuestNpcs(questId)
    local npcIds = {}
    local values = lib().Quest.GetAll(questId, GIVER_FIELDS) or {}
    for index = 1, #GIVER_FIELDS do
        for _, npcId in ipairs(values[index] and values[index][1] or {}) do
            npcIds[#npcIds + 1] = npcId
        end
    end
    return npcIds
end

local LINK_FIELDS = { "nextQuestInChain", "childQuests", "preQuestSingle", "preQuestGroup", "parentQuest" }

--- The quests a quest is tied to. Not cached: every quest is asked once, see Logic/Chains.lua.
---@return number[] opens the ones it says come after it
---@return number[] waitsFor the ones it says come before it, or have to be in the log
function Database.QuestLinks(questId)
    local values = lib().Quest.GetAll(questId, LINK_FIELDS) or {}
    local opens, waitsFor = {}, {}
    local function add(list, value)
        for _, id in ipairs(type(value) == "table" and value or { value or 0 }) do
            if id ~= 0 then
                list[#list + 1] = math.abs(id) -- negative means "this exact quest", see ns.Eligibility
            end
        end
    end
    add(opens, values[1])
    add(opens, values[2])
    add(waitsFor, values[3])
    add(waitsFor, values[4])
    add(waitsFor, values[5])
    return opens, waitsFor
end

--- What QuestieDB says in English, whatever the player's language is. Nothing when it has no English for it, also when
--- it has the player's language: the route is the same for everybody.
local function inEnglish(entity, id, key)
    local accessor = lib()[entity]
    if ns.translated and accessor.GetRaw then
        return accessor.GetRaw(id, key)
    end
    return accessor[key](id)
end

--- The quest's own words, in one line and in English: how many of something it asks for and whether it is an
--- escort is read from them, see ns.Asks.
---@param record table from Database.Quest
---@return string
function Database.EnglishText(record)
    if not record.englishText then
        local lines = record.objectivesText
        if ns.translated then
            lines = inEnglish("Quest", record.id, "objectivesText")
        end
        record.englishText = table.concat(lines or {}, " ")
    end
    return record.englishText
end

--- The name of something in English, to look for it in the quest's own words.
---@param entity string "Npc" | "Object" | "Item"
---@return string?
function Database.EnglishName(entity, id)
    local name = englishCache[entity][id]
    if name == nil then
        name = inEnglish(entity, id, "name") or false
        englishCache[entity][id] = name
    end
    return name or nil
end

local function cachedName(entity, id)
    local cache = nameCache[entity]
    local name = cache[id]
    if name == nil then
        name = lib()[entity].name(id) or false
        cache[id] = name
    end
    return name or nil
end

function Database.NpcName(npcId)
    return cachedName("Npc", npcId)
end

local SIDES = { Alliance = "A", Horde = "H" }

--- Whether an NPC belongs to the other side and has nothing to say to the player.
---@param faction string? the player's, "Alliance" | "Horde"
---@return boolean
function Database.IsEnemy(npcId, faction)
    local friendly, own = lib().Npc.friendlyToFaction(npcId), SIDES[faction]
    return own ~= nil and friendly ~= nil and friendly ~= "" and friendly:find(own, 1, true) == nil
end

local QUEST_GIVER = 2 -- npcFlags

--- Whether an NPC is there to be talked to: one of the player's own side, or a neutral one who has quests.
--- About those that are new in Forever, QuestieDB only knows that they are friendly.
---@param faction string? the player's, "Alliance" | "Horde"
---@return boolean
function Database.IsFriend(npcId, faction)
    local npc, own = lib().Npc, SIDES[faction]
    local friendly = npc.friendlyToFaction(npcId)
    if friendly ~= "AH" then
        return own ~= nil and friendly == own
    end
    local flags = npc.npcFlags(npcId) or 0
    return ns.Util.HasFlag(flags, QUEST_GIVER) or flags == 0 and (npc.factionID(npcId) or 0) == 0
end

--- Whether an NPC is one of the player's own side, whom nobody can attack: a miner of Nethergarde for the Alliance.
--- The creatures that are new in Forever are all said to be friends of the side whose zone they are in, also those
--- to kill, and are known by having no faction of their own.
---@param faction string? the player's, "Alliance" | "Horde"
---@return boolean
function Database.IsOwnSide(npcId, faction)
    local npc, own = lib().Npc, SIDES[faction]
    return own ~= nil and npc.friendlyToFaction(npcId) == own and (npc.factionID(npcId) or 0) ~= 0
end

function Database.ObjectName(objectId)
    return cachedName("Object", objectId)
end

function Database.ItemName(itemId)
    return cachedName("Item", itemId)
end

---@return table<number, number[][]>? spawns grouped by AreaID, coordinates 0-100
function Database.NpcSpawns(npcId)
    return lib().Npc.spawns(npcId)
end

---@return table<number, number[][][]>? paths the ways an NPC walks, grouped by AreaID, coordinates 0-100
function Database.NpcWaypoints(npcId)
    local waypoints = lib().Npc.waypoints
    return waypoints and waypoints(npcId)
end

local ELITE_RANKS = { [1] = true, [2] = true, [3] = true } -- elite, rare elite, boss

---@return boolean
function Database.NpcIsElite(npcId)
    local npc = lib().Npc
    return npc.rank ~= nil and ELITE_RANKS[npc.rank(npcId)] == true
end

local WIDEST_RANGE = 6 -- levels

--- Middle of the creature's level range, nil when unknown.
---@return number?
function Database.NpcLevel(npcId)
    local npc = lib().Npc
    local low = npc.minLevel and npc.minLevel(npcId) or 0
    local high = npc.maxLevel and npc.maxLevel(npcId) or 0
    if low <= 0 then
        return high > 0 and high or nil
    end
    -- Beasts that hunters tame have also been seen as somebody's pet, at any level up to 60. Echeyakee is 16.
    return high > low and high - low <= WIDEST_RANGE and (low + high) / 2 or low
end

-- Faction templates of animals and the like that both factions' data calls friendly, because they
-- do not attack first. They can be fought and give XP. Critters (31, 188, 190) do not.
local NEUTRAL_CREATURES = { [7] = true, [15] = true, [32] = true, [189] = true, [1094] = true }

--- Creatures anyone can fight, for ns.Farming: no friends of a faction, nobody to talk to and no
--- critters. Reads every NPC once, so call it from a coroutine and pass `yield`.
---@param yield fun()?
---@return table[] creatures { id, level, elite }
function Database.Creatures(yield)
    local npc = lib().Npc
    if not (npc.GetAllIds and npc.factionID and npc.npcFlags) then
        return {}
    end
    local found = {}
    for _, npcId in ipairs(npc.GetAllIds()) do
        if yield then
            yield()
        end
        local friendly = npc.friendlyToFaction(npcId)
        if (not friendly or (friendly == "AH" and NEUTRAL_CREATURES[npc.factionID(npcId)]))
            and (npc.npcFlags(npcId) or 0) == 0 then
            local level = Database.NpcLevel(npcId)
            if level then
                found[#found + 1] = { id = npcId, level = level, elite = Database.NpcIsElite(npcId) }
            end
        end
    end
    return found
end

-- Supplies by what every vendor of the kind has: whoever sells one of these sells the kind.
local SUPPLIES = {
    -- Bread, meat, fish, cheese, fruit and mushrooms, from the first level to the last.
    food = { 4540, 4541, 4542, 4544, 4601, 8950, 117, 2287, 3770, 3771, 4599, 8952, 787, 4592, 4593, 4594, 414, 422,
        1707, 2070, 3927, 8932, 4536, 4537, 4538, 4539, 4602, 8953, 4604, 4605, 4606, 4607, 4608, 8948 },
    drink = { 159, 1179, 1205, 1708, 1645, 8766 },
    arrows = { 2512, 2515, 3030, 11285 },
    shots = { 2516, 2519, 3033, 11284 },
}

--- Who sells each kind of supplies, from the vendors QuestieDB lists for the items.
---@return table<number, table<string, boolean>> kinds by npcId
local function supplyVendors(item, yield)
    local sells = {}
    for kind, itemIds in pairs(item and item.vendors and SUPPLIES or {}) do
        for _, itemId in ipairs(itemIds) do
            yield()
            for _, npcId in pairs(item.vendors(itemId) or {}) do
                sells[npcId] = sells[npcId] or {}
                sells[npcId][kind] = true
            end
        end
    end
    return sells
end

--- NPCs the player's faction can use, by service: innkeeper, trainer (of the player's class),
--- vendor, repair, food, drink, arrows and shots. Reads every NPC once, so call it from a coroutine
--- and pass `yield`.
---@param factionLetter string "A" | "H"
---@param classToken string? English class token, e.g. "WARRIOR"
---@param yield fun()?
---@return table<string, number[]> npcIds by service
function Database.ServiceNpcs(factionLetter, classToken, yield)
    local library = lib()
    local flags = library.Enum and library.Enum.npcFlags
    local npc = library.Npc
    local found = { innkeeper = {}, trainer = {}, vendor = {}, repair = {}, food = {}, drink = {}, arrows = {},
        shots = {}, flightmaster = {} }
    if not flags or not npc.GetAllIds then
        return found
    end
    yield = yield or function() end
    local sells = supplyVendors(library.Item, yield)
    -- "WARRIOR" is a "Warrior Trainer". Titles are QuestieDB's English ones.
    local trainerTitle = classToken and classToken:sub(1, 1) .. classToken:sub(2):lower() .. " Trainer"
    local function add(service, npcId)
        found[service][#found[service] + 1] = npcId
    end
    for _, npcId in ipairs(npc.GetAllIds()) do
        yield()
        local has = npc.npcFlags(npcId) or 0
        if has > 0 then
            local function is(flag)
                return flag ~= nil and ns.Util.HasFlag(has, flag)
            end
            local friendly = npc.friendlyToFaction(npcId)
            if not friendly or friendly == "AH" or friendly == factionLetter then
                local innkeeper, trainer = is(flags.INNKEEPER), is(flags.TRAINER)
                local title = (innkeeper or trainer) and npc.GetRaw and npc.GetRaw(npcId, "subName") or nil
                -- A few stable masters and quartermasters carry the innkeeper's flag by mistake.
                if innkeeper and (not title or title:find("Innkeeper", 1, true)) then
                    add("innkeeper", npcId)
                end
                if friendly then -- an NPC nobody is said to be friends with may be an enemy
                    if is(flags.VENDOR) then
                        add("vendor", npcId)
                    end
                    for kind in pairs(sells[npcId] or {}) do
                        add(kind, npcId)
                    end
                    if is(flags.REPAIR) then
                        add("repair", npcId)
                    end
                    if is(flags.FLIGHT_MASTER) then
                        add("flightmaster", npcId)
                    end
                    if trainer and title and title == trainerTitle then
                        add("trainer", npcId)
                    end
                end
            end
        end
    end
    return found
end

function Database.ObjectSpawns(objectId)
    return lib().Object.spawns(objectId)
end

--- The lines of an item in one of QuestieDB's lists of drop chances: { [npcId] = percent }. The lists are text, half
--- a megabyte of Lua source, so only those lines are read.
local function dropLines(text, itemId)
    local lines = {}
    local _, from = (text or ""):find("[" .. itemId .. "] = {", 1, true)
    local to = from and text:find("}", from, true)
    for npcId, percent in (to and text:sub(from, to) or ""):gmatch("%[(%d+)%] = ([%d%.]+)") do
        lines[tonumber(npcId)] = tonumber(percent)
    end
    return lines
end

--- About what is believed of a creature that nobody knows the chance for (see Effort.KILLS_PER_ITEM).
Database.USUAL_CHANCE = 0.6

--- What is only ever found inside one other thing is to be had where that thing is: Tallonkai's Jewel is in the
--- Gnarlpine Necklace, and the necklace is what Ferocitas has on her.
---@return number itemId the one to look for: that other thing, or else the item itself
local function looksLike(itemId)
    local item = lib().Item
    local function lies(id)
        local npcIds, objectIds = item.npcDrops(id), item.objectDrops(id)
        return npcIds and npcIds[1] ~= nil or objectIds and objectIds[1] ~= nil or false
    end
    local holders = item.itemDrops and not lies(itemId) and item.itemDrops(itemId) or {}
    return #holders == 1 and lies(holders[1]) and holders[1] or itemId
end

--- How often each creature has an item with it. QuestieDB has corrections of its own, and those hold. Else it is
--- what emulators of the game use, or what players have looted when that is more. Among those players are the many
--- who did not have the quest and so never saw the item: their number can be far too low, but hardly too high.
---@return table<number, number> chances [npcId] = above 0, up to 1; empty when nobody knows
function Database.DropChances(itemId)
    local chances = dropCache[itemId]
    if chances then
        return chances
    end
    local wanted = itemId
    itemId = looksLike(itemId)
    if not dropLists then
        local get = lib().Support and lib().Support.Get or function() end
        local lists, corrections = get("QuestieClassicItemDrops") or {}, get("QuestieItemDropCorrections") or {}
        dropLists = { usual = lists.cmangosData, looted = lists.wowheadData, corrections = corrections.Era or {} }
    end
    chances = dropLines(dropLists.usual, itemId)
    local looted = dropLines(dropLists.looted, itemId)
    for npcId, percent in pairs(looted) do
        local usual = chances[npcId] or 0
        if percent > (usual > 0 and usual or Database.USUAL_CHANCE * 100) then
            chances[npcId] = percent
        end
    end
    for npcId, percent in pairs(dropLists.corrections[itemId] or {}) do
        -- Below 0 is not a number, but says that the players are right.
        chances[npcId] = percent >= 0 and percent or looted[npcId] or chances[npcId]
    end
    for npcId, percent in pairs(chances) do
        chances[npcId] = percent > 0 and math.min(1, percent / 100) or nil
    end
    dropCache[wanted] = chances
    return chances
end

--- Creatures that have an item this much less often than another are not where to look for it.
Database.RARE_SHARE = 0.1

--- Where an item is found. The player's own side only counts when nobody else has it.
---@return number[]? npcIds, number[]? objectIds
function Database.ItemSources(itemId)
    local sources = sourceCache[itemId]
    if not sources then
        local item, sought = lib().Item, looksLike(itemId)
        local droppers, chances, most, npcIds = item.npcDrops(sought), Database.DropChances(itemId), 0, nil
        for _, npcId in ipairs(droppers or {}) do
            most = math.max(most, chances[npcId] or 0)
        end
        local objectIds, faction, own = item.objectDrops(sought), ns.PlayerState.state.faction, nil
        for _, npcId in ipairs(droppers or {}) do
            if (chances[npcId] or 1) >= most * Database.RARE_SHARE then
                if Database.IsOwnSide(npcId, faction) then
                    own = own or {}
                    own[#own + 1] = npcId
                else
                    npcIds = npcIds or {}
                    npcIds[#npcIds + 1] = npcId
                end
            end
        end
        if not (npcIds or objectIds and objectIds[1]) then
            npcIds = own -- they hand it over
        end
        sources = { npcIds, objectIds }
        sourceCache[itemId] = sources
    end
    return sources[1], sources[2]
end

-- Lhara trades at the Darkmoon Faire, which is only there now and then.
local SOMETIMES = { [14846] = true }

--- When no more kinds of creatures and things than this have something that is for sale, it is for the counter:
--- a dungeon boss likes Rhapsody Malt too. What more of them have is found on the way.
Database.FEW_SOURCES = 4

--- Who sells something that is not easily found.
---@return number[]? npcIds
function Database.ItemVendors(itemId)
    local item, sellers = lib().Item, nil
    local npcIds, objectIds = Database.ItemSources(itemId)
    if item.vendors and #(npcIds or {}) + #(objectIds or {}) <= Database.FEW_SOURCES then
        for _, npcId in ipairs(item.vendors(itemId) or {}) do
            if not SOMETIMES[npcId] then
                sellers = sellers or {}
                sellers[#sellers + 1] = npcId
            end
        end
    end
    return sellers
end

--- The items a quest needs. Cheap: called for every quest, without building full records.
---@return number[]? wanted what is handed in or has to be carried, number[]? tools what it takes to get there,
---  number[]? starters items that begin the quest when they are used
function Database.QuestItems(questId)
    local quest = lib().Quest
    local objectives = quest.objectives and quest.objectives(questId)
    local wanted
    for _, row in ipairs(objectives and objectives[3] or {}) do
        wanted = wanted or {}
        wanted[#wanted + 1] = row[1]
    end
    local startedBy = quest.startedBy and quest.startedBy(questId)
    return wanted, quest.requiredSourceItems and quest.requiredSourceItems(questId) or nil, startedBy and startedBy[3]
end

--- Which quests give certain items. Goes through every item once, so call it from a coroutine and pass `yield`.
---@param wanted fun(itemId: number): boolean asked first: QuestieDB keeps every item it has read in memory
---@param yield fun()?
---@return table<number, number[]> itemIds [questId] = the wanted items among its rewards
function Database.RewardsOf(wanted, yield)
    local item, found = lib().Item, {}
    if not (item.GetAllIds and item.questRewards) then
        return found
    end
    for _, itemId in ipairs(item.GetAllIds()) do
        if yield then
            yield()
        end
        for _, questId in ipairs(wanted(itemId) and item.questRewards(itemId) or {}) do
            found[questId] = found[questId] or {}
            table.insert(found[questId], itemId)
        end
    end
    return found
end

--- The level it takes to use an item.
---@return number 0 when there is none
function Database.ItemRequiredLevel(itemId)
    local level = lib().Item.requiredLevel
    return level and level(itemId) or 0
end

--- What the quest giver hands over with the quest: a letter, a tool, a vessel to fill.
---@return number? itemId
function Database.QuestHandedItem(questId)
    local handed = lib().Quest.sourceItemId
    local itemId = handed and handed(questId) or 0
    return itemId > 0 and itemId or nil
end

local PARTY_ACCEPT = 2 -- questFlags: the whole party is asked, because it begins at once

--- Quests that begin the moment they are taken, nearly all of them escorts.
---@return boolean
function Database.StartsAtOnce(questId)
    local flags = lib().Quest.questFlags
    return flags ~= nil and ns.Util.HasFlag(flags(questId) or 0, PARTY_ACCEPT)
end

--- Base quest XP as recorded by QuestieDB's support data: level the value is for, and XP.
---@return number? questLevel, number? xp
function Database.QuestXP(questId)
    if xpTable == nil then
        local support = lib().Support and lib().Support.Get("QuestXP")
        xpTable = support and support.db or false
    end
    local row = xpTable and xpTable[questId]
    if row then
        return row[1], row[2]
    end
end

--- Whether QuestieDB knows what quests pay at all. When it does, one without a row pays nothing: the rows are
--- Classic's and those of the quests that players of Forever have handed in.
---@return boolean
function Database.KnowsQuestXP()
    Database.QuestXP(0)
    return xpTable and next(xpTable) ~= nil or false
end

--- Raw zone support data (Lua source strings, see Data\Zones.lua).
function Database.ZoneSupport()
    return lib().Support and lib().Support.Get("ZoneDB")
end

--- The bitmask of all classes, for telling a class quest from one that merely lists every class.
function Database.AllClassesMask()
    local classes = lib().Enum and lib().Enum.classKeys
    return classes and classes.ALL_CLASSES
end

function Database.RaceMask(raceId)
    local masks = lib().Enum and lib().Enum.raceMaskById
    return masks and masks[raceId]
end

-- Forever supplement --------------------------------------------------------------------
-- QuestKompas ships its own data for gaps in QuestieDB's Forever data (Data\ForeverSupplement.lua).
-- It is published as a QuestieDB correction owned by this addon, so every reader, including
-- Questie, sees the same values. Only fields QuestieDB leaves empty are written, and only
-- entries whose status is trusted, so a later QuestieDB release that fills a gap always wins.

Database.SUPPLEMENT_SLOT = "ForeverSupplement"
--- Statuses that are applied. "unsure" entries stay in the data file for review only.
Database.SUPPLEMENT_TRUSTED = { confirmed = true, probable = true }

--- What the last ApplySupplement call wrote, per datatype, plus the source notes per quest.
Database.supplementApplied = { Quest = 0, Npc = 0, Object = 0, Item = 0 }

local function hasEntries(value)
    if type(value) ~= "table" then
        return false
    end
    for _, inner in pairs(value) do
        if type(inner) ~= "table" or next(inner) ~= nil then
            return true
        end
    end
    return false
end

local function isMissing(value)
    return value == nil or value == 0 or (type(value) == "table" and not hasEntries(value))
end

local function questGivers(givers)
    return { givers.npc, givers.object, givers.item }
end

local function objectiveGroups(objectives)
    return { objectives.npc, objectives.object, objectives.item, nil, objectives.killCredit }
end

-- Field name in the supplement -> converter to QuestieDB's shape (identity when absent).
local QUEST_SUPPLEMENT_FIELDS = {
    startedBy = questGivers,
    finishedBy = questGivers,
    requiredLevel = false,
    questLevel = false,
    objectives = objectiveGroups,
    triggerEnd = false,
    preQuestSingle = false,
    nextQuestInChain = false,
}

local function trusted(entry, field)
    local status = entry.status
    if type(status) == "table" then
        status = status[field]
    end
    return Database.SUPPLEMENT_TRUSTED[status] == true
end

local function questRows(quests)
    local library = lib()
    local keys = library.Meta.Quest.keys
    local rows, count = {}, 0
    for questId, entry in pairs(quests) do
        local row
        for field, convert in pairs(QUEST_SUPPLEMENT_FIELDS) do
            local value = entry[field]
            if value ~= nil and trusted(entry, field) and isMissing(library.Quest[field](questId)) then
                row = row or {}
                row[keys[field]] = convert and convert(value) or value
            end
        end
        if row then
            if not library.Quest.Exists(questId) and entry.name then
                row[keys.name] = entry.name
            end
            rows[questId] = row
            count = count + 1
        end
    end
    return rows, count
end

local function spawnRows(entity, entries)
    local library = lib()
    local accessor = library[entity]
    local keys = library.Meta[entity].keys
    local rows, count = {}, 0
    for id, entry in pairs(entries) do
        if trusted(entry, "spawns") and entry.zone and entry.coords and isMissing(accessor.spawns(id)) then
            local row = {
                [keys.spawns] = { [entry.zone] = entry.coords },
                [keys.zoneID] = entry.zone,
            }
            if not accessor.Exists(id) and entry.name then
                row[keys.name] = entry.name
            end
            rows[id] = row
            count = count + 1
        end
    end
    return rows, count
end

local function itemRows(items)
    local library = lib()
    local keys = library.Meta.Item.keys
    local rows, count = {}, 0
    for id, entry in pairs(items) do
        local row
        for _, field in ipairs({ "npcDrops", "objectDrops" }) do
            if entry[field] and trusted(entry, field) and isMissing(library.Item[field](id)) then
                row = row or {}
                row[keys[field]] = entry[field]
            end
        end
        if row then
            if not library.Item.Exists(id) and entry.name then
                row[keys.name] = entry.name
            end
            rows[id] = row
            count = count + 1
        end
    end
    return rows, count
end

--- Publishes the trusted supplement entries QuestieDB does not already cover.
---@param supplement table { quests = {}, npcs = {}, objects = {}, items = {} }
---@return boolean applied false when this QuestieDB cannot take corrections
function Database.ApplySupplement(supplement)
    local library = lib()
    if not (library and library.GetRegistrar and library.Meta) then
        return false
    end
    local registrar = library.GetRegistrar(ns.name)
    local applied = Database.supplementApplied
    local function publish(datatype, rows, count)
        applied[datatype] = count
        -- An empty slot is removed, so nothing stale lingers after QuestieDB catches up.
        registrar.Set(datatype, Database.SUPPLEMENT_SLOT, count > 0 and rows or nil)
    end
    -- Entities first, so quests that point at them resolve on the first read.
    publish("Npc", spawnRows("Npc", supplement.npcs or {}))
    publish("Object", spawnRows("Object", supplement.objects or {}))
    publish("Item", itemRows(supplement.items or {}))
    publish("Quest", questRows(supplement.quests or {}))
    Database.InvalidateCache()
    return true
end
