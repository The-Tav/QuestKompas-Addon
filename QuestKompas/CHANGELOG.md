# Changelog

## 1.9.0

### Where the route went wrong (1.9.0)
- We let several thousand made-up characters of every race, class and level follow the route in a simulator, and read the trips that went worst. The rules the route goes by turned out to be about as good as they get: changing them gave nothing that could be measured. These four faults were worth much more to the few they hit.
- **Skyborne no longer get stuck on Zephras Isle.** The addon did not know who may board the skyships, so when the isle was done it had nothing left to suggest. Now it takes you to Dalaran or Mulgore, and High Order Skyborne on through the portal to Stormwind. Two rides in a row count as one trip, for boats as well.
- **It no longer waits for what does not come.** The route never believed that anything could take more than six times as long as it had reckoned with. Something that should drop in half a minute could keep you in the same place for more than an hour. Now it believes what it sees, goes on to something better and says why. For things that rarely drop it also learns sooner how long your fights there take.
- **It leaves a quest that keeps killing you.** Dying did not count as time spent on a quest, so the route could send you back to the same place again and again. Now the second death at the same place makes them count for what they cost you, and when something else pays better the route goes there and says why.
- **It never sends you into the other side's capital.** A few quests are open to both sides, but their giver stands in Darnassus or another city of one of them.

### In your language (1.9.0)
- **The addon now speaks German, French, Spanish (Spain and Latin America), Brazilian Portuguese, Russian, Korean and Chinese (simplified and traditional)**, besides English. It follows the language of your game, so there is nothing to set.
- **And Danish**, which the game itself does not come in. Choose it under *Language* in the options or the start window, or type `/qk language dansk`. The interface has to be loaded again for it, and the addon offers to do that. The names of quests, people and places stay as they are in your game.
- Quests, creatures and items have the names your game gives them, where QuestieDB knows them. Zones, towns and flight points come from the game itself. Numbers and money are written as in your game too.
- The route is the same in every language.
- The words after `/qk` are the same for everybody. After `/qk theme` and `/qk style` the name in your own language works as well.
- Long lines about a dungeon or your party go on in the next line now. They used to be cut off, also in English.
- The translations have not been read by native speakers yet. If something sounds wrong, please say so.

### A start window for new players (1.9.0)
- **The first time you log in with the addon, a window asks how you want it**: the language, how it looks, your play style, what it may do by itself (accept and turn in quests, sell grey items, repair), and whether to clean up your quest log. Everything but the language takes effect as you click, so you see each theme on the window and the arrow before you settle on one.
- If there are four quests or more in your log, it says how many of them are not worth doing. Tick *Clean up quest log*, and the list opens when you click *Done*. Nothing is abandoned until you confirm.
- It comes once for your account, and not at all if you have used the addon before. `/qk setup` opens it whenever you like.
- It waits until you are out of a fight or a dungeon, and it comes back after the film a new character begins with.

### A good weapon is worth going for (1.9.0)
- **A quest that gives a better weapon counts for more than its XP.** A better weapon makes every fight after it shorter. The route now reckons how much time that saves over the next levels, puts it into XP, and does the quest earlier when that pays. The step says so: *Gives a better weapon: 16.0 damage per second, yours has 8.0*.
- It goes by what your class kills with: a melee weapon, a bow, crossbow or gun for hunters, a wand for mages, priests and warlocks. For a mage it counts for much less than for a rogue, and for a druid not at all, because their forms do not use it.
- You only use one weapon. Of several quests that give one, only the best counts, and one that is in your bags already counts as yours. A weapon you cannot use counts for nothing, and one for a later level counts from that level on.
- When a dungeon quest gives a better weapon, that counts for the trip too.
- You always choose the reward yourself. Turn it off with *Better weapons early* in the options.
- `/qk report` says what damage the game gives for your weapon.

### Your play style (1.9.0)
- **Choose how long the route stays in a zone.** *As fast as possible* goes wherever you get the most XP for your time, as before, and is still the default. *Balanced* stays a while longer and moves on when another zone is clearly better. *Finish the zone* does everything worth doing where you are before it goes on to the next one.
- It is in the right-click menu, in the options and in `/qk style`, and it changes the route at once.
- While a zone is being finished, the line under the list says which one and how many quests there are to do. When it is done, the chat says where the route goes next.
- The addon knows which zone you are working in, not only which one you walk through. When you start doing quests somewhere else, the route follows. *Stay in ... instead* in the menu does that at once.
- *Finish the zone* leaves out what is grey, for a group or in a dungeon, and quests that take far too long for what they give. Orange ones come last.

