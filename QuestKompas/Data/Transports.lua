-- Boats, zeppelins, skyships and the tram in WoW Forever. Pure data plus two small readers;
-- route planning that uses it lives in Logic/.
--
-- How this file was made (2026-12-21), see docs/TRANSPORTS.md for the full method:
--   1. Routes, docks and timings are computed from Shortest Path Forever by cjber
--      (github.com/cjber/shortest-path-forever, commit e7d8411, GPL-3.0-or-later): its
--      Data/Routes.lua, Data/Transports.lua and Data/Portals.lua. Its world yards and
--      milliseconds were converted to zone map coordinates and whole seconds. It builds on the
--      Forever client's own path tables (1.60.1.71427), and on CMaNGOS classic-db (GPL-3.0) for
--      the periods of the old routes and for the tram.
--   2. Every dock was checked against QuestieDB's Forever spawns (commit 05524ae): where a
--      shipmaster, zeppelin master or wharfmaster stands within 1 map unit, the dock is confirmed
--      and that NPC is listed under npc.
--
-- Fields per route:
--   id         stable key
--   kind       boat | zeppelin | skyship | tram
--   faction    Alliance | Horde | Both (who can board, as the sources state it)
--   loop       true when the ship only sails stops[1] -> stops[2] -> ... -> stops[1];
--              false/nil means it shuttles both ways between two stops
--   stops      { name, zone, areaId, uiMapId, x, y, npc?, status, src }, coordinates 0-100 on
--              the uiMapId map. status/src are per stop.
--   legs       seconds aboard, legs[i] = stops[i] -> stops[i + 1] (the last leg returns to
--              stops[1]; for a shuttle legs[2] is the way back)
--   interval   seconds between two departures from the same dock (one full cycle). The average
--              wait at the dock is about half of it.
--   status     confirmed | probable | unsure for faction, legs and interval
--              confirmed: stated by a source and backed by QuestieDB
--              probable:  stated by a source for Forever (e.g. computed from the client path)
--              unsure:    Classic value or conflicting sources; a rough estimate, kept for review
--   src        sources per field
--   note       why, when it is not obvious

local _, ns = ...

local Transports = ns.NewModule("Transports")

Transports.questieDBCommit = "05524aea41ad5189ea65738efa94297ecd2dbf87"
Transports.clientBuild = "1.60.1.71427"
Transports.checkedOn = "2026-12-21"

local SPF = "Shortest Path Forever e7d8411"
local QDB = "QuestieDB Forever NPC spawns (commit 05524ae)"
local CLASSIC = "Classic period (CMaNGOS classic-db), not confirmed for Forever (" .. SPF .. ")"
local COMPUTED = "Computed from the Forever client path, not measured in game (" .. SPF .. ")"

local function stop(name, zone, areaId, uiMapId, x, y, status, src, npc)
    return { name = name, zone = zone, areaId = areaId, uiMapId = uiMapId, x = x, y = y,
        status = status, src = src, npc = npc }
end

