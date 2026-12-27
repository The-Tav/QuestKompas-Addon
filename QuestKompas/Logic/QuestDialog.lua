-- Takes and turns in quests while the player talks to someone. Both are off until the player turns
-- them on, each by itself.
--
-- A reward is never chosen for the player: a quest with more than one to choose from is opened at its
-- rewards, last of all, and waits there. Neither is anything that costs money.
--
-- Only quests that the route has a use for are taken (Planner.Wants): the log has room for few, and every
-- other one is in the way. The rest stays in the window for the player to take by hand. A quest that was not
-- on offer when the route was planned, such as the next one after a turn-in, waits for the next plan.
--
-- Not taken either, because the player may want to think about it: grey quests, repeatable ones,
-- those the player hid in QuestKompas, those that turn on PvP, those that begin the moment they are
-- taken (escorts), those that rule out another quest offered here, and what another player shares.
--
-- Holding Shift while talking leaves everything to the player.

local _, ns = ...
local QuestDialog = ns.NewModule("QuestDialog")

QuestDialog.AGAIN_SECONDS = 10   -- before the same quest is opened by itself once more
QuestDialog.REWARD_SECONDS = 120 -- ... when it waits for a reward to be chosen

local openedAt = {}   -- [questId] = when it was opened from a list
local leftAlone = {}  -- [questId] = true: rules out another one in the list it was in
local undecided       -- { window = "list" | "quest", look = function }: what to read again when the route knows more

local function isOn(key)
    return ns.Settings.Get(key) == true and not IsShiftKeyDown()
end

local function isPlayer(unit)
    local answer = UnitIsPlayer(unit)
    return not (issecretvalue and issecretvalue(answer)) and answer == true
end

-- What may be done -------------------------------------------------------------------------------------

--- Whether a quest can be taken without asking the player.
---@param questId number
---@param offer table? { isTrivial, isRepeatable, isIgnored } from the list it is in
---@return boolean
function QuestDialog.MayAccept(questId, offer)
    if not questId or questId <= 0 or leftAlone[questId] or C_QuestLog.IsOnQuest(questId)
        or ns.PlayerState.IsQuestLogFull() or ns.Settings.IsHidden(questId) or ns.Database.StartsAtOnce(questId)
        or ns.Candidates.IsEscort(ns.Database.Quest(questId))
        or C_QuestLog.IsRepeatableQuest(questId) or offer and (offer.isRepeatable or offer.isIgnored) then
        return false
    end
    local trivial = offer and offer.isTrivial or C_QuestLog.IsQuestTrivial(questId)
    return not trivial or ns.Candidates.IsClassQuest(questId) == true
end

--- Whether a finished quest can be turned in without asking the player.
---@return boolean
function QuestDialog.MayTurnIn(questId)
    return questId ~= nil and questId > 0 and C_QuestLog.IsOnQuest(questId)
        and not C_QuestLog.IsRepeatableQuest(questId)
end

local function needsChoice(questId)
    return (GetNumQuestLogChoices(questId, true) or 0) > 1
end

-- The lists -------------------------------------------------------------------------------------------

--- Notes which quests in a list rule each other out: that choice is the player's.
local function noteConflicts(offers)
    leftAlone = {}
    local offered = {}
    for _, offer in ipairs(offers) do
        offered[offer.questId] = true
    end
    for questId in pairs(offered) do
        local record = ns.Database.Quest(questId)
        for _, other in ipairs(record and record.exclusiveTo or {}) do
            if offered[other] and other ~= questId then
                leftAlone[questId], leftAlone[other] = true, true
            end
        end
    end
end

local function open(entry, wait)
    local now = GetTime()
    if openedAt[entry.questId] and now - openedAt[entry.questId] < wait then
        return false -- it did not work, or the player closed it
    end
    openedAt[entry.questId] = now
    entry.select()
    return true
end

