-- Quest data for WoW Forever that QuestieDB is missing. Pure data: Data\Database.lua decides
-- what to publish (only trusted fields, only where QuestieDB is still empty).
--
-- How this file was made (2026-12-21), see docs/FOREVER_SUPPLEMENT.md for the full method:
--   1. QuestieDB's Forever data (github.com/Questie/QuestieDB, commit 05524ae, 19 Dec 2026)
--      was merged offline: raw data, its Wowhead-derived delta-base, player traces and
--      authored fixes. Every Forever-new quest was checked for missing quest givers, missing
--      giver spawns and objectives without locations.
--   2. The gaps were looked up on Warcraft Wiki (warcraft.wiki.gg, CC BY-SA 4.0), whose quest
--      pages are named under src. Wowhead was not used: its robots.txt excludes AI agents.
--   3. Names from those pages were matched to IDs and spawns that QuestieDB already has.
--      No coordinate in this file is typed in from a web page; all come from QuestieDB.
--
-- Fields per entry:
--   name     quest name, for readers and for quests QuestieDB does not know at all
--   status   confirmed | probable | unsure, for the whole entry or per field
--            confirmed: a page states it and the ID is an exact, unique name match in QuestieDB
--                       (or QuestieDB itself states it elsewhere, e.g. an item's startQuest)
--            probable:  follows from quest text or chain data, not stated outright
--            unsure:    kept for review, never published
--   src      sources per field
--   note     why, when it is not obvious
-- Givers use { npc = {}, object = {}, item = {} }; objectives use { npc = {{id, text}},
-- object = {{id, text}}, item = {{id, text}}, killCredit = {{{ids}, rootId, text}} }.

local _, ns = ...

local Supplement = ns.NewModule("ForeverSupplement")

Supplement.questieDBCommit = "05524aea41ad5189ea65738efa94297ecd2dbf87"
Supplement.checkedOn = "2026-12-21"

local WIKI = "warcraft.wiki.gg/wiki/"
local QDB = "QuestieDB Forever data (same IDs and spawns)"

Supplement.quests = {
    -- Mount Hyjal ------------------------------------------------------------------------
    [92169] = {
        name = "Paying Back the Pact",
        objectives = {
            killCredit = { { { 249551, 264570, 264508, 275173, 275174 }, 249551, "Blackthorne Pact Member" } },
        },
        status = "probable",
        src = { objectives = { WIKI .. "Paying_Back_the_Pact", QDB } },
        note = "The wiki objective is 'Slay Blackthorne Pact Members (10)' on the Summit of Eternity. "
            .. "These five are every Blackthorne NPC QuestieDB places there (Mount Hyjal ~68-70, 22-33). "
            .. "Which of them give credit is not stated.",
    },
    [95108] = {
        name = "Mystic Mix",
        objectives = { npc = { { 259876, "Deadwood Death Mystic" } } },
        status = "confirmed",
        src = { objectives = { "quest text in QuestieDB", QDB } },
        note = "Only the creature half. The Deadwood Cauldrons are not in QuestieDB for Mount Hyjal.",
    },

    -- Riverglades ------------------------------------------------------------------------
    [95181] = {
        name = "Twilight Scouting Report",
        startedBy = { item = { 268516 } },
        finishedBy = { npc = { 256418 } },
        status = "probable",
        src = {
            startedBy = { QDB .. ": sourceItemId 268516 is the item 'Twilight Scouting Report'" },
            finishedBy = { "quest text: 'Deliver Azka's message to Krom'rosh at Rog'mar'", QDB },
        },
    },
    [96027] = {
        name = "Might Over Magic",
        startedBy = { npc = { 263455 } },
        finishedBy = { npc = { 263455 } },
        status = "probable",
        src = {
            startedBy = { "quest text: 'Kill 10 Plains Prowlers for Bal'mog in Bolder'ok'", QDB },
            finishedBy = { "quest text", QDB },
        },
        note = "Bal'mog (263455) is the only NPC with that name and stands in the Riverglades.",
    },
    [96028] = {
        name = "Magic Over Might",
        startedBy = { npc = { 263455 } },
        finishedBy = { npc = { 263455 } },
        status = "probable",
        src = {
            startedBy = { "quest text: 'Use 10 magic for Bal'mog in Bolder'ok'", QDB },
            finishedBy = { "quest text", QDB },
        },
    },
    [94969] = {
        name = "Krol'dok No More!",
        startedBy = { npc = { 259253 } },
        status = "unsure",
        src = { startedBy = { "quest text: 'Escort Marcus Tilwell to safety'", QDB } },
        note = "Escort quests usually start at the escorted NPC, but no source says so. "
            .. "QuestieDB has no spawns for Marcus Tilwell either.",
    },

    -- Eastern Plaguelands (Forever chain Rapid Escape -> Argent Arbiter -> Bleeding Edge) ---
    [8152] = {
        name = "Rapid Escape",
        finishedBy = { npc = { 16284 } },
        status = "probable",
        src = { finishedBy = { WIKI .. "Rapid_Escape", WIKI .. "Argent_Arbiter", QDB } },
        note = "The wiki gives the same Argent Medic and coordinates as the end of Rapid Escape and the "
            .. "start of Argent Arbiter. QuestieDB's starter for Argent Arbiter is 16284.",
    },

    -- Dungeons, class and other new quests -----------------------------------------------
    [95250] = {
        name = "Abominable Creatures",
        startedBy = { npc = { 265701 } },
        finishedBy = { npc = { 265701 } },
        status = "confirmed",
        src = {
            startedBy = { WIKI .. "Abominable_Creatures", QDB },
            finishedBy = { WIKI .. "Abominable_Creatures", "quest text: 'bring it back to Captain Truman'", QDB },
        },
        note = "Captain Truman is inside the Ruins of Lordaeron; QuestieDB has no spawns for him.",
    },
    [96265] = {
        name = "Secret of the Barrow Deeps",
        startedBy = { item = { 277154 } },
        status = "confirmed",
        src = { startedBy = { QDB .. ": item 277154 has startQuest 96265" } },
    },
    [79098] = {
        name = "Clear the Forest!",
        startedBy = { item = { 211813 } },
        status = "confirmed",
        src = { startedBy = { WIKI .. "Clear_the_Forest!", QDB .. ": sourceItemId 211813" } },
    },
    [84124] = {
        name = "Legacy of Valor",
        startedBy = { object = { 410158 } },
        status = "confirmed",
        src = { startedBy = { WIKI .. "Legacy_of_Valor", QDB .. ": object 410158 already ends the quest" } },
    },
    [84555] = {
        name = "Nostro's Compendium",
        startedBy = { item = { 18401 } },
        status = "unsure",
        src = { startedBy = { WIKI .. "Nostro's_Compendium", QDB } },
        note = "The wiki page is for quest 7507. Item 18401 starts 7507 in QuestieDB; that it also "
            .. "starts Forever's 84555 is not confirmed.",
    },
    [97182] = {
        name = "An Offering of Vengeance",
        finishedBy = { npc = { 14566 } },
        status = "confirmed",
        src = { finishedBy = { WIKI .. "An_Offering_of_Vengeance", QDB } },
    },
    [97185] = {
        name = "Justice and Retribution",
        finishedBy = { npc = { 246378 } },
        status = "confirmed",
        src = { finishedBy = { WIKI .. "Justice_and_Retribution", QDB } },
    },
    [99234] = {
        name = "Brawl at the Maul",
        startedBy = { item = { 277558 } },
        finishedBy = { npc = { 14395 } },
        status = { startedBy = "probable", finishedBy = "confirmed" },
        src = {
            startedBy = { WIKI .. "Brawl_at_the_Maul", QDB },
            finishedBy = { WIKI .. "Brawl_at_the_Maul", QDB },
        },
        note = "The wiki page covers 97270, 99233 and 99234 with three starting items. QuestieDB gives "
            .. "97270 Razza's Heart and 99233 Skarr's Broken Gauntlet, which leaves Mushgog's Crown of Thorns.",
    },
}

--- NPCs QuestieDB knows without spawns. Coordinates are QuestieDB's own (see note).
Supplement.npcs = {
    [2614] = {
        name = "Argent Medic",
        zone = 139, -- Eastern Plaguelands
        coords = { { 40.52, 35.35 } },
        status = "probable",
        src = { spawns = { WIKI .. "Argent_Arbiter", WIKI .. "Bleeding_Edge", QDB } },
        note = "QuestieDB uses 2614 as the Argent Arbiter finisher and Bleeding Edge starter but has no "
            .. "spawn. The wiki places that medic at 40.6, 35.4; QuestieDB's other Argent Medic (16284) "
            .. "has a spawn at 40.52, 35.35, which is used here.",
    },
}

Supplement.objects = {}

Supplement.items = {}

if ns.Database and ns.Database.ApplySupplement and ns.LibQuestieDB then
    ns.Database.ApplySupplement(Supplement)
end