Transports.routes = {
    -- Kalimdor <-> Eastern Kingdoms ----------------------------------------------------------
    {
        id = "ratchet-bootybay",
        kind = "boat",
        faction = "Both",
        stops = {
            stop("Ratchet", "The Barrens", 17, 1413, 63.8, 38.7, "confirmed", { SPF, QDB }, 9558),
            stop("Booty Bay", "Stranglethorn Vale", 33, 1434, 25.7, 73.1, "confirmed", { SPF, QDB }, 9559),
        },
        legs = { 107, 124 },
        interval = 351,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
        note = "Docks match shipmasters Grimble (9558) and Grizzlowe (9559).",
    },
    {
        id = "menethil-theramore",
        kind = "boat",
        faction = "Alliance",
        stops = {
            stop("Menethil Harbor", "Wetlands", 11, 1437, 4.7, 63.8, "probable", { SPF }),
            stop("Theramore Isle", "Dustwallow Marsh", 15, 1445, 71.7, 56.7, "probable", { SPF }),
        },
        legs = { 104, 106 },
        interval = 329,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
    },
    {
        id = "menethil-southshore-auberdine",
        kind = "boat",
        faction = "Alliance",
        loop = true,
        stops = {
            stop("Menethil Harbor", "Wetlands", 11, 1437, 4.5, 56.7, "probable", { SPF }),
            stop("Southshore", "Hillsbrad Foothills", 267, 1424, 50.7, 70.4, "probable", { SPF, QDB }),
            stop("Auberdine", "Darkshore", 148, 1439, 32.3, 44.1, "probable", { SPF }),
        },
        legs = { 142, 85, 79 },
        interval = 486,
        status = { faction = "confirmed", legs = "probable", interval = "probable" },
        src = { faction = { SPF }, legs = { COMPUTED }, interval = { COMPUTED } },
        note = "New in Forever. One-way loop: Menethil -> Southshore -> Auberdine -> Menethil. "
            .. "Dockmaster Raul Sweete (276316) stands 1.9 units from the Southshore dock, so that "
            .. "stop stays probable.",
    },
    {
        id = "auberdine-stormwind",
        kind = "boat",
        faction = "Alliance",
        stops = {
            stop("Auberdine", "Darkshore", 148, 1439, 30.5, 40.9, "probable", { SPF }),
            stop("Stormwind Harbor", "Stormwind City", 1519, 1453, 21.8, 56.9, "probable", { SPF }),
        },
        legs = { 67, 60 },
        interval = 247,
        status = { faction = "confirmed", legs = "probable", interval = "probable" },
        src = { faction = { SPF }, legs = { COMPUTED }, interval = { COMPUTED } },
    },
    {
        id = "tanaris-riverglades",
        kind = "boat",
        faction = "Both",
        stops = {
            stop("Steamwheedle Port", "Tanaris", 440, 1446, 68.6, 23.0, "probable", { SPF, QDB }),
            stop("Powderfuse Port", "Riverglades", 16591, 2548, 80.6, 54.6, "probable", { SPF }),
        },
        legs = { 76, 75 },
        interval = 271,
        status = { faction = "confirmed", legs = "probable", interval = "probable" },
        src = { faction = { SPF }, legs = { COMPUTED }, interval = { COMPUTED } },
        note = "New in Forever. Wharfmaster Steamfizzle (260405) stands about 1 unit from the "
            .. "Tanaris dock.",
    },
    {
        id = "orgrimmar-undercity",
        kind = "zeppelin",
        faction = "Horde",
        stops = {
            stop("Orgrimmar tower", "Durotar", 14, 1411, 51.0, 13.9, "confirmed", { SPF, QDB }, 9564),
            stop("Undercity tower", "Tirisfal Glades", 85, 1420, 60.6, 58.9, "confirmed", { SPF, QDB }, 9566),
        },
        legs = { 131, 105 },
        interval = 356,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
        note = "Docks match zeppelin masters Frezza (9564) and Zapetta (9566).",
    },
    {
        id = "orgrimmar-gromgol",
        kind = "zeppelin",
        faction = "Horde",
        stops = {
            stop("Orgrimmar tower", "Durotar", 14, 1411, 50.5, 12.7, "confirmed", { SPF, QDB }, 12136),
            stop("Grom'gol tower", "Stranglethorn Vale", 33, 1434, 31.2, 30.4, "probable", { SPF, QDB }),
        },
        legs = { 78, 105 },
        interval = 303,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
        note = "Orgrimmar side matches Snurk Bucksquick (12136). Squibby Overspeck (12137) stands "
            .. "just over 1 unit from the Grom'gol dock, so that stop stays probable.",
    },
    {
        id = "undercity-gromgol",
        kind = "zeppelin",
        faction = "Horde",
        stops = {
            stop("Undercity tower", "Tirisfal Glades", 85, 1420, 61.9, 58.9, "confirmed", { SPF, QDB }, 3150),
            stop("Grom'gol tower", "Stranglethorn Vale", 33, 1434, 31.5, 29.1, "confirmed", { SPF, QDB }, 3149),
        },
        legs = { 96, 117 },
        interval = 333,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
        note = "Docks match Hin Denburg (3150) and Nez'raz (3149).",
    },

    -- Kalimdor, local ---------------------------------------------------------------------
    {
        id = "ruttheran-auberdine",
        kind = "boat",
        faction = "Alliance",
        stops = {
            stop("Rut'theran Village", "Teldrassil", 141, 1438, 54.8, 97.2, "probable", { SPF }),
            stop("Auberdine", "Darkshore", 148, 1439, 33.3, 39.8, "probable", { SPF }),
        },
        legs = { 104, 92 },
        interval = 316,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
    },
    {
        id = "feathermoon-ferry",
        kind = "boat",
        faction = "Alliance",
        stops = {
            stop("Feathermoon Stronghold", "Feralas", 357, 1444, 31.0, 39.5, "probable", { SPF }),
            stop("Feralas coast", "Feralas", 357, 1444, 43.1, 42.8, "probable", { SPF }),
        },
        legs = { 60, 137 },
        interval = 317,
        status = { faction = "confirmed", legs = "unsure", interval = "unsure" },
        src = { faction = { SPF }, legs = { CLASSIC }, interval = { CLASSIC } },
    },

    -- Zephras Isle skyships (new in Forever) ---------------------------------------------------
    {
        id = "dalaran-valanaar",
        kind = "skyship",
        faction = "Alliance",
        stops = {
            stop("Dalaran, north side", "Alterac Mountains", 36, 1416, 12.8, 51.2, "probable", { SPF }),
            stop("Valanaar, east dock", "Zephras Isle", 16593, 2521, 65.8, 83.8, "probable", { SPF }),
        },
        legs = { 108, 131 },
        interval = 359,
        status = { faction = "unsure", legs = "probable", interval = "probable" },
        src = {
            faction = { SPF },
            legs = { COMPUTED },
            interval = { COMPUTED },
        },
        note = "Listed as the Alliance ship. Whether the other faction, or anyone but Skyborne, "
            .. "can board is not settled. Check in game.",
    },
    {
        id = "mulgore-valanaar",
        kind = "skyship",
        faction = "Horde",
        stops = {
            stop("South of Skywatcher Plateau", "Mulgore", 215, 1412, 34.3, 26.1, "probable", { SPF }),
            stop("Valanaar, west dock", "Zephras Isle", 16593, 2521, 57.7, 81.0, "probable", { SPF }),
        },
        legs = { 84, 149 },
        interval = 352,
        status = { faction = "unsure", legs = "probable", interval = "probable" },
        src = {
            faction = { SPF },
            legs = { COMPUTED },
            interval = { COMPUTED },
        },
        note = "Dock is in Mulgore below Thunder Bluff, not in Thunder Bluff itself. Who can "
            .. "board: as for dalaran-valanaar.",
    },

    -- Deeprun Tram --------------------------------------------------------------------------
    {
        id = "deeprun-tram",
        kind = "tram",
        faction = "Alliance",
        stops = {
            stop("Ironforge tram entrance", "Dun Morogh", 1, 1426, 63.6, 29.3, "probable", { SPF }),
            stop("Stormwind tram entrance", "Stormwind City", 1519, 1453, 69.6, 30.3, "probable", { SPF }),
        },
        legs = { 59, 59 },
        interval = 72,
        status = { faction = "probable", legs = "probable", interval = "probable" },
        src = {
            faction = { SPF },
            legs = { COMPUTED },
            interval = { SPF .. ": two trains, each on a 143 s loop, half a loop apart" },
        },
        note = "Stops are the entrances; the tram's own area (2257) has no UI map.",
    },
}

--- Kept for review, not used.
Transports.unverified = {
    {
        id = "menethil-auberdine-direct",
        kind = "boat",
        note = "The Forever client still holds the old direct Menethil-Auberdine path (interval "
            .. "4 min 56 s, Classic timing). Check in game whether it or the new loop runs.",
        src = { SPF },
    },
    {
        id = "dalaran-stormwind-portal",
        kind = "portal",
        note = "One-way portal from Dalaran to Stormwind, for Skyborne Alliance only. Dalaran's "
            .. "inside is on a map of its own (571), so it needs more than a dock.",
        src = { SPF },
    },
}

local TRUSTED = { confirmed = true, probable = true }

--- True when a field of a route (or a stop table) may be used as fact.
function Transports.IsTrusted(entry, field)
    local status = entry.status
    if type(status) == "table" then
        status = status[field]
    end
    return TRUSTED[status] == true
end

--- Routes a character of this faction can use ("Alliance" or "Horde"). Routes whose faction
--- is unsure are included, since the source still names a faction; IsTrusted tells them apart.
function Transports.ForFaction(faction)
    local result = {}
    for _, route in ipairs(Transports.routes) do
        if route.faction == "Both" or route.faction == faction then
            result[#result + 1] = route
        end
    end
    return result
end
