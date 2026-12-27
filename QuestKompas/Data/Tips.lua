-- Quests whose place is hard to get to: one line on how to get there, shown at the step.
--
-- Only facts from sources we may use, or from the players themselves, and in our own words. No
-- guesses: a wrong tip is worse than none. `src` names the page (warcraft.wiki.gg, CC BY-SA 4.0)
-- where nothing else is said. Checked 2026-12-23.
--
-- Tips.QUESTS[questId] = { pickup?, objective?, turnin?, src }; the names of texts in Locales/.
--
-- Tips.NPCS and Tips.OBJECTS hold the height of a place in world yards where the walking map has
-- one floor above the other and the walk would end on the wrong one.

local _, ns = ...
local Tips = ns.NewModule("Tips")

local L = ns.L

Tips.QUESTS = {
    -- Four sources agree on where to jump from: the wiki page, wowpedia.fandom.com, ding80.com and
    -- urgametips.com (for WoW Forever). The walk to that spot comes from Logic/Ledges.lua.
    [647] = { pickup = "TIP_FOGGY", src = "Foggy MacKreel" },

    [290] = { objective = "TIP_HALYNDOR", turnin = "TIP_STRONGBOX", src = "Lifting the Curse" },
    [624] = { turnin = "TIP_SOGGY_SCROLL", src = "Cortello's Riddle quest chain" },
    [625] = { turnin = "TIP_MUSTY_SCROLL", src = "Cortello's Riddle quest chain" },
    [626] = { turnin = "TIP_CORTELLO", src = "Cortello's Riddle (3)" },
    [666] = { objective = "TIP_ELVEN_GEMS", src = "Goggles of Gem Hunting" },
    [1149] = { objective = "TIP_FAITH", turnin = "TIP_FAITH", src = "Test of Faith (quest)" },
    [3741] = { objective = "TIP_HILARY", src = "Hilary's Necklace" },
    [4770] = { pickup = "TIP_PAOKA", src = "Thousand Needles questing guide" },
    [5064] = { objective = "TIP_SECRET_NOTES", src = "Grimtotem Spying" },
    [5160] = { turnin = "TIP_HALEH", src = "The Matron Protectorate" },
    [6501] = { turnin = "TIP_HALEH", src = "The Dragon's Eye (quest)" },
}

-- Things quests ask for that merchants have only a few of at a time, so they are often sold out. What the player
-- sees for themselves comes on top (ns.People).
Tips.SCARCE = {
    [4371] = true, -- Bronze Tube; src = "Look To The Stars (Classic)"
    [4389] = true, -- Gyrochronatom; src = "Gyrochronatom"
}

Tips.NPCS = {}
Tips.OBJECTS = {
    [2553] = 18, -- A Soggy Scroll: under the bridge, which is at 25
    [2556] = 0,  -- Cortello's Treasure: in the sea below the falls, the cliff is at 99
}

--- The tip for a step.
---@param action table
---@return string? text
function Tips.For(action)
    local tips = Tips.QUESTS[action.questId]
    return tips and tips[action.kind] and L[tips[action.kind]] or nil
end
