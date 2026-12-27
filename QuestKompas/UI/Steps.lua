-- How a step of the route is put into words, the same in the window, at the arrow, on the maps and
-- in tooltips. Quest names are written as the game's own quest log writes them: "[10] Dark Storms",
-- with a plus when it takes a group, and what kind of quest it is behind the name.

local _, ns = ...
local Steps = ns.NewModule("Steps")

local L, Util, Theme = ns.L, ns.Util, ns.Theme

-- "Pick up from Krang Stonehoof": the step in one sentence when its detail names who to go to.
local SENTENCES = {
    turnin = { with = "STEP_TURNIN_AT", without = "STEP_TURNIN" },
    pickup = { with = "STEP_PICKUP_FROM", without = "STEP_PICKUP" },
    train = { with = "STEP_TALK_TO" }, repair = { with = "STEP_TALK_TO" }, sell = { with = "STEP_TALK_TO" },
    food = { with = "STEP_TALK_TO" }, drink = { with = "STEP_TALK_TO" }, ammo = { with = "STEP_TALK_TO" },
}

local function record(action)
    return type(action.questId) == "number" and ns.Database.Quest(action.questId) or nil
end

---@return boolean
function Steps.IsClassQuest(action)
    return type(action.questId) == "number" and ns.Candidates.IsClassQuest(action.questId) == true
end

---@return boolean
function Steps.NeedsGroup(action)
    local quest = record(action)
    return quest ~= nil and ns.Candidates.NeedsGroup(quest, ns.PlayerState.state.level) == true
end

--- The level of the step's quest; nil when it is not a quest.
---@return number?
function Steps.Level(action)
    local quest = record(action)
    return quest and (ns.Xp.EffectiveLevels(quest.questLevel, quest.requiredLevel, ns.PlayerState.state.level)) or nil
end

--- "[10] Dark Storms", or the plain name of what is not a quest.
function Steps.Title(action)
    local level = Steps.Level(action)
    if not level then
        return action.title
    end
    return L.QUEST_TITLE:format(level, Steps.NeedsGroup(action) and "+" or "", action.title)
end

--- What kind of quest it is, as written behind its name; nil for an ordinary one.
---@return string?
function Steps.Tag(action)
    return Steps.IsClassQuest(action) and L.TAG_CLASS or action.dungeon and L.TAG_DUNGEON or nil
end

--- The title in the colour of its level with the kind of quest behind it, for our own windows.
function Steps.ColoredTitle(action)
    local tag = Steps.Tag(action)
    local title = Theme.Say(Theme.QuestColor(Steps.Level(action)), Steps.Title(action))
    return tag and title .. " " .. Theme.Say("textMuted", tag) or title
end

--- What to do, in a sentence; several objectives in one area get a line each, like in the game's own
--- list. Names the zone too when it is not the one the player is in.
---@param playerMapId number?
---@return string empty when the name says it all
function Steps.Sentence(entry, playerMapId)
    local action = entry.action
    local words, text = SENTENCES[action.kind], action.detail or ""
    if words then
        local who = entry.point.label or action.detail -- several may give the quest; this is the one to go to
        text = who and L[words.with]:format(who) or words.without and L[words.without] or ""
    elseif entry.point.sold and entry.point.label then
        text = L.STEP_BUY:format(entry.point.label, (text:gsub("\n", L.COMMA)))
    end
    if entry.point.uiMapId ~= playerMapId then
        local zone = ns.Zones.MapName(entry.point.uiMapId)
        if text == "" then
            text = zone
        else
            text = text:gsub("\n", L.COMMA) -- the zone goes for all of them
            text = (words and L.STEP_IN_ZONE or L.STEP_ZONE):format(text, zone)
        end
    end
    return action.needLevel and L.STEP_LEVEL:format(text, action.needLevel) or text
end

--- "[33] Syndicate Assassins, 0/8 Syndicate Thief slain": another quest in a line of its own.
function Steps.InOneLine(action)
    local detail = action.detail and action.detail:gsub("\n", L.COMMA)
    return detail and Steps.ColoredTitle(action) .. L.COMMA .. detail or Steps.ColoredTitle(action)
end

