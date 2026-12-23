-- The way the route is walked, as lines for the world map and the minimap.
--
-- The planner gives stops. Between two stops the player walks, or walks to a flight master or a
-- dock, rides, and walks on. Trail cuts the route into such pieces and finds the line of each:
--
--   walk  the real walking way from Shortest Path Forever (Logic/WalkMaps.lua) when that addon is
--         installed, else a learned path (Logic/Paths.lua), else nothing but the two ends, which
--         the maps draw as dots: "this way, but nobody has shown me how"
--   ride  a flight path, boat, zeppelin or tram: just the two ends
--
-- The first piece starts at the player and is the same way the arrow follows. The others are
-- worked out one at a time, and only while a map that shows them is open: every answer costs the
-- other addon a search. Answers are kept, because most pieces survive a new plan.

local _, ns = ...
local Trail = ns.NewModule("Trail")

local Util = ns.Util

Trail.OWNER = "QuestKompas map" -- a second name, so the map's questions do not cancel the arrow's
Trail.GRID = 5                  -- yards; ends this close count as the same place
Trail.MIN_WALK = 12             -- yards; a shorter walk is not worth a line
Trail.KEEP_SECONDS = 120        -- a piece without a known way is tried again after this long
Trail.RETRY_SECONDS = 5         -- after a refusal: combat, still loading ...
Trail.PATIENCE_SECONDS = 20     -- an answer that has not come by now is not coming
Trail.POLL_SECONDS = 0.2
Trail.MAX_ANSWERS = 300
Trail.FARM_YARDS = 75           -- a place to farm is an area this far around its middle, not a point

local entries = {}
local signature = ""
local pieces = {}
local built, builtHere = false, false -- cut into pieces, and with the player as the first end
local version, liveVersion = 0, 0
local answers, answerCount = {}, 0 -- [key] = { points?, at }
local pending                      -- { key, at, cancel }
local retryAt, polledAt = -math.huge, -math.huge
local liveFrom, liveWay, liveIndex

--- Where to go now for a stop: the flight master or the dock when the way there starts with one,
--- else the stop itself.
---@param player table?
---@param entry table ranked entry from ns.Planner
---@return table point, boolean via
function Trail.NextPlace(player, entry)
    local from = entry.flight and entry.flight.from
    if player and from and from.continent == player.continent then
        return from, true
    end
    return entry.point, false
end

local function keyOf(from, to)
    local grid = Trail.GRID
    return ("%d:%d:%d:%d:%d"):format(from.continent, math.floor(from.wx / grid + 0.5), math.floor(from.wy / grid + 0.5),
        math.floor(to.wx / grid + 0.5), math.floor(to.wy / grid + 0.5))
end

local function build(player)
    local list = {}
    local from = player
    for index, entry in ipairs(entries) do
        local how, point = entry.flight, entry.point
        local function add(mode, a, b)
            if not a or a.continent ~= b.continent then
                return
            end
            local live = a == player -- never true without a player: a is a place here
            if mode == "walk" and not live and Util.Distance(a.wx, a.wy, b.wx, b.wy) < Trail.MIN_WALK then
                return
            end
            list[#list + 1] = { stop = index, kind = entry.action.kind, mode = mode, from = a, to = b, live = live,
                area = b == point and entry.action.kind == "farm", continent = b.continent, key = keyOf(a, b) }
        end
        if how and how.hearth then
            add("walk", how.hearth, point)
        elseif how and how.from then
            add("walk", from, how.from)
            add(how.transport or "fly", how.from, how.to)
            add("walk", how.to, point)
        elseif from and ns.Travel.SameLand(from, point) then
            add("walk", from, point)
        end
        from = point
    end
    return list
end

--- A new route from the planner. Cheap to call on every tick: only a changed route is taken in.
---@param view table from ns.Planner
function Trail.Update(view)
    -- Without a planned route only the first suggestion is somewhere to go; the rest are choices.
    local list = view.route and view.ranked or { view.ranked[1] }
    local keys = {}
    for index, entry in ipairs(list) do
        local how = entry.flight
        keys[index] = ("%s@%d,%d%s"):format(entry.action.key, entry.point.wx, entry.point.wy,
            how and (how.hearth and "h" or how.from and how.from.name .. ">" .. how.to.name) or "")
    end
    entries = list
    local newSignature = table.concat(keys, "|")
    if newSignature ~= signature then
        signature, built = newSignature, false
        version = version + 1
    end
end

--- The stops of the route, first one first.
---@return table[] ranked entries
function Trail.Stops()
    return entries
end

--- Forgets every answer, e.g. when the player turns a source of ways on or off.
function Trail.Reset()
    if pending and pending.cancel then
        pcall(pending.cancel)
    end
    pending, answers, answerCount = nil, {}, 0
    retryAt, polledAt, built = -math.huge, -math.huge, false
    version = version + 1
end

