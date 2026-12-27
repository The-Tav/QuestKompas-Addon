-- How the player wants to level. The fastest route goes wherever the most XP for the time is, and not everybody
-- likes to be sent to another zone for that:
--
--   fast      the route as ns.Route finds it, wherever that leads
--   balanced  quests in the zone the player is working in count for more, so it is left later
--   zone      everything worth doing in one zone, and then on to the next
--
-- The last two need to know which zone that is. It is where the player gets things done, not where they happen to be:
-- the way to a trainer or a boat leads through others. What belongs to a zone is what is done there: a quest
-- that is taken in Westfall for something in Duskwood is one of Duskwood's.

local _, ns = ...
local Style = ns.NewModule("Style")

local L = ns.L

Style.DEFAULT = "fast"
Style.HOME_WEIGHT = 1.5  -- balanced: what the zone's quests count for
Style.MAX_LOSS = 600     -- a quest may take so many seconds more than it is worth by what others in the zone pay
Style.LOSS_KEEP = 0.75   -- one that has been left out for that stays out until it takes this much less
Style.SETTLED_QUESTS = 3 -- so many to do here, and the player is at work in the zone when nothing else is known
Style.SETTLED_STOPS = 3  -- so many steps of a plan in a zone make it the next one to finish
Style.MOVED_SECONDS = 60 -- getting things done in another zone for this long makes that the player's zone
Style.SAY_SECONDS = 600  -- a zone done sooner than this is not told about: some quests go to and fro between two

local KEYS = { "fast", "balanced", "zone" }
local STYLES = {
    fast = { name = "STYLE_FAST", note = "STYLE_FAST_NOTE" },
    balanced = { name = "STYLE_BALANCED", note = "STYLE_BALANCED_NOTE" },
    zone = { name = "STYLE_ZONE", note = "STYLE_ZONE_NOTE" },
}

-- A capital has a map of its own, but whoever does the quests of Elwynn Forest hands some of them in in Stormwind.
local ZONE_ROUND_CITY = {
    [1453] = 1429, -- Stormwind City, Elwynn Forest
    [1455] = 1426, -- Ironforge, Dun Morogh
    [1457] = 1438, -- Darnassus, Teldrassil
    [1454] = 1411, -- Orgrimmar, Durotar
    [1456] = 1412, -- Thunder Bluff, Mulgore
    [1458] = 1420, -- Undercity, Tirisfal Glades
}

local store = {}  -- QuestKompasCharDB.style: { home = uiMapId? }, the zone the player is working in
local wish        -- the player asked for the zone they are in: "chosen" with the style, "here" by itself
local left        -- { uiMapId, name, count, quests = { [questId] = true } }: what there is to do there
local leftOut = {} -- [questId] = true: not worth doing with its zone, because it takes so long for what it pays
local since       -- when that zone became theirs, GetTime(); nil for one from before the last login
local last        -- { uiMapId, name, brief }: the zone that was finished last, until the player is at work in the next
local progress    -- [questId] = how much of it was done at the last look
local away        -- { uiMapId, at }: getting things done in another zone, since when

---@param saved table per-character SavedVariables
function Style.Initialize(saved)
    store, wish, left, leftOut, last, progress, away, since = saved, nil, nil, {}, nil, nil, nil, nil
    store.home = tonumber(store.home) -- in case somebody edited the file
end

---@return string[] keys in the order to show them
function Style.Keys()
    return KEYS
end

---@return { name: string, note: string }? names of texts in Locales/
function Style.Get(key)
    return STYLES[key]
end

---@return string key
function Style.Current()
    local key = ns.Settings.Get("playStyle")
    return STYLES[key] and key or Style.DEFAULT
end