### The route goes by how you play (1.9.0)
- **Your fights, not an average player's.** The route used to reckon with one time per kill for all your characters, whatever they killed. Now each character has its own: how long a creature of your level takes, the rest after it included, and how much longer those above you take. What it began with gives way to your own numbers after a few minutes of killing.
- **It knows how often you die.** If creatures three levels up kill you more often than most, quests with them cost more time in the plan, and the route takes easier ones first. If you hardly ever die, they cost less. How long a death takes you is measured too.
- **It knows how you get around.** Fights on the road and ways around hills make every trip longer than the distance says, and some read every quest before they take it. The route compares the time with what it had reckoned and plans with yours.
- Playing alone and in a party are kept apart. Dungeons, elites, breaks and time away are left out.
- **See it next to the plan.** *Leveling stats* has a new part, *Measured while you play*: your XP per hour on the route next to what the plan had for the same steps, your time per fight next to the one the route began with, your deaths, and how much longer your ways are. Point at a line to see what it is made of.
- The old line *XP earned against the plan* is gone. It set all the XP you got against the average of whole plans, most of which are made again before they are done. The new one goes step by step.
- `/qk status` shows the numbers as well.
- Eating and drinking after a fight count as time spent on the step. They used to be taken for standing around.
- **No more running to and fro at a cliff.** Where the way to a quest giver close by leads round something, the route could drop them on the way there and pick them up again a moment later, over and over. Now it goes back twice at most, until something else is done.

## 1.8.2