local function remember(key, points, now)
    if answerCount >= Trail.MAX_ANSWERS then
        answers, answerCount = {}, 0
    end
    answerCount = answerCount + (answers[key] and 0 or 1)
    local before = answers[key]
    answers[key] = { points = points, at = now }
    if points or (before and before.points) then
        version = version + 1
    end
end

local function learnedWay(piece)
    return ns.Settings.Get("learnPaths") and ns.Paths.Find(piece.from, piece.to) or nil
end

--- Asks Shortest Path Forever for one piece. The answer comes a few frames later.
---@return boolean asked
local function askFor(piece, now)
    local from, to = ns.WalkMaps.PlaceOf(piece.from), ns.WalkMaps.PlaceOf(piece.to)
    if not from or not to then
        remember(piece.key, learnedWay(piece), now)
        return true
    end
    local request = { key = piece.key, at = now }
    pending = request
    local ok, cancel = pcall(function()
        return ns.WalkMaps.Api().WalkPath(Trail.OWNER, from, to, function(path)
            if pending ~= request then
                return
            end
            pending = nil
            local bends = path and type(path.waypoints) == "table" and ns.WalkMaps.Bends(path.waypoints, piece.to)
            remember(piece.key, bends or learnedWay(piece), GetTime())
        end)
    end)
    if ok and cancel then
        request.cancel = cancel
    elseif pending == request then
        pending, retryAt = nil, now + Trail.RETRY_SECONDS
        return false
    end
    return true
end

--- Works out the next piece that has no answer yet.
local function poll(now)
    if pending then
        if now - pending.at < Trail.PATIENCE_SECONDS then
            return
        end
        remember(pending.key, nil, now)
        pending = nil
    end
    if now < retryAt then
        return
    end
    for _, piece in ipairs(pieces) do
        local answer = answers[piece.key]
        if piece.mode == "walk" and not piece.live
            and (not answer or (not answer.points and now - answer.at >= Trail.KEEP_SECONDS)) then
            if ns.Settings.Get("walkMaps") and ns.WalkMaps.Available() then
                askFor(piece, now)
            else
                remember(piece.key, learnedWay(piece), now)
            end
            return
        end
    end
end

--- The way from the player to the first place: the one the arrow follows too.
local function refreshLive(piece, player, now)
    if piece.area and Util.Distance(player.wx, player.wy, piece.to.wx, piece.to.wy) <= Trail.FARM_YARDS then
        if not piece.points or #piece.points > 0 then
            piece.points, piece.known, liveFrom = {}, false, nil -- there already: no way to walk
            liveVersion = liveVersion + 1
        end
        return
    end
    local points, index
    if ns.Settings.Get("walkMaps") then
        ns.WalkMaps.NextPoint(player, piece.to, now)
        points, index = ns.WalkMaps.Ahead(piece.to)
    end
    if not points and ns.Settings.Get("learnPaths") then
        points, index = ns.Paths.Ahead(player, piece.to, now)
    end
    local moved = not liveFrom or Util.Distance(liveFrom.wx, liveFrom.wy, player.wx, player.wy) >= 1
    if not moved and points == liveWay and index == liveIndex and piece.points then
        return
    end
    liveFrom, liveWay, liveIndex = player, points, index
    local line = { { wx = player.wx, wy = player.wy } }
    for i = (index or 0) + 1, points and #points or 0 do
        line[#line + 1] = points[i] -- what is behind the player is walked already
    end
    if #line == 1 then
        line[2] = { wx = piece.to.wx, wy = piece.to.wy }
    end
    piece.points, piece.known = line, points ~= nil
    liveVersion = liveVersion + 1
end

--- The route's pieces as they are known now. Call it while a map that shows them is open; that is
--- what keeps the search going.
---@param player table? where the player walks from; nil while flying or where the game hides it
---@param now number seconds
---@return table[] pieces { stop, kind, mode, continent, live, known, points = { wx, wy }[] (none in
---                 the middle of the area to farm) }
---@return number version changes when anything but the first piece did
---@return number liveVersion changes when the piece from the player did
function Trail.Pieces(player, now)
    if not built or builtHere ~= (player ~= nil) then
        pieces, built, builtHere = build(player), true, player ~= nil
        liveFrom = nil
    end
    if now - polledAt >= Trail.POLL_SECONDS or now < polledAt then
        polledAt = now
        if player and pieces[1] and pieces[1].live then
            refreshLive(pieces[1], player, now)
        end
        poll(now)
    end
    for _, piece in ipairs(pieces) do
        if not piece.live then
            local answer = piece.mode == "walk" and answers[piece.key]
            piece.known = answer and answer.points ~= nil or false
            piece.points = piece.known and answer.points or { piece.from, piece.to }
        elseif not piece.points then
            piece.points, piece.known = { piece.from, piece.to }, false
        end
    end
    return pieces, version, liveVersion
end
