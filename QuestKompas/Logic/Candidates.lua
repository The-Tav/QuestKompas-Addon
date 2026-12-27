-- Builds the list of things the player could do next: turn in, work on an objective, or pick
-- up a new quest. Each action carries the world points where it can be done.

local _, ns = ...
local Candidates = ns.NewModule("Candidates")

local L, Util = ns.L, ns.Util

local KIND_TURNIN, KIND_OBJECTIVE, KIND_PICKUP = "turnin", "objective", "pickup"
Candidates.KIND_TURNIN, Candidates.KIND_OBJECTIVE, Candidates.KIND_PICKUP = KIND_TURNIN, KIND_OBJECTIVE, KIND_PICKUP

local function firstGiverName(givers)
    if not givers then
        return nil
    end
    local npcIds, objectIds = ns.Locations.OwnGivers(givers), givers[2]
    if npcIds[1] then
        return ns.Database.NpcName(npcIds[1])
    end
    if objectIds and objectIds[1] then
        return ns.Database.ObjectName(objectIds[1])
    end
end

local function questXp(record, playerLevel)
    local xpLevel, xpValue = ns.Database.QuestXP(record.id)
    if (xpValue or 0) <= 0 and ns.Database.KnowsQuestXP() and not ns.Unseen.quests[record.id]
        and not ns.Dungeons.Of(record) then
        return 0 -- players have met it, and nobody got anything for it; of dungeon quests few have been handed in yet
    end
    return ns.Xp.ForQuest(record, playerLevel, xpLevel, xpValue)
end

--- Quests against elite creatures near your own level are meant for a group. They stay in, since
--- some players have one, but at a fraction of their XP so solo quests go first. How big a fraction
--- depends on the party (ns.Group.EliteFactor).
Candidates.ELITE_LEVELS = 5 -- elites this many levels below the player can be done alone

local eliteCache = {} -- [questId] = level of its toughest elite objective, or false

local databaseObjectives

local FIGHT = { "defeat", "defend", "slay", "kill", "destroy", "assault", "fight" }

--- Whether the quest's own words speak of a fight. With a friendly NPC that is what tells a duel from a talk.
local function speaksOfFight(record)
    local text = ns.Database.EnglishText(record):lower()
    for _, word in ipairs(FIGHT) do
        if text:find("%f[%a]" .. word) then -- not the "skills" to practise with a new pet
            return true
        end
    end
    return false
end

--- Level of the toughest creature that must be killed for the quest and only comes as an elite. Many whom a
--- quest only wants the player to listen to are elites too, such as Tirion Fordring.
---@return number? level nil when there is none
local function eliteLevel(record)
    local level = eliteCache[record.id]
    if level == nil then
        level = false
        local faction, peaceful = ns.PlayerState.state.faction, not speaksOfFight(record)
        for _, entry in ipairs(databaseObjectives(record)) do
            local elite, ordinary = nil, false
            for _, npcId in ipairs(entry.npcIds and entry.npcIds() or {}) do
                if ns.Database.NpcIsElite(npcId) and not (peaceful and ns.Database.IsFriend(npcId, faction)) then
                    elite = math.min(elite or math.huge, ns.Database.NpcLevel(npcId) or math.huge)
                else
                    ordinary = true
                end
            end
            if elite and not ordinary then
                level = math.max(level or 0, elite)
            end
        end
        eliteCache[record.id] = level
    end
    return level or nil
end

---@param record table? nil for a quest QuestieDB does not know
---@return boolean
function Candidates.NeedsGroup(record, playerLevel)
    local level = record and eliteLevel(record)
    return level ~= nil and level > playerLevel - Candidates.ELITE_LEVELS
end

local function difficulty(record, playerLevel)
    local questLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, playerLevel)
    local factor = ns.Xp.DifficultyFactor(questLevel, playerLevel)
    return Candidates.NeedsGroup(record, playerLevel) and factor * ns.Group.EliteFactor() or factor
end

--- Class quests often pay little XP but lead to an ability or an item for the class. So they count
--- for more than their XP, and never for less than a couple of ordinary quests of the player's level.
--- Tried on 14 characters of all nine classes against QuestieDB's data: with less than this, hunters
--- at level 10 were sent on without a pet; with more, routes went out of their way.
Candidates.CLASS_FACTOR = 2.5
Candidates.CLASS_FLOOR = 2

--- A quest for the player's own class, while the player wants those first.
---@return boolean
function Candidates.IsClassQuest(questId)
    return ns.Settings.Get("classQuests") == true and ns.Eligibility.IsClassQuest(ns.Database.QuestClasses(questId),
        ns.PlayerState.state.classFlag, ns.Database.AllClassesMask())
end

--- What a quest counts for when quests are compared: its XP, and what a better weapon among its rewards is worth.
--- A class quest counts for an ability or an item already, so it gets the higher of the two.
---@param plain boolean? leave the class out of it
---@return number value
---@return number weapon the part of it that is for the weapon
---@return WeaponReward? reward
local function questValue(questId, xp, level, plain)
    local reward = ns.Weapons.Of(questId)
    local weapon = reward and reward.worth or 0
    if not plain and Candidates.IsClassQuest(questId) then
        local class = math.max(xp * Candidates.CLASS_FACTOR, ns.Xp.Fallback(level) * Candidates.CLASS_FLOOR)
        return math.max(class, xp + weapon), math.max(0, xp + weapon - class), reward
    end
    return xp + weapon, weapon, reward
end

--- Says on the steps where a quest is taken and handed in that it gives a better weapon.
---@param reward WeaponReward?
local function noteWeapon(reward, ...)
    for index = 1, reward and select("#", ...) or 0 do
        local action = select(index, ...).action
        local damage, own = Util.FormatDecimal(reward.damage, 1), Util.FormatDecimal(reward.own, 1)
        local note = reward.own > 0 and L.NOTE_WEAPON:format(damage, own) or L.NOTE_FIRST_WEAPON:format(damage)
        action.note = action.note and action.note .. L.COMMA .. note or note
    end