### The route takes what pays first (1.8.2)
- **A quest is not better because you have it.** The route used to do everything in your log, however long it took. Now every quest is measured by what it gives for the time it adds, and what does not pay yet waits, also when it is in your log already. What is ready to be handed in still comes along.
- **When another zone pays better, that is where you go.** The route compares whole plans, here and in the richest zones around, and the line under it names the zone it goes on to.
- **The time a quest takes is worked out from the creatures themselves**: how close together they stand, their level where they stand, whether they are elites, how many the quest asks for and how long they take to come back. Ten boars in a field are quick, ten of something with three spawns along a river are not.
- **It knows how often something drops.** Six of an item that every second creature carries are twelve kills, not six. The chances come from QuestieDB.
- **Kills that count for two quests are counted once.** More than a third of the quests with something to kill share creatures with another quest of about your level. The route fetches both first and does them in one go.
- **It stays on course.** Two plans can be almost equally good, and the arrow could change its mind on the way, in the worst case over and over. Now the next step stays unless another is clearly better.
- **A mountain in between counts.** The route went by the straight line, so Azshara looked three minutes away from Winterspring when it is a walk of twenty. With Shortest Path Forever installed it now asks how far the walk really is, for every step of the route and for what else there is to do near it, and plans again when something is further away than it looked. Without that addon it learns from your own steps: a place that is still as far away after minutes of walking gets that time added.
- **A zone counts for what it pays in the time.** The route used to judge other zones by their largest quest, and one that takes half an hour hid how well a place such as Mount Hyjal pays for what is quick to do there.
- **It does not turn back.** Where a path leads round a hill, two places could be the closer one by turns, and the arrow sent you to and fro between them. What the route has turned away from it now leaves alone for five minutes, and twice as long the next time, unless you have done something in the meantime or walk right past it.
- **It notices when a quest drags on.** Others are killing the same creatures, or the one thing you need hardly ever drops: when a step goes much slower than it should, the route counts with the time it really takes. When it does not pay any more at that rate, the route goes on to something better and says why. A few hours later the step gets another chance.
- **A full quest log no longer means no new quests.** The route hands in first and picks up when there is room.
- **Quests that want something from a vendor are part of the route**, such as *Keeping the Light On* and *Replacement Phial*. The step says whom to buy it from.
- **The route crosses the sea when that pays.** It used to stay on the continent the player is on, however little was left there. Now the two best zones on the other one count too, with the way to the dock, the wait and the ride: a Horde player of level 37 who is done in Desolace and Dustwallow Marsh goes on to Stranglethorn Vale. Quests that lead over there are taken along, and the step says so when a flight path gets you to the dock.
- **The route knows what a quest leads to in 1,100 more cases.** QuestieDB names the next quest of a chain, but one in three of the quests that wait for another is not named that way, such as the tiger, panther and raptor hunts in Stranglethorn after *Welcome to the Jungle*, which pays next to nothing by itself. They now count when the route weighs what to do first.
- What an innkeeper sells is bought there, also when a few creatures have it. *Beer Basted Boar Ribs* sent dwarves of level 7 after Rhapsody Malt among creatures of level 15 to 30, and Innkeeper Belm sells it next door.
- What your own side carries is no reason to go to them: an Alliance player is not sent to the miners of Nethergarde for draenethyst, whom nobody of the Alliance can attack. When they are the only ones who have it, they hand it over.
- 119 quests are in the data, but no player has seen them in WoW Forever. The route no longer sends you to them unless somebody offers one.
- **The route does not wait for a quest that is not there.** The quest data and the game do not always agree in WoW Forever. When you talk to somebody who should have a quest for you and does not, the addon says so once and goes on without it, instead of pointing at them until you press Skip. It asks again at the next level.
- **Your Hearthstone is known from the start.** The game only tells the name of the place. The addon now finds the innkeeper there, instead of waiting until you have used it once. The route uses it when that saves two minutes or more, so it is not spent on next to nothing.
- For each quest in your log the addon knows whether to do it now, later or not at all, and why. `/qk why <id>` says so.
- **Escorts are escorts.** About 60 quests were taken for something you do in 18 seconds. Now they count for the minutes they take, the route goes on from where they end, and from the moment you take one it comes before everything else. The step says so before you take it, and the addon does not accept one for you.
- **You are not sent out of a zone for next to nothing.** The longer the longest way in a plan is, the better the plan has to be, also when there is something small to do here first. A dwarf of level 10 left Loch Modan for Westfall for a gain that was hardly there.
- Things that lie on the ground are no longer taken for a fight because a boss somewhere has them too. *Rite of Vision* in Mulgore was left for when you had a group, for a boss in Maraudon carries Well Stones.
- **Talking to somebody is not a fight.** Three in ten of the creatures that quests name are there to be talked to, freed or healed. The addon reckoned with a fight, and with XP for killing them, so *Welcome to Shen'dar Village*, *Discipline* and about 280 other quests got the wrong time and the wrong worth.
- How many a quest asks for is read right in 63 more quests. Of the *8 Skeletal Warriors and 6 Skeletal Mages* it made 8 of each, and of *8 Water Seekers, 8 Thornweavers and 3 Hunters* one of each.
- What many kinds of creatures have is looked for with all of them. The addon only knew the first twelve kinds, so *Thelsamar Blood Sausages*, *Wild Eyes* and about 110 other quests seemed further away or slower than they are, and the arrow could lead past what stood right there.
- What is only found inside something else is looked for where that something is. *Ferocitas the Dream Eater* in Teldrassil had no known place for Tallonkai's Jewel, which is in a necklace she carries, so the route left the quest out.
- Planning a route takes about half the time it did.
- **Where you are going stays where you are going.** The arrow could change its mind a few steps before you got there, because something else had come nearer or you had picked up a quest on the way. Now the step you have set out for stays first until it is done, and what is new comes after it. When you are nearly there, not even a much better plan changes that. Only when it is still more than 200 yards off can a stop right beside the way come before it, and then the window says what you are on the way to. Skip it, pin another step or walk away from it, and the route goes with you.
- **A quest for your class that is on offer right here is taken along**, also when it leads across the sea or gives little XP, and the step says where you turn it in. The route used to leave such quests out without a word.
- **The route goes on when somebody is sold out.** Some things merchants have only a few of, such as the Bronze Tube for *Look To The Stars*, and then they are not in the window at all. The addon now sees that when you open the window and says so, and the route goes to somebody else or on without it, and tries again later. The step says beforehand when there may be none left.
### Fewer clicks on the way (1.8.2)
- **A button for the quest's item, right beside the arrow.** Some quests want you to use something on a creature or at a place, and it sits somewhere in your bags. When the next step takes such an item, it is now on a button at the arrow, with how many you have and how long until it can be used again. When the route wants you to use your Hearthstone, that is there too.
- **A button that targets the right creature.** When you get near the step, a button on the other side of the arrow targets the nearest living creature the quest wants, or the person you have to talk to. When several kinds will do, it tries them one after the other. That is also the quickest way to spot somebody who walks around.
- **Both can have a key of their own.** Right-click a button and choose *Choose a key*, or look under *Options > Keybindings > QuestKompas*. A key keeps doing what the next step takes, so one key is enough for every quest.
- The game does not let an addon change such buttons in a fight, so they catch up when it is over.
- **Fly with one click.** When the route goes on with a flight, the flight master's map has a button, *Fly to Sentinel Hill, Westfall*, and that flight point is lit up. Nothing flies by itself.
- **See which reward is worth taking.** When you can choose, a coin marks the one that sells for the most. A green arrow marks a weapon that does more damage per second than yours, with both numbers in the tooltip. It looks at the kind of weapon your class levels with: a wand for mages, priests and warlocks, a bow, crossbow or gun for hunters. Druids get no arrow, because their forms do not use it. The choice is still yours.
- All four have a switch in the options.
- **Accept quests** is now **Accept quests for the route**. It took everything on offer. Now it takes only what the route needs, and the rest stays in the window for you to take yourself.

### The arrow and the way (1.8.2)
- **The arrow is much calmer.** It pointed at the nearest bit of the way, so a few steps beside the road were enough for it to swing out to the side. Now it looks 40 yards ahead along the way and leads you back to it bit by bit, and it turns gently when the way does. It also stays green for longer.
- **It leads you round more of the hills you cannot climb.** The walking map allows climbs that the game does not, for example over a hill in the northeast of Duskwood. The limit is now set by where players really got up. On 394 walks from real routes, 4 in 100 still cross a place that steep, and it was 15. The walks are about 2 % longer for it.
- When you get stuck, the way round begins where the arrow pointed.
- **In Stormwind the way stays on the streets.** The walking map has bare ground under the whole city, without walls, and the way could run down there: from the gryphon master to Stormwind Keep it went straight through the back wall. The addon now finds out which floor each place in the city is on. The route also reckons with the real distances there.

