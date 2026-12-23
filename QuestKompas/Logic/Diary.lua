-- The travel diary: what leveling really gives, measured while the player plays.
--
--   * XP per hour, over the last half hour of play and for the whole session
--   * per level: time, XP, quests, kills and deaths
--   * the route in practice: the XP the plans promised for the time the player spent on them,
--     next to the XP that really came in
--
-- Only time at the keyboard counts: nothing runs while the player is away or logged out. New levels
-- are read from the XP bar itself (its length changes, or it starts over), because the level-up
-- event can come before or after the client's own numbers catch up.

local _, ns = ...
local Diary = ns.NewModule("Diary")

Diary.MAX_STEP = 5            -- seconds; a longer gap between two looks is a loading screen or a stall
Diary.SESSION_BREAK = 1800    -- away for longer than this (logged out): a new session
Diary.BUCKET_SECONDS = 60     -- the last half hour is kept as this many seconds of play at a time
Diary.BUCKETS = 30
Diary.MIN_PACE_SECONDS = 300  -- play to measure before the pace is worth showing
Diary.MIN_ROUTE_SECONDS = 1200 -- on the route, before promise and result can be compared
Diary.MAX_LEVELS = 70

local saved       -- QuestKompasCharDB.diary
local listeners = {}
local lastLook    -- GetTime() of the last look
local planRate    -- XP per second the route on screen promises, nil without a route

local function newLevel(partial)
    return { seconds = 0, xp = 0, questXp = 0, quests = 0, kills = 0, deaths = 0, partial = partial or nil }
end

local function newSession()
    return { seconds = 0, xp = 0, quests = 0, kills = 0, buckets = {} }
end

---@param savedTable table QuestKompasCharDB.diary
function Diary.Initialize(savedTable)
    saved = savedTable
    saved.levels = saved.levels or {}
    saved.route = saved.route or { seconds = 0, planned = 0, earned = 0 }
    lastLook, planRate = nil, nil
end

--- The record of the level the player is on.
local function current()
    local record = saved.levels[saved.level]
    if not record then
        record = newLevel()
        saved.levels[saved.level] = record
    end
    return record
end

--- The character entered the world. What happened while the addon was off is marked, not guessed.
---@param level number
---@param xp number
---@param xpMax number
---@param epoch number seconds from time()
function Diary.Login(level, xp, xpMax, epoch)
    if not saved then
        return
    end
    local known = saved.levels[level]
    if not known then
        saved.levels[level] = newLevel(xp > 0)
    elseif saved.level ~= level or saved.xp ~= xp then
        known.partial = true
    end
    if saved.level and saved.level < level and saved.levels[saved.level] then
        saved.levels[saved.level].partial = true -- its end went by unseen
    end
    saved.level, saved.xp, saved.xpMax = level, xp, xpMax
    if not saved.session or epoch - (saved.seenAt or 0) > Diary.SESSION_BREAK then
        saved.session = newSession()
    end
    saved.seenAt = epoch
end