--- What else there is to know before going: what it is on the way to, for which dungeon, for whom, whether to go
--- alone, and what to do with a quest that is only taken along.
---@param color fun(name: string, text: string): string Theme.Say for our windows, Theme.Bright for a tooltip
---@return string empty when there is nothing
function Steps.Notes(entry, color)
    local action, parts = entry.action, {}
    if action.aside then
        parts[#parts + 1] = L.NOTE_ASIDE:format(action.aside)
    end
    if action.dungeon then
        parts[#parts + 1] = L.FOR_DUNGEON:format(action.dungeon)
    end
    parts[#parts + 1] = ns.Group.Label(action)
    if Steps.NeedsGroup(action) then
        parts[#parts + 1] = color("warn", L.NEEDS_GROUP)
    end
    parts[#parts + 1] = ns.Area.Round(entry) and L.WALKS or nil
    parts[#parts + 1] = action.note
    return Util.Capitalize(table.concat(parts, L.COMMA))
end

--- "1,000 XP (13% of a level)", nil when it gives none.
---@return string?
function Steps.Xp(action)
    if not action.xp or action.xp <= 0 then
        return nil
    end
    local text = L.XP_AMOUNT:format(Util.FormatNumber(action.xp))
    local share = math.floor(ns.PlayerState.LevelShare(action.xp) * 100 + 0.5)
    return share >= 1 and L.XP_SHARE:format(text, share) or text
end

--- "fly", "boat" or "hearth" for a leg that is not walked.
---@param how table from ns.Travel
function Steps.Ride(how)
    return how.hearth and L.ROUTE_HEARTH or how.transport and (L["TRANSPORT_" .. how.transport] or how.transport)
        or L.ROUTE_FLY
end

--- "Fly from A to B" or "Use your Hearthstone (place)" for a leg that is not walked.
function Steps.Travel(how)
    if how.hearth then
        return L.HEARTH_HINT:format(how.name or ns.Zones.MapName(how.hearth.uiMapId))
    end
    if how.transport then
        local ride, before = Steps.Ride(how), how.before
        local text
        if before then
            text = L.FLY_TRANSPORT_HINT:format(before.from.name, before.to.name, ride, how.from.name, how.to.name)
        elseif how.transport == "portal" then
            text = L.PORTAL_HINT:format(how.from.name, how.to.name)
        else
            text = L.TRANSPORT_HINT:format(ride, how.from.name, how.to.name)
        end
        return how.onward and L.ONWARD_HINT:format(text, Steps.Ride(how.onward), how.onward.to.name) or text
    end
    return L.FLY_HINT:format(how.from.name, how.to.name)
end

--- The walk there when it is known, like the arrow says; else as the crow flies.
---@param player table? given for the next step only: whether they are in the middle of it already
function Steps.Distance(entry, player)
    local point, yards = entry.point, entry.distance
    if yards == 0 and entry.flight then
        return Steps.Ride(entry.flight) -- on another continent: there are no yards to it
    end
    if player then
        local here, lead, who = ns.Area.Look(entry, player, GetTime())
        if here then
            return L.HERE
        elseif lead and who then
            point, yards = lead, Util.Distance(player.wx, player.wy, lead.wx, lead.wy)
        end
    end
    local walk = ns.WalkMaps.YardsTo(point, GetTime())
    return L.YARDS:format(Util.FormatNumber(math.max(yards, walk or 0)))
end

--- Tooltip with everything about one step.
---@param hint string? what a click does
---@param playerMapId number?
function Steps.ShowTooltip(owner, entry, hint, playerMapId)
    local action = entry.action
    local title, tag = Steps.Title(action), Steps.Tag(action)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(tag and title .. " " .. tag or title, 1, 0.82, 0, 1, true)
    local function line(text, shade)
        if text and text ~= "" then
            GameTooltip:AddLine(text, shade, shade, shade, true)
        end
    end
    line(Steps.Sentence(entry, playerMapId), 1)
    line(entry.flight and Steps.Travel(entry.flight), 1)
    line(Steps.Notes(entry, Theme.Bright), 1)
    line(ns.Tips.For(action), 1)
    line(Steps.IsClassQuest(action) and L.CLASS_QUEST_TT, 0.8)
    line(Steps.Xp(action), 0.8)
    if entry.order and entry.order > 1 and entry.leg and not entry.flight then
        line(L.LEG_TT:format(Util.FormatNumber(entry.leg)), 0.8)
    else
        line(Steps.Distance(entry), 0.8)
    end
    if type(action.questId) == "number" then
        line(L.QUEST_ID:format(action.questId), 0.5)
    end
    if hint then
        GameTooltip:AddLine(Theme.Bright("hint", hint), 1, 1, 1, true)
    end
    GameTooltip:Show()
end
