-- Says when a newer QuestKompas is out. An addon cannot look at the internet, so those who have
-- QuestKompas tell each other which version they run, over the game's hidden addon channel: to the
-- guild once after login, and to the party when they join one. Whoever has an older version gets
-- one line in the chat.
--
-- A message is the version and nothing else. Somebody who logs in with an old one is answered by
-- those who have a newer one, after a moment picked at random; the first answer is for everybody,
-- so the rest keep quiet.
--
-- Only finished versions (1.8.0) are news. A test version (1.8.0-test) may ask, but nobody else can
-- get it, so it is never passed on. What comes in is somebody else's text: it is read as three small
-- numbers or not at all, and forgotten when nobody has mentioned it for a while.

local _, ns = ...
local Updates = ns.NewModule("Updates")

local L = ns.L

Updates.PREFIX = "QuestKompasV"
Updates.ADDRESS = "curseforge.com/wow/addons/questkompas"
Updates.LOGIN_SECONDS = 10    -- let the login settle before saying anything
Updates.ANSWER_SECONDS = 3    -- the first moment for an answer ...
Updates.SPREAD_SECONDS = 9    -- ... and how far they are spread, so not all speak at once
Updates.GAP_SECONDS = 30      -- between two of our messages on one channel
Updates.RETRY_SECONDS = 5
Updates.KEEP_DAYS = 14        -- how long a version is remembered when nobody mentions it again

local THROTTLED, CHANNEL_THROTTLED, LOCKDOWN = 3, 8, 11 -- Enum.SendAddonMessageResult

local own                     -- { text, rank, major, finished }, nil when run from the source
local due = {}                -- [channel] = when to say our version there
local answering = {}          -- [channel] = true when that is an answer, which others can spare us
local sentAt = {}
local toldRank = 0            -- the newest version the player has been told about
local inParty = false

local function secret(value)
    return issecretvalue and issecretvalue(value) or false
end

--- Reads a version: "1.8.0", or "1.8.0-test" for one that is not out. Anything else is nil.
function Updates.Parse(text)
    if type(text) ~= "string" or #text > 20 then
        return nil
    end
    local major, minor, patch, rest = text:match("^(%d%d?)%.(%d%d?)%.(%d%d?)(.*)$")
    if not major or (rest ~= "" and not rest:find("^%-[%w%.]+$")) then
        return nil
    end
    local rank = tonumber(major) * 10000 + tonumber(minor) * 100 + tonumber(patch)
    if rest ~= "" then
        rank = rank - 0.5 -- a test comes before the version it is a test of
    end
    return { text = text, rank = rank, major = tonumber(major), finished = rest == "" }
end

--- Whether a version is one the player should get. A number far above ours is a mistake or a joke.
local function isNews(version)
    return version ~= nil and version.finished and version.rank > own.rank and version.major <= own.major + 1
end

--- The newest version we have heard of, from this login or one before it.
local function remembered()
    local saved = ns.Settings.Get("newVersion")
    local version = Updates.Parse(saved.text)
    local age = time() - (tonumber(saved.heardAt) or 0)
    if isNews(version) and age >= 0 and age <= Updates.KEEP_DAYS * 86400 then
        return version
    end
    wipe(saved) -- installed by now, or not heard of again
    return nil
end

local function tell(version)
    toldRank = version.rank
    ns.Util.Print(L.UPDATE_OUT:format(version.text, own.text, ns.Theme.Bright("gold", Updates.ADDRESS)))
end

local function plan(channel, at, isAnswer)
    if sentAt[channel] then
        at = math.max(at, sentAt[channel] + Updates.GAP_SECONDS)
    end
    if not due[channel] or at < due[channel] then
        due[channel] = at
    end
    answering[channel] = isAnswer and answering[channel] ~= false
end

--- The player is in the world, after a login or a /reload.
---@param isLogin boolean
---@param now number seconds (GetTime)
function Updates.Start(isLogin, now)
    own = Updates.Parse(ns.version)
    if not own or not (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) then
        return
    end
    C_ChatInfo.RegisterAddonMessagePrefix(Updates.PREFIX)
    local version = remembered()
    if version and isLogin and ns.Settings.Get("updateNotice") then
        tell(version)
    elseif version then
        toldRank = version.rank -- said before the /reload
    end
    plan("GUILD", now + Updates.LOGIN_SECONDS + math.random() * Updates.SPREAD_SECONDS, false)
    Updates.Roster(now)
end

--- The party changed. Like the shared route, this leaves raids alone.
function Updates.Roster(now)
    if not own then
        return
    end
    local before = inParty
    inParty = IsInGroup() and not IsInRaid()
    if not inParty then
        due.PARTY, answering.PARTY = nil, nil
    elseif not before then
        plan("PARTY", now + Updates.ANSWER_SECONDS + math.random() * Updates.SPREAD_SECONDS, false)
    end
end

--- Says what is due. Called once a second.
function Updates.Tick(now)
    if not own or not next(due) or not ns.Settings.Get("updateNotice")
        or (C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown()) then
        return
    end
    for _, channel in ipairs({ "GUILD", "PARTY" }) do
        if due[channel] and now >= due[channel] then
            -- Asked first: without a guild, the game would complain in the player's chat.
            local result = (channel ~= "GUILD" or IsInGuild())
                and C_ChatInfo.SendAddonMessage(Updates.PREFIX, own.text, channel)
            if result == THROTTLED or result == CHANNEL_THROTTLED or result == LOCKDOWN then
                due[channel] = now + Updates.RETRY_SECONDS
            else -- said, or nobody to say it to
                due[channel], answering[channel], sentAt[channel] = nil, nil, now
            end
        end
    end
end

--- CHAT_MSG_ADDON.
function Updates.Receive(prefix, text, channel, now)
    if secret(prefix) or prefix ~= Updates.PREFIX or secret(text) or secret(channel) or not own
        or (channel ~= "GUILD" and channel ~= "PARTY") or not ns.Settings.Get("updateNotice") then
        return
    end
    local version = Updates.Parse(text)
    if not version then
        return
    end
    if isNews(version) then
        local known = remembered()
        if not known or version.rank >= known.rank then
            local saved = ns.Settings.Get("newVersion")
            saved.text, saved.heardAt = version.text, time()
        end
        if version.rank > toldRank then
            tell(version)
        end
    end
    if own.finished and version.rank < own.rank then
        plan(channel, now + Updates.ANSWER_SECONDS + math.random() * Updates.SPREAD_SECONDS, true)
    elseif answering[channel] and version.finished and version.rank >= own.rank then
        due[channel], answering[channel] = nil, nil -- somebody has answered for us
    end
end