### People who walk around (1.8.2)
- **The arrow no longer says *You are there* when nobody is.** The quest data has one place for each NPC, and for some that is only where their walk begins. Myra Tyrngaarde, who sells bread in Ironforge, walks up to 56 yards away from it. Now the addon knows the rounds of those who walk: vendors, trainers, quest givers, whoever you hand in to and single creatures to kill. The step says *Walks around here*, and once you are near, the arrow leads along the round, from one stretch you have not looked at to the next. It lets go when you target them or talk to them.
- **Food and drink come from somebody who stays put.** The list in town leads to a vendor with a fixed place rather than one you have to look for, and to one who sells both when you need both. A line under the step says when the vendor for one has the other as well.
- **The list no longer forgets drink.** If your class drinks and the addon has seen food on you, it also says when you have no drink at all.
- **It remembers what it sees**, for all your characters. When you talk to somebody who is not where the quest data has them, the place is remembered. When you open a merchant's window, so is what they sell, and nobody is sent there again for something they do not have.
- For somebody to talk to, the arrow now stays until you are 5 yards away, close enough to talk. It also stays when the place is right above or below you and Shortest Path Forever knows that the way there is longer.

### Found in a review of the whole addon (1.8.2)
- **A quest to talk to somebody no longer counts as one for a group.** Tirion Fordring, Velarok Windblade and about 20 others are elites, so quests that only want you to listen to them, such as *Redemption* and *A Grand Adventure* on Zephras Isle, were left for when you had a group.
- **Quests that both sides have no longer send you to the other side's capital.** About 75 quests, many of them class quests such as *An Imp's Request* and *Magecraft*, are given by a trainer in every capital, and the route took whichever was nearest. The step also names the one it leads to, where it used to name the first in the list.
- **In a party the addon no longer plans the route over and over.** Every time the game mentioned the party, the route was planned again, and while somebody's name was not known yet, for example when they were offline or just loading in, it never stopped. That took part of every frame. Now it plans anew when the party has really changed.
- The war effort for Ahn'Qiraj, the Scourge invasion and Children's Week are only on the route while they are on.
- In a party, elite quests also count for a group when you have turned the shared route off.
- **Grey items are not sold before the addon knows what your quests need.** Right after logging in next to a merchant, it could be a moment too early.
- If you sell something a quest needs and no longer have the money to buy it back, the addon says that you can still do so, instead of saying that it did.
- A tram or a portal taken right after your Hearthstone is no longer remembered as the place of your inn.
- When you log out inside a dungeon, the time you are away does not count as time in the run.
- Settings that another version or a broken file left behind can no longer stop the addon from starting.
- The line about the next zone names a boat, zeppelin or tram only when the route takes it. In Ironforge it told a player to take the tram to Stormwind, right under a step that said to fly to Lakeshire.
- The green light behind a finished step no longer ends right at its words.
- **Ready for the next version of Shortest Path Forever.** It stores its walking map in a new way, and QuestKompas could not have read most of it. The arrow would again have led you over hills that are too steep. Both ways are read now.
- QuestKompas is on CurseForge now, and the line in the chat about a new version points there.

### Clean up your quest log (1.8.2)
- **QuestKompas can help you empty a full or messy quest log.** When two quests or more in it are not worth doing, a line in the window says so, once. Click it, choose *Clean up quest log* in the right-click menu, or type `/qk cleanup` at any time.
- The window lists the quests in three groups, each with the reason: those **not worth doing**, those that are **better later** (*Too hard until level 32*, *Done inside Gnomeregan*), and those the data knows too little about. It goes by the same judgement as the route, so the two agree.
- **You choose, and nothing goes by itself.** Only quests that are plainly not worth it are ticked when the window opens. Before anything is abandoned you see the names once more, and which items go with them.
- It never lists a quest that is ready to turn in, on your route, at least half done, for your class, needed for one of those, or that you could not get again. The same goes for one that soon leads to something better.
- When a quest may be hard to get back, or you would lose what you have done, it says so, and the quest is not ticked. After you abandon one, the chat tells you who has it.
- What you abandon is not suggested again before you are at the level for it. `/qk reset` forgets that.
- When your quest log is full, the line about it now points to `/qk cleanup` if there is something to abandon.

## 1.8.1

### Fixed in the route (1.8.1)
- **A red quest in your log is no longer part of the route.** *Worth Its Weight in Gold* is level 36, and the route sent a level 30 there first. Red quests were only left out until you had taken them. Now they wait in the log too, and where you could do one, a line under the route says *Too hard until level 32*. Click it to go there anyway. What is done can be handed in at any level.
- **What you can hand in where you stand comes first.** *Northfold Manor* was done and its quest giver 14 yards away, but it was stop 5, after a long trip that happened to end in the same place.
- Flight paths Blizzard has taken out of use, such as *zzOLDRiverglades*, are ignored.
- Creatures three levels above you and more take longer to kill in the time estimates.

