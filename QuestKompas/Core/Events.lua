-- Event wiring and start-up. Loaded last, when every module exists.

local addonName, ns = ...
if ns.disabled then
    return
end

local Events = ns.NewModule("Events")
local Planner = ns.Planner

local frame = CreateFrame("Frame")
local handlers = {}

handlers.ADDON_LOADED = function(loadedName)
    if loadedName == "Blizzard_WorldMap" then
        ns.MapRoute.Initialize() -- the world map can load after us
        return
    end
    if loadedName ~= addonName then
        return
    end
    ns.Settings.Initialize()
    ns.Language.Initialize() -- before anything is written
    ns.StepButtons.NameKeys()
    ns.Fights.Initialize(ns.Settings.CharacterTable("fights"))
    ns.Timing.Initialize(ns.Settings.CharacterTable("timing"))
    ns.Learning.Initialize(ns.Settings.Get("stats"))
    ns.People.Initialize(ns.Settings.Get("people"))
    ns.Paths.Initialize(ns.Settings.Get("paths"))
    ns.Hearth.Initialize(ns.Settings.CharacterTable("hearth"))
    ns.Diary.Initialize(ns.Settings.CharacterTable("diary"))
    ns.Town.Initialize(ns.Settings.CharacterTable("town"))
    ns.Waypoint.Initialize(ns.Settings.CharacterTable("waypoint"))
    ns.Dungeons.Initialize(ns.Settings.Get("dungeonRuns"), ns.Settings.CharacterTable("dungeon"))
    ns.FlightPoints.Initialize(ns.Settings.CharacterTable("flights"))
    ns.Refused.Initialize(ns.Settings.CharacterTable("refused"))
    ns.Headway.Initialize(ns.Settings.CharacterTable("headway"))
    ns.Cleanup.Initialize(ns.Settings.CharacterTable("cleanup"))
    ns.Style.Initialize(ns.Settings.CharacterTable("style"))
    ns.Options.Register()
end

--- Puts the look on everything again, then what the frames show, for some of it has colours of its own.
local function redress()
    ns.Theme.Apply(ns.Settings.Get("theme"))
    ns.MainFrame.ApplySettings()
    ns.DiaryFrame.Refresh()
    ns.CleanupFrame.Refresh()
    ns.WelcomeFrame.Refresh()
    ns.MapRoute.Redraw()
end

--- What each setting change has to touch. Changes can come from the window, the menu, the
--- options panel or a slash command; they all arrive here.
local function onSettingChanged(key, value)
    if key == "autoArrow" then
        if value then
            ns.Waypoint.Update(Planner.GetTop())
        else
            ns.Waypoint.Clear()
        end
    elseif key == "theme" then
        redress()
    elseif key == "language" then
        ns.Language.Changed()
    elseif key == "opacity" then
        ns.MainFrame.ApplySettings()
    elseif key == "scale" then
        ns.MainFrame.ApplySettings()
        redress() -- lines of one pixel have a new size
    elseif key == "shown" or key == "hideInInstance" or key == "fadeInCombat" then
        ns.MainFrame.UpdateVisibility()
        ns.Arrow.UpdateVisibility()
    elseif key == "itemButton" or key == "targetButton" then
        ns.StepButtons.Refresh()
    elseif key == "showArrow" or key == "arrowScale" then
        ns.Arrow.ApplySettings()
    elseif key == "mapPins" or key == "mapRoute" then
        ns.MapRoute.ApplySettings()
        ns.MapButton.Refresh()
    elseif key == "minimapRoute" then
        ns.MinimapRoute.UpdateVisibility()
    elseif key == "walkMaps" or key == "learnPaths" then
        ns.WalkMaps.Reset()
        ns.Trail.Reset()
    elseif key == "routeMode" or key == "farming" then
        Planner.MarkRouteDirty()
        Planner.Tick()
    elseif key == "playStyle" then
        ns.Style.Changed()
        Planner.StartOver()
    elseif key == "nearby" then
        Planner.Tick()
    elseif key == "classQuests" or key == "weaponQuests" then
        Planner.MarkAllDirty()
    elseif key == "groupRoute" then
        ns.Group.Roster()
        Planner.Tick()
    elseif key == "town" or key == "townSupplies" or key == "dungeons" then
        ns.Town.MarkDirty()
        ns.Dungeons.MarkDirty()
        Planner.Tick()
    elseif key == "compact" or key == "alternatives" or key == "locked" or key == "showPace" then
        ns.MainFrame.Refresh()
    elseif key == "rewardMarks" then
        ns.RewardMarks.Refresh()
    elseif key == "questItems" then
        ns.BagMarks.Refresh()
    end
    ns.WelcomeFrame.Refresh() -- shows some of them, and they can be changed elsewhere while it is open
