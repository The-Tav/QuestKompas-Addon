-- One route for a party. Party members who run QuestKompas tell each other what they have in the
-- quest log, how far they are and which quests they can take. One of them (the party leader, if
-- they have the addon) plans a route for everybody, where a quest counts once for each player it
-- helps, and sends the stops to the others. So all see the same route.
--
-- Members without the addon still count: the game says which of the player's quests they are on, and
-- those quests weigh more in the player's own route.
--
-- Messages go over the game's addon channel to the party only. Each is one letter for its kind, the
-- protocol, a number and the part it is, then the content:
--
--   H  hello      addon version, level, 1 when an answer is wanted
--   L  quest log  788r;789s.3/10.0/1   (r: ready to hand in, s: can be shared, have/need per objective)
--   O  offers     quests the sender can take, as steps from one id to the next
--   R  route      seconds,xp,earns,quests;p788@1411,42.1,68.3;o788.1@...;t788@...
--
-- What comes in is somebody else's text: it is only ever read as numbers, within limits, and only
-- from members of the party.

local _, ns = ...
local Group = ns.NewModule("Group")

local L, Util = ns.L, ns.Util

Group.PREFIX = "QuestKompas"
Group.PROTOCOL = 1
Group.PART_BYTES = 225        -- of the 255 the game allows, with room for the header
Group.BURST = 6               -- the game lets a few messages through at once, then one a second
Group.LOG_SECONDS = 4         -- at least this long between two quest logs
Group.ROUTE_REPEAT = 45       -- an unchanged route is sent again this often ...
Group.ROUTE_LIFE = 120        -- ... and forgotten when it has not come for this long
Group.MAX_STOPS = 14
Group.MAX_COUNT = 9999        -- of one thing an objective asks for
Group.MAX_PARTS = 12
Group.MAX_QUESTS = 60
Group.MAX_OFFERS = 600
Group.MAX_QUEST_ID = 9999999
Group.ELITE_FACTOR = { 0, 0.65 } -- what elite quests count for alone and for two; for more, all of it

local OK, THROTTLED, NOT_IN_GROUP, CHANNEL_THROTTLED, LOCKDOWN = 0, 3, 5, 8, 11 -- Enum.SendAddonMessageResult
local KIND_LETTERS = { pickup = "p", objective = "o", turnin = "t" }
local KINDS = { p = "pickup", o = "objective", t = "turnin" }

local registered = false
local ownName, ownRealm
local members = {}            -- [full name] = { name, short, unit, hasAddon, quests, offers }
local partyUnits = 0
local company = 0 -- the others in the party, whether they share a route or not
local unnamed = false         -- somebody's name was not known yet
local rosterSeen              -- the party as it was read last, so that only a change counts
local ownOffers = {}          -- [questId] = true, from the planner's scan
local ownOfferList = {}
local wanted = {}             -- kinds of message to send: hello, log, offers, route
local queue = {}
local tokens, tickedAt = Group.BURST, nil
local messageId = 0
local parts = {}              -- [sender .. kind] = { id, total, got, count }
local logSentAt, routeSentAt = -math.huge, -math.huge
local logSent, offersSent     -- the last ones, so nothing is said twice
local routeText, routeSent    -- what to send, what was sent last
local route                   -- from the host: { text, seconds, xp, earns, quests, stops, at }
local merged                  -- the state and weights for planning, nil when out of date
local onChange = function() end

local function secret(value)
    return issecretvalue and issecretvalue(value) or false
end

--- Called when something the route depends on came in.
---@param callback fun()
function Group.OnChange(callback)
    onChange = callback
end

local function changed()
    merged = nil
    onChange()
end

-- Who is in the party -----------------------------------------------------------------------------

local function withRealm(name)
    if not name:find("-", 1, true) and ownRealm and ownRealm ~= "" then
        return name .. "-" .. ownRealm
    end
    return name
end

