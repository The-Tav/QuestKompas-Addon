-- SavedVariables with defaults. Account-wide settings live in QuestKompasDB,
-- per-character state (hidden and skipped quests) in QuestKompasCharDB.

local _, ns = ...
local Settings = ns.NewModule("Settings")

local ACCOUNT_DEFAULTS = {
    schema = 2,
    shown = true,
    autoArrow = false,     -- the game's waypoint on the next step too, see UI/Waypoint.lua
    debug = false,
    framePoint = nil, -- { point, relativePoint, x, y }
    -- Window
    theme = "classic",     -- key of a theme in UI/Themes/
    language = "game",     -- or one the game does not have, see Core/Language.lua
    locked = false,
    compact = false,
    scale = 1,
    opacity = 0.92,        -- background only; text stays fully readable
    alternatives = 5,      -- rows under "Derefter" / the route
    routeMode = true,      -- plan a route of several quests instead of one step at a time
    playStyle = "fast",    -- how long to stay in a zone: key of a style in Logic/Style.lua
    farming = true,        -- let the route stop to farm when that pays better than walking on
    classQuests = true,    -- the player's class quests first, also when they pay a little less XP
    weaponQuests = true,   -- quests that give a better weapon count for that too, see Logic/Weapons.lua
    nearby = true,         -- say which quests here the route leaves out, see Logic/Nearby.lua
    dungeons = true,       -- say when the quests for a dungeon make the trip pay, see Logic/Dungeons.lua
    groupRoute = true,     -- one route with party members who have the addon, see Logic/Group.lua
    mapPins = true,        -- route stops on the world map
    mapRoute = true,       -- the way to walk between them, see Logic/Trail.lua
    minimapRoute = true,   -- the next stretch of it on the minimap
    town = true,           -- the checklist in towns, see Logic/Town.lua
    townSupplies = true,   -- ... with food, drink and ammunition on it
    showPace = true,       -- time to the next level on the XP bar
    levelSummary = true,   -- how the level went, at each level-up
    diaryPoint = nil,      -- { point, relativePoint, x, y } of the diary's window
    cleanupPoint = nil,    -- ... and of the window for cleaning up the quest log
    welcomed = false,      -- the start window was closed by the player, see UI/WelcomeFrame.lua
    welcomePoint = nil,    -- ... and where it stands
    dungeonRuns = {},      -- measured time per dungeon run, see Logic/Dungeons.lua
    questItems = true,     -- mark what quests need in the bags, see UI/BagMarks.lua
    questItemGuard = true, -- ... and take it back when it is sold, see Logic/Merchant.lua
    autoSell = false,      -- grey items at a merchant
    autoRepair = false,
    rewardMarks = true,    -- on what a quest gives, see UI/RewardMarks.lua
    autoAccept = false,    -- see Logic/QuestDialog.lua
    autoTurnIn = false,
    loginMessage = true,   -- version and commands in the chat at login
    updateNotice = true,   -- trade version numbers with guild and party, see Logic/Updates.lua
    newVersion = {},       -- { text, heardAt } of the newest one heard of
    hideInInstance = true,
    fadeInCombat = true,
    stats = {},            -- learned speed and time per kill, see Logic/Learning.lua
    people = {},           -- where NPCs were met and what merchants sell, see Data/People.lua
    report = {},           -- data gaps found by /qk rapport, see Logic/Report.lua
    -- Direction arrow on screen (UI/Arrow.lua) and learned paths (Logic/Paths.lua)
    showArrow = true,
    arrowScale = 1,
    arrowPoint = nil,      -- { point, relativePoint, x, y }
    itemButton = true,     -- beside the arrow: use what the step takes, see UI/StepButtons.lua
    targetButton = true,   -- ... and target whom it is about
    learnPaths = true,
    flightHelp = true,     -- a button on the flight master's map, see UI/FlightHelp.lua
    walkMaps = true,       -- ask Shortest Path Forever for the way when installed, see Logic/WalkMaps.lua
    paths = {},
}

--- Allowed ranges, used by the options panel and to repair hand-edited SavedVariables.
Settings.RANGES = {
    scale = { 0.7, 1.5, 0.05 },
    opacity = { 0.3, 1, 0.05 },
    alternatives = { 0, 8, 1 },
    arrowScale = { 0.6, 2, 0.1 },
}

