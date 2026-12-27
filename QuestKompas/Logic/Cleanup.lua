-- Which quests in the log are not worth keeping, for a player who wants to tidy it up (/qk cleanup).
--
-- What a quest is worth is not judged here. ns.Verdict says it, the same judgement the route goes by,
-- so the two never disagree. What this adds is caution, for an abandoned quest loses what was done for
-- it and is not always on offer again:
--
--   drop     not worth doing, now or later
--   later    good, but not now: to be dropped only when room is needed
--   unknown  QuestieDB knows too little about it to say
--   kept     never suggested: it is ready to hand in, on the route, at least half done, for the
--            player's class, leads to something better, or could not be had again
--
-- Nothing is dropped by itself. The window (UI/CleanupFrame.lua) lists the quests with a reason, only
-- the plain cases are ticked to begin with, and the player confirms the names once more.

local _, ns = ...
local Cleanup = ns.NewModule("Cleanup")

local L, Util = ns.L, ns.Util

Cleanup.HALF = 0.5       -- a quest with this much of it done is kept
Cleanup.NEAR_LINKS = 3   -- it is also kept when something better comes at most this many quests later
Cleanup.FAR_LINKS = 12   -- ... and there is a note about it up to here
Cleanup.OFFER_AT = 2     -- quests to drop before it is worth a line in the window
Cleanup.LOOK_SECONDS = 5 -- between two looks at whether it is

local GROUPS = { drop = "drop", later = "later", group = "later", unknown = "unknown" } -- by verdict

-- Why the quest could not be taken once more. For any other reason it is only uncertain.
local GONE = { REASON_COMPLETED = true, REASON_CHAIN_AHEAD = true, REASON_EXCLUSIVE = true,
    REASON_BREADCRUMB = true, REASON_UNTIL = true, REASON_REPEATABLE = true }

local REPEATABLE = 1 -- specialFlags

local store = { dropped = {} } -- { offered = boolean, dropped = { [questId] = { level = number? } } }

-- When to look again, whether anything could be said last time, and how many quests to drop and other ones there were.
local nextLook, known, toDrop, others = 0, false, 0, 0

---@param saved table per-character SavedVariables
function Cleanup.Initialize(saved)
    store = saved
    store.dropped = store.dropped or {}
end

-- What speaks for a quest --------------------------------------------------------------------------

--- How much of a quest is done, 0-1.
---@param objectives table[] QuestObjectiveInfo
function Cleanup.Progress(objectives)
    local total = 0
    for _, objective in ipairs(objectives) do
        local need = objective.numRequired or 0
        total = total + (objective.finished and 1
            or need > 0 and math.min(1, (objective.numFulfilled or 0) / need) or 0)
    end
    return #objectives > 0 and total / #objectives or 0
end

--- A table that answers like another one, except for the given keys.
local function except(original, changes)
    return setmetatable(changes, { __index = original })
end

--- The player as they are once the quest is gone from the log.
local function without(questId, ctx)
    return except(ctx, { active = except(ctx.active, { [questId] = false }) })
end

--- Whether the quest could be taken again, as far as the data goes.
---@return string "yes" | "unsure" | "no"
local function again(record, ctx)
    local realMax = record.requiredMaxLevel or 0
    if realMax > 0 and ctx.level > realMax then
        return "no"
    end
    -- At a level where the quest is neither too low nor too hard: only the other rules matter here.
    local questLevel, requiredLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, ctx.level)
    local then_ = except(without(record.id, ctx), { level = math.max(questLevel, requiredLevel), hidden = false })
    local plain = except(record, { requiredMaxLevel = 0 })
    if Util.HasFlag(record.specialFlags or 0, REPEATABLE) then
        plain.specialFlags, then_.completed = 0, except(ctx.completed, { [record.id] = false })
    end
    local ok, reason = ns.Eligibility.Check(plain, then_)
    return ok and "yes" or GONE[reason] and "no" or "unsure"
end

--- What a quest leads to that is worth having and cannot be had without it.
---@return table? record, number? links
local function leadsTo(questId, ctx)
    ctx = without(questId, ctx)
    local found, links = ns.Chains.Find(questId, function(other)
        local record = ns.Database.Quest(other)
        if not record or ctx.completed[other] or ctx.unseen and ctx.unseen[other]
            or ns.Eligibility.Check(record, ctx) then
            return false, false -- not in the game, done, or on offer already
        elseif ns.Eligibility.IsAhead(record, ctx) then
            return true
        end
        return false, Util.MatchesMask(record.requiredRaces, ctx.raceFlag)
            and Util.MatchesMask(record.requiredClasses, ctx.classFlag)
    end, Cleanup.FAR_LINKS)
    return found and ns.Database.Quest(found), links
