# Third-party sources

QuestKompas is free software under GPL-3.0-or-later (see [LICENSE](LICENSE)). This file lists what it builds on that the author did not make: what is used, where it ends up, and on what terms. QuestKompas is not affiliated with or endorsed by any of the projects below or by Blizzard Entertainment.

## Data inside the addon

| Source | What is used | Where | Terms |
|---|---|---|---|
| [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) by cjber, commit `e7d8411` | Boat, zeppelin, skyship and tram routes, docks, travel times and intervals. Changed on 2026-12-21: world yards and milliseconds converted to zone map coordinates and whole seconds, status and notes added. | `Data/Transports.lua` | GPL-3.0-or-later |
| [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) by cjber, commit `610b637` | The game's area ids of nine towns with a dock or a tower (`Data/TownAreas.lua` there), to name them in the language of the game | `Data/Transports.lua` (`Transports.AREAS`) | GPL-3.0-or-later |
| [CMaNGOS classic-db](https://github.com/cmangos/classic-db), through Shortest Path Forever | Intervals of the routes that already existed in Classic, and the tram | `Data/Transports.lua` | GPL-3.0 |
| [QuestieDB](https://github.com/Questie/QuestieDB) by the Questie team and contributors, commit `05524ae` | IDs of quests, NPCs, objects and items, and the spawn point of one NPC, for the 15 quests in the supplement; IDs of the NPCs who stand at the docks, and the area ids of Dalaran, Valanaar and the big cities. From commit `5a68449`: IDs and names of the quests that none of its records from players has | `Data/ForeverSupplement.lua`, `Data/Transports.lua`, `Data/Unseen.lua` | [Its licence note](https://github.com/Questie/QuestieDB/blob/HEAD/LICENSE.md): the Questie team accepts reuse under GPLv3, but cannot promise it for every past contributor |
| [Warcraft Wiki](https://warcraft.wiki.gg/) contributors | Facts about who starts and ends some of those quests. The page is named at each entry. No article text is copied. The same goes for how to get to the places in the tips, and for who may board the skyships, which guides at Icy Veins, Blizzard Watch and playnews.gg agree on. | `Data/ForeverSupplement.lua`, `Data/Tips.lua`, `Data/Transports.lua` | [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) |

World of Warcraft, its names and its quest texts belong to Blizzard Entertainment. The supplement quotes a few words of quest text as the reason for an entry.

## Read in the game, not included

| Addon | What it is used for |
|---|---|
| [QuestieDB](https://www.curseforge.com/wow/addons/questiedb) (required) | Quests, NPCs, items and coordinates, through its public API |
| [Questie](https://www.curseforge.com/wow/addons/questie) (optional) | A second opinion on whether a quest can be taken |
| [Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever) (optional) | Walking routes for the arrow and the maps, through its public API. To lead a route round climbs that are too steep, `Logic/Land.lua` also reads the heights in its walking map (`ShortestPathForeverPathData`) from memory. That is not part of the API, so only the format known here is read. |

## Used as reference

- Where to jump from to reach Foggy MacKreel (`Data/Tips.lua`) was checked against three more pages: [Wowpedia](https://wowpedia.fandom.com/wiki/Foggy_MacKreel), [Ding80](https://www.ding80.com/alliance_leveling_guide/30_travel_to_southshore.htm) and [Urgametips](https://urgametips.com/wow-forever/quest-guides/mackreels-moonshine-thandol-span-southshore-timer/). The tip is in our own words.
- The rules in `Logic/Eligibility.lua` for when a quest can be taken follow the same game rules as `QuestieDB.IsDoable` in [Questie](https://github.com/Questie/Questie). The code is written independently.
- API calls are checked against the exported Forever UI in [Gethe/wow-ui-source](https://github.com/Gethe/wow-ui-source), branch `forever`. None of it is included.

There are no embedded libraries, fonts or sounds. The images in `Media/` are QuestKompas' own, drawn by `scripts/make_art.py`.
