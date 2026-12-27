# QuestKompas

An addon for **World of Warcraft: Forever** that keeps answering one question: *where do I go now?*

QuestKompas looks at your level, race and class, the quests you have turned in and your quest log. From that it plans a leveling **route** of up to 28 stops, chosen for the most XP per minute, and shows the way with an arrow.

- **Turn in**: a quest in your log is done, and the quest giver is near.
- **Do**: an objective of an active quest (kill, collect, explore), at the place where most of it is.
- **Pick up**: a new quest you can take, also quests you can take one level from now, once the route has earned the XP.
- **Learn flight path**: a flight master you have not learned that is close to you or the route, or in a zone where the route has work for you. The game does not tell addons which flight paths you have. So the route assumes you have those where you have explored the area or done quests, and corrects itself the first time you talk to a flight master.

Class quests come first, a dungeon is suggested when your quests make it pay, and a friend with the addon can follow the same route as you.

The route follows quest chains three steps down, uses the flight paths you know, boats, zeppelins, skyships and the Deeprun Tram, and your Hearthstone once it knows where it is bound. While you play it learns your running speed, how long your fights take, how often you die and how long you are on your way, for each character, and plans with that. Red quests (5+ levels above you) are left out until you are ready for them, also those in your log, and orange ones count less. So do quests against elites near your level, which say *Elites, bring a group*. Quests in your log that QuestieDB does not know are placed where the game's own map shows them.

## Requirements