end

--- A quest in the log that is only there for as long as this one is.
local function neededBy(questId, ctx)
    for other in pairs(ctx.active) do
        local record = ns.Database.Quest(other)
        if record and record.parentQuest == questId then
            return record
        end
    end
end

--- "Starts from an item", or that nobody is known to give it. nil when somebody does.
local function starterNote(record)
    local givers = record.startedBy or {}
    if givers[1] and givers[1][1] or givers[2] and givers[2][1] then
        return nil
    end
    local itemId = givers[3] and givers[3][1]
    if not itemId then
        return L.CLEANUP_NO_GIVER
    end
    local name = ns.Database.ItemName(itemId)
    return name and L.CLEANUP_FROM_ITEM:format(name) or L.CLEANUP_FROM_AN_ITEM
end

-- The judgement ------------------------------------------------------------------------------------

--- Why a quest is kept whatever it is worth.
---@return string? reason
local function reasonToKeep(questId, entry, record, verdict, ctx)
    if entry.ready then
        return L.CLEANUP_READY
    elseif verdict.verdict == "now" then
        return L.CLEANUP_ROUTE
    elseif record and ns.Eligibility.IsClassQuest(record.requiredClasses, ctx.classFlag, ctx.allClasses) then
        return L.CLEANUP_CLASS
    elseif Cleanup.Progress(entry.objectives) >= Cleanup.HALF then
        return L.CLEANUP_HALF
    end
    local other = neededBy(questId, ctx)
    if other then
        return L.CLEANUP_NEEDED:format(other.name)
    elseif record and again(record, ctx) == "no" then
        return L.CLEANUP_GONE
    end
end

---@class CleanupRow
---@field questId number
---@field title string
---@field level number? of the quest
---@field reason string
---@field notes string[] what the player should know before dropping it
---@field checked boolean whether it is ticked to begin with
---@field fromLevel number? the level from which on it is good
---@field failed boolean

