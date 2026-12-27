-- Quests that were not there. QuestieDB says who gives a quest and what it takes, but the game has the last word,
-- and in Forever it does not always agree. When the player talks to somebody who should have a quest and does not
-- have it, the route has to go on by itself instead of pointing at them for ever.
--
-- What somebody has is known from the first thing the game shows when the player talks to them: a list, or one
-- quest right away when there is only that one. Whoever has nothing at all to say shows nothing, and then only the
-- player's own Skip helps.

local _, ns = ...
local Refused = ns.NewModule("Refused")

local L, Util = ns.L, ns.Util

Refused.JUDGE_SECONDS = 1 -- a quest that is taken right away is in the log by then
Refused.SAME_TALK = 3     -- seconds between two windows of one conversation, such as the list and the quest

local saved = {} -- QuestKompasCharDB.refused: [questId] = { level = n, times = n }
local talk       -- { npcId, open = boolean, closedAt = n }: the conversation the player is in, or was in last

function Refused.Initialize(savedTable)
    saved, talk = savedTable, nil
end

--- The level from which a quest is worth asking for again: the next one after the first time, two levels on after
--- the second, and so on. nil for a quest that nobody has refused.
---@param questId number
---@return number? level
function Refused.Until(questId)
    local entry = saved[questId]
    return entry and entry.level + entry.times or nil
end

local function gives(questId, npcId)
    local record = ns.Database.Quest(questId)
    for _, giver in ipairs(record and record.startedBy and record.startedBy[1] or {}) do
        if giver == npcId then
            return record
        end
    end
end

--- What somebody should have, by the last scan, and does not have.
---@param offered table<number, boolean> what they have
---@return DbQuest[]
local function missing(npcId, offered)
    local state, out = ns.PlayerState.state, {}
    for _, questId in ipairs(ns.Planner.PickupIds()) do
        local record = not offered[questId] and not state.activeSet[questId] and not state.completed[questId]
            and not C_QuestLog.IsQuestTrivial(questId) and gives(questId, npcId)
        out[#out + 1] = record or nil
    end
    return out
end

---@param records DbQuest[] what was missing when the player began to talk
---@param offered table<number, boolean>
local function judge(npcId, npcName, records, offered)
    local still, findings = {}, {}
    for _, record in ipairs(missing(npcId, offered)) do
        still[record.id] = true
    end
    for _, record in ipairs(records) do
        local questId = record.id
        if still[questId] then
            local before = saved[questId]
            saved[questId] = { level = ns.PlayerState.state.level, times = (before and before.times or 0) + 1 }
            findings[#findings + 1] = { questId = questId, name = record.name, issue = ns.Report.ISSUE_REFUSED }
            if ns.Planner.IsOnRoute("pickup:" .. questId) then
                Util.Print(L.REFUSED:format(npcName or "?", record.name or questId))
            end
        end
    end
    if #findings > 0 then
        ns.Report.Save(ns.Settings.Get("report"), findings, time())
        ns.Planner.MarkAllDirty()
    end
end

--- The game shows something of whoever the player talks to. Only the first window of a conversation tells what
--- they do not have: the ones after it show less, or what a quest just handed in has opened up.
---@param quests number[] the quests they offer
local function shown(quests)
    local npcId, now = Util.NpcId("npc"), GetTime()
    if not npcId then
        return
    end
    for _, questId in ipairs(quests) do
        if saved[questId] then
            saved[questId] = nil -- there it is after all
            ns.Planner.MarkAllDirty()
        end
    end
    local goesOn = talk and talk.npcId == npcId and (talk.open or now - talk.closedAt <= Refused.SAME_TALK)
    talk = { npcId = npcId, open = true, closedAt = now }
    if goesOn then
        return
    end
    local name, offered = ns.Database.NpcName(npcId), Util.ToSet(quests)
    local records = missing(npcId, offered)
    if #records > 0 then
        C_Timer.After(Refused.JUDGE_SECONDS, function() judge(npcId, name, records, offered) end)
    end
end

--- Somebody with more to say than quests.
function Refused.Gossip()
    local quests = {}
    for index, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
        quests[index] = quest.questID
    end
    shown(quests)
end

--- Somebody with nothing but quests, and with several of them.
function Refused.Greeting()
    local quests = {}
    for index = 1, GetNumAvailableQuests() or 0 do
        quests[#quests + 1] = select(5, GetAvailableQuestInfo(index))
    end
    shown(quests)
end

--- One quest: a new one, or one from the log.
---@param isNew boolean?
function Refused.Quest(isNew)
    shown(isNew and { GetQuestID() } or {})
end

function Refused.Closed()
    if talk then
        talk.open, talk.closedAt = false, GetTime()
    end
end