local function nameOf(unit)
    local name, realm = UnitFullName(unit)
    if not name or secret(name) or secret(realm) or name == UNKNOWNOBJECT then
        return nil -- the client learns a name a moment after the player joined
    end
    return withRealm(realm and realm ~= "" and name .. "-" .. realm or name), name
end

local function enabled()
    return ns.Settings.Get("groupRoute") == true
end

local function clear()
    members, partyUnits, route, merged, rosterSeen = {}, 0, nil, nil, nil
    wipe(wanted)
    wipe(queue)
    wipe(parts)
    routeText, routeSent, logSent, offersSent = nil, nil, nil, nil
end

--- The party in a line: who is there and online, and who leads. The game tells of the party far more
--- often than it changes, and every change costs a new route.
local function describe()
    local function leads(unit)
        local answer = UnitIsGroupLeader(unit)
        return not secret(answer) and answer and "*" or ""
    end
    local list = {}
    for name, member in pairs(members) do
        list[#list + 1] = name .. leads(member.unit) .. (UnitIsConnected(member.unit) and "" or "~")
    end
    table.sort(list)
    return partyUnits .. " " .. tostring(ownName) .. leads("player") .. " " .. table.concat(list, " ")
end

--- How many others are in the player's party; a raid is not one.
local function countOthers()
    local count = 0
    if IsInGroup and IsInGroup() and not IsInRaid() then
        for index = 1, 4 do
            count = count + (UnitExists("party" .. index) and 1 or 0)
        end
    end
    return count
end

--- Reads the party. Called when it changes, at login and when the setting changes.
function Group.Roster()
    local before, was = members, company
    company = countOthers()
    if not enabled() or not IsInGroup or not IsInGroup() or IsInRaid() then
        if next(before) or partyUnits > 0 then
            clear()
            changed()
        elseif company ~= was then
            changed() -- elites are for a group, and there is another one now
        end
        return
    end
    ownRealm = GetNormalizedRealmName and GetNormalizedRealmName() or ownRealm
    ownName = nameOf("player") or ownName
    if not registered and C_ChatInfo then
        C_ChatInfo.RegisterAddonMessagePrefix(Group.PREFIX)
        registered = true
    end
    members, partyUnits, unnamed = {}, 0, ownName == nil or ownRealm == nil
    local new = false
    for index = 1, 4 do
        local unit = "party" .. index
        if UnitExists(unit) then
            partyUnits = partyUnits + 1
            local name, short = nameOf(unit)
            if name then
                local member = before[name] or { name = name, short = short, quests = {}, offers = {} }
                new = new or not before[name]
                member.unit = unit
                members[name] = member
            else
                unnamed = true
            end
        end
    end
    if new then
        wanted.hello, wanted.log, wanted.offers = "ask", true, true
        routeSent, logSent, offersSent = nil, nil, nil
    end
    if route and not members[route.from] then
        route = nil
    end
    local seen = describe()
    if seen ~= rosterSeen then
        rosterSeen = seen
        changed()
    end
end

--- Party members with the addon who are online.
---@return table[]
local function partners()
    local list = {}
    for _, member in pairs(members) do
        if member.hasAddon and UnitIsConnected(member.unit) then
            list[#list + 1] = member
        end
    end
    table.sort(list, function(a, b) return a.name < b.name end)
    return list
end

--- How many players the party has, the player included; 1 when alone.
function Group.Size()
    return partyUnits + 1
end

--- Whether anybody shares this route.
function Group.Active()
    return #partners() > 0
end

--- Who plans for everybody: the party leader when they have the addon, else the first by name. All
--- come to the same answer from what they know of each other.
---@return string? name
function Group.Host()
    local list = partners()
    if #list == 0 then
        return nil
    end
    local leads = UnitIsGroupLeader("player")
    if not secret(leads) and leads then
        return ownName
    end
    local first = ownName
    for _, member in ipairs(list) do
        leads = UnitIsGroupLeader(member.unit)
        if not secret(leads) and leads then
            return member.name
        end
        first = (not first or member.name < first) and member.name or first
    end
    return first
end

function Group.IsHost()
    local host = Group.Host()
    return host ~= nil and host == ownName
end

-- Sending -----------------------------------------------------------------------------------------

local function post(kind, payload)
    messageId = messageId % 999 + 1
    local total = math.max(1, math.ceil(#payload / Group.PART_BYTES))
    for part = 1, total do
        queue[#queue + 1] = ("%s%d:%d:%d:%d:%s"):format(kind, Group.PROTOCOL, messageId, part, total,
            payload:sub((part - 1) * Group.PART_BYTES + 1, part * Group.PART_BYTES))
    end
end

local function encodeLog()
    local ids, out = {}, {}
    local active = ns.PlayerState.state.active
    for questId, entry in pairs(active) do
        if not entry.failed then
            ids[#ids + 1] = questId
        end
    end
    table.sort(ids)
    for _, questId in ipairs(ids) do
        local entry = active[questId]
        local shareable = C_QuestLog.IsPushableQuest and C_QuestLog.IsPushableQuest(questId)
        local text = { questId .. (entry.ready and "r" or "") .. (shareable and "s" or "") }
        for _, objective in ipairs(entry.objectives) do
            local need = math.max(1, objective.numRequired or 1)
            local have = objective.finished and need or math.min(need - 1, objective.numFulfilled or 0)
            text[#text + 1] = have .. "/" .. need
        end
        out[#out + 1] = table.concat(text, ".")
    end
    return table.concat(out, ";")
end

local function encodeOffers()
    local out, last = {}, 0
    for index = 1, math.min(#ownOfferList, Group.MAX_OFFERS) do
        out[index] = ownOfferList[index] - last
        last = ownOfferList[index]
    end
    return table.concat(out, ",")
end

--- Puts the next kind of message that is due in the queue.
local function fillQueue(now)
    if wanted.hello then
        post("H", ("%s,%d,%d"):format((tostring(ns.version):gsub("[^%w%.%-]", "")), ns.PlayerState.state.level,
            wanted.hello == "ask" and 1 or 0))
        wanted.hello = nil
    elseif not Group.Active() then
        return -- nobody to hear the rest
    elseif wanted.log and now - logSentAt >= Group.LOG_SECONDS then
        local text = encodeLog()
        if text ~= logSent then
            post("L", text)
            logSent, logSentAt = text, now
        end
        wanted.log = nil
    elseif routeText and Group.IsHost() and (routeText ~= routeSent or now - routeSentAt >= Group.ROUTE_REPEAT) then
        post("R", routeText)
        routeSent, routeSentAt = routeText, now
    elseif wanted.offers then
        local text = encodeOffers()
        if text ~= offersSent then
            post("O", text)
            offersSent = text
        end
        wanted.offers = nil
    end
end

--- Sends what is due, never faster than the game allows. Called once per planner tick.
---@param now number seconds (GetTime)
function Group.Tick(now)
    tokens = math.min(Group.BURST, tokens + (tickedAt and now - tickedAt or 0))
    tickedAt = now
    if unnamed and partyUnits > 0 then
        Group.Roster()
    end
    if route and now - route.at > Group.ROUTE_LIFE then
        route = nil
        onChange()
    end
    if not next(members) or not (C_ChatInfo and C_ChatInfo.SendAddonMessage)
        or (C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()) then
        return
    end
    if #queue == 0 then
        fillQueue(now)
    end
    while queue[1] and tokens >= 1 do
        local result = C_ChatInfo.SendAddonMessage(Group.PREFIX, queue[1], "PARTY")
        if result == THROTTLED or result == CHANNEL_THROTTLED or result == LOCKDOWN then
            tokens = 0
            return -- the same message again at the next tick
        elseif result == NOT_IN_GROUP then
            wipe(queue)
            return
        elseif result ~= OK and result ~= nil and result ~= true then
            Util.Debug("Group message refused: " .. tostring(result))
        end
        table.remove(queue, 1)
        tokens = tokens - 1
    end
end

--- The player's quest log changed.
function Group.LogChanged()
    merged = nil
    if next(members) then
        wanted.log = true
    end
end

--- The planner's scan found the quests the player can take.
---@param questIds number[]
function Group.SetOffers(questIds)
    ownOffers, ownOfferList = Util.ToSet(questIds), {}
    for index, questId in ipairs(questIds) do
        ownOfferList[index] = questId
    end
    table.sort(ownOfferList)
    merged = nil
    if next(members) then
        wanted.offers = true
    end
end

--- The host's plan, for the others. Only steps that concern quests are shared: a flight path or a
--- place to farm is each player's own business. Each objective goes by itself, also those that are one
--- step here: the others join them the same way, and older versions understand it too.
---@param plan table from ns.Route
function Group.ShareRoute(plan)
    if not Group.IsHost() then
        routeText = nil
        return
    end
    local out = { ("%d,%d,%d,%d"):format(plan.seconds, plan.xp, plan.earns or plan.xp, plan.quests) }
    for _, stop in ipairs(ns.Together.Split(plan.stops)) do
        local letter, action, point = KIND_LETTERS[stop.kind], stop.action, stop.point
        if letter and type(action.questId) == "number" and point.uiMapId and #out <= Group.MAX_STOPS then
            local index = ns.Together.IndexOf(action)
            out[#out + 1] = ("%s%d%s@%d,%.1f,%.1f"):format(letter, action.questId, index and "." .. index or "",
                point.uiMapId, point.x, point.y)
        end
    end
    routeText = table.concat(out, ";")
end

-- Receiving ---------------------------------------------------------------------------------------

local function questNumber(text)
    local id = tonumber(text)
    return id and id >= 1 and id <= Group.MAX_QUEST_ID and id or nil
end

local receive = {}

function receive.H(member, payload)
    local version, level, ask = payload:match("^([%w%.%-]*),(%d+),([01])$")
    if not version then
        return
    end
    local new = not member.hasAddon
    member.hasAddon, member.version, member.level = true, version, tonumber(level)
    if ask == "1" then
        wanted.hello = wanted.hello or "answer"
    end
    if new or ask == "1" then
        wanted.log, wanted.offers = true, true
        logSentAt, routeSent, logSent, offersSent = -math.huge, nil, nil, nil
    end
    changed()
end

function receive.L(member, payload)
    local quests, shape, count = {}, {}, 0
    for text in payload:gmatch("[^;]+") do
        local id, flags, rest = text:match("^(%d+)(r?s?)([%d%./]*)$")
        id = questNumber(id)
        if id and count < Group.MAX_QUESTS then
            count = count + 1
            local quest = { ready = flags:find("r") ~= nil, shareable = flags:find("s") ~= nil, progress = {} }
            for have, need in rest:gmatch("%.(%d+)/(%d+)") do
                have, need = math.min(tonumber(have), Group.MAX_COUNT), math.min(tonumber(need), Group.MAX_COUNT)
                quest.progress[#quest.progress + 1] = { have = math.min(have, need), need = need }
                shape[#shape + 1] = have >= need and "x" or "-"
            end
            quests[id] = quest
            shape[#shape + 1] = id .. flags
        end
    end
    member.quests, merged = quests, nil
    local newShape = table.concat(shape, " ")
    if newShape ~= member.shape then -- one more kill does not need a new route
        member.shape = newShape
        changed()
    end
end

function receive.O(member, payload)
    local offers, id, count = {}, 0, 0
    for step in payload:gmatch("%d+") do
        id, count = id + tonumber(step), count + 1
        if count > Group.MAX_OFFERS or not questNumber(id) then
            break
        end
        offers[id] = true
    end
    member.offers = offers
    changed()
end

function receive.R(member, payload, now)
    if member.name ~= Group.Host() then
        return
    end
    local head, rest = payload:match("^([%d,]+);?(.*)$")
    local seconds, xp, earns, quests = (head or ""):match("^(%d+),(%d+),(%d+),(%d+)$")
    if not seconds then
        return
    end
    if route and route.text == payload and route.from == member.name then
        route.at = now -- the same as before
        return
    end
    local stops = {}
    for text in rest:gmatch("[^;]+") do
        local letter, id, index, map, x, y = text:match("^([pot])(%d+)%.?(%d*)@(%d+),(%d+%.?%d*),(%d+%.?%d*)$")
        id, map, x, y = questNumber(id), tonumber(map), tonumber(x), tonumber(y)
        if id and x <= 100 and y <= 100 and #stops < Group.MAX_STOPS then
            local continent, wx, wy = ns.Zones.WorldOf(map, x, y)
            if continent then
                stops[#stops + 1] = { kind = KINDS[letter], questId = id, index = tonumber(index),
                    point = { continent = continent, wx = wx, wy = wy, uiMapId = map, x = x, y = y } }
            end
        end
    end
    route = { from = member.name, text = payload, at = now, seconds = tonumber(seconds), xp = tonumber(xp),
        earns = tonumber(earns), quests = tonumber(quests), stops = stops }
    onChange()
end

--- CHAT_MSG_ADDON.
function Group.Receive(prefix, text, channel, sender, now)
    if secret(prefix) or prefix ~= Group.PREFIX or channel ~= "PARTY" or secret(text) or secret(sender) then
        return
    end
    local member = members[withRealm(sender)]
    if not member then
        return -- not in the party, or our own message coming back
    end
    local kind, protocol, id, part, total, payload = text:match("^(%u)(%d+):(%d+):(%d+):(%d+):(.*)$")
    part, total = tonumber(part), tonumber(total)
    if not receive[kind] or tonumber(protocol) ~= Group.PROTOCOL or part < 1 or part > total
        or total > Group.MAX_PARTS then
        return
    end
    local key = member.name .. kind
    local pending = parts[key]
    if not pending or pending.id ~= id or pending.total ~= total then
        pending = { id = id, total = total, got = {}, count = 0 }
        parts[key] = pending
    end
    if not pending.got[part] then
        pending.got[part], pending.count = payload, pending.count + 1
    end
    if pending.count == total then
        parts[key] = nil
        receive[kind](member, table.concat(pending.got), now)
    end
end

-- One quest log for everybody ---------------------------------------------------------------------

local function rest(progress, ready)
    return ready and 0 or math.max(0, progress.need - progress.have)
end

--- The player's objective with the others' progress in it: what is left for all, and who still
--- needs it. Items must be found for each player; a kill counts for all.
local function mergeObjective(objective, index, others)
    local need = objective.numRequired or 0
    local left = objective.finished and 0 or math.max(1, need - (objective.numFulfilled or 0))
    local notes, finished = {}, objective.finished == true
    for _, other in ipairs(others) do
        local progress = other.quest.progress[index]
        local open = progress and rest(progress, other.quest.ready) or 0
        if open > 0 then
            finished = false
            notes[#notes + 1] = ("%s %d/%d"):format(other.member.short, progress.have, progress.need)
            left = objective.type == "item" and left + open or math.max(left, open)
        end
    end
    local text = objective.text
    if #notes > 0 then
        text = (text or "") .. " (" .. table.concat(notes, L.COMMA) .. ")"
    end
    return { text = text, type = objective.type, finished = finished, numRequired = need, numFulfilled = need - left }
end

--- A quest only others have, as an entry like those of the player's own log.
local function foreignEntry(questId, others)
    local record = ns.Database.Quest(questId)
    if not record then
        return nil
    end
    local entries = ns.Candidates.DatabaseObjectives(record)
    local first, ready = others[1], true
    for _, other in ipairs(others) do
        ready = ready and other.quest.ready
    end
    local objectives = {}
    for index, progress in ipairs(first.quest.progress) do
        local name = entries[index] and entries[index].name
        local own = { finished = true, numRequired = progress.need, numFulfilled = progress.need, text = name }
        objectives[index] = mergeObjective(own, index, others)
    end
    return { title = record.name, ready = ready, objectives = objectives, foreign = true }
end

--- What to plan from: the player's state with everybody's quests in the log, and how many players
--- each quest helps.
---@return table state like ns.PlayerState.state
function Group.State()
    local own = ns.PlayerState.state
    if not next(members) then
        return own
    end
    if merged then
        return merged
    end
    local list = partners()
    local active, activeSet, holders = {}, {}, {}
    for _, member in ipairs(list) do
        for questId, quest in pairs(member.quests) do
            holders[questId] = holders[questId] or {}
            holders[questId][#holders[questId] + 1] = { member = member, quest = quest }
        end
    end
    for questId, entry in pairs(own.active) do
        local others = holders[questId]
        if others then
            local ready, objectives = entry.ready, {}
            for _, other in ipairs(others) do
                ready = ready and other.quest.ready
            end
            for index, objective in ipairs(entry.objectives) do
                objectives[index] = mergeObjective(objective, index, others)
            end
            entry = { title = entry.title, ready = ready, failed = entry.failed, objectives = objectives,
                xp = entry.xp }
        end
        active[questId], activeSet[questId] = entry, true
    end
    for questId, others in pairs(holders) do
        -- One the player can take is a quest to pick up; the rest is helping out.
        if not own.active[questId] and not ownOffers[questId] then
            local entry = foreignEntry(questId, others)
            if entry then
                active[questId], activeSet[questId] = entry, true
            end
        end
    end
    merged = setmetatable({ active = active, activeSet = activeSet }, { __index = own })
    return merged
end

--- How many players a quest helps, for the route to weigh it by.
---@param questId number
---@return number at least 1
function Group.Weight(questId)
    local own = ns.PlayerState.state
    local held = own.activeSet[questId]
    local count = (held or ownOffers[questId]) and 1 or 0
    local shareable = held and C_QuestLog.IsPushableQuest and C_QuestLog.IsPushableQuest(questId)
    for _, member in pairs(members) do
        if member.hasAddon then
            if member.quests[questId] or (member.offers[questId] and (not held or shareable)) then
                count = count + 1
            end
        elseif held and C_QuestLog.IsUnitOnQuest and C_QuestLog.IsUnitOnQuest(member.unit, questId) then
            count = count + 1
        end
    end
    return math.max(1, count)
end

--- What a quest against elites counts for with this many players. They need not share a route.
function Group.EliteFactor()
    return Group.ELITE_FACTOR[company + 1] or 1
end

-- Who needs a step --------------------------------------------------------------------------------

--- "need", "done", or nil when nothing is known (a follow-up nobody can take yet).
local function standing(kind, index, entry, offered, completed)
    if completed then
        return "done"
    elseif not entry then
        return offered and "need" or nil
    elseif kind == "pickup" then
        return "done"
    elseif kind == "turnin" then
        return "need"
    end
    return (entry.ready or entry.finished(index)) and "done" or "need"
end

--- The same for several objectives in one step: somebody who needs one of them needs the step.
local function needsAny(actions)
    local own, names, listed, anyDone = nil, {}, {}, false
    for _, action in ipairs(actions) do
        local mine, others, done = Group.Needs(action)
        own = (own == "need" or mine == "need") and "need" or own or mine
        anyDone = anyDone or done
        for _, name in ipairs(others) do
            if not listed[name] then
                listed[name], names[#names + 1] = true, name
            end
        end
    end
    return own, names, anyDone
end

--- Who a step of the route is for.
---@param action table { kind, questId, key, parts? }
---@return string? own "need", "done" or nil
---@return string[] names of the others who need it
---@return boolean anyDone somebody is through with it
function Group.Needs(action)
    if action.parts then
        return needsAny(action.parts)
    end
    local state, questId = ns.PlayerState.state, action.questId
    local index = ns.Together.IndexOf(action)
    local entry = state.active[questId]
    local own = standing(action.kind, index, entry and { ready = entry.ready, finished = function(at)
        local objective = entry.objectives[at]
        return objective ~= nil and objective.finished == true
    end }, ownOffers[questId], state.completed[questId])
    local names, anyDone = {}, own == "done"
    for _, member in ipairs(partners()) do
        local quest = member.quests[questId]
        local theirs = standing(action.kind, index, quest and { ready = quest.ready, finished = function(at)
            local progress = quest.progress[at]
            return progress ~= nil and progress.have >= progress.need
        end }, member.offers[questId])
        if theirs == "need" then
            names[#names + 1] = member.short
        end
        anyDone = anyDone or theirs == "done"
    end
    return own, names, anyDone
end

--- Whether a step is over for everybody.
function Group.IsOver(action)
    local own, names, anyDone = Group.Needs(action)
    return own ~= "need" and #names == 0 and anyDone
end

--- "you and Thrall", "for Thrall" or "only you"; nil when nobody shares the route.
---@return string?
function Group.Label(action)
    if not KIND_LETTERS[action.kind] or type(action.questId) ~= "number" or not Group.Active() then
        return nil
    end
    local own, names = Group.Needs(action)
    if #names == 0 then
        return own == "need" and L.GROUP_ONLY_YOU or nil
    end
    local others = table.concat(names, L.COMMA)
    return own == "need" and L.GROUP_BOTH:format(others) or L.GROUP_FOR:format(others)
end

-- The route from the host -------------------------------------------------------------------------

--- The route the host planned, as a plan like ns.Route makes. Nil for the host, and until one has
--- come in.
---@param player table position
---@param travel fun(a: table, b: table): number, table?
---@return table? plan
function Group.Plan(player, travel)
    if not route or route.from ~= Group.Host() then
        return nil
    end
    local state, stops = Group.State(), {}
    for _, stop in ipairs(route.stops) do
        local action = ns.Candidates.Step(stop.kind, stop.questId, stop.index or 0, state)
        if action then
            stops[#stops + 1] = { kind = stop.kind, key = action.key, point = stop.point, action = action }
        end
    end
    stops = ns.Together.Join(stops)
    ns.Route.Legs(player, stops, travel)
    return { stops = stops, seconds = route.seconds, xp = route.xp, earns = route.earns, quests = route.quests,
        shared = true }
end

-- For the window ----------------------------------------------------------------------------------

local function distanceTo(unit, player)
    local position = player and C_Map.GetPlayerMapPosition(player.uiMapId, unit)
    if not position or secret(position) then
        return nil
    end
    local x, y = position:GetXY()
    if not x or secret(x) or (x == 0 and y == 0) then
        return nil
    end
    local continent, wx, wy = ns.Zones.WorldOf(player.uiMapId, x * 100, y * 100)
    return continent == player.continent and Util.Distance(player.wx, player.wy, wx, wy) or nil
end

--- What to say about the party, nil when alone.
---@return table? info { names, partners = with the addon, shared = quests in common, host = who plans ("" for the
---                 player), yards = to the first of them, share = { title, name } of a quest to share }
function Group.Info(player)
    if not next(members) then
        return nil
    end
    local state = ns.PlayerState.state
    local list, names = partners(), {}
    local info = { partners = #list, shared = 0 }
    for _, member in pairs(members) do
        names[#names + 1] = member.short
    end
    table.sort(names)
    info.names = table.concat(names, L.COMMA)
    for questId in pairs(state.active) do
        if Group.Weight(questId) > 1 then
            info.shared = info.shared + 1
        end
        for _, member in ipairs(list) do
            if not info.share and member.offers[questId] and not member.quests[questId]
                and C_QuestLog.IsPushableQuest and C_QuestLog.IsPushableQuest(questId) then
                info.share = { title = state.active[questId].title, name = member.short }
            end
        end
    end
    if #list > 0 then
        local host = Group.Host()
        info.host = host == ownName and "" or members[host] and members[host].short or ""
        for _, member in ipairs(list) do
            info.yards = info.yards or distanceTo(member.unit, player)
        end
    end
    return info
end
