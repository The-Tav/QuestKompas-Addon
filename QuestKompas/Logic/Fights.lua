-- What fighting takes this character: seconds per creature, how much harder those of a higher level are, how often
-- it ends in death, and what that costs.
--
-- The route begins with assumptions about all four (Xp.FightFactor, Xp.DeathChance and the numbers below). None of
-- them fits everybody: a hunter with a good pet and a priest who heals have little in common. So every kill is
-- measured, and the numbers move from what was assumed to what is seen. An assumption counts for as much as a few
-- kills or deaths of the player's own, so one bad evening does not turn the route around.
--
-- Each character has its own numbers, for a new one does not fight like one who is forty levels further. Alone and
-- in a party are kept apart. What was seen long ago fades: the player gets new spells, new weapons and new enemies.
--
-- Dungeons and elites are left out: neither says anything about a wolf by the road.

local _, ns = ...
local Fights = ns.NewModule("Fights")

local Util = ns.Util

Fights.USUAL_SECONDS = 20    -- a fight at the player's own level and the rest after it, before anything is measured
Fights.TRUST = 10            -- that counts for as much as so many kills
Fights.MEMORY = 80           -- kills; after so many more, one counts for about a third
Fights.BREAK_SECONDS = 120   -- longer than this between two kills is a break
Fights.AWAY_YARDS = 100      -- further than this between two kills is travel
Fights.LONGEST_STEP = 15     -- seconds from one creature to the next; beyond that it is waiting that is measured
Fights.LIMITS = { 3, 90 }    -- seconds per fight

--- How much harder a higher level is than assumed. A kill says little about that, so the assumption weighs a lot:
--- as much as twenty kills three levels above the player.
Fights.STEEP_TRUST = 3.4
Fights.STEEP_MEMORY = 200    -- kills of a higher level
Fights.STEEP_LIMITS = { 0.3, 3 }

Fights.DEATH_SECONDS = 240   -- what dying costs, before it is measured
Fights.RECOVER_SECONDS = 40  -- from alive again to ready for the next fight
Fights.DEATH_LIMITS = { 60, 600 }
Fights.DEATH_TRUST = 2       -- the assumption counts for as much as so many deaths
Fights.DEATH_MEMORY = 800    -- kills
Fights.DANGER_LIMITS = { 0.25, 5 }

Fights.SHARE_SECONDS = 1200  -- of play before Fights.Share says anything
Fights.SHARE_MEMORY = 14400
Fights.MIN_KILLS = 20        -- before the numbers are the player's own