local CHARACTER_DEFAULTS = {
    schema = 1,
    hidden = {},  -- [questId] = true
    skipped = {}, -- [actionKey] = expiry (GetTime-independent: epoch seconds from time())
    hearth = {},  -- learned bind place, see Logic/Hearth.lua
    diary = {},   -- time and XP per level, see Logic/Diary.lua
    town = {},    -- what the trainer could not teach, see Logic/Town.lua
    dungeon = {}, -- the run the player is on, see Logic/Dungeons.lua
    waypoint = {}, -- the waypoint we set, see UI/Waypoint.lua
    flights = {}, -- the flight points the character has, see Data/FlightPoints.lua
    refused = {}, -- quests that were not there when the player asked, see Logic/Refused.lua
    fights = {},  -- what fighting takes this character, see Logic/Fights.lua
    timing = {},  -- what steps take against what was reckoned, see Logic/Timing.lua
    headway = {}, -- how the steps in the quest log go against what was reckoned, see Logic/Headway.lua
    cleanup = {}, -- whether it was offered, and the quests dropped, see Logic/Cleanup.lua
    style = {},   -- the zone the character is working in, see Logic/Style.lua
}

local account, character

local function applyDefaults(target, defaults)
    for key, value in pairs(defaults) do
        -- A value of another kind, from a file edited by hand or a broken one, is as good as none.
        local kind = type(target[key])
        if kind ~= type(value) and not (type(value) == "number" and tonumber(target[key])) then
            if type(value) == "table" then
                target[key] = {}
                applyDefaults(target[key], value)
            else
                target[key] = value
            end
        end
    end
    return target
end

--- Brings SavedVariables from an older version up to date, before the defaults are filled in.
local function upgrade(savedAccount, savedCharacter)
    if next(savedAccount) ~= nil and savedAccount.welcomed == nil then
        savedAccount.welcomed = true -- has used the addon before there was a start window
    end
    if savedAccount.schema == 1 then
        -- Up to 1.7.1 the automatic waypoint was on for everybody, and with Shortest Path Forever that
        -- gave a second arrow. It stays on only where our own arrow is off.
        if savedAccount.showArrow ~= false then
            savedAccount.autoArrow = false
        end
        savedAccount.schema = 2
    end
    if savedCharacter.schema and not savedCharacter.waypoint then
        savedCharacter.waypoint = { tidy = true } -- see Waypoint.Tidy
    end
end

--- Called once from ADDON_LOADED, when the client has restored the SavedVariables.
function Settings.Initialize()
    local savedAccount = type(QuestKompasDB) == "table" and QuestKompasDB or {}
    local savedCharacter = type(QuestKompasCharDB) == "table" and QuestKompasCharDB or {}
    upgrade(savedAccount, savedCharacter)
    QuestKompasDB = applyDefaults(savedAccount, ACCOUNT_DEFAULTS)
    QuestKompasCharDB = applyDefaults(savedCharacter, CHARACTER_DEFAULTS)
    account, character = QuestKompasDB, QuestKompasCharDB
    for key, range in pairs(Settings.RANGES) do
        local value = tonumber(account[key]) or ACCOUNT_DEFAULTS[key]
        account[key] = math.min(range[2], math.max(range[1], value))
    end
    Settings.PruneSkipped()
end

function Settings.Get(key)
    return account and account[key]
end

local changeListeners = {}

--- Called with (key, value) after any Settings.Set, so the UI can follow changes made from
--- the options panel, the context menu or a slash command alike.
---@param callback fun(key: string, value: any)
function Settings.OnChange(callback)
    changeListeners[#changeListeners + 1] = callback
end

function Settings.NotifyChanged(key)
    local value = account and account[key]
    for _, callback in ipairs(changeListeners) do
        callback(key, value)
    end
end

function Settings.Set(key, value)
    if account then
        account[key] = value
        Settings.NotifyChanged(key)
    end
end

function Settings.Default(key)
    return ACCOUNT_DEFAULTS[key]
end

--- The table the Blizzard options panel binds to (it reads and writes it directly).
function Settings.AccountTable()
    return account
end

--- The per-character SavedVariables table for a module's own data (e.g. "hearth").
function Settings.CharacterTable(key)
    return character and character[key]
end

---@param questId number
---@return boolean
function Settings.IsHidden(questId)
    return character ~= nil and character.hidden[questId] == true
end

function Settings.Hide(questId)
    if character then
        character.hidden[questId] = true
    end
end

function Settings.Unhide(questId)
    if character then
        character.hidden[questId] = nil
    end
end

--- Skips one suggested action (not the whole quest) for a while.
---@param actionKey string
---@param seconds number
function Settings.Skip(actionKey, seconds)
    if character then
        character.skipped[actionKey] = time() + seconds
    end
end

---@param actionKey string
---@return boolean
function Settings.IsSkipped(actionKey)
    local expiry = character and character.skipped[actionKey]
    return expiry ~= nil and expiry > time()
end

function Settings.PruneSkipped()
    if not character then
        return
    end
    local now = time()
    for key, expiry in pairs(character.skipped) do
        if expiry <= now then
            character.skipped[key] = nil
        end
    end
end

function Settings.ResetHiddenAndSkipped()
    if character then
        wipe(character.hidden)
        wipe(character.skipped)
    end
end

---@return table<number, boolean>
function Settings.GetHiddenSet()
    return character and character.hidden or {}
end