### Your flight paths, without a visit to a flight master (1.8.1)
- **You no longer have to open a flight master's map first.** The game only shows which flight paths you have when you talk to a flight master, and no addon can open that map for you. So the route now starts from where your character has been: the areas you have explored and the places where you have done quests. After that it notices each new flight path by itself.
- The first time you talk to a flight master, for any reason, the map settles it. If the route was wrong about a flight path, it is planned again while the map is still open.
- When you stand next to a flight master and the route is not sure yet, a short stop says so. One is enough for the whole continent.
- **In a new zone the route takes you past the flight master**, up to four minutes out of the way when it has three stops or more there.
- `/qk status` says how many flight paths are known for sure and how many are assumed.

### One stop for one place (1.8.1)
- **Objectives of a quest in the same place are one stop.** *Northfold Manor* asks for Highwaymen and Mercenaries in one camp, and the route had them as two stops 20 yards apart. Now it is one, with a line for each count. It is done when the last of them is, and the arrow leads to the one that is still missing. Objectives of a quest that are far apart stay stops of their own.
- When a quest in your log has something to do in the same place as the step, the step says so, for example *Also here: [33] Syndicate Assassins, 0/8 Syndicate Thief slain*. It is still a stop of its own, so you can skip or hide one without the other.
- *Skip* on such a stop skips all of it.

### The arrow lets go when you are there (1.8.1)
- **Inside a camp the arrow no longer pulls you to its middle.** Where a quest's creatures or items are spread over an area, being anywhere among them is being there. The arrow then makes room for *Around here* and the counts that are still missing, the way to the middle is no longer drawn, and the window says *here* instead of a distance.
- The area is where the creatures really are, so it has the shape of the camp. The area the game lights up on the minimap counts as well.
- When nothing has come of it for a minute and a half, the arrow leads you to the nearest spot you have not been at: *to more of them*. It is quiet in a fight, and as soon as a count goes up.
- One particular creature or object still has the arrow all the way. So has a mine or a cave until you are in it, when Shortest Path Forever knows the way.

## 1.8.0

### Quests right where you stand (1.8.0)
- **A quest next to you is no longer passed over in silence.** The route holds up to 28 stops, about half an hour. A quest you hand in farther away than that, like *Word to Ironforge* in the Wetlands, counted for nothing, even when you stood in front of the quest giver. Now it is picked up first when it is worth it, and the step says where you turn it in later.
- Quests within 100 yards that are not worth it now get a line under the route with the reason, such as *Too hard until level 32* or *Not worth it now, 26 min for 265 XP*. Click it to go there anyway. It has a switch in the options.
- What the route needs from the quest givers around you is picked up before it leaves, not when it happens to come back.
- When you talk to someone, the quests they offer count, whatever the quest data says about them.
- Red quests the game offers on its map are no longer put in the route.
- `/qk why` also says whether the quest is in your route, and if not, why.

### Flight paths you really have (1.8.0)
- **No more flights from places you have not learned.** The game tells addons that every flight path is known, also those you never spoke to. So the route could say *fly* from a flight master you had not met, and it never asked you to learn one. Now it only counts what a flight master's own map has shown you.
- **After updating, open the map at a flight master once.** That one look tells the route about every flight path you have on that continent. Until then it plans on foot and sends you to a flight master on the way. With Shortest Path Forever installed, what that addon has seen counts too.
- An unlearned flight path right next to you is the next step, before the route leaves.

### Ways one can really walk (1.8.0)
- **No more routes up a slope you slide down again.** Shortest Path Forever takes any climb up to the game's own limit of 50 degrees, and close to it the ground is often just too steep, as in the gully at the excavation site in the Wetlands. The arrow and the line on the maps now go round such a stretch when there is an easier way, mostly a few percent longer.
- **Still stuck? It finds another way.** When you keep running and get nowhere for some seconds, that spot is left out and a new way is worked out. The chat says so.
- **No more swimming under a bridge** to somebody who stands on it out of reach, like Foggy MacKreel at the Thandol Span. The way ends at the nearest dry ground, and the arrow says how far it is from there.
- **Tips for places that are hard to get to**, one line at the step in the window and in the tooltips. The first are for twelve quests, among them *MacKreel's Moonshine* and *Cortello's Riddle*.
- In narrow passes and at corners the arrow points at the bend, not across it.