--- The style somebody means: its key, or the beginning of its name.
---@param text string
---@return string? key
function Style.Find(text)
    text = ns.Util.Lower(text)
    for _, key in ipairs(KEYS) do
        if key == text or ns.Util.Lower(L[STYLES[key].name]):sub(1, #text) == text then
            return key
        end
    end
end

--- The player chose a style. One that has to do with a zone begins with the one they are in.
function Style.Changed()
    left, last, wish = nil, nil, "chosen"
end

--- The zone the player could make theirs: the one they are in, when the route has another in mind.
---@param uiMapId number? where the player is
---@return number? uiMapId
function Style.OfferHere(uiMapId)
    local here = Style.ZoneOf(uiMapId)
    return Style.Current() ~= Style.DEFAULT and here ~= store.home and here or nil
end

--- The player wants to stay in the zone they are in, and not go to the one the route has in mind.
function Style.FinishHere()
    wish = "here"
    ns.Planner.StartOver()
end

--- The zone a map belongs to: itself, or what lies round a city.
---@param uiMapId number?
---@return number? uiMapId
function Style.ZoneOf(uiMapId)
    return ZONE_ROUND_CITY[uiMapId] or uiMapId
end

--- Whether zones are finished one by one.
---@return boolean
function Style.IsByZone()
    return Style.Current() == "zone"
end

--- What is left to do in the zone that is being finished.
---@return { uiMapId: number, name: string, count: number }? nil when the route is not held to one
function Style.Left()
    return left
end

--- Why a quest waits that could be done now: the zone that is being finished comes first, or the quest is one of
--- that zone and there was no more room in the route.
---@param questId number
---@return string? reason nil when it has nothing to do with the zone
function Style.Reason(questId)
    if not left or leftOut[questId] then
        return nil
    end
    return left.quests[questId] and L.STYLE_LATER or L.STYLE_FIRST:format(left.name)
end

--- Whether a quest of the zone that is being finished is left out, for it takes too long for what it pays.
---@return boolean
function Style.IsPoor(questId)
    return left ~= nil and leftOut[questId] == true
end

--- Nothing is known any more, for example because somebody else plans the route.
function Style.Clear()
    left = nil
end

-- What belongs to a zone ---------------------------------------------------------------------------

--- Whether a step can be done in a zone. One with several places is held to those that are there.
local function isIn(stop, zone)
    local options = stop.options
    if not options then
        return Style.ZoneOf(stop.point.uiMapId) == zone
    end
    local inside = {}
    for _, option in ipairs(options) do
        if Style.ZoneOf(option.point.uiMapId) == zone then
            inside[#inside + 1] = option
        end
    end
    return inside[1] ~= nil, inside
end

--- The steps of a quest that belong to a zone: all of them, or what comes before it leads out.
---@return RouteStop[]? steps nil when none of the work is there
---@return table<RouteStop, table[]> places the places there, for the steps that have several
local function stepsIn(quest, zone)
    local steps, places, work = {}, {}, false
    for index, stop in ipairs(quest.stops) do
        local inside, options = isIn(stop, zone)
        if inside then
            -- Handing in comes after everything else.
            if stop.kind ~= "turnin" or #steps == index - 1 then
                steps[#steps + 1], places[stop] = stop, options
                work = work or stop.kind ~= "pickup" or stop.escort ~= nil
            end
        elseif stop.kind == "pickup" then
            return nil, places
        end
    end
    return work and steps or nil, places
end

--- Whether a quest is one to do now, by itself: not grey, and not one for a group.
---@return boolean
---@return boolean? hard it shows orange, so it is better left till last
local function isForNow(quest, state)
    local record, questId = ns.Database.Quest(quest.questId), quest.questId
    if not record then
        return true
    end
    local questLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, state.level)
    if questLevel < state.level - (state.trivialRange or 0) and not ns.Candidates.IsClassQuest(questId) then
        return false
    elseif ns.Dungeons.Of(record) or ns.Nearby.IsBattleground(record)
        or ns.Candidates.NeedsGroup(record, state.level) and ns.Group.EliteFactor() < 1 then
        return false
    end
    return true, ns.Eligibility.SuitsFrom(record, state.level) > state.level
end

--- What the quests of a zone usually pay for their time: half of them pay more.
---@param entries table[] { quest, seconds }
---@return number xpPerSecond
local function usualPace(entries)
    local paces = {}
    for _, entry in ipairs(entries) do
        if entry.quest.value > 0 then
            paces[#paces + 1] = entry.quest.value / entry.seconds
        end
    end
    table.sort(paces)
    return paces[math.ceil(#paces / 2)] or 0
end

--- The quests of a zone that the player can do now. Those that show orange only when there is nothing else.
---@param quests RouteQuest[] a follow-up comes after what it waits for
---@param travel fun(a, b): number seconds
---@return table[] list { quest, steps, places }
---@return number count how many of them do not wait for the next level
local function questsOf(quests, zone, travel)
    local state, leads = ns.Group.State(), {}
    for _, quest in ipairs(quests) do
        if quest.after then
            leads[quest.after] = true
        end
    end
    local entries = {}
    for _, quest in ipairs(quests) do
        local steps, places = stepsIn(quest, zone)
        local now, hard = false, nil
        if steps and (quest.value > 0 or leads[quest.questId]) then
            now, hard = isForNow(quest, state)
        end
        if now then
            entries[#entries + 1] = { quest = quest, steps = steps, places = places, hard = hard,
                seconds = ns.Nearby.TripSeconds({ stops = steps }, travel) }
        end
    end
    local pace = usualPace(entries)
    for _, entry in ipairs(entries) do
        local questId, loss = entry.quest.questId, pace > 0 and entry.seconds - entry.quest.value / pace or 0
        leftOut[questId] = loss > Style.MAX_LOSS * (leftOut[questId] and Style.LOSS_KEEP or 1) or nil
    end
    --- @param withHard boolean
    local function choose(withHard)
        local list, count, whole = {}, 0, {}
        for _, entry in ipairs(entries) do
            local quest = entry.quest
            if not leftOut[quest.questId] and (withHard or not entry.hard)
                and (not quest.after or whole[quest.after]) then
                list[#list + 1] = entry
                whole[quest.questId] = #entry.steps == #quest.stops
                count = count + (quest.needXp and 0 or 1)
            end
        end
        return list, count
    end
    local list, count = choose(false)
    if count == 0 then
        return choose(true)
    end
    return list, count
end

--- What to call a zone: by the city in it when all there is to do is there.
---@param list table[] from questsOf
---@return string
local function nameOf(zone, list)
    local city
    for _, entry in ipairs(list) do
        for _, stop in ipairs(entry.steps) do
            local places = entry.places[stop]
            city = (places and places[1] or stop).point.uiMapId
            if city == zone then
                return ns.Zones.MapName(zone)
            end
        end
    end
    return ns.Zones.MapName(city or zone)
end

-- Which zone it is ---------------------------------------------------------------------------------

--- Whether the player has been getting things done somewhere else for a while. Then that is where they want to be.
---@param here number uiMapId
---@return boolean
local function hasMoved(here, now)
    local before, changed = progress, false
    progress = {}
    for questId, entry in pairs(ns.PlayerState.state.active) do
        local sum = 0
        for _, objective in ipairs(entry.objectives) do
            sum = sum + (objective.numFulfilled or 0) + (objective.finished and 1 or 0)
        end
        progress[questId] = sum
        changed = changed or before ~= nil and before[questId] ~= nil and sum > before[questId]
    end
    if not changed then
        return false
    elseif here == store.home then
        away, last = nil, nil
        return false
    elseif not away or away.uiMapId ~= here then
        away = { uiMapId = here, at = now }
        return false
    end
    return now - away.at >= Style.MOVED_SECONDS
end

local function setHome(uiMapId)
    store.home, away, since = uiMapId, nil, uiMapId and GetTime() or nil
end

--- Settles on the zone the player is in when they asked for it, are at work there, or have just finished it and there
--- is something new.
---@param player table position
---@param here number the zone it belongs to
local function lookRound(player, here, quests, travel)
    local moved, asked = hasMoved(here, GetTime()), wish
    wish = nil
    local back = last ~= nil and here == last.uiMapId
    if here == store.home or not (moved or asked or back or not store.home and not last) then
        return
    end
    local _, count = questsOf(quests, here, travel)
    -- In a city the player may only have come for the trainer.
    local isCity = here ~= player.uiMapId
    if asked == "here" or moved or back or asked and not isCity then
        if count > 0 then
            setHome(here)
            last = not back and last or nil
        elseif asked == "here" then
            ns.Util.Print(L.STYLE_NOTHING:format(ns.Zones.MapName(here)))
        end
    elseif not isCity and count >= Style.SETTLED_QUESTS then
        setHome(here)
    end
end

--- Finds out which zone the player is working in, before a route is planned, and marks its quests: with `now`, the
--- steps that come before anything else, or by letting them count for more.
---@param player table position
---@param quests RouteQuest[] from ns.Candidates.RouteQuests
---@param travel fun(a, b): number seconds
function Style.Prepare(player, quests, travel)
    local style = Style.Current()
    local before = left
    left = nil
    if style == "fast" then
        store.home, wish, last, progress, away = nil, nil, nil, nil, nil
        return
    end
    if wish == "chosen" then
        setHome(nil)
    end
    lookRound(player, Style.ZoneOf(player.uiMapId), quests, travel)
    if not store.home then
        return
    end
    local list, count = questsOf(quests, store.home, travel)
    if count == 0 then
        last = { uiMapId = store.home, name = before and before.name or ns.Zones.MapName(store.home),
            brief = since ~= nil and GetTime() - since < Style.SAY_SECONDS }
        setHome(nil)
        return
    end
    if style == "balanced" then
        for _, entry in ipairs(list) do
            -- What a weapon among its rewards is worth is the same everywhere.
            local quest, weapon = entry.quest, entry.quest.weapon or 0
            quest.value = (quest.value - weapon) * Style.HOME_WEIGHT + weapon
        end
        return
    end
    left = { uiMapId = store.home, name = nameOf(store.home, list), count = count, quests = {} }
    for _, entry in ipairs(list) do
        entry.quest.now, left.quests[entry.quest.questId] = entry.steps, true
        for stop, places in pairs(entry.places) do
            stop.options, stop.point, stop.work = places, places[1].point, places[1].work
        end
    end
end

--- Which zone comes next when there is none to finish: the first the plan has something to do in for a while.
---@param plan table from ns.Route.Plan
---@param quests RouteQuest[] what it was made of
---@param travel fun(a, b): number seconds
---@return boolean found then there is a new route to plan, with that zone first
function Style.Settle(plan, quests, travel)
    if store.home or not Style.IsByZone() then
        return false
    end
    local stops = {}
    for _, stop in ipairs(plan.stops) do
        local zone = Style.ZoneOf(stop.point.uiMapId)
        if zone then
            stops[zone] = (stops[zone] or 0) + 1
            local list, count = {}, 0
            if stops[zone] == Style.SETTLED_STOPS then
                list, count = questsOf(quests, zone, travel)
            end
            if count > 0 then
                if last and not last.brief then
                    ns.Util.Print(L.STYLE_DONE:format(last.name, nameOf(zone, list)))
                end
                setHome(zone)
                return true
            end
        end
    end
    return false
end
