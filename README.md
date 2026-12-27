# QuestKompas

An addon for **World of Warcraft: Forever** that answers one question while you level: *where do I go now?*

It looks at your level, race, class and quest log, plans a leveling route for the most XP per minute, and shows the way with an arrow and a line on the map.

It is new and still being tested, so things will be wrong now and then. Hearing about it helps.

## Download

**Easiest: [get it from CurseForge](https://www.curseforge.com/wow/addons/questkompas).** The CurseForge app installs QuestieDB, which it needs, along with it.

Or [download the newest version as a zip](https://github.com/The-Tav/QuestKompas-Addon/releases/latest/download/QuestKompas.zip) and install it yourself.

What is new in each version is under [Releases](https://github.com/The-Tav/QuestKompas-Addon/releases).

## Install from the zip

1. Close the game.
2. Unzip the file into your AddOns folder:

   ```
   World of Warcraft\_forever_\Interface\AddOns\
   ```

   You should end up with `AddOns\QuestKompas\QuestKompas.toc`. If you get a `QuestKompas` folder inside another one, move the inner one up.
3. Install [QuestieDB](https://www.curseforge.com/wow/addons/questiedb). It is **required**: it holds the quest data, and QuestKompas does nothing without it.
4. Optional: install [Shortest Path Forever](https://www.curseforge.com/wow/addons/shortest-path-forever). With it, the arrow follows real walking routes round cliffs and water.
5. Start the game. The window opens with your next step. If it does not, type `/qk`.

To update, delete the old `QuestKompas` folder and unzip the new one. Your settings are kept.

## Known problems in 1.8.2

- **In mines, caves and houses with more than one floor**, the way can still lead to the wrong floor.
- **A few steep stretches are left in hilly zones.** Use your own eyes when the arrow points at a cliff. When you get stuck, it finds another way after some seconds.
- Data for the new Forever zones is not complete, so some quests lack a place. Use the **Hide** button on a quest you want to be rid of.

## Good to know

- **Your flight paths** are worked out from where your character has been, because the game does not tell addons which ones you have. If the route is wrong about one, it corrects itself the first time you talk to a flight master.
- `/qk options` opens the options, where you can also pick one of five looks.
- `/qk why <quest id>` explains why a quest is or is not suggested.
- `/qk auto` lists four things it can do for you: repair, sell grey items, accept the quests the route needs and turn quests in. All are off until you turn them on.
- `/qk cleanup` goes through your quest log and lists what is not worth doing. You choose what to abandon.
- When somebody in your guild or party has a newer version, a line in the chat tells you. Only the version number is sent for this, and you can turn it off in the options.
- **In a party with others who have QuestKompas, you all follow one shared route.** This has not been tried between real players yet, so please test it. The addon sends your quest log and progress to your party for this, and to nobody else. You can turn it off in the options.

Every feature and command is described in [the full guide](QuestKompas/README.md).

## Found a bug?

[Open an issue](https://github.com/The-Tav/QuestKompas-Addon/issues), or tell whoever sent you here. Say what you were doing, your level and zone, and add a screenshot if you can.

## License

GPL-3.0-or-later, see [LICENSE](LICENSE). What the addon builds on is listed in [THIRD_PARTY.md](QuestKompas/THIRD_PARTY.md). A fan project, not affiliated with or endorsed by Blizzard Entertainment.