-- QuestKompasCharDB.fights = { solo = record, party = record?, downs and down (deaths that were timed, and the
-- seconds), played and fought (seconds) }.
-- A record has seconds / weight (a fight at the player's own level), steepSum / steepWeight (what higher levels add)
-- and deaths / expected; all of these fade. And as plain counts kills, timed (those of them that told how long a fight
-- takes) and died.
local saved
local position  -- where the player is
local around = 0 -- seconds from one creature to the next where the player is now, as the route reckons
local last      -- { at, position }: the last kill
local downAt    -- when the player died, until they live again

local function clamp(value, range)
    return math.min(range[2], math.max(range[1], value))
end

local function newRecord(seconds)
    return { weight = Fights.TRUST, seconds = Fights.TRUST * seconds, steepWeight = 0, steepSum = 0, expected = 0,
        deaths = 0, timed = 0, kills = 0, died = 0 }
end

local function inParty()
    return IsInGroup ~= nil and IsInGroup() == true
end

--- The numbers that go for now. Until there has been a kill in a party, those from playing alone do.
local function record()
    return saved and (inParty() and saved.party or saved.solo)
end

--- ... and those to add to.
local function recordToFill()
    if inParty() then
        saved.party = saved.party or newRecord(saved.solo.seconds / saved.solo.weight)
        return saved.party
    end
    return saved.solo
end

--- Seconds of a fight at the player's own level and the rest after it, deaths left out.
local function base(own)
    return own and clamp(own.seconds / own.weight, Fights.LIMITS) or Fights.USUAL_SECONDS
end

--- What a higher level adds, against what is assumed: 1 is just that.
local function steepness(own)
    return own and clamp((Fights.STEEP_TRUST + own.steepSum) / (Fights.STEEP_TRUST + own.steepWeight),
        Fights.STEEP_LIMITS) or 1
end

--- How many times more the player dies than assumed.
local function danger(own)
    return own and clamp((Fights.DEATH_TRUST + own.deaths) / (Fights.DEATH_TRUST + own.expected),
        Fights.DANGER_LIMITS) or 1
end

--- What dying costs in seconds.
function Fights.DeathSeconds()
    local downs, down = saved and saved.downs or 0, saved and saved.down or 0
    return (Fights.DEATH_TRUST * Fights.DEATH_SECONDS + down) / (Fights.DEATH_TRUST + downs)
end

local function levelFactor(own, creatureLevel, playerLevel)
    local factor = ns.Xp.FightFactor(creatureLevel, playerLevel)
    return factor > 1 and 1 + (factor - 1) * steepness(own) or factor
end

--- What killing a creature takes this player: the fight, the rest after it, and its share of the deaths. The way to
--- the next one is not in it.
---@param creatureLevel number 0 when unknown
---@param playerLevel number
---@return number seconds
function Fights.Seconds(creatureLevel, playerLevel)
    local own = record()
    return base(own) * levelFactor(own, creatureLevel, playerLevel)
        + ns.Xp.DeathChance(creatureLevel, playerLevel) * danger(own) * Fights.DeathSeconds()
end

--- What farming is judged by: from one kill to the next in an ordinary crowd at the player's own level.
local function apply()
    ns.Farming.SECONDS_PER_KILL = Fights.Seconds(0, 1) + ns.Effort.USUAL_STEP
end

---@param savedTable table QuestKompasCharDB.fights
function Fights.Initialize(savedTable)
    saved = savedTable
    saved.solo = saved.solo or newRecord(Fights.USUAL_SECONDS)
    saved.played, saved.fought = saved.played or 0, saved.fought or 0
    saved.downs, saved.down = saved.downs or 0, saved.down or 0
    position, last, downAt, around = nil, nil, nil, 0
    apply()
end

--- The creature the player has killed, as far as the target tells.
---@return number? level nil when nobody knows
---@return boolean elite
local function foe()
    if not UnitExists("target") or UnitIsPlayer("target") or not UnitCanAttack("player", "target") then
        return nil, false
    end
    local level, kind = UnitLevel("target"), UnitClassification("target")
    if Util.IsSecret(level) or Util.IsSecret(kind) then
        return nil, false
    end
    return level > 0 and level or nil, kind ~= "normal" and kind ~= "rare" and kind ~= "minus" and kind ~= "trivial"
end

--- Where the player is, and at which step of the route. Once per planner tick.
---@param player table? { continent, wx, wy }
---@param entry table? ranked entry from ns.Planner, nil when the player is not where it is done
function Fights.At(player, entry)
    position, around = player, ns.Effort.USUAL_STEP
    for _, part in ipairs(entry and (entry.action.parts or { entry.action }) or {}) do
        if part.between and part.between[entry.point] then
            around = part.between[entry.point]
        end
    end
end

--- Something died that gave XP.
---@param now number seconds (GetTime)
---@param playerLevel number
function Fights.Killed(now, playerLevel)
    if not saved or IsInInstance() then
        last = nil
        return
    end
    local before, level, elite = last, foe()
    last = not elite and { at = now, position = position } or nil -- the rest after an elite is an elite's too
    if elite then
        return
    end
    local own = recordToFill()
    own.expected = own.expected * (1 - 1 / Fights.DEATH_MEMORY)
        + ns.Xp.DeathChance(level or playerLevel, playerLevel)
    own.deaths, own.kills = own.deaths * (1 - 1 / Fights.DEATH_MEMORY), own.kills + 1
    if not before or not position or not before.position or now - before.at > Fights.BREAK_SECONDS
        or position.continent ~= before.position.continent or around > Fights.LONGEST_STEP
        or Util.Distance(position.wx, position.wy, before.position.wx, before.position.wy) > Fights.AWAY_YARDS then
        return
    end
    -- Two at once count as well: the second one took no time at all, and the way to it was not walked.
    local seconds = now - before.at - around
    if level and level > playerLevel then
        local more = ns.Xp.FightFactor(level, playerLevel) - 1
        local fade = 1 - 1 / Fights.STEEP_MEMORY
        own.steepSum = own.steepSum * fade + more * (seconds / base(own) - 1)
        own.steepWeight = own.steepWeight * fade + more * more
    end
    local fade = 1 - 1 / Fights.MEMORY
    own.seconds = own.seconds * fade + seconds / levelFactor(own, level or 0, playerLevel)
    own.weight, own.timed = own.weight * fade + 1, own.timed + 1
    saved.fought = saved.fought + math.max(0, seconds)
    apply()
end

--- The player died.
function Fights.Died(now)
    if not saved or IsInInstance() then
        return
    end
    local _, elite = foe()
    last, downAt = nil, now
    if not elite then
        local own = recordToFill()
        own.deaths, own.died = own.deaths + 1, own.died + 1
        apply()
    end
end

--- Once a second while playing.
---@param now number seconds
---@param away boolean the player is marked as away
function Fights.Tick(now, seconds, away)
    if not saved then
        return
    end
    if downAt and not UnitIsDeadOrGhost("player") then
        local fade = Fights.DEATH_TRUST * 5 / (Fights.DEATH_TRUST * 5 + 1) -- about the last ten
        saved.downs = saved.downs * fade + 1
        saved.down = saved.down * fade + clamp(now - downAt + Fights.RECOVER_SECONDS, Fights.DEATH_LIMITS)
        downAt = nil
    end
    if not away then
        saved.played = saved.played + seconds
        if saved.played > Fights.SHARE_MEMORY then
            saved.played, saved.fought = saved.played / 2, saved.fought / 2
        end
    end
    apply() -- alone or not may have changed
end

--- How much of the time at the keyboard goes to fighting and resting.
---@return number? share nil until enough is measured
function Fights.Share()
    if not saved or saved.played < Fights.SHARE_SECONDS then
        return nil
    end
    return math.min(1, saved.fought / saved.played)
end

--- The player hits harder from now on, or less hard: what has been measured counts for that much of the time.
---@param share number 0.8 when a fight takes a fifth less than before
function Fights.Stronger(share)
    for _, own in pairs({ saved and saved.solo, saved and saved.party }) do
        own.seconds = own.seconds * share
    end
    apply()
end

--- Whether enough has been seen to go by.
---@return boolean
function Fights.IsMeasured()
    local own = record()
    return own ~= nil and own.timed >= Fights.MIN_KILLS
end

--- What was measured, for the player to see next to what the route began with.
---@return table { party, kills, died, timed (kills that told how long a fight takes), seconds (per fight),
---                deathChance, usualChance (at the player's own level), deathSeconds, steepness }
function Fights.Report()
    local own, usual = record() or newRecord(Fights.USUAL_SECONDS), ns.Xp.DeathChance(0, 1)
    return { party = inParty(), kills = own.kills, died = own.died, timed = own.timed, seconds = base(own),
        deathChance = usual * danger(own), usualChance = usual, deathSeconds = Fights.DeathSeconds(),
        steepness = steepness(own) }
end

apply()