end

local dropperCache = {} -- [itemId] = npcIds, or false

--- Whether an item is bought, or handed over by one of the player's own side.
local function isGiven(itemId, droppers)
    local place = ns.Database.ItemVendors(itemId) and ns.Locations.ForItem(itemId)[1]
    return place and place.sold
        or droppers[1] ~= nil and ns.Database.IsOwnSide(droppers[1], ns.PlayerState.state.faction)
end

--- The creatures to kill for an item, nil when nobody has to be killed. When the item also lies about in the world,
--- elites and creatures that are only in dungeons are no reason to call it a fight: Well Stones lie by every well in
--- Mulgore, and one boss in Maraudon has them too.
local function itemDroppers(itemId)
    local npcIds = dropperCache[itemId]
    if npcIds == nil then
        local droppers, objectIds = ns.Database.ItemSources(itemId)
        local liesAbout = false
        for _, objectId in ipairs(droppers and objectIds or {}) do
            liesAbout = liesAbout or #ns.Locations.ForObject(objectId) > 0
        end
        npcIds = droppers and not isGiven(itemId, droppers) and droppers or false
        if npcIds and liesAbout then
            npcIds = {}
            for _, npcId in ipairs(droppers) do
                if not ns.Database.NpcIsElite(npcId) and #ns.Locations.ForNpc(npcId) > 0 then
                    npcIds[#npcIds + 1] = npcId
                end
            end
            npcIds = #npcIds > 0 and npcIds
        end
        dropperCache[itemId] = npcIds
    end
    return npcIds or nil
end

--- How QuestieDB marks a creature that is not there to be killed (its ICON_TYPEs): something happens at it, it is a
--- thing, it is talked to, or something is used on it. That goes for three in ten of the creatures that quests name.
local HAPPENS, THING, TALK, USE = 3, 4, 5, 17
local HARMLESS = { [HAPPENS] = true, [THING] = true, [TALK] = true, [USE] = true }

local NAME_OF = { Npc = "NpcName", Object = "ObjectName", Item = "ItemName" }

--- What something a quest asks for is called: for the player, and in English for ns.Asks. For some, QuestieDB has
--- words such as "Tower Captured", and only in English.
---@param entity string "Npc" | "Object" | "Item"
---@param words string?
---@return string? name, string? english
local function namesOf(entity, id, words)
    local name = ns.Database[NAME_OF[entity]](id)
    return not ns.translated and words or name or words, words or ns.Database.EnglishName(entity, id)
end

--- The same for a place to go to. The quest's own words are in the player's language.
local function placeName(record, words)
    return ns.translated and record.objectivesText and record.objectivesText[1] or words
end

--- Flattens a quest's database objectives into named entries that know their points, how many the quest asks
--- for when its text says so (asks), and the creatures to kill for them (npcIds, nil when there is nothing
--- to kill; when it is something they carry, drops() has the chances that are known). points() is a sample
--- where there are very many, points(true) all of them. `visit` is what is done by being there, and what kind of
--- stop that is (Route.WORK_SECONDS).
--- Groups: [1] creatures, [2] objects, [3] items, [5] kill credit (see QuestieDB General.t.lua).
function databaseObjectives(record)
    local entries = {}
    local objectives = record.objectives or {}
    -- Reading the text takes a moment and it is the same every time.
    record.asked = record.asked or {}
    local function asks(name)
        if name and record.asked[name] == nil then
            record.asked[name] = ns.Asks.Count(ns.Database.EnglishText(record), name) or false
        end
        return name and record.asked[name] or nil
    end

    ---@param mark number? see HARMLESS
    local function addCreatures(npcIds, name, english, mark, points)
        local count = asks(english)
        -- Some are used something on after a fight: "kill his soulless body, and then use the Voodoo Charm".
        local harmless = HARMLESS[mark] and not (mark == USE and speaksOfFight(record))
        entries[#entries + 1] = {
            name = name, asks = count, points = points,
            npcIds = not harmless and function() return npcIds end or nil,
            visit = harmless and (count or 1) == 1 and (mark == TALK and "talk" or mark == HAPPENS and "visit") or nil,
        }
    end

    for _, row in ipairs(objectives[1] or {}) do
        local npcId = row[1]
        local name, english = namesOf("Npc", npcId, row[2])
        addCreatures({ npcId }, name, english, row[3], function(all) return ns.Locations.ForNpc(npcId, all) end)
    end
    for _, row in ipairs(objectives[2] or {}) do
        local objectId = row[1]
        local name, english = namesOf("Object", objectId, row[2])
        entries[#entries + 1] = {
            name = name, asks = asks(english),
            points = function(all) return ns.Locations.ForObject(objectId, all) end,
        }
    end
    for _, row in ipairs(objectives[3] or {}) do
        local itemId, harmless = row[1], HARMLESS[row[3]]
        local name, english = namesOf("Item", itemId, row[2])
        entries[#entries + 1] = {
            name = name, asks = asks(english), visit = row[3] == TALK and "talk" or nil,
            points = function(all) return ns.Locations.ForItem(itemId, all) end,
            npcIds = not harmless and function() return itemDroppers(itemId) end or nil,
            drops = function() return ns.Database.DropChances(itemId) end,
        }
    end
    for _, row in ipairs(objectives[5] or {}) do
        local npcIds = row[1] or {}
        local name, english = namesOf("Npc", row[2], row[3])
        addCreatures(npcIds, name, english, row[4], function(all)
            local points = {}
            for _, npcId in ipairs(npcIds) do
                for _, point in ipairs(ns.Locations.ForNpc(npcId, all)) do
                    points[#points + 1] = point
                end
            end
            return points
        end)
    end
    local trigger = record.triggerEnd
    if trigger and trigger[2] then
        local name = placeName(record, trigger[1])
        entries[#entries + 1] = {
            name = name, event = true, visit = "visit",
            points = function(all) return ns.Locations.ForSpawnList(trigger[2], name, all) end,
        }
    end
    for _, row in ipairs(record.extraObjectives or {}) do
        if row[1] then
            entries[#entries + 1] = {
                name = row[3],
                points = function(all) return ns.Locations.ForSpawnList(row[1], row[3], all) end,
            }
        end
    end
    return entries
end

--- The entries a quest log line names. "Burly Rockjaw Trogg slain: 0/6" also contains "Rockjaw
--- Trogg", which is another objective, so a name inside a longer matching name does not count.
local function entriesNamedIn(text, entries)
    local named = {}
    for _, entry in ipairs(entries) do
        if Util.ContainsIgnoreCase(text, entry.name) then
            named[#named + 1] = entry
        end
    end
    local matched = {}
    for _, entry in ipairs(named) do
        local inside = false
        for _, other in ipairs(named) do
            inside = inside or (#other.name > #entry.name and Util.ContainsIgnoreCase(other.name, entry.name))
        end
        if not inside then
            matched[#matched + 1] = entry
        end
    end
    return matched
end

--- Pairs each unfinished quest log objective with the database entries that describe it.
--- Matching is by name ("Plainstrider Meat: 3/7" contains "Plainstrider Meat"); when no name
--- matches, the entry at the same position is used, which is how most quests are ordered.
---@return table[] list of { text, entries, index }
function Candidates.MatchObjectives(logObjectives, entries)
    local result, used = {}, {}
    for index, objective in ipairs(logObjectives) do
        if not objective.finished then
            local matched = entriesNamedIn(objective.text, entries)
            if #matched == 0 and entries[index] and not used[entries[index]] then
                matched[1] = entries[index]
            end
            for _, entry in ipairs(matched) do
                used[entry] = true
            end
            result[#result + 1] = { text = objective.text, entries = matched, index = index }
        end
    end
    -- A quest that is not ready but has no unfinished log objectives (an event or "go to"
    -- objective the log does not list) falls back to every database entry.
    if #result == 0 then
        result[1] = { text = nil, entries = entries, index = 0 }
    end
    return result
end

--- The places of these entries together. When they are a sample, `total` says how many there are.
local function collectPoints(entries, all)
    local points, total = {}, 0
    for _, entry in ipairs(entries) do
        local own = entry.points(all)
        for _, point in ipairs(own) do
            points[#points + 1] = point
        end
        total = total + (own.total or #own)
    end
    points.total = total
    return points
end

--- What kind of work an objective in the log is, for ns.Learning.
---@return string? kind "kill" | "drop" (creatures carry it, who knows how often) | "thing" (to pick up or use);
---  nil when nobody knows
function Candidates.KindOf(questId, entry, index)
    local kind = entry.objectives[index].type
    if kind == "object" then
        return "thing"
    end
    local record = ns.Database.Quest(questId)
    for _, match in ipairs(record and Candidates.MatchObjectives(entry.objectives, databaseObjectives(record)) or {}) do
        local first = match.index == index and match.entries[1]
        local place = first and first.points()[1]
        if place and place.sold then
            return nil
        elseif first then
            local npcIds = first.npcIds and first.npcIds()
            if first.visit then
                return nil
            elseif not npcIds or #npcIds == 0 then
                return "thing"
            end
            return first.drops and not next(first.drops()) and "drop" or "kill"
        end
    end
    return kind == "monster" and "kill" or nil
end

--- XP for a quest in the log: what the game says it pays, else the estimate from QuestieDB.
local function logXp(entry, record, playerLevel)
    return entry.xp or (record and questXp(record, playerLevel)) or ns.Xp.Fallback(playerLevel)
end

--- The unfinished objectives of a quest in the log, each with its places. What QuestieDB cannot
--- place is where the game's map shows the quest (one pin for all of them), or has no points.
---@param record table? nil for a quest QuestieDB does not know
---@return table[] steps { index, text, entries, points = point[], pinned = boolean }
local function openObjectives(questId, entry, record)
    local steps, pinUsed = {}, false
    local dungeon = ns.Dungeons.Of(record)
    for _, match in ipairs(Candidates.MatchObjectives(entry.objectives, record and databaseObjectives(record) or {})) do
        local points, pinned = collectPoints(match.entries), false
        -- Inside a dungeon is nowhere to send a player alone; ns.Dungeons says when it is worth a trip.
        if #points == 0 and not dungeon then
            local pin = ns.QuestPins.Point(questId, false)
            points, pinned = { pin }, pin ~= nil
        end
        if not (pinned and pinUsed) then
            steps[#steps + 1] = { index = match.index, text = match.text, entries = match.entries, points = points,
                pinned = pinned }
        end
        pinUsed = pinUsed or pinned
    end
    return steps
end

--- Every place where one objective can be done, not a sample: what is around a player who is there.
---@param index number the objective's
---@return table[] points none when QuestieDB does not know
function Candidates.Spots(questId, index, playerState)
    local record, entry = ns.Database.Quest(questId), playerState.active[questId]
    local entries = record and databaseObjectives(record) or {}
    if not entry then
        return collectPoints({ entries[index] }, true)
    end
    for _, match in ipairs(Candidates.MatchObjectives(entry.objectives, entries)) do
        if match.index == index then
            return collectPoints(match.entries, true)
        end
    end
    return {}
end

--- The creatures and people one objective is about, wherever they are.
---@param index number the objective's
---@return number[] npcIds none when it is about something else, or QuestieDB does not know
function Candidates.Creatures(questId, index, playerState)
    local record, entry = ns.Database.Quest(questId), playerState.active[questId]
    local entries = record and databaseObjectives(record) or {}
    local about = { entries[index] }
    for _, match in ipairs(entry and Candidates.MatchObjectives(entry.objectives, entries) or {}) do
        if match.index == index then
            about = match.entries
        end
    end
    local npcIds = {}
    for _, objective in ipairs(about) do
        for _, npcId in ipairs(objective.npcIds and objective.npcIds() or {}) do
            npcIds[#npcIds + 1] = npcId
        end
    end
    return npcIds
end

--- Where to hand in a quest from the log.
---@return table[] points
local function turnInPoints(questId, record)
    local points = record and ns.Locations.ForQuestGivers(record.finishedBy) or {}
    if #points == 0 then
        points = { ns.QuestPins.Point(questId, true) }
    end
    return points
end

--- Quests in the log with a step QuestieDB cannot place, for ns.QuestPins.
---@return table<number, boolean> [questId] = ready to turn in?
function Candidates.Unplaced(playerState)
    local wanted = {}
    for questId, entry in pairs(playerState.active) do
        local record = ns.Database.Quest(questId)
        if not entry.failed then
            if entry.ready then
                if not record or #ns.Locations.ForQuestGivers(record.finishedBy) == 0 then
                    wanted[questId] = true
                end
            else
                local entries = record and databaseObjectives(record) or {}
                for _, match in ipairs(Candidates.MatchObjectives(entry.objectives, entries)) do
                    if #collectPoints(match.entries) == 0 and not ns.Dungeons.Of(record) then
                        wanted[questId] = false
                    end
                end
            end
        end
    end
    return wanted
end

--- A red quest in the log with work left waits, the same as one that is not taken yet. What is done
--- can be handed in at any level, and what somebody else in the group has (ns.Group) is theirs.
---@return boolean
local function isTooHard(entry, record, level)
    return not entry.ready and not entry.foreign and record ~= nil and (ns.Eligibility.IsRed(record, level))
end

--- Actions for quests in the log. Quests whose places are unknown are counted, not dropped
--- silently, so the window can say how many it could not place.
---@return table[] actions, number unknownCount
---@return table[] tooHard one action for each red quest, with `fromLevel`: when the route takes it
function Candidates.FromQuestLog(playerState)
    local actions, unknown, tooHard = {}, 0, {}
    local level = playerState.level
    for questId, entry in pairs(playerState.active) do
        local record = ns.Database.Quest(questId)
        if not entry.failed then
            local xp = logXp(entry, record, level)
            local worth = questValue(questId, xp, level) / math.max(1, xp)
            local title = entry.title or (record and record.name) or ("#" .. questId)
            if entry.ready then
                local points = turnInPoints(questId, record)
                if #points > 0 then
                    actions[#actions + 1] = {
                        key = KIND_TURNIN .. ":" .. questId, kind = KIND_TURNIN, questId = questId,
                        title = title, detail = record and firstGiverName(record.finishedBy), xp = xp, points = points,
                        difficulty = worth,
                    }
                else
                    unknown = unknown + 1
                end
            else
                local steps = openObjectives(questId, entry, record)
                local share = xp / math.max(1, #steps)
                local list, wait = actions, isTooHard(entry, record, level)
                if wait then
                    list = {}
                end
                for _, step in ipairs(steps) do
                    if #step.points > 0 then
                        list[#list + 1] = {
                            key = KIND_OBJECTIVE .. ":" .. questId .. ":" .. step.index,
                            kind = KIND_OBJECTIVE, questId = questId, title = title,
                            detail = step.text, xp = share, points = step.points,
                            difficulty = (record and difficulty(record, level) or 1) * worth,
                        }
                    elseif not wait and not ns.Dungeons.Of(record) then
                        unknown = unknown + 1
                    end
                end
                if wait and list[1] and not ns.Dungeons.Of(record) then
                    list[1].fromLevel = select(2, ns.Eligibility.IsRed(record, level))
                    tooHard[#tooHard + 1] = list[1]
                end
            end
        end
    end
    return actions, unknown, tooHard
end

--- Pick-up action for a quest the game itself offers but our scan did not find: from QuestieDB
--- when it knows the giver, else at the spot the game shows.
local function offerAction(offer, playerState)
    local record = ns.Database.Quest(offer.questId)
    local xp = record and questXp(record, playerState.level) or ns.Xp.Fallback(playerState.level)
    local points = record and ns.Locations.ForQuestGivers(record.startedBy) or {}
    local detail = record and firstGiverName(record.startedBy)
    if #points == 0 then
        local point = ns.Offers.Point(offer)
        points = point and { point } or {}
    end
    if #points == 0 then
        return nil
    end
    return {
        key = KIND_PICKUP .. ":" .. offer.questId, kind = KIND_PICKUP, questId = offer.questId,
        title = (record and record.name) or offer.name or ("#" .. offer.questId), detail = detail,
        xp = xp, points = points, difficulty = 1, fromGame = true,
    }
end

--- Offers from the game that are not already among the scanned pickups or in the log.
---@param offers table<number, QuestOffer>
---@param scanned table<number, boolean> quest ids the scan found
---@return QuestOffer[]
function Candidates.ExtraOffers(offers, scanned, playerState, isHidden)
    local extra = {}
    for questId, offer in pairs(offers) do
        if not scanned[questId] and not playerState.activeSet[questId] and not playerState.completed[questId]
            and not (isHidden and isHidden(questId)) then
            extra[#extra + 1] = offer
        end
    end
    table.sort(extra, function(a, b) return a.questId < b.questId end)
    return extra
end

--- Actions for quests the player can pick up (ids come from the planner's eligibility scan),
--- plus the game's own offers that the scan missed.
---@param questIds number[]
---@param extraOffers QuestOffer[]?
---@return table[] actions
function Candidates.FromPickups(questIds, playerState, extraOffers)
    local actions = {}
    for _, offer in ipairs(extraOffers or {}) do
        actions[#actions + 1] = offerAction(offer, playerState)
    end
    for _, questId in ipairs(questIds) do
        local record = ns.Database.Quest(questId)
        if record then
            local points = ns.Locations.ForQuestGivers(record.startedBy)
            if #points > 0 then
                local xp, factor = questXp(record, playerState.level), difficulty(record, playerState.level)
                local value, weapon = questValue(questId, xp, playerState.level)
                actions[#actions + 1] = {
                    key = KIND_PICKUP .. ":" .. questId, kind = KIND_PICKUP, questId = questId,
                    title = record.name or ("#" .. questId), detail = firstGiverName(record.startedBy),
                    xp = xp, points = points, difficulty = factor * value / math.max(1, xp), weapon = factor * weapon,
                }
            end
        end
    end
    return actions
end

-- Route quests ---------------------------------------------------------------------------
-- The route planner (ns.Route) wants every stop of a quest up front: pick-up, one stop per
-- objective and the turn-in. NPCs are at their spawn nearest the player. An objective often has
-- several places where its creatures or items are found; it gets the best few of them, and the
-- planner picks the one that fits the rest of the route.

local clusterCache = {} -- [cacheKey .. ":" .. continent] = clusters
local creatureCache = {} -- [cacheKey] = average creature level, false when nothing is killed
local preyCache = {}     -- [cacheKey] = { [npcId] = true }: what is killed

function Candidates.InvalidateCache()
    wipe(clusterCache)
    wipe(creatureCache)
    wipe(preyCache)
    wipe(eliteCache)
    wipe(dropperCache)
    ns.Effort.InvalidateCache()
end

--- The level of what has to be killed for an objective, on average.
---@return number|false level 0 when unknown, false when there is nothing to kill
---@return table<number, boolean> prey [npcId] = true
local function creatureLevelOf(cacheKey, entries)
    local creatureLevel = creatureCache[cacheKey]
    if creatureLevel == nil then
        local sum, count, any, prey = 0, 0, false, {}
        for _, entry in ipairs(entries) do
            for _, npcId in ipairs(entry.npcIds and entry.npcIds() or {}) do
                any, prey[npcId] = true, true
                local npcLevel = ns.Database.NpcLevel(npcId)
                if npcLevel then
                    sum, count = sum + npcLevel, count + 1
                end
            end
        end
        creatureLevel = any and (count > 0 and sum / count or 0)
        creatureCache[cacheKey], preyCache[cacheKey] = creatureLevel, prey
    end
    return creatureLevel, preyCache[cacheKey]
end

local function clustersOf(cacheKey, points, continent)
    local key = cacheKey .. ":" .. continent
    local cached = clusterCache[key]
    if cached == nil then
        cached = ns.Route.Clusters(points, continent)
        clusterCache[key] = cached
    end
    return cached
end

local function npcStop(kind, record, givers, title, xp, player)
    local point = ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(givers), player)
    if not point then
        return nil
    end
    return {
        kind = kind, point = point,
        action = {
            key = kind .. ":" .. record.id, kind = kind, questId = record.id,
            title = title, detail = firstGiverName(givers), xp = xp,
        },
    }
end

-- Objectives whose numbers are not so many things to do: percent, copper and standing.
local NOT_COUNTED = { progressbar = true, money = true, reputation = true }

--- A stop for one objective.
---@param questId number
---@param step table { index, text, entries, points, pinned?, group?, asks? } see databaseObjectives
---@param logObjective table? QuestObjectiveInfo when the quest is in the log
local function objectiveStop(questId, step, title, level, player, anchors, logObjective)
    -- The log pairs text with entries (MatchObjectives), so its places are cached apart. A pin
    -- moves, so it is not cached at all.
    local index, text = step.index, step.text
    local cacheKey = questId .. (logObjective and ":log" or ":") .. index
    local clusters = step.pinned and ns.Route.Clusters(step.points, player.continent)
        or clustersOf(cacheKey, step.points, player.continent)
    if #clusters == 0 then
        return nil
    end
    local have = logObjective and logObjective.numFulfilled
    local need = logObjective and logObjective.numRequired
    if not logObjective and step.asks then
        have, need = 0, step.asks
    end
    local sold = step.points[1].sold -- all of it in one visit
    local visit = step.entries[1] and step.entries[1].visit -- somewhere to go, or something to set off there
    local units = not sold and not visit and not (logObjective and NOT_COUNTED[logObjective.type])
        and ns.Route.ObjectiveUnits(text, have, need, not step.pinned and #step.points or nil) or nil
    local creatureLevel, prey
    if units then
        creatureLevel, prey = creatureLevelOf(cacheKey, step.entries)
    end
    local wanted
    if creatureLevel then
        wanted = { units = units, group = step.group }
        for _, entry in ipairs(step.entries) do
            wanted.drops = wanted.drops or entry.drops and entry.drops()
        end
    end
    local slower, richer = 1, 1
    if logObjective and units then
        slower, richer = ns.Headway.Factor(questId, index, have)
    end
    local function look(cluster)
        local key = not step.pinned and cacheKey .. ":" .. player.continent .. ":" .. cluster.order
        if creatureLevel then
            local seconds, gain, kills, between = ns.Effort.Fighting(key, cluster.point, step.points, wanted, level,
                creatureLevel)
            return seconds * slower, gain * richer, kills, between
        end
        return ns.Effort.Gathering(key, cluster.point, step.points, units) * slower, 0
    end
    local work = units and units * ns.Route.SECONDS_PER_UNIT
        or ns.Route.WORK_SECONDS[sold and KIND_PICKUP or visit or KIND_OBJECTIVE]
    local options = ns.Route.Options(clusters, anchors, work, units and look or nil)
    -- What the kills pay, on top of the quest's own reward. Elites pay well but take far longer than the estimate, so
    -- they count for nothing.
    local gain = creatureLevel and not step.group and options[1].gain * ns.Xp.KILL_FACTOR * ns.Xp.REST_FACTOR or 0
    local between = {}
    for _, option in ipairs(options) do
        between[option.point] = option.between
    end
    return {
        kind = KIND_OBJECTIVE, point = options[1].point, work = options[1].work, options = options, gain = gain,
        prey = creatureLevel and prey or nil, kills = options[1].kills,
        action = {
            -- The same key as FromQuestLog uses, so skipping and pinning mean the same step.
            key = KIND_OBJECTIVE .. ":" .. questId .. ":" .. index, kind = KIND_OBJECTIVE,
            questId = questId, title = title, detail = text, xp = 0,
            logIndex = logObjective and index or nil,
            -- What one of them was reckoned to take and to pay.
            unitSeconds = units and options[1].work / slower / units or nil,
            seconds = not units and work or nil, -- where there is nothing to count: all of it
            unitGain = units and gain / richer / units or nil,
            between = between, -- [place] = seconds from one creature to the next there
            slower = slower,
        },
    }
end

local function killGain(stops)
    local gain = 0
    for _, stop in ipairs(stops) do
        gain = gain + (stop.gain or 0)
    end
    return gain
end

--- What a quest is worth for each thing it takes that merchants are often out of: the way there can be in vain.
--- An assumption; the game does not say how often.
Candidates.SCARCE_SHARE = 0.7

--- Marks a stop at somebody who may be out of what is needed.
---@return number share of the quest's value that counts
local function scarceness(stop)
    if not stop.point.scarce then
        return 1
    end
    stop.action.note = L.NOTE_SCARCE
    return Candidates.SCARCE_SHARE
end

local SPECIAL_EVENT = 2 -- specialFlags: completed by an event, such as an escort
--- Time for an escort or the like that starts at the quest giver, where the data has no place for it.
--- An assumption; the game does not say.
Candidates.EVENT_SECONDS = 300
--- What an escort takes: the talk and the ambushes, and for each yard from the giver to where it ends somebody
--- who walks. Assumptions too.
Candidates.ESCORT_SECONDS = 150
Candidates.ESCORT_PACE = 0.45
Candidates.ESCORT_MOST = 600
--- After this long it is over, one way or another: whoever it is has got there, or is lost.
Candidates.ESCORT_LASTS = 900

--- Words that say somebody has to be brought somewhere or kept alive.
local ESCORT_WORDS = { "escort", "protect", "defend", "escape", "safety", "break out" }

--- Whether a quest is an escort. They begin when the quest is taken, and whoever it is does not wait.
---@param record table? from ns.Database.Quest
---@return boolean
function Candidates.IsEscort(record)
    if not record or not record.triggerEnd or not record.triggerEnd[2] then
        return false
    end
    if record.escort == nil then
        record.escort = false
        local text = (record.triggerEnd[1] or "") .. " " .. ns.Database.EnglishText(record)
        for _, word in ipairs(ESCORT_WORDS) do
            record.escort = record.escort or Util.ContainsIgnoreCase(text, word)
        end
    end
    return record.escort
end

--- Seconds from taking the quest to where it ends.
---@param point table where it ends
local function escortSeconds(record, point)
    local _, yards = ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(record.startedBy), point)
    return math.min(Candidates.ESCORT_MOST, Candidates.ESCORT_SECONDS + Candidates.ESCORT_PACE * (yards or 0))
end

--- A quest not yet in the log: pick up, every database objective, turn in.
---@param after number? the quest that has to be done first
---@param plain boolean? see questValue
---@param across table? point on another continent, for what is not on this one
local function newQuest(record, level, player, after, plain, across)
    local title = record.name or ("#" .. record.id)
    local xp = questXp(record, level)
    local stops = {}
    stops[1] = npcStop(KIND_PICKUP, record, record.startedBy, title, xp, player)
    if not stops[1] then
        return nil
    end
    local turnin = npcStop(KIND_TURNIN, record, record.finishedBy, title, xp, player)
        or across and npcStop(KIND_TURNIN, record, record.finishedBy, title, xp, across)
    if not turnin then
        return nil
    end
    local anchors, group = { stops[1].point, turnin.point }, Candidates.NeedsGroup(record, level)
    local objectives = databaseObjectives(record)
    if #objectives == 0 and Util.HasFlag(record.specialFlags or 0, SPECIAL_EVENT) then
        stops[1].work = Candidates.EVENT_SECONDS
    end
    local pickup, sure = stops[1], 1
    for index, entry in ipairs(objectives) do
        local step = { index = index, text = entry.name, entries = { entry }, points = entry.points(), group = group,
            asks = entry.asks }
        local stop = objectiveStop(record.id, step, title, level, player, anchors)
            or across and objectiveStop(record.id, step, title, level, across, anchors)
        if not stop then
            return nil
        end
        sure = sure * scarceness(stop)
        if entry.event and Candidates.IsEscort(record) then
            stop.work = escortSeconds(record, stop.point)
            pickup.escort, pickup.exit = stop, stop.point
            pickup.work = ns.Route.WORK_SECONDS.pickup + stop.work
            pickup.action.note = L.NOTE_ESCORT
        else
            stops[#stops + 1] = stop
        end
    end
    stops[#stops + 1] = turnin
    local value, weapon, reward = questValue(record.id, xp, level, plain)
    local factor = difficulty(record, level) * sure
    noteWeapon(reward, pickup, turnin)
    return {
        questId = record.id, xp = xp, stops = stops, after = after,
        value = value * factor + killGain(stops), weapon = weapon * factor,
    }
end

--- A quest in the log: its unfinished objectives and the turn-in. When some of it has no known
--- place, the rest is still worth doing on the way, at a share of the XP (a partial quest).
---@param record table? nil for a quest QuestieDB does not know
local function logQuest(questId, record, entry, level, player)
    local title = entry.title or (record and record.name) or ("#" .. questId)
    local pays = logXp(entry, record, level)
    local xp = entry.foreign and 0 or pays -- somebody else's quest (ns.Group) pays them, not the player
    local stops, turnin, missing, sure, underway = {}, nil, 0, 1, nil
    local points = turnInPoints(questId, record)
    -- One on another continent is only worth a boat trip once the quest is done.
    local point = ns.Scoring.NearestPoint(points, player) or (entry.ready and points[1])
    if point then
        turnin = { kind = KIND_TURNIN, point = point, action = {
            key = KIND_TURNIN .. ":" .. questId, kind = KIND_TURNIN, questId = questId, title = title,
            detail = record and firstGiverName(record.finishedBy), xp = xp } }
    end
    if not entry.ready then
        local anchors = { player, turnin and turnin.point }
        local group = Candidates.NeedsGroup(record, level)
        local since = entry.takenAt and GetTime() - entry.takenAt
        for _, step in ipairs(openObjectives(questId, entry, record)) do
            step.group = group
            local stop = objectiveStop(questId, step, title, level, player, anchors,
                entry.objectives[step.index] or {})
            if stop then
                stops[#stops + 1] = stop
                sure = sure * scarceness(stop)
                if step.entries[1] and step.entries[1].event and Candidates.IsEscort(record) then
                    stop.work = escortSeconds(record, stop.point)
                    stop.action.seconds = stop.work
                    if since and since < Candidates.ESCORT_LASTS and not entry.foreign then
                        underway, stop.work = #stops, math.max(30, stop.work - since)
                        stop.action.note = L.NOTE_ESCORT_NOW
                    end
                end
            else
                missing = missing + 1
            end
        end
    end
    -- Already picked up: the work done so far is sunk, so the rest is worth the full XP.
    local value, weapon, reward = questValue(questId, pays, level)
    local factor = ((entry.ready or not record) and 1 or difficulty(record, level)) * sure
    if entry.foreign then
        value, weapon, reward = value - weapon, 0, nil -- and so is the weapon
    end
    if turnin and missing == 0 then
        stops[#stops + 1] = turnin
        noteWeapon(reward, turnin)
        return { questId = questId, xp = xp, value = value * factor + killGain(stops), weapon = weapon * factor,
            stops = stops, underway = underway }
    end
    if #stops == 0 then
        return nil
    end
    -- Nobody knows when it can be handed in, so the weapon does not count.
    local share = (value - weapon) * factor * ns.Scoring.WEIGHTS.objective / (#stops + missing)
    for _, stop in ipairs(stops) do
        stop.gain = stop.gain + share
    end
    return { questId = questId, xp = 0, value = killGain(stops), stops = stops, partial = true, underway = underway }
end

local function excluded(quest, isExcluded)
    if isExcluded(quest.questId) then
        return true
    end
    for _, stop in ipairs(quest.stops) do
        if isExcluded(quest.questId, stop.action.key) then
            return true
        end
    end
    return false
end

--- Of quests that rule each other out, such as the same summons from three trainers, the route gets
--- the one whose giver is closest.
---@param offered table<number, boolean> the quests that can be picked up
---@param player table where from
local function nearestOfItsKind(record, offered, player)
    local _, own = ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(record.startedBy), player)
    for _, otherId in ipairs(record.exclusiveTo or {}) do
        local other = offered[otherId] and ns.Database.Quest(otherId)
        if other then
            local _, distance = ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(other.startedBy), player)
            if distance and (not own or distance < own or (distance == own and otherId < record.id)) then
                return false
            end
        end
    end
    return true
end

--- Everything the route planner may choose from.
---@param playerState table ns.PlayerState.state
---@param pickupIds number[] quests the player can pick up now (from the planner's scan)
---@param player table position { continent, wx, wy }
---@param options table { isExcluded = fun(questId, key?): boolean, allowNew = boolean,
---                       eligibility = EligibilityContext, yield = fun()?,
---                       offers = QuestOffer[]? (the game's offers the scan missed),
---                       leads = table<number, number[]>? (the quests that wait for a quest),
---                       overseas = table? { ashore = point, zones = table<number, boolean> } (zones on another
---                       continent that count too, and where the player gets there),
---                       weight = fun(questId): number? (how many players a quest helps) }
---@return RouteQuest[] quests
---@return number unknown quests in the log that cannot be placed
---@return table<number, string> left quests on offer that cannot be planned at all: [questId] = "UNKNOWN"
---                       (no place for some of it) or "OTHER" (it rules out one that is closer)
function Candidates.RouteQuests(playerState, pickupIds, player, options)
    local quests, known, unknown, left = {}, {}, 0, {}
    local level = playerState.level
    local isExcluded = options.isExcluded or function() return false end

    local yield, sea = options.yield or function() end, options.overseas
    local weights = {} -- [questId] = how many players it helps

    local function add(quest)
        yield() -- first-time data reads can be slow; let the caller spread them over frames
        if quest and not excluded(quest, isExcluded) then
            if options.weight then
                -- Nobody can take a follow-up yet; those who do the quest before it will.
                local weight = quest.after and weights[quest.after] or options.weight(quest.questId)
                local weapon = quest.weapon or 0 -- that is for the player alone
                weights[quest.questId], quest.value = weight, (quest.value - weapon) * weight + weapon
            end
            quests[#quests + 1] = quest
            known[quest.questId] = true
            return quest
        end
    end

    for questId, entry in pairs(playerState.active) do
        if not entry.failed then
            known[questId] = true
            local record = ns.Database.Quest(questId)
            if not isTooHard(entry, record, level) then
                local quest = logQuest(questId, record, entry, level, player)
                if not quest and sea then
                    quest = logQuest(questId, record, entry, level, sea.ashore)
                    if quest then
                        quest.from = sea.ashore
                    end
                end
                if not add(quest) and not isExcluded(questId) then
                    unknown = unknown + 1
                end
            end
        end
    end
    if not options.allowNew then
        return quests, unknown, left
    end
    for _, offer in ipairs(options.offers or {}) do
        local record = not known[offer.questId] and ns.Database.Quest(offer.questId)
        local quest = record and newQuest(record, level, player)
        if not quest then
            -- Only the game knows this one (new Forever content): the pick-up is the part we can
            -- route, worth what a pick-up is worth in the one-step ranking.
            local action = offerAction(offer, playerState)
            local point = action and ns.Scoring.NearestPoint(action.points, player)
            if point then
                quest = { questId = offer.questId, xp = action.xp, value = action.xp * ns.Scoring.WEIGHTS.pickup,
                    partial = true, stops = { { kind = KIND_PICKUP, point = point, action = action } } }
            end
        end
        if quest then
            known[offer.questId] = true
            add(quest)
        end
    end
    local offered = Util.ToSet(pickupIds)
    --- The same for a quest that begins in one of the zones the player might cross the sea for.
    local function overseas(record, plain)
        local point = sea and ns.Scoring.NearestPoint(ns.Locations.ForQuestGivers(record.startedBy), sea.ashore)
        local quest = point and sea.zones[point.uiMapId] and newQuest(record, level, sea.ashore, nil, plain, player)
        if quest then
            quest.from = sea.ashore
        end
        return quest
    end
    for _, questId in ipairs(pickupIds) do
        -- The scan may be older than the last turn-in.
        local record = not known[questId] and not playerState.completed[questId] and ns.Database.Quest(questId)
        if record and nearestOfItsKind(record, offered, player) then
            -- A summons to a class quest that can be had without it is not worth a detour.
            local plain = offered[record.nextQuestInChain or 0]
            local quest = newQuest(record, level, player, nil, plain, sea and sea.ashore) or overseas(record, plain)
            if not quest then
                left[questId] = "UNKNOWN"
            end
            add(quest)
        elseif record then
            left[questId] = "OTHER"
        end
    end

    -- Quests of the next level: the route may pick them up once it has earned the XP to get there.
    local nextLevel = options.nextLevel
    local function markNextLevel(quest, needXp)
        quest.needXp = needXp
        quest.stops[1].action.needLevel = nextLevel.level
    end
    if nextLevel then
        local later = Util.ToSet(nextLevel.ids)
        for _, questId in ipairs(nextLevel.ids) do
            local record = not known[questId] and not playerState.completed[questId] and ns.Database.Quest(questId)
            local quest = record and nearestOfItsKind(record, later, player) and newQuest(record, level, player)
            if quest then
                markNextLevel(quest, nextLevel.needXp)
                add(quest)
            end
        end
    end

    -- Follow-ups down each chain (Candidates.CHAIN_DEPTH steps): each becomes available once its
    -- parent in the route is turned in. A follow-up of the next level also waits for the XP.
    local ctx = options.eligibility
    local nextCtx = ctx and nextLevel and setmetatable({ level = nextLevel.level }, { __index = ctx })
    local ancestors = {} -- [quest] = { [questId] = true } quests done before it in its chain
    local frontier = {}
    for _, quest in ipairs(quests) do
        if not quest.partial then
            frontier[#frontier + 1] = quest
        end
    end
    for _ = 1, Candidates.CHAIN_DEPTH do
        local nextFrontier = {}
        for _, parent in ipairs(frontier) do
            local record = ns.Database.Quest(parent.questId)
            local children = {}
            for _, childId in ipairs(record and record.childQuests or {}) do
                children[#children + 1] = childId
            end
            if record and record.nextQuestInChain and record.nextQuestInChain ~= 0 then
                children[#children + 1] = record.nextQuestInChain
            end
            for _, childId in ipairs(options.leads and options.leads[parent.questId] or {}) do
                children[#children + 1] = childId
            end
            local done = setmetatable({ [parent.questId] = true }, { __index = ancestors[parent] })
            local siblings, giver = Util.ToSet(children), parent.stops[#parent.stops].point
            for _, childId in ipairs(children) do
                local child = ctx and not known[childId] and ns.Database.Quest(childId)
                if child and not Util.AnyIn(child.exclusiveTo, known) and nearestOfItsKind(child, siblings, giver) then
                    local completed = setmetatable({}, { __index = function(_, questId)
                        return done[questId] or ctx.completed[questId]
                    end })
                    local active = setmetatable({}, { __index = function(_, questId)
                        if done[questId] then
                            return false
                        end
                        return ctx.active[questId]
                    end })
                    local childCtx = setmetatable({ completed = completed, active = active }, { __index = ctx })
                    local needXp = parent.needXp
                    local ok = ns.Eligibility.Check(child, childCtx)
                    if not ok and nextCtx then
                        local childNextCtx = setmetatable({ level = nextLevel.level }, { __index = childCtx })
                        ok = ns.Eligibility.Check(child, childNextCtx)
                        needXp = ok and math.max(needXp or 0, nextLevel.needXp) or needXp
                    end
                    if ok then
                        known[childId] = true
                        local quest = add(newQuest(child, level, parent.from or player, parent.questId))
                        if quest then
                            quest.from = parent.from
                            if needXp then
                                markNextLevel(quest, needXp)
                            end
                            ancestors[quest] = done
                            nextFrontier[#nextFrontier + 1] = quest
                        end
                    end
                end
            end
        end
        frontier = nextFrontier
    end
    return quests, unknown, left
end

--- How many steps down a quest chain the route looks for follow-ups.
Candidates.CHAIN_DEPTH = 3

--- A step by its parts, the way the lists above build them. For a route from somebody else.
---@param kind string "pickup" | "objective" | "turnin"
---@param index number the objective's
---@return table? action nil for a quest nobody here knows
function Candidates.Step(kind, questId, index, playerState)
    local record, entry = ns.Database.Quest(questId), playerState.active[questId]
    if not record and not entry then
        return nil
    end
    local action = { key = kind .. ":" .. questId, kind = kind, questId = questId,
        title = entry and entry.title or record and record.name or ("#" .. questId), xp = 0 }
    if kind == KIND_OBJECTIVE then
        local objective = entry and entry.objectives[index]
        local known = not objective and record and databaseObjectives(record)[index]
        action.key = action.key .. ":" .. index
        action.logIndex = entry and index or nil
        action.detail = objective and objective.text or known and known.name or nil
    else
        if not (entry and entry.foreign) then
            action.xp = entry and logXp(entry, record, playerState.level) or questXp(record, playerState.level)
        end
        action.detail = record and firstGiverName(kind == KIND_PICKUP and record.startedBy or record.finishedBy)
    end
    return action
end

-- Shared with Logic/Report.lua and Logic/Dungeons.lua.
Candidates.QuestXp = questXp
Candidates.DatabaseObjectives = databaseObjectives
Candidates.CollectPoints = collectPoints