end

--- Whether the player is marked as away. The game keeps it to itself while chat is locked down.
local function isAway()
    local away = UnitIsAFK("player")
    return not (issecretvalue and issecretvalue(away)) and away == true
end

local lastSecond

local function everySecond()
    local state, now, away = ns.PlayerState.state, GetTime(), isAway()
    ns.Fights.Tick(now, math.min(now - (lastSecond or now), ns.Diary.MAX_STEP), away)
    lastSecond = now
    if state.level < state.maxLevel then
        ns.Diary.Tick(now, time(), away)
    end
    ns.Dungeons.Tick(time())
    ns.Updates.Tick(now)
end

--- The XP bar moved, within a level or into the next one. The level-up event can come before or
--- after the bar's own, so both end here.
local function sampleXp()
    local state = ns.PlayerState.state
    local before, max, restFactor = state.xp, state.xpMax, ns.Xp.REST_FACTOR
    ns.PlayerState.RefreshXp()
    if state.xpMax == max then -- else a new level started
        ns.Learning.SampleXp(state.xp - before, state.level, GetTime(), restFactor)
    end
    local gained = ns.Diary.XpChanged(state.level, state.xp, state.xpMax)
    ns.Dungeons.Earned(gained)
    ns.Timing.Earned(gained)
    if ns.Learning.KillFactorOf(gained, state.level, GetTime(), restFactor) then
        ns.Diary.Kill()
        ns.Headway.Earned(gained)
    end
end

handlers.PLAYER_LOGIN = function()
    ns.Zones.Initialize()
    ns.PlayerState.RefreshAll()
    local state = ns.PlayerState.state
    ns.Diary.Login(state.level, state.xp, state.xpMax, time())
    ns.Diary.OnLevelUp(ns.LevelUp.Announce)
    ns.Group.OnChange(Planner.MarkRouteDirty)
    if not ns.Theme.Get(ns.Settings.Get("theme")) then
        ns.Settings.Set("theme", ns.Theme.DEFAULT) -- edited by hand, or from a newer version
    end
    if not ns.Style.Get(ns.Settings.Get("playStyle")) then
        ns.Settings.Set("playStyle", ns.Style.DEFAULT)
    end
    ns.Theme.Apply(ns.Settings.Get("theme"))
    ns.MainFrame.Create()
    ns.Arrow.Create()
    ns.StepButtons.Create()
    ns.MapRoute.Initialize()
    ns.MinimapRoute.Create()
    ns.Settings.OnChange(onSettingChanged)
    Planner.OnUpdate(function(view)
        ns.Trail.Update(view)
        ns.MainFrame.Render(view)
        ns.Waypoint.Tidy(view.ranked, GetTime())
        ns.Waypoint.Update(view.ranked[1])
        ns.Arrow.SetTarget(view.ranked[1])
        ns.CleanupFrame.Refresh()
        ns.WelcomeFrame.Refresh()
        ns.QuestDialog.Reconsider()
    end)
    if ns.LibQuestieDB.RegisterCorrectionsChangedCallback then
        ns.LibQuestieDB.RegisterCorrectionsChangedCallback(addonName, function(changed)
            if changed.Quest or changed.Npc or changed.Object or changed.Item then
                -- Rebuild on the next frame: the publisher may still be updating its own caches.
                C_Timer.After(0, function()
                    ns.Database.InvalidateCache()
                    ns.Locations.InvalidateCache()
                    ns.People.InvalidateCache()
                    ns.Candidates.InvalidateCache()
                    ns.Area.Reset()
                    ns.StepHelp.Reset()
                    ns.Farming.InvalidateCache()
                    ns.Dungeons.InvalidateCache()
                    ns.QuestItems.Scan()
                    ns.Chains.InvalidateCache()
                    ns.Weapons.InvalidateCache()
                    Planner.MarkAllDirty()
                end)
            end
        end)
    end
    -- Questie finishes loading after login; rescan once it can give its second opinion.
    if Questie and Questie.API and Questie.API.RegisterOnReady then
        Questie.API.RegisterOnReady(function()
            Planner.MarkPickupsDirty()
        end)
    end
    ns.Services.Scan(state.faction, state.classToken, state.completed)
    ns.BagMarks.Initialize()
    ns.RewardMarks.Initialize()
    ns.QuestItems.Scan()
    ns.Group.Roster()
    Planner.MarkAllDirty()
    Planner.Start()
    C_Timer.NewTicker(1, everySecond)
    redress() -- now that the window has its scale
end

handlers.UI_SCALE_CHANGED = function()
    if ns.MainFrame.Get() then -- it can come before the login
        redress()
    end
end
handlers.DISPLAY_SIZE_CHANGED = handlers.UI_SCALE_CHANGED