- WoW Forever (client 1.60.x, TOC 16001)
- [QuestieDB](https://www.curseforge.com/wow/addons/questiedb) (required, quest data). The CurseForge release (contract 6) works.
- [Questie](https://www.curseforge.com/wow/addons/questie) (optional, recommended). With Questie installed, QuestKompas also uses Questie's list of quests that exist in the data but not in the game.

## Languages

English, German, French, Spanish (Spain and Latin America), Brazilian Portuguese, Russian, Korean and Chinese (simplified and traditional). The addon follows the language of the game. Danish as well, which the game does not come in: choose it under *Language* in the options or in the start window, or type `/qk language dansk`. The names of quests, people and places stay as the game has them. The translations have not been read by native speakers yet, so corrections are welcome: they are in `Locales/`.

## Installation

Get it from [CurseForge](https://www.curseforge.com/wow/addons/questkompas), whose app also gets QuestieDB for you, or put the `QuestKompas` folder in:

```
World of Warcraft\_forever_\Interface\AddOns\
```

## Use

**The first time**

A small window asks how you want it: the language, the theme, your play style, what the addon may do by itself, and whether to clean up your quest log. What you click takes effect at once (another language after the interface is loaded again), and all of it can be changed later in the options. `/qk setup` opens the window again.

**The window**

It is written like the game's own quest log: `[12] Dark Storms` in the colour the game gives that level, with the game's own icons. `[12+]` is a quest for a group.

- **The next step** is at the top: the quest, what to do (*Pick up from Krang Stonehoof*, *Fizzle's Claw: 0/1*) and how far it is. Objectives of a quest that are done in the same place are one step with a line for each count, and the step is done when the last of them is. If there is more to do at the same place, it says so (*Also here: pick up 2*, or what another quest in your log wants there). Point at it for the XP, right-click for a menu.
- **Route**: the next stops with number, icon and distance from the stop before, or *fly*, *boat* or *hearth* where that is faster. *Level 11* stands by the turn-in or the farming that takes you there. Below the list: the *next zone* when the current one is nearly done (with the boat, zeppelin or skyship to take), and where to set your Hearthstone when it is bound far away.
- **The bar** shows your level and how long the next one takes at your pace. The second colour is what the route will add. Click it for your leveling stats.

Drag the window by its title.

**Your play style**

The fastest route goes wherever you get the most XP for your time. If you would rather not be sent to another zone for that, choose under *Play style* in the right-click menu or in the options, or type `/qk style <word>`. It changes at once.

| Play style | What the route does | Word |
|---|---|---|
| **As fast as possible** | Goes where the most XP is. This is the default. | `fast` |
| **Balanced** | Stays in a zone a while longer. Another one has to pay about half as much again. | `balanced` |
| **Finish the zone** | Does everything worth doing in a zone, and then goes on to the next. The line under the list says how much there is to do. | `zone` |

*Finish the zone* leaves out what is grey, for a group or in a dungeon, and the few quests that take far too long for what they give. When you go somewhere else and do quests there, it notices after a minute; *Stay in Westfall instead* in the menu does it at once.

**Themes**

How everything looks is up to you. Choose under *Theme* in the options or in the right-click menu, or type `/qk theme <name>`. It changes at once.

| Theme | Looks like |
|---|---|
| **Classic** (default) | The game's own dialog frame, red buttons and a dark field for the text |
| **Parchment** | Black ink on the parchment quest givers write on |
| **Quest Tracker** | No window, only text under the headers of the game's own list of objectives |
| **Pixel** | Square and flat with thin lines, in your class colour |
| **Horde & Alliance** | The frame, crest and colours of your own side |

**The maps**

The world map shows the way you have to walk, from you and through every stop, with a number on each:

- **Solid line**: the way to walk, round hills, cliffs and water.
- **Dots**: straight there. The shortest way is still being worked out, or nobody has shown the addon the way yet.
- **Dashes**: a flight path, boat, zeppelin, skyship or tram.
- **Circle**: an area to farm in. On the minimap it is a ring of dots.

The button in the map's top left corner turns the way on and off (right-click for more). So does *Walking route on the world map* in the options, and `/qk map`. The minimap shows the next stretch as dots on the ground.

The real way round the terrain comes from the addon Shortest Path Forever (see *Real walking routes* below). Without it, only stretches you have walked before are drawn as a line.

Click a stop in the list or on the map to go there first; click the step at the top to let go.

Buttons: **Skip** (10 minutes), **Hide** (hide the quest on this character) and **Map** (open the world map at the target). They are in the step's right-click menu too, which is where the Quest Tracker theme has them.

**The buttons beside the arrow** save you a search through your bags and through a crowd:

- On the right is the **item** the next step takes, when you have it and have to use it, and the Hearthstone when the route wants that. A click uses it.
- On the left, once you get near, is a button that **targets** the nearest living creature the quest wants, or the person to talk to.

Right-click one to give it a key of its own or to hide it. The keys are under *Options > Keybindings > QuestKompas* as well, and they always follow the next step. In a fight the game does not let an addon change such buttons, so they catch up when it is over.

**The arrow** points to the next step: green when you are on course, yellow when roughly, red when you walk away. With a flight path or boat on the way it leads to the flight master or the dock first. Where a quest's creatures are spread over a camp or a field, it lets go once you are among them and shows what is still missing. If nothing has come of that for a minute and a half, it leads on to the nearest spot you have not been at. Some NPCs walk around: then the step says so, and near their round the arrow leads along it until you have found them.

Addons can't read the terrain, so the arrow can't know about hills and cliffs by itself. Instead it **learns paths**: everywhere you walk is stored (account-wide), and when a known path to the target is at most 60 % longer than the straight line, the arrow follows it. The first time in an area it points straight.

**Real walking routes**: with the addon [Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever) installed, the arrow and the maps ask it for the way and follow it round cliffs, walls and water, also where you have never been. The distance is then what is left to walk, not the straight line. The route asks it too: a quest just across a mountain can be a walk of twenty minutes, and then it is not next. It is optional; without it the arrow uses learned paths. A long way can take a few seconds to work out; the arrow then says *Finding the shortest way*. When you place a map pin yourself, Shortest Path Forever leads you there with its own arrow, and ours steps aside until you arrive. `/qk waypoint` makes QuestKompas place the game's map pin on every step as well; it is off, because it gives you a second arrow.

**Farming**: sometimes killing creatures in one place until the next level beats walking on, for example when that level opens a round of new quests. The route then has a *Farm* stop with the place, the level it leads to and the minutes it takes. It is judged by your own time from kill to kill (rests included), the XP your kills give and your rested XP, so it needs about 20 kills first; before that it only comes up when there is nothing else to do. Farming has to make the plan clearly better, so quests win when it is close. Turn it off with *Suggest farming* in the options.

**In town**: a list over the step, *In town*, with what you need and someone there can provide: new skills at your class trainer, repairs (an item at 60 % or less), grey items to sell or full bags, and food, drink and ammunition when you are running low. Click a line to be led there; **Skip** and **Hide** then work on it too. A line is ticked off when it is done, and the red cross puts the list away until the next town. It leads to somebody who stays in one place rather than somebody who walks around, and to one who has both food and drink when you need both. What a merchant really sells is remembered when you open their window. Supplies are only mentioned once the addon has seen food or drink on your character.

**In your bags**: a yellow frame marks what a quest in your log needs, also ordinary things like cloth and meat that the game does not mark itself. A grey "!" marks what a quest you can get within the next 10 levels will need. The tooltip names the quest. When you sell something a quest in your log still needs, or something that begins a quest, it is bought back at once; sell it again to sell it anyway. Both can be turned off in the options.

**Rewards**: when you can choose between rewards, a coin marks the one that sells for the most, and a green arrow marks a weapon that does more damage per second than yours. The tooltip has the numbers. It goes by the kind of weapon your class levels with, and druids get no arrow because their forms do not use the weapon's damage. You always choose yourself.

**Better weapons**: a quest that gives a weapon better than yours counts for more than its XP, because every fight after it is shorter. The route reckons what that saves over the next levels and does the quest earlier when it pays; the step then says what the weapon does and what yours does. Only the best of several counts, and only when your class can use it. How much of your damage comes from the weapon and how soon you would find another one are assumptions. Turn it off with *Better weapons early* in the options.

**At a flight master**: when the route goes on with a flight, a button on the flight map takes you there, and that flight point is lit up.

**At merchants and quest givers** QuestKompas can do four things by itself. All are off until you turn them on, in the options, in the right-click menu under *Quest givers and merchants* or with `/qk auto`:

- **Sell grey items**, except those a quest needs.
- **Repair** everything with your own money.
- **Accept quests for the route**: only those the route needs, also when they pay little themselves and lead on to one that pays. The others stay in the window, and you can take them yourself. Escorts, quests that turn on PvP and quests that rule each other out are left to you. A quest that has just come up, such as the next one after a turn-in, is taken when the route has looked at it, which can take a few seconds.
- **Turn in quests** that are finished. When you can choose between rewards, the window opens at the rewards and waits for you. Quests that cost money are left to you.

Hold Shift while you talk to someone to skip it that time.

**Dungeons**: dungeon quests can't be part of the route. Instead a line under the list says when they make the trip pay: at least two quests, and as much XP per hour, with the way there, as you make now. When a few more quests would do it, it says which, and the route picks them up. Click it to be led to the entrance. The length of a run (an hour) and the XP from its kills (a third of your own pace) are assumptions until you have done a run; after that your own runs are used. `/qk dungeons` lists every dungeon you have quests for.

**Quests right where you stand** are never passed over without a word. The route looks about half an hour ahead, so a quest you hand in somewhere it does not get to has no place in it. When such a quest is worth it, picking it up becomes the next stop all the same, and the step says what to do with it, for example *Take it with you and turn it in when you get to Ironforge*. Any other quest within 100 yards that you could take gets a line under the route with the reason: too hard until a certain level, elites, too little XP for the time, and so on. Click the line to go there first, or the × to put it away for two hours. It is quiet about grey and repeatable quests and those 10 or more levels above you. Turn the lines off with *Quests here that are left out* in the options.

**Cleaning up the quest log**: when two quests or more in your log are not worth doing, a line in the window says so, once. After that it is up to you: *Clean up quest log* in the right-click menu, or `/qk cleanup`. The window lists the quests that are not worth doing, those that are better later and those the data knows too little about, each with the reason. It is the same judgement as the route's. Tick what you want to abandon; only the plain cases are ticked to begin with. You see the names, and the items that go with them, before anything happens. Quests that are ready to turn in, on your route, at least half done, for your class, impossible to get again or soon lead to something better are never listed; point at the last line to see them and why. What you abandon is not suggested again until you are at the level for it, or until you type `/qk reset`.

**Class quests** have *(Class)* after the name, as in the game. They count for two and a half times their XP, and for at least two ordinary quests, so the route takes them first without crossing the world for them. All quests that only your class can do count: the data lists items as rewards, but not the abilities, so the addon can't tell the big ones from the small ones.

**With a friend**: when others in your party have QuestKompas, you all follow one route. It is planned on one computer (the party leader's, if they have the addon) and sent to the others. A quest counts once for each of you it helps, so the ones you both have come first, and each stop says who it is for. A line under the list names a quest worth sharing. With a friend who does not have the addon, the quests you have in common still come first in your own route. It is off in raids, and pauses while the game does not let addons talk. For this your quest log, your progress and the quests you can take are sent to the party, and to nobody else.

**Leveling stats** (`/qk stats`, or a click on the bar at the bottom of the window) show your XP per hour over the last half hour, the time to the next level, this session, and the time each level took. *Measured while you play* shows what the route has learned about this character: your XP per hour on the route next to what the plan had for the same steps, how long a fight takes you and how long the route began with, your deaths, and how much longer your ways are than the distance says. Point at a line to see what it is made of. The route plans with these numbers. At each level-up a short summary shows how the level went. Time away from the keyboard does not count.

**The Hearthstone**: the game only tells addons the name of the bind place. QuestKompas learns where it is when you bind at an innkeeper or the first time you use the Hearthstone.

**Options** are under *Esc > Options > AddOns > QuestKompas*, in the right-click menu and on the addon button by the minimap (left-click shows or hides the window, right-click opens the options).

| Command | What it does |
|---|---|
| `/qk` | Show or hide the window |
| `/qk arrow` | Show or hide the direction arrow |
| `/qk map` | Show or hide the walking route on the world map |
| `/qk waypoint` | The game's own map pin on every step on or off (off from the start) |
| `/qk auto <word>` | Turn `accept`, `turnin`, `sell` or `repair` on or off; without a word, list them |
| `/qk route` | Switch between a route and the nearest step |
| `/qk style <word>` | How long to stay in a zone: `fast`, `balanced` or `zone`; `here` for the zone you are in; without a word, list them |
| `/qk stats` | Open your leveling stats |
| `/qk dungeons` | Dungeons you have quests for, and what they are worth |
| `/qk cleanup` | Find quests in your log that are not worth doing, and choose which to abandon |
| `/qk group` | Who shares the route with you, and who plans it |
| `/qk compact` | Switch between full and compact view |
| `/qk lock` | Lock or unlock the window and the arrow |
| `/qk setup` | Open the start window again |
| `/qk options` | Open the options |
| `/qk theme <name>` | Change how it looks; without a name, list the themes |
| `/qk language <word>` | The language of the texts: `game` or `dansk`; without a word, list them |
| `/qk zones` | Zones with quests you can take |
| `/qk paths` | What the arrow has learned about paths |
| `/qk report` | Show and save quests with missing data (see below) |
| `/qk reset` | Show hidden, skipped and abandoned quests again |
| `/qk why <quest id>` | Explain whether a quest can be taken and is in your route, and if not, why |
| `/qk status` | What the addon sees right now |
| `/qk debug` | Debug messages on or off |

The first few are also written in the chat when you log in; turn that off with *Message at login* in the options.

**New versions**: addons can't look at the internet, so those who have QuestKompas tell each other which version they run. When somebody in your guild or party has a newer one than you, a line in the chat says so, once per login. For this your version number, and nothing else, is sent to your guild when you log in and to your party when you join one. *Tell me about new versions* in the options turns it off both ways.

The Danish command names from earlier versions (`/qk rute`, `/qk pil`, ...) and `/qk diary` still work.

### Missing quest data

The game itself shows which quests can be taken on the map. QuestKompas reads that list and includes quests QuestieDB doesn't know yet. `/qk report` compares the two sources and saves what it finds in `WTF\Account\<account>\SavedVariables\QuestKompas.lua` under `report`, so it can be passed on.

## Known limitations

- QuestieDB's data for Forever's **new** zones and quests is not complete yet. Quests the game shows are included, but their objectives and turn-in place may be missing. Use **Hide**, `/qk why` and `/qk report`.
- Quests that need a profession, reputation or a particular ability are not suggested yet.
- Another continent only comes into the route with its two best zones, when they pay for the crossing. How long boats and zeppelins take is an estimate where the data is not sure of it.
- Learned paths only help where you (or another character on the account) have walked before. Install Shortest Path Forever for walking routes everywhere.
- Time estimates are rough until the addon has learned your speed and time per kill (a few minutes of play). The flight speed is an estimate until you have flown.
- What the trainer can teach you is read from your spell book. If the game does not list skills to come there, the checklist can only remind you two levels after your last visit.
- In a shared route, a quest that only your friend can take is suggested once they have it in their log.
- XP figures are estimates by the Classic rules. Forever has not published its formula.

## Data sources and thanks

- Quest, NPC and coordinate data: [QuestieDB](https://github.com/Questie/QuestieDB), read in the game through its public API.
- Gaps in that data for a few Forever quests: `Data/ForeverSupplement.lua`, with facts from [Warcraft Wiki](https://warcraft.wiki.gg/) (CC BY-SA 4.0) and IDs from QuestieDB.
- Boats, zeppelins, skyships and the tram: `Data/Transports.lua`, computed from [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) by cjber (GPL-3.0-or-later).
- The rules for when a quest can be taken follow the same game rules as Questie's `QuestieDB.IsDoable` ([Questie](https://github.com/Questie/Questie)). The code is written independently.

Everything QuestKompas builds on, with terms, is in [THIRD_PARTY.md](THIRD_PARTY.md).

## License

Copyright (C) 2026 The-Tav

QuestKompas is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version. It comes without any warranty. See [LICENSE](LICENSE).

QuestKompas is a fan project, not affiliated with or endorsed by Blizzard Entertainment.