### Bags, merchants, quest givers and one arrow (1.8.0)
- **What quests need is marked in your bags.** The game only marks its own quest items. Now ordinary things a quest in your log asks for, like cloth and meat, get the same yellow frame, and what a quest within the next 10 levels will ask for gets a grey "!". The tooltip names the quest and how many you have.
- **Sold by mistake? It is bought back.** When you sell something a quest in your log still needs, or something that begins a quest, it is bought back at once for the same money and the chat says why. Sell it again if you mean it. For what only a later quest needs there is just a line in the chat.
- **Repair** and **Sell grey items** when you open a merchant. Grey items a quest needs are kept, and so are those in bags you have told the game not to sell junk from.
- **Accept quests** and **Turn in quests** when you talk to someone. A reward is never chosen for you: when there is more than one to choose from, the window opens at the rewards and waits. Grey and repeatable quests, escorts, quests that turn on PvP, cost money or rule each other out, and those you have hidden, are left to you.
- These four are off until you turn them on, each by itself: in the options, in the right-click menu under *Quest givers and merchants*, or with `/qk auto`. Hold Shift to skip them once.
- **One arrow instead of two.** QuestKompas placed a map pin on every step, and both the game and Shortest Path Forever answer a pin with an arrow of their own, the latter with a second route on the map as well. The pin is now off; `/qk waypoint` brings it back. A pin you have placed yourself is never moved or removed, and while Shortest Path Forever leads you to one, our arrow steps aside.
- Two lines in the chat at login name the version and the most useful commands. Turn them off with *Message at login* in the options.
- **Told when a new version is out.** An addon can't look at the internet, so those who have QuestKompas tell each other which version they run. When somebody in your guild or party has a newer one, you get one line in the chat at login with where to find it. It starts with this version: older ones neither ask nor answer. Turn it off with *Tell me about new versions* in the options.
- While the shortest way is being worked out, the arrow says *Finding the shortest way* and the map shows dots. The line and the yards come when the way is known, so a guess no longer looks like the route.
- The way on the map is drawn as one smooth line, without notches at the corners.

## 1.7.1

The first public version. The sections below tell how it got there.

### Looks like the game (1.7.1)
- The window is built like the game's own quest log and quest windows. Quests are written as the game writes them, `[12] Dark Storms` in the colour of their level, with *(Class)* or *(Dungeon)* after the name and what to do in one line under it.
- The icons are the game's own: the yellow marks of quest givers, crossed swords for objectives, the winged boot for flights, the anchor for boats. The coloured badges, labels in capitals and the drawn icons are gone.
- The game's own quest marks are used for the stops on the world map and the minimap too.
- The arrow is a solid 3D arrow that turns, with the name and the distance under it. The compass ring and its option are gone.
- One bar at the bottom shows the level and how long the next one takes. Click it for your stats.
- The travel diary is now called *Leveling stats* and has plain lines and bars. `/qk stats` opens it; `/qk diary` still works.
- Parchment, Quest Tracker and Horde & Alliance use the game's own paper, headers and frames. The burnt edges, wax seals and dashed trail are gone.
- The theme *Modern* is gone. If you had chosen it, you now have Classic.
- The *Waypoint* button is gone from the window. The switch is in the right-click menu, the options and `/qk waypoint`.
- Skip, Hide and Map are in the right-click menu of the step as well.
- The window flashes only when a step is done, no longer when the plan changes.
- Shorter texts all over, without signs like ~ and dots between the parts.

### Themes (1.7.0)
- **Six themes** for the window, the arrow, the diary, the level summary and the route on the maps. Each has its own frames, fonts, badges and compass, not only other colours:
  - **Classic** (new default): the game's own dialog frames, red buttons and quest colours, with a bronze compass.
  - **Parchment**: old paper with burnt edges, ink, wax seals and a dashed trail like on a treasure map.
  - **Quest Tracker**: only text on a soft shade, like the game's list of objectives.
  - **Pixel**: square and flat with lines one pixel wide, in your class colour. Made to sit beside the big UI replacements.
  - **Horde & Alliance**: the frame, crest and colours of your own side.
  - **Modern**: how QuestKompas looked until now (gone again in 1.7.1).
- Choose one in the options, in the right-click menu under *Theme*, or with `/qk theme <name>`. It changes at once.

### Diary, town, dungeons, class quests and friends (1.6.0)
- **Travel diary** (`/qk diary`, or click the new line at the bottom of the window): your XP per hour, the time to the next level, this session, and a bar for the time each level took. It also shows how much of the XP the route promised you really earned. Time away from the keyboard does not count.
- **Summary at level-up**: how long the level took, XP per hour, quests, kills and deaths, and how it compares with the level before. It waits until the fight is over.
- **Checklist in town**: new skills at your class trainer, repairs, grey items to sell, and food, drink and ammunition when you are running low. Only what you need and someone there can provide. Click a line to be led there; it is ticked off when it is done.
- **Dungeons**: a line under the route says when the quests you have for a dungeon make the trip pay as well as your own pace, and which quests to pick up first when that is what it takes. `/qk dungeons` lists them all. A run counts as an hour until you have done one, then your own runs are used.
- **Class quests** are marked and come first in the route, also when they give a little less XP.
- **Shared route in a party**: party members with QuestKompas follow one route, where quests you both have come first, and see who each stop is for. The addon also says which quests you can share. With a friend who does not have the addon, your own route still puts the quests you share first. Your quest log and progress are sent to the party for this; turn it off with *Shared route in a party*.
- Quests against elites count for more in a party of two, and in full from three.
- Each of these has a switch in the options.
- Fixed: escort and exploration quests were left out, because the data marks them in the same way as something that is triggered by an event. That was 148 ordinary quests, The Fargodeep Mine and The Jasperlode Mine among them, and some class quests. Seasonal events are still left out.
- Fixed: when several quests rule each other out, such as the summons to a class trainer that every city has, the route could hold more than one of them. Now it takes the closest.
- Fixed: the paladin's first Tome of Divinity was left out as a repeatable quest, though the chain starts there.
- Fixed: the Hearthstone advice could name a stable master or quartermaster as an innkeeper.

