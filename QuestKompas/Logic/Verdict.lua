-- What the route thinks of each quest in the log, in one word and with the reason. That a quest has been taken is
-- no reason to do it: it is done when it pays for its time at the player's level, like any other.
--
-- ns.Planner asks after each plan (Verdict.Update), and whoever wants to know asks Verdict.Of, so the window, the
-- route and a clean-up of the log never disagree.

local _, ns = ...
local Verdict = ns.NewModule("Verdict")

local L, Util = ns.L, ns.Util

--- A quest that pays less than this share of the route's pace, reckoned from where it is done and so without the
--- way there, does not pay later either.
Verdict.DROP_SHARE = 0.15

---@class QuestVerdict
---@field verdict string "now" (the route does it or hands it in) | "later" (too hard yet, or other things pay
---                      better first) | "group" (elites, a dungeon or a battleground) | "drop" (does not pay, and
---                      will not later) | "unknown" (no place known for it)
---@field reason string? ready to show; nil for "now"
---@field fromLevel number? the level from which it suits the player, when the level is the reason
---@field share number? what it pays for its time compared to the route
---@field action table? its first step that is left, with `point`, when it is known where

--- Whether a step of the quest goes much slower than it should. That may be the place tonight and not the quest.
local function goesSlow(quest)
    for _, stop in ipairs(quest.stops) do
        if (stop.action.slower or 1) >= ns.Headway.WORTH_SAYING then
            return true
        end
    end
    return false
end

local verdicts -- [questId] = QuestVerdict, nil before the first plan

local function judge(questId, entry, seen)
    if entry.ready or seen.planned[questId] then
        return { verdict = "now" }
    end
    local state, record, quest = ns.PlayerState.state, ns.Database.Quest(questId), seen.quests[questId]
    if not record then
        return { verdict = quest and "later" or "unknown", reason = quest and L.VERDICT_FIRST or L.NEARBY_UNKNOWN }
    end
    local level = state.level
    local dungeon = ns.Dungeons.Of(record)
    if ns.Nearby.IsBattleground(record) then
        return { verdict = "group", reason = L.NEARBY_BATTLEGROUND }
    elseif dungeon then
        return { verdict = "group", reason = L.NEARBY_DUNGEON:format(dungeon.name) }
    end
    local questLevel = ns.Xp.EffectiveLevels(record.questLevel, record.requiredLevel, level)
    local class = ns.Candidates.IsClassQuest(questId)
    local red, fromLevel = ns.Eligibility.IsRed(record, level)
    if questLevel < level - (state.trivialRange or 0) and not class then
        return { verdict = "drop", reason = L.VERDICT_GREY }
    elseif red then
        return { verdict = "later", reason = L.NEARBY_HARD:format(fromLevel), fromLevel = fromLevel }
    elseif ns.Candidates.NeedsGroup(record, level) and ns.Group.EliteFactor() < 1 then
        return { verdict = "group", reason = L.NEARBY_GROUP }
    end
    local suits = ns.Eligibility.SuitsFrom(record, level)
    if suits > level then
        return { verdict = "later", reason = L.NEARBY_LATER:format(suits), fromLevel = suits }
    elseif not quest then
        local reason, away = ns.Nearby.WhyNot(record, "UNKNOWN", seen.player)
        return { verdict = away and "later" or "unknown", reason = reason }
    end
    local seconds = ns.Nearby.TripSeconds(quest, seen.travel)
    if seconds == math.huge then
        return { verdict = "later", reason = L.NEARBY_NO_WAY }
    end
    local share = seen.pace > 0 and quest.value / seconds / seen.pace or 1
    if quest.value <= 0 then
        -- Some that pay nothing lead on to quests that do.
        local leads = seen.leads[questId] or Util.IsSet(record.nextQuestInChain)
            or record.childQuests and record.childQuests[1] ~= nil
        return { verdict = (leads or class) and "later" or "drop", reason = L.NEARBY_NOTHING, share = 0 }
    elseif goesSlow(quest) then
        return { verdict = "later", reason = L.VERDICT_SLOW, share = share }
    elseif ns.Style.IsPoor(questId) or share < Verdict.DROP_SHARE and not class and not ns.Style.IsByZone() then
        -- Whoever finishes one zone after the other does the small ones when their zone comes up.
        return { verdict = ns.Style.IsByZone() and "later" or "drop", share = share, reason = L.VERDICT_POOR:format(
            math.max(1, math.floor(seconds / 60 + 0.5)), Util.FormatNumber(quest.xp or 0)) }
    end
    return { verdict = "later", reason = ns.Style.Reason(questId) or L.VERDICT_FIRST, share = share }
end

--- Goes through the log when a route has been planned.
---@param plan table from ns.Route.Plan
---@param quests RouteQuest[] what it could choose from
---@param pace number XP per second of the route
---@param travel fun(a, b): number seconds
---@param player table position
function Verdict.Update(plan, quests, pace, travel, player)
    local seen = { planned = {}, quests = {}, leads = {}, pace = pace, travel = travel, player = player }
    for _, stop in ipairs(plan.stops) do
        seen.planned[stop.action.questId] = true
    end
    for _, quest in ipairs(quests) do
        seen.quests[quest.questId] = quest
        if quest.after then
            seen.leads[quest.after] = true
        end
    end
    verdicts = {}
    for questId, entry in pairs(ns.PlayerState.state.active) do
        if not entry.failed then
            local verdict, quest = judge(questId, entry, seen), seen.quests[questId]
            if quest then
                verdict.action = setmetatable({ points = { quest.stops[1].point }, reason = verdict.reason },
                    { __index = quest.stops[1].action })
            end
            verdicts[questId] = verdict
        end
    end
end

--- Nothing is known any more, for example because somebody else plans the route.
function Verdict.Clear()
    verdicts = nil
end

--- What the route thinks of a quest in the log.
---@param questId number
---@return QuestVerdict? verdict nil for one that is not in the log, or before the first route
function Verdict.Of(questId)
    local entry = ns.PlayerState.state.active[questId]
    if not verdicts or not entry then
        return nil
    end
    return entry.ready and { verdict = "now" } or verdicts[questId]
end

--- The first step of each quest in the log that the route leaves for later though it could be done, for the lines
--- about quests here. Red ones have their own (ns.Candidates.FromQuestLog).
---@return table[] actions with `points` and `reason`
function Verdict.Waiting()
    local waiting = {}
    for questId, verdict in pairs(verdicts or {}) do
        if verdict.verdict ~= "now" and verdict.action and Verdict.Of(questId) == verdict then
            waiting[#waiting + 1] = verdict.action
        end
    end
    table.sort(waiting, function(a, b) return a.questId < b.questId end)
    return waiting
end