--- Called with the finished level's number and record each time the player levels up.
---@param callback fun(level: number, record: table)
function Diary.OnLevelUp(callback)
    listeners[#listeners + 1] = callback
end

--- What the route on screen promises: all it earns over all its time.
---@param plan table? the plan from ns.Route, nil when none is followed
function Diary.SetPlan(plan)
    planRate = plan and plan.earns and plan.seconds and plan.seconds > 0 and plan.earns / plan.seconds or nil
end

local function bucket()
    local buckets = saved.session.buckets
    local last = buckets[#buckets]
    if not last or last[1] >= Diary.BUCKET_SECONDS then
        last = { 0, 0 } -- seconds, xp
        buckets[#buckets + 1] = last
        if #buckets > Diary.BUCKETS then
            table.remove(buckets, 1)
        end
    end
    return last
end

--- One look at the clock, about once a second.
---@param now number seconds (GetTime)
---@param epoch number seconds from time()
---@param away boolean the player is marked as away
function Diary.Tick(now, epoch, away)
    local seconds = lastLook and now - lastLook or 0
    lastLook = now
    if not saved or not saved.session then
        return
    end
    saved.seenAt = epoch
    if away or seconds <= 0 or seconds > Diary.MAX_STEP then
        return
    end
    local record, last = current(), bucket()
    record.seconds = record.seconds + seconds
    saved.session.seconds = saved.session.seconds + seconds
    last[1] = last[1] + seconds
    if planRate then
        local route = saved.route
        route.seconds = route.seconds + seconds
        route.planned = route.planned + planRate * seconds
    end
end

local function earn(record, xp)
    record.xp = record.xp + xp
    saved.session.xp = saved.session.xp + xp
    local last = bucket()
    last[2] = last[2] + xp
    if planRate then
        saved.route.earned = saved.route.earned + xp
    end
end

--- The XP bar changed.
---@param level number what the client says now; it can lag behind the bar
---@return number gained
function Diary.XpChanged(level, xp, xpMax)
    if not saved or not saved.session or not saved.xpMax then
        return 0
    end
    if xpMax == saved.xpMax and xp >= saved.xp then
        local gained = xp - saved.xp
        saved.xp = xp
        if gained > 0 then
            earn(current(), gained)
        end
        return gained
    end
    -- A new level: the rest of the old bar, and what is on the new one.
    local finished, record = saved.level, current()
    local rest = math.max(0, saved.xpMax - saved.xp)
    earn(record, rest)
    record.done = true
    saved.level = math.max(level, saved.level + 1)
    saved.xp, saved.xpMax = xp, xpMax
    saved.levels[saved.level] = newLevel()
    earn(saved.levels[saved.level], xp)
    if finished > Diary.MAX_LEVELS then
        saved.levels[finished - Diary.MAX_LEVELS] = nil
    end
    for _, callback in ipairs(listeners) do
        callback(finished, record)
    end
    return rest + xp
end

--- A quest was handed in. Its XP is on the bar too; this is only the quests' share of it.
function Diary.QuestDone(xp)
    if saved and saved.session then
        local record = current()
        record.quests, record.questXp = record.quests + 1, record.questXp + (xp or 0)
        saved.session.quests = saved.session.quests + 1
    end
end

function Diary.Kill()
    if saved and saved.session then
        local record = current()
        record.kills, saved.session.kills = record.kills + 1, saved.session.kills + 1
    end
end

function Diary.Died()
    if saved and saved.session then
        current().deaths = current().deaths + 1
    end
end

-- Reading it ------------------------------------------------------------------------------------

--- XP per hour over the last half hour of play.
---@return number? xpPerHour nil until enough is measured
function Diary.Pace()
    local seconds, xp = 0, 0
    for _, entry in ipairs(saved and saved.session and saved.session.buckets or {}) do
        seconds, xp = seconds + entry[1], xp + entry[2]
    end
    if seconds < Diary.MIN_PACE_SECONDS then
        return nil
    end
    return xp / seconds * 3600
end

--- XP per hour over this level and the last one: steadier than Diary.Pace.
---@return number? xpPerHour nil until enough is measured
function Diary.LongPace()
    if not saved or not saved.level then
        return nil
    end
    local seconds, xp = 0, 0
    for level = saved.level - 1, saved.level do
        local record = saved.levels[level]
        seconds, xp = seconds + (record and record.seconds or 0), xp + (record and record.xp or 0)
    end
    return seconds >= Diary.MIN_ROUTE_SECONDS and xp / seconds * 3600 or nil
end

--- Seconds of play to the next level at the present pace.
---@return number? seconds nil when it cannot be said
function Diary.TimeToLevel()
    local pace = Diary.Pace()
    if not pace or pace <= 0 or not saved.xpMax or saved.xpMax <= 0 then
        return nil
    end
    return (saved.xpMax - saved.xp) / pace * 3600
end

--- How much of what the routes promised really came in: 1 is all of it.
---@return number? share nil until enough is measured
function Diary.RouteShare()
    local route = saved and saved.route
    if not route or route.seconds < Diary.MIN_ROUTE_SECONDS or route.planned <= 0 then
        return nil
    end
    return route.earned / route.planned
end

--- XP per hour of a level or a session, nil without time on it.
function Diary.RateOf(record)
    return record and record.seconds > 0 and record.xp / record.seconds * 3600 or nil
end

---@return table? session { seconds, xp, quests, kills }
function Diary.Session()
    return saved and saved.session
end

---@return table? route { seconds, planned, earned }
function Diary.Route()
    return saved and saved.route
end

--- The levels played with the addon, newest first.
---@return table[] { level, record, current }
function Diary.Levels()
    local list = {}
    for level, record in pairs(saved and saved.levels or {}) do
        if record.seconds > 0 or level == saved.level then
            list[#list + 1] = { level = level, record = record, current = level == saved.level }
        end
    end
    table.sort(list, function(a, b) return a.level > b.level end)
    return list
end

--- "1 h 12 min", "38 min" or "under a minute".
---@param seconds number
function Diary.Duration(seconds)
    local minutes = math.floor(seconds / 60 + 0.5)
    if minutes < 1 then
        return ns.L.TIME_UNDER_MINUTE
    elseif minutes < 60 then
        return ns.L.TIME_MINUTES:format(minutes)
    end
    return ns.L.TIME_HOURS:format(math.floor(minutes / 60), minutes % 60)
end