-- Bound at an innkeeper: the player stands at the inn now.
handlers.HEARTHSTONE_BOUND = function()
    ns.Hearth.Bound(ns.Zones.GetPlayerPosition())
    Planner.MarkRouteDirty()
end

handlers.QUEST_LOG_UPDATE = function()
    local changed = ns.PlayerState.RefreshQuestLog()
    ns.Learning.SampleQuestLog(ns.PlayerState.state.active, GetTime(), ns.Candidates.KindOf)
    ns.Group.LogChanged()
    ns.QuestItems.LogChanged()
    Planner.MarkQuestLogDirty()
    if changed then
        ns.Dungeons.MarkDirty()
        Planner.MarkRouteDirty()
    end
end

--- What the game offers changes with the quests done and the level, not only with the zone.
local function requestOffers()
    ns.Offers.Request(C_Map.GetBestMapForUnit("player"))
end

local function heardOffers(changed)
    if changed then
        Planner.RebuildPickups()
    end
end

handlers.QUEST_ACCEPTED = function(questId)
    ns.Cleanup.Accepted(questId)
    ns.PlayerState.RefreshQuestLog()
    ns.QuestItems.MarkDirty()
    ns.Group.LogChanged()
    Planner.MarkAllDirty()
end

handlers.QUEST_TURNED_IN = function(questId, xpReward)
    if questId then
        ns.PlayerState.MarkCompleted(questId)
    end
    ns.QuestItems.MarkDirty()
    ns.Learning.TurnedIn(GetTime())
    ns.Diary.QuestDone(xpReward)
    ns.Dungeons.Earned(-(xpReward or 0))
    ns.Group.LogChanged()
    requestOffers()
    Planner.MarkAllDirty()
end

handlers.QUEST_REMOVED = function(questId)
    ns.PlayerState.RefreshQuestLog()
    ns.QuestItems.MarkDirty()
    ns.Group.LogChanged()
    ns.Abandon.Removed(questId)
    Planner.MarkAllDirty()
end

handlers.PLAYER_LEVEL_UP = function(newLevel)
    ns.PlayerState.RefreshCharacter()
    sampleXp()
    if newLevel then
        ns.PlayerState.state.level = newLevel -- UnitLevel can lag one event behind
    end
    ns.Cleanup.LevelChanged(ns.PlayerState.state.level)
    ns.Weapons.MarkDirty()
    ns.Town.MarkDirty()
    ns.QuestItems.MarkDirty()
    requestOffers()
    Planner.MarkAllDirty()
end

handlers.PLAYER_XP_UPDATE = function()
    sampleXp()
    ns.MainFrame.Refresh()
end

handlers.PLAYER_DEAD = function()
    ns.Diary.Died()
    ns.Fights.Died(GetTime())
    ns.Headway.Died(ns.Fights.DeathSeconds())
end

-- What the town checklist looks at.
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "UPDATE_INVENTORY_DURABILITY", "SPELLS_CHANGED" }) do
    handlers[event] = function()
        ns.Town.MarkDirty()
    end
end

-- What the player's weapon does, and which ones they can use.
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "SKILL_LINES_CHANGED" }) do
    local before = handlers[event]
    handlers[event] = function()
        if before then
            before()
        end
        ns.Weapons.MarkDirty()
    end
end
handlers.ITEM_DATA_LOAD_RESULT = ns.Weapons.Loaded

--- Talking to somebody: that is where they are.
local function met()
    if ns.People.Met() then
        ns.Candidates.InvalidateCache()
        Planner.MarkAllDirty()
    end
end

handlers.TRAINER_SHOW = function()
    met()
    ns.Town.TrainerOpened()
end

handlers.TRAINER_CLOSED = function()
    ns.Town.TrainerClosed()
end

-- Talking to someone: a list with quests in it, or one quest. What they offer is noted before
-- anything is done with it, for a quest may be taken right away.
handlers.GOSSIP_SHOW = function()
    met()
    heardOffers(ns.Offers.HearGossip())
    ns.Refused.Gossip()
    ns.QuestDialog.Gossip()
end
handlers.QUEST_GREETING = function()
    met()
    heardOffers(ns.Offers.HearGreeting())
    ns.Refused.Greeting()
    ns.QuestDialog.Greeting()
end
handlers.QUEST_DETAIL = function(startItemId)
    met()
    heardOffers(ns.Offers.HearQuest(startItemId))
    ns.Refused.Quest(true)
    ns.QuestDialog.Offered(startItemId)
end
handlers.QUEST_PROGRESS = function()
    met()
    ns.Refused.Quest()
    ns.QuestDialog.Progress()
end
handlers.QUEST_COMPLETE = function()
    met()
    ns.Refused.Quest()
    ns.QuestDialog.Rewards()