### The way on your map, and a new look
- The world map shows the way you have to walk, from you and through every stop, as a line. The way round hills, cliffs and water comes from Shortest Path Forever when that addon is installed, else from paths you have walked before. A stretch nobody has shown the addon yet is dotted straight there. Flights and boats are dashed.
- Turn it on and off with the new button on the world map, in the options (*Walking route on the world map*), in the right-click menu or with `/qk map`. The numbered stops have a switch of their own.
- The stretch to walk now is thicker, with small arrows running along it. Stops at the same place share one badge, the next stop has a pulse, and pointing at a stop in the list lights it up on the map.
- Fixed: the old lines between the stops were drawn under the map's explored-area art, so they were most likely hidden wherever you had been.
- The minimap shows the next stretch as dots on the ground. It has its own switch.
- The arrow is now a compass: a ring that turns with you and marks north (can be turned off), a needle that swings smoothly and shades from green over yellow to red, and a badge when you have arrived, are flying or should use the Hearthstone.
- The window has round corners, icons for every kind of step, a progress bar for objectives with a count, and a route list drawn as a timeline. A star marks the turn-in or the farming that takes you to the next level, and the XP bar shows how far the route will take you. The card flashes green when a step is done.
- The card names the distance left to walk, the same as the arrow, when the way is known.
- The options are sorted under headings. Large numbers are written the English way (12,500).

### Licence and sources
- QuestKompas is now free software under GPL-3.0-or-later. `THIRD_PARTY.md` lists what it builds on.
- The table of boats, zeppelins, skyships and the tram is computed from Shortest Path Forever (GPL-3.0-or-later). The times are the same as before, except that the tram is counted as leaving every 72 seconds, not every 60, and the Feralas coast dock moved slightly.

### Real walking routes
- With the addon Shortest Path Forever installed, the arrow follows a real walking route around cliffs, walls and water, also in places you have never been, and shows the yards left to walk. Optional; without it nothing changes. Switch: *Use walking maps* in the options.

### Farming (1.3.3)
- The route can stop to farm: kill creatures in one place until the next level, when that is worth clearly more XP than walking on. It goes there first, or does the quests at hand and then farms only what is missing. The quests the new level opens are part of the comparison.
- It is judged by your own pace, measured from one kill to the next with rests included, and by what the creatures there give at your level. Places with elites or much stronger creatures among them, too few creatures or grey ones are left out, and a place never counts as faster than its creatures come back.
- Before about 20 kills are measured, farming only comes up when there is nothing else to do.
- A place to farm is an area, and is shown as one: a circle on the world map and a ring of dots on the minimap. Anywhere inside it the arrow says *Farm around here* and until which level, and the card's bar shows how far the level is.
- New option: *Suggest farming*. Skip and Hide work on a place too. `/qk status` shows your pace.
- Rested XP counts: while you are rested, kills are worth twice as much in the plan, and it no longer blurs what the addon learns about your kills.
- Quests for things that drop only now and then count the XP of the extra kills they take.
- The time for quests you have not taken yet follows your own pace, and an objective against one particular creature counts as one kill, not as a fixed 90 seconds.

### Better plans and gaps filled from the game (1.3.2)
- The route counts the XP from kills, not only the quest reward. It starts from the Classic rule and learns what your own kills pay, rested XP included.
- The route carries the last plan on and improves it instead of starting over every 20 seconds. A fresh plan takes over only when it is clearly worth more, and XP you get soon counts for more than XP far ahead.
- The route tries a whole plan for the richest zones elsewhere too, so it leaves a zone when that pays, and not for a single quest.
- Fixed: the way to Teldrassil and Darnassus could lead straight across the sea. Islands are now reached by boat, flight path or Hearthstone only.
- Quests in your log that QuestieDB does not know, or has no place for, are placed where the game's own map shows them. Before, unknown quests were left out without a word. When only part of a quest can be placed, that part is in the route.
- The XP of quests in your log is the game's own number when it gives one.
- Quests against elites near your level count for less and say "elites, bring a group".
- As a ghost, the arrow points to your corpse.
- The game's waypoint goes to the flight master or dock first, like the arrow does.
- After a turn-in or a level-up, the game is asked for its new quest offers at once, not only when you change zone.
- Fixed: "Burly Rockjaw Trogg" could send you to plain Rockjaw Troggs, because one name contains the other.
- A finished quest that is handed in on another continent can be in the route when a boat or zeppelin goes there.
- Route planning makes less work for the game's garbage collector, for shorter frames.

