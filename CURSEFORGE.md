# Grand Navigator

Walking and travel navigation for World of Warcraft Forever (client 1.60.1).

Set a pin on the World Map and Grand Navigator draws a walking route to it on the minimap and the World Map, with an arrow that points the way. Routes stay on ground you can walk, use roads where they are not much longer, ride lifts, and take flight paths, boats, zeppelins, the Deeprun Tram and portals when that is faster than walking.

## Features

- **Routes on walkable ground.** Routes follow a navigation mesh of both continents, including stacked floors in cities and one-way drops.
- **Trips.** Flights from the flight masters your character knows, boats, zeppelins, the tram, portals and teleports, with expected waits. A far destination is checked against a trip, and the faster way is followed leg by leg.
- **Lifts.** Routes ride the lifts of Undercity, Thunder Bluff, the Great Lift, Freewind Post, Gnomeregan and the Searing Gorge scaffolds when that beats walking round.
- **Long routes start at once.** From 3500 yd the first part of the route appears within a fraction of a second while the rest is worked out.
- **Arrow.** A turning arrow with the distance under it. Five shapes, four sizes. Right-click it for the menu.
- **Party arrows.** A class-coloured arrow on each party portrait that points to that member.
- **Radar.** A see-through line map over the game view, centred on you, on both continents: walls, ground edges, contour lines and your route (`/gn radar on`).
- **Quests and services.** With QuestieDB installed, routes to the focused quest and to the nearest repair, inn, flight master, bank, trainer and more (`/gn near repair`).
- **Places by name.** `/gn way Elwynn Forest 42.1 65.8 Goldshire`.
- **Corpse route.** When you release as a ghost, a route to your corpse appears by itself (`/gn corpse`).
- **Settings.** A Grand Navigator page in the game's Options under AddOns (`/gn options`). Every feature can be switched off there.

## Install

1. Extract the zip into `World of Warcraft\_forever_\Interface\AddOns`. It holds `GrandNavigator` and five `GrandNavigator_Data_*` folders.
2. Enable all five on the character selection screen. The data folders load on demand.
3. The data takes about 220 MB on disk.

Optional: OpenMap, to draw routes on its map; QuestieDB (comes with Questie), for quest and service routes.

## Commands

- `/gn help` lists every command.
- `/gn options` opens the settings.
- `/gn trip x y` lists the legs of a trip to your pin or to world coordinates.
- `/gn style fastest|balanced` chooses how routes trade length for roads and easy ground.
- `/gn nolift` stops routes riding lifts.
- `/gn stop` ends the route.
- `/gn info` opens a route report to copy into a bug report.

## Known issues

- Alliance routes are the best tested. Horde docks and zeppelins have open issues.
- Some places reachable only over very steep ground are refused on purpose.
- Routes into Undercity from outside can take falls of about 21 yards near the lift bottoms.

## Credits

Navigation data recipe, transport timetables and road textures: Shortest Path Forever (GPL-3.0-or-later). Walked-trail data and road textures: Polestar (GPL-3.0-only). Flight durations: InFlight (MIT). Timetables and NPC spawn positions: CMaNGOS (GPL-2.0) and classic-db (GPL-3.0). The logo and the X mark at the end of a radar route are illustrations made with an image generator for this add-on.

## License

GNU General Public License v3.0 or later.