---@return string group, CleanupRow row
local function judge(questId, entry, ctx)
    local record = ns.Database.Quest(questId)
    local row = { questId = questId, title = record and record.name or entry.title or "?", notes = {}, checked = false,
        level = record and (ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, ctx.level)) or nil }
    if entry.failed then
        row.reason, row.checked, row.failed = L.CLEANUP_FAILED, true, true
        return "drop", row
    end
    local verdict = ns.Verdict.Of(questId)
    if not verdict then
        row.reason = L.CLEANUP_NEW
        return "kept", row
    end
    row.reason = reasonToKeep(questId, entry, record, verdict, ctx)
    if row.reason then
        return "kept", row
    end
    local group = GROUPS[verdict.verdict]
    if group == "drop" then
        local better, links = leadsTo(questId, ctx)
        if better and links <= Cleanup.NEAR_LINKS then
            row.reason = better.name == row.title and L.CLEANUP_LEADS_ON or L.CLEANUP_LEADS:format(better.name)
            return "kept", row
        elseif better then
            row.notes[1] = L.CLEANUP_CHAIN:format(better.name, links)
        end
    end
    row.reason, row.fromLevel = verdict.reason or L["CLEANUP_IS_" .. group:upper()], verdict.fromLevel
    if record then
        row.notes[#row.notes + 1] = starterNote(record) or again(record, ctx) == "unsure" and L.CLEANUP_UNSURE or nil
    end
    local progress = math.floor(Cleanup.Progress(entry.objectives) * 100 + 0.5)
    if progress > 0 then
        row.notes[#row.notes + 1] = L.CLEANUP_PROGRESS:format(progress)
    end
    row.checked = group == "drop" and #row.notes == 0
    return group, row
end

local function byLevel(a, b)
    if a.checked ~= b.checked then
        return a.checked
    elseif a.level ~= b.level then
        return (a.level or 0) < (b.level or 0)
    end
    return a.questId < b.questId
end

--- The quest log sorted into what to do with each quest. nil while it cannot be said: there is no route of
--- the player's own yet, or the chains are being read.
---@return { drop: CleanupRow[], later: CleanupRow[], unknown: CleanupRow[], kept: CleanupRow[] }?
function Cleanup.List()
    local active = ns.PlayerState.state.active
    local open, judged = 0, 0
    for questId, entry in pairs(active) do
        local verdict = not entry.failed and ns.Verdict.Of(questId)
        if verdict and verdict.verdict == "drop" and not ns.Chains.IsReady() then
            return nil
        end
        open, judged = open + (entry.failed and 0 or 1), judged + (verdict and 1 or 0)
    end
    if open > 0 and judged == 0 then
        return nil
    end
    local list = { drop = {}, later = {}, unknown = {}, kept = {} }
    local ctx = ns.PlayerState.EligibilityContext()
    for questId, entry in pairs(active) do
        local group, row = judge(questId, entry, ctx)
        table.insert(list[group], row)
    end
    for _, rows in pairs(list) do
        table.sort(rows, byLevel)
    end
    return list
end

-- The offer, once for each character ----------------------------------------------------------------

local function look()
    local now = GetTime()
    if now >= nextLook then
        nextLook = now + Cleanup.LOOK_SECONDS
        local list = Cleanup.List()
        known = list ~= nil
        toDrop, others = list and #list.drop or 0, list and #list.later + #list.unknown or 0
    end
end

--- What the quest log has in it.
---@return number? toDrop quests not worth doing; nil while it cannot be said
---@return number? others quests that can wait or that too little is known about
function Cleanup.Counts()
    look()
    if known then
        return toDrop, others
    end
end

--- Whether there is a quest in the log that the player could do without.
---@return boolean
function Cleanup.FindsAny()
    look()
    return toDrop + others > 0
end

--- How many quests to offer to clean up; nil when there is nothing to say. Said once: from then on the
--- player finds it in the menu and by /qk cleanup.
---@return number?
function Cleanup.Offer()
    if store.offered then
        return nil
    end
    look()
    return toDrop >= Cleanup.OFFER_AT and toDrop or nil
end

--- The player has seen the offer, whatever they did with it.
function Cleanup.Offered()
    store.offered = true
end

-- Dropping --------------------------------------------------------------------------------------------

--- "You can take it again from Krang Stonehoof in Durotar", nil when that is not known.
local function whereAgain(record)
    local givers = record and record.startedBy or {}
    local npcId, objectId = givers[1] and givers[1][1], givers[2] and givers[2][1]
    local name = npcId and ns.Database.NpcName(npcId) or objectId and ns.Database.ObjectName(objectId)
    local point = name and ns.Locations.ForQuestGivers(givers)[1]
    return point and L.CLEANUP_AGAIN:format(name, ns.Zones.MapName(point.uiMapId)) or nil
end

--- Abandons the quests the player ticked and confirmed; call it from that click. The route and the
--- automatic accepting leave them alone afterwards, until the player takes one again or reaches the
--- level it is good at.
---@param rows CleanupRow[]
---@param changed fun() called at the end
function Cleanup.Drop(rows, changed)
    local questIds, byId = {}, {}
    for index, row in ipairs(rows) do
        questIds[index], byId[row.questId] = row.questId, row
    end
    ns.Abandon.Start(questIds, function(questId)
        local row = byId[questId]
        if not row.failed and not ns.Settings.IsHidden(questId) then -- a failed one is worth another try
            store.dropped[questId] = { level = row.fromLevel }
            ns.Settings.Hide(questId)
        end
        local place = whereAgain(ns.Database.Quest(questId))
        Util.Print(L.CLEANUP_DROPPED:format(row.title) .. (place and " " .. place or ""))
    end, function(left)
        if left > 0 then
            Util.Print((left == 1 and L.CLEANUP_LEFT_ONE or L.CLEANUP_LEFT):format(left))
        end
        changed()
    end)
end

local function comeBack(questId)
    if store.dropped[questId] then
        store.dropped[questId] = nil
        ns.Settings.Unhide(questId)
    end
end

--- The player took a quest: it is wanted again when it was dropped here.
Cleanup.Accepted = comeBack

--- Quests that were dropped until a certain level can be suggested again.
function Cleanup.LevelChanged(level)
    for questId, entry in pairs(store.dropped) do
        if entry.level and entry.level <= level then
            comeBack(questId)
        end
    end
end

--- Forgets what was dropped here. Goes with ns.Settings.ResetHiddenAndSkipped.
function Cleanup.Forget()
    wipe(store.dropped)
end
