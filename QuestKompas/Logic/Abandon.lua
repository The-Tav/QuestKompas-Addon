-- The only file that takes quests out of the quest log. It does what the game's own "Abandon Quest"
-- does, for a list of quests the player has confirmed, one at a time:
--
--   * Each quest is looked at again right before. One that was turned in, got ready or left the log
--     since the player chose it is passed over.
--   * The game abandons whatever quest it was told about last. So nothing happens unless it names the
--     quest we mean.
--   * The next one waits until the last has left the log. When one does not leave, it stops there and
--     says so; the player can press the button again.
--
-- The first quest goes in the player's own click. Blizzard's API documentation puts no restriction on
-- C_QuestLog.AbandonQuest in WoW Forever. Should the game want a click for each one all the same, the
-- others stay, and every press of the button takes one more.

local _, ns = ...
local Abandon = ns.NewModule("Abandon")

Abandon.PAUSE_SECONDS = 0.3  -- between two quests
Abandon.WAIT_SECONDS = 3     -- for the server to take one out of the log

local queue      -- questIds that are left, nil when nothing is going on
local current    -- the quest that is leaving the log
local kept       -- how many were passed over
local onDropped, onDone
local step

--- Tells the game which quest is meant, and gives the player's own choice in the quest log back.
---@return boolean ok
local function choose(questId)
    local selected = C_QuestLog.GetSelectedQuest()
    C_QuestLog.SetSelectedQuest(questId)
    C_QuestLog.SetAbandonQuest()
    C_QuestLog.SetSelectedQuest(selected)
    return C_QuestLog.GetAbandonQuest() == questId
end

--- Whether a quest is in the log, unfinished and the game lets go of it.
---@return boolean
function Abandon.Can(questId)
    return C_QuestLog.IsOnQuest(questId) == true and C_QuestLog.CanAbandonQuest(questId) == true
        and not (C_QuestLog.ReadyForTurnIn(questId) or C_QuestLog.IsComplete(questId))
end

--- The quest items that are destroyed with the quests.
---@param questIds number[]
---@return string[] names
function Abandon.ItemNames(questIds)
    local names, seen = {}, {}
    for _, questId in ipairs(questIds) do
        for _, itemId in ipairs(choose(questId) and C_QuestLog.GetAbandonQuestItems() or {}) do
            local name = not seen[itemId] and (C_Item.GetItemNameByID(itemId) or ns.Database.ItemName(itemId))
            seen[itemId] = true
            if name then
                names[#names + 1] = name
            end
        end
    end
    return names
end

local function finish(left)
    local done = onDone
    queue, current, onDropped, onDone = nil, nil, nil, nil
    done(left + kept)
end

function step()
    local questId = table.remove(queue, 1)
    while questId and not (Abandon.Can(questId) and choose(questId)) do
        kept = kept + 1
        questId = table.remove(queue, 1)
    end
    if not questId then
        finish(0)
        return
    end
    current = questId
    C_QuestLog.AbandonQuest()
    C_Timer.After(Abandon.WAIT_SECONDS, function()
        if current == questId then
            finish(#queue + 1)
        end
    end)
end

---@return boolean
function Abandon.IsBusy()
    return queue ~= nil
end

--- Abandons quests. Call it from the click with which the player confirmed exactly these.
---@param questIds number[]
---@param dropped fun(questId: number) called for each that has left the log
---@param done fun(left: number) called at the end with how many of them were not abandoned
function Abandon.Start(questIds, dropped, done)
    if queue then
        return
    end
    queue, kept, onDropped, onDone = { unpack(questIds) }, 0, dropped, done
    step()
end

--- A quest left the log.
function Abandon.Removed(questId)
    if not questId or questId ~= current then
        return
    end
    current = nil
    onDropped(questId)
    C_Timer.After(Abandon.PAUSE_SECONDS, step)
end