end
handlers.GOSSIP_CLOSED = function()
    ns.Refused.Closed()
    ns.QuestDialog.Closed("list")
end
handlers.QUEST_FINISHED = function()
    ns.Refused.Closed()
    ns.QuestDialog.Closed("quest")
end

handlers.MERCHANT_SHOW = function()
    met()
    ns.Services.MerchantOpened(ns.PlayerState.state.faction)
    ns.Merchant.Opened()
end
handlers.MERCHANT_UPDATE = function() ns.Merchant.Updated() end
handlers.MERCHANT_CLOSED = function() ns.Merchant.Closed() end

handlers.GROUP_ROSTER_UPDATE = function()
    ns.Group.Roster()
    ns.Updates.Roster(GetTime())
end
handlers.PARTY_LEADER_CHANGED = handlers.GROUP_ROSTER_UPDATE

handlers.CHAT_MSG_ADDON = function(prefix, text, channel, sender)
    ns.Group.Receive(prefix, text, channel, sender, GetTime())
    ns.Updates.Receive(prefix, text, channel, GetTime())
end

handlers.PLAYER_ENTERING_WORLD = function()
    ns.MainFrame.UpdateVisibility()
    ns.Arrow.UpdateVisibility()
    ns.MinimapRoute.UpdateVisibility()
    ns.WelcomeFrame.Offer()
    requestOffers()
end
handlers.ZONE_CHANGED_NEW_AREA = handlers.PLAYER_ENTERING_WORLD
handlers.PLAYER_ENTERING_WORLD = function(isInitialLogin, isReloadingUi)
    handlers.ZONE_CHANGED_NEW_AREA()
    ns.Dungeons.WorldEntered(time())
    if isInitialLogin and ns.Settings.Get("loginMessage") then -- not after /reload or a loading screen
        ns.Commands.Greet()
    end
    if isInitialLogin or isReloadingUi then
        ns.Updates.Start(isInitialLogin, GetTime())
    end
end

--- The game's quest offers for a map arrived (or must be asked for again).
handlers.QUESTLINE_UPDATE = function(requestRequired)
    if requestRequired then
        requestOffers()
    elseif ns.Offers.Refresh() then
        Planner.RebuildPickups()
    end
end

handlers.PLAYER_REGEN_DISABLED = function()
    ns.MainFrame.SetCombat(true)
    ns.Arrow.SetCombat(true)
end

handlers.PLAYER_REGEN_ENABLED = function()
    ns.MainFrame.SetCombat(false)
    ns.Arrow.SetCombat(false)
    ns.WalkMaps.CombatEnded()
    ns.LevelUp.CombatEnded()
    ns.WelcomeFrame.Offer()
end

-- A film, such as the one a new character begins with. The game closes every window for it.
handlers.CINEMATIC_START = function() ns.WelcomeFrame.SetFilm(true) end
handlers.CINEMATIC_STOP = function() ns.WelcomeFrame.SetFilm(false) end

-- A newly learned flight point can change the best route. The game also says that points changed
-- when it means nothing, on a loading screen for example, so they are only read from an open map.
local flightMapOpen = false

local function readFlightMap()
    if flightMapOpen and ns.FlightPoints.Read() then
        Planner.MarkRouteDirty()
        Planner.Tick()
    end
end

handlers.TAXIMAP_OPENED = function()
    met()
    flightMapOpen = true
    readFlightMap()
    ns.FlightHelp.Open()
end

handlers.TAXI_NODE_STATUS_CHANGED = readFlightMap

handlers.TAXIMAP_CLOSED = function()
    flightMapOpen = false
    ns.FlightHelp.Close()
    ns.FlightPoints.Invalidate() -- Shortest Path Forever read the map too
    Planner.MarkRouteDirty()
end

--- "New flight path discovered!"
handlers.UI_INFO_MESSAGE = function(_, message)
    if ERR_NEWTAXIPATH and message == ERR_NEWTAXIPATH and ns.FlightPoints.Learned(ns.Zones.GetPlayerPosition()) then
        Planner.MarkRouteDirty()
        Planner.Tick()
    end
end

-- A failing handler is still reported through the client's error handler, and the first
-- one is kept so /qk can say why the window is missing (script errors are hidden by default).
local function onError(message)
    ns.startupError = ns.startupError or message
    local handle = geterrorhandler and geterrorhandler()
    if handle then
        handle(message)
    end
    return message
end

frame:SetScript("OnEvent", function(_, event, ...)
    local handler = handlers[event]
    if handler then
        local count, args = select("#", ...), { ... }
        xpcall(function() handler(unpack(args, 1, count)) end, onError)
    end
end)
for event in pairs(handlers) do
    frame:RegisterEvent(event)
end

Events.frame = frame