--- One step in a list of quests: the game comes back with the list, or it is opened again, for the next.
---@param active table[] { questId, isComplete, select }
---@param offers table[] { questId, isTrivial, isRepeatable, isIgnored, select }
---@param window string "list" for one with more to say, "quest" for the game's quest window
---@param look function reads the same window once more
local function step(active, offers, window, look)
    undecided = nil
    noteConflicts(offers)
    local turnIn = isOn("autoTurnIn")
    local waiting
    for _, entry in ipairs(turnIn and active or {}) do
        if entry.isComplete and QuestDialog.MayTurnIn(entry.questId) then
            if needsChoice(entry.questId) then
                waiting = waiting or entry
            elseif open(entry, QuestDialog.AGAIN_SECONDS) then
                return
            end
        end
    end
    for _, offer in ipairs(isOn("autoAccept") and offers or {}) do
        local wanted = false
        if QuestDialog.MayAccept(offer.questId, offer) then
            wanted = ns.Planner.Wants(offer.questId)
        end
        if wanted and open(offer, QuestDialog.AGAIN_SECONDS) then
            undecided = nil
            return
        elseif wanted == nil then
            undecided = { window = window, look = look }
        end
    end
    if waiting then
        open(waiting, QuestDialog.REWARD_SECONDS)
    end
end

--- Someone with more to say than quests.
function QuestDialog.Gossip()
    local active, offers = {}, {}
    for _, quest in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
        active[#active + 1] = { questId = quest.questID, isComplete = quest.isComplete,
            select = function() C_GossipInfo.SelectActiveQuest(quest.questID) end }
    end
    for _, quest in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
        offers[#offers + 1] = { questId = quest.questID, isTrivial = quest.isTrivial, isRepeatable = quest.repeatable,
            isIgnored = quest.isIgnored, select = function() C_GossipInfo.SelectAvailableQuest(quest.questID) end }
    end
    step(active, offers, "list", QuestDialog.Gossip)
end

--- Someone with nothing but quests.
function QuestDialog.Greeting()
    local active, offers = {}, {}
    for index = 1, GetNumActiveQuests() or 0 do
        local _, isComplete = GetActiveTitle(index)
        active[index] = { questId = GetActiveQuestID(index), isComplete = isComplete,
            select = function() SelectActiveQuest(index) end }
    end
    for index = 1, GetNumAvailableQuests() or 0 do
        local isTrivial, _, isRepeatable, _, questId = GetAvailableQuestInfo(index)
        offers[index] = { questId = questId, isTrivial = isTrivial, isRepeatable = isRepeatable,
            select = function() SelectAvailableQuest(index) end }
    end
    step(active, offers, "quest", QuestDialog.Greeting)
end

-- One quest -------------------------------------------------------------------------------------------

--- A quest is offered.
---@param startItemId number? the item it begins with; the game asks about those by itself
function QuestDialog.Offered(startItemId)
    undecided = nil
    if not isOn("autoAccept") or startItemId and startItemId ~= 0 or isPlayer("questnpc") or isPlayer("npc") then
        return
    end
    local questId = GetQuestID()
    if QuestGetAutoAccept() then
        -- The game has taken it already; the window only tells about it.
        if questId and questId > 0 and not QuestIsFromAreaTrigger() then
            AcknowledgeAutoAcceptQuest()
        end
    elseif QuestDialog.MayAccept(questId) and not QuestFlagsPVP() then
        local wanted = ns.Planner.Wants(questId)
        if wanted then
            AcceptQuest()
        elseif wanted == nil then
            undecided = { window = "quest", look = function() QuestDialog.Offered(startItemId) end }
        end
    end
end

--- What a quest asks for is shown, and whether the player has it.
function QuestDialog.Progress()
    undecided = nil
    if isOn("autoTurnIn") and QuestDialog.MayTurnIn(GetQuestID()) and IsQuestCompletable()
        and (GetQuestMoneyToGet() or 0) <= 0 then
        CompleteQuest()
    end
end

--- The rewards are shown. With more than one to choose from the window stays for the player.
function QuestDialog.Rewards()
    undecided = nil
    local choices = GetNumQuestChoices() or 0
    if isOn("autoTurnIn") and choices <= 1 and QuestDialog.MayTurnIn(GetQuestID())
        and (GetQuestMoneyToGet() or 0) <= 0 then
        GetQuestReward(choices) -- the only one, or 0 for none
    end
end

-- The route -------------------------------------------------------------------------------------------

--- The route may know by now what to say about a quest in the open window.
function QuestDialog.Reconsider()
    if undecided then
        undecided.look()
    end
end

--- A window is closed. The game may open the next one before it says so.
---@param window string "list" | "quest"
function QuestDialog.Closed(window)
    if undecided and undecided.window == window then
        undecided = nil
    end
end