### Steadier route (1.3.1)
- Fixed: the route could swap between two almost equal targets every 20 seconds, so you walked back and forth. It now only leaves the current target for a clearly better route.
- Objectives found in several places use the one that fits your route, not the most crowded one on the continent. A quest's objectives can be done in any order.
- Fixed: a possible "blocked from an action" message when the route was drawn on the world map in combat.
- Fixed: after a flight or a Hearthstone the arrow kept the old travel hint for up to 20 seconds. The route is planned again on landing, and not in the air. At the flight master or dock the arrow says where to go.
- Learned paths ignore boats, zeppelins and running as a ghost, and a drop off a cliff only counts on the way down. Paths from the first 1.3 test build are kept. The saved file is about 70 % smaller and there is room for three times as much.
- Fixed: a skipped objective could come right back when the route was empty.
- Smoother: a new kill no longer plans the route again, weapon skill-ups no longer rescan every quest, and the way along learned paths is searched far less often.

### Arrow, travel and English UI
- The whole UI is in English. The Danish slash commands still work.
- Direction arrow on screen (`/qk arrow`): turns with you, green/yellow/red by course, distance and ~minutes. Leads to the flight master or dock first when a flight path or boat is on the way.
- Learned paths (`/qk paths`): the arrow follows paths you have walked when they are at most 60 % longer than the straight line, to get around hills and cliffs. Addons can't read the terrain, so this is learned, account-wide.
- Route: up to 28 stops (planned over several frames), quests of the next level once the route has earned the XP, quest chains three steps down.
- Flight paths: undiscovered flight masters are added to the route when the detour is under a minute, or under four minutes in the zone you are heading for next.
- Hearthstone: learned when you bind at an innkeeper or use it; the route may start with it when it is ready and faster; advice on which inn to bind at when it is bound far from where you will quest.
- Boats, zeppelins and the Deeprun Tram (`Data/Transports.lua`) count in travel times, and the next-zone line names the one to take.
- QuestieDB contract 6 (the CurseForge release) is enough. `/qk` now explains why when QuestieDB is missing or start-up fails.

### Leveling route
- Route planning: instead of one step at a time, QuestKompas plans a route of up to 14 stops (pick up, do, turn in), chosen for the most XP per minute. A quest is picked up before it is done and done before it is turned in, and follow-up quests in a chain join when the quest before them is turned in on the way.
- The first draft of the route is improved (move a stop, reverse a stretch) and tidied at each NPC: turn in before picking up.
- The list shows the route as numbered stops with distances, and the heading shows the number of stops, ~XP and ~minutes. `/qk route` goes back to the nearest step.
- Next zone: with fewer than 3 quests left in the zone, the window points to the zone nearby with the most quests you can take (at least 4). `/qk zones` shows the overview.
- The route is drawn on the world map as numbered pins joined by lines (can be turned off).
- Timing: the addon learns your running speed, flight speed and time per kill while you play, and uses them in the route's time estimates. `/qk status` shows the learned values.
- Flight paths you know on the continent count in the travel time, and a stop that is faster to fly to is marked "fly".
- The game's own quest offers (the yellow "!" on the world map) are read from the client. Quests QuestieDB does not know yet, such as new Forever content, are included as pick-ups at the place the game shows.
- `/qk report` compares QuestieDB with what the game shows and lists the gaps: unknown quests, missing quest givers or turn-in places, objectives without a known place, and quests the game offers but the rules reject. The findings are saved in SavedVariables, so they can be passed on to QuestieDB.

### New UI
- New flat window: a header with level and XP bar, a coloured card for the next step, four buttons (Skip, Hide, Waypoint, Map) and a clickable list of what comes next.
- Compact view (only the next step), lockable position, scale, background opacity and number of alternatives.
- Options in Blizzard's own settings (Options > AddOns), a right-click menu in the window and a place in the addon button by the minimap.
- The window hides in dungeons and fades in combat (can be turned off).
- Tooltips with all details of each suggestion.

### Improved
- Pin a target by clicking it in the list; it stays first until it is done or let go.
- "Also here" shows other turn-ins and new quests at the same NPC.
- XP is also shown as a share of a level.
- Red quests (5+ levels above you) are not suggested, and orange ones count less.
- No new quests are suggested when the quest log is full, and the window says so.
- "Hide" now also works on quests already in the log.

### Changed
- Commands: new `/qk compact`, `/qk lock` and `/qk options`.

## 0.1.0 (first version)

### Added
- Forever supplement (`Data/ForeverSupplement.lua`): quest givers, turn-ins, objectives and NPC places that QuestieDB lacks for some Forever quests. It only fills empty fields, and every value has a source and a status.
- Transport table (`Data/Transports.lua`): 13 boat, zeppelin, skyship and tram routes in Forever with docks, faction, travel times and intervals. Every value has a source and a status.
- First version: suggests the next quest step (turn in, do, pick up) from your level, race, class, finished quests and quest log.
- Scoring by XP per distance, with a bonus for places where several things can be done in one trip.
- Blizzard's own waypoint arrow on the best suggestion.
- A window with two alternatives, "Skip" and "Hide".
- Commands: `/qk`, `/qk waypoint`, `/qk reset`, `/qk why <id>`, `/qk status`, `/qk debug`.
- Optional extra check against Questie when it is installed.
