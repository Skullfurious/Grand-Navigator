# Grand Navigator test kit

The tools that ship with the addon for checking routes in game. Slash commands are listed by `/gn help`.

## Action bar
Every button has a tooltip saying what it does and which slash command it is. Drag the `GN` tab to move the bar, right-click it to hide it (`/gn bar` shows it, `/gn bar reset` puts it back at the top left). The No flights / zeppelins / boats / tram switches sit behind the Switches button. While Tests run, an n / total line under the bar shows progress. Switches light up while they are on; Debug pulses red while recording.

| Group | Buttons |
|---|---|
| Path (blue) | A, B, Here, Undo, Check, Save, Load, Clear |
| Route options (amber) | Cliffs, Drops, Dry, Go, Route, Style, Reset |
| View (green) | Mesh, Nums |
| Floor (purple) | Floor, Anchor, Track |
| Debug (red) | Walk, Debug, Diag, Route info, Status, Test suite, Log, Export, ?, and four switches that remove a ride kind from trip planning: No flights, No zeppelins, No boats, No tram |

## Waypoints (`/gn draw`, `/gn a`, `/gn b`)
The Here button (or `/gn draw add`) adds a waypoint where you stand; `/gn a x y` and `/gn b x y` set the first and last one at coordinates (or at your map pin with `/gn b pin`).

Each waypoint is snapped onto the mesh. Where layers stack at a spot (a bridge over a road, floors of a building) the layer nearest the previous waypoint, or your floor, is taken; **adding at the same spot again steps to the next layer**. Waypoints are numbered blue dots joined by thin straight lines (what a naive router would walk). The engine's route between each pair is drawn over them in green, audited, and written to the saved log. The path survives `/reload`.

- `Cliffs` switches cliff polygons on and off: the path re-routes at once, so both routes can be compared on the same hill.
- `Drops` allows or forbids safe falls. `Dry` avoids water.
- `Check` audits the straight lines between your waypoints against the mesh (every yard) and lists the engine's route per segment.
- `Save` / `Load` keep named paths.

## `/diag`
Runs every check that can run from here and opens the report (also saved to `GrandNavigatorDB.diag`): client API, data, position source (map position vs UnitPosition), axis frame, projection maths, action bar, tile decode time and memory, the layers under you, the five built-in test routes against their offline results, a route from where you stand, and a list of any camera or cursor functions the client exposes.

## `/gn test` (all testing)
One command for every test. Checks that need nobody to judge them, next to the manual Test suite.
- `/gn test` runs the **core set**: every test except the extended ones, and any extended test the focus list names (`Auto.focus` at the top of `tools/AutoTest.lua`: words matched against `group / name`, empty by default, set to whatever the work in hand needs).
- `/gn test all` runs everything, the extended tests too: the three long routes (Chillwind Camp, the Ironforge tram exit, Stonetalon Peak), the route-option sweep, the route-style comparison, the long walk that checks the line never wraps round you, and the Teldrassil / Darkshore walk.
- `/gn test <group>` runs one group (data, engine, jobs, nav, api, trip, edge, options, report, env, game); `/gn test <words>` runs every test whose name contains the words, extended ones included (`/gn test gnomeregan`).
- `/gn test list` names the tests (extended ones marked `*`); `/gn test suite` opens the manual Suite window.
- The bar's **Tests** button does the same: left-click the core set, right-click everything. The menu and the options page have the same buttons.

Time. A run's report lists the seconds of each group and the fifteen slowest tests, with how much of each was fixed sleeping (`t.sleep`) and how much waiting for a condition (`t.wait`). The groups that check results and not frame cost (engine, edge, trip, api, options, nav, and the one jobs test that waits for a long search) run their jobs on a budget of 25 ms a frame (`Auto.TEST_BUDGET`, `GN.testBudget`) in place of the 2.5 ms a player's game gives them, so a search of seconds of work takes seconds and not minutes. The tests that look at frame behaviour (jobs, env, game, and the two tests named in `Auto.real`) run on the real budget. While those tests run the game may stutter; stand still and watch the report.

Run `game` right after `/reload`, standing on the continent to judge.

| Group | What it checks |
|---|---|
| data | mesh, coarse graph, shortcut table, road and transport data are loaded; a tile decodes |
| engine | eleven recorded routes (length within 3%, search steps against the record, every yard of the route on the mesh), a route back, a step-limited search ending at the closest spot, one deadline per search call, step limits and deadlines kept as named, a goal in a closed pit answered without a world search |
| jobs | frame slicing hands results back, a cancelled job never reports, an error is reported, the frame budget follows the frame's own cost and never grows with a job's age |
| nav | where you stand along a line, the repair target, being carried (boat, flight, mount, fall), then a simulated walk: follow the line to the pin, leave it and repair, a boat ride, stopping mid-search, a repair that never answers (watchdog); a walk along the road while the planned line leaves it (the line must never double back on itself or grow a loop); off the line the drawn line eases back onto it without a search; a failed plan keeps the line and is retried; a line made for another start (Maclure Vineyards) is replaced by a short one when the walker takes the straight way |
| api | an XY to XY route, `CanWalk`, `Current`/`Aim`/`Go`/`Stop` and the events, `Go` refused in combat |
| trip | a boat trip for Alliance, no Horde rides for Alliance, the switches, the per-continent flight assumption, repeatable plans, dock walk points, plain legs from `API.Trip`, cancel |
| edge | input nobody should send: NaN, infinity, text, nil, 1e12 and far-outside-the-world points; wrong options (limit, maxMs, snap 1e9, hweight 0...); maps without data; garbage into every public API call (42 calls, each must answer as documented and not throw); pins 0 to 12 yd away; Teldrassil and Darkshore (no walk exists, both ways, slow test); simulated: a pin where you stand, six kinds of bad destination, pins in the sea, a pin on another map, three pins in quick succession, stopping twice; odd trip questions (speed 0, -5, NaN, an unknown faction) |
| options | fifteen route option sets on two recorded routes (cliffs, drops off, avoid water, no roads, no comfort cost, no tile graph, no shortcuts, inset, snap, weight, nearest, no climbing); the four ride switches in all 16 combinations over 8 trips; flight masters flown to only once known; 146 town-to-town trips (legs join, times add up, both directions); waypoint mode (place, re-route under each switch, reject the sea / infinity / NaN / another map, undo, save, load); the bar's switch buttons; route styles (names, the default, what is saved; fastest, balanced and roads each give a sound route and Roads keeps to the road more); `Audit.Shape` on a hand-made line |
| report | the status lines and the route info report (the test's own report is removed from the saved ones) |
| env | Lua memory, tile cache size, frame rate; a frame-time profile (frames with and without a job, slice lengths and 33 ms-or-longer slices by phase, per-frame handlers, data addon load times); the test runner's own slices are listed but do not count as hitches; a check that no test replaced one of the client's own functions (that would taint it) |
| game | what only the client shows; run it right after `/reload`, standing on the continent to judge: the four data addons are in the Grand Navigator group of the addon list and load on demand; the preload loaded the continent's data before a route asked for it and no data load held a frame over 1.5 s; a long recorded route (Chillwind Camp on Eastern Kingdoms, Orgrimmar to the Crossroads on Kalimdor) keeps its length, no slice of its search runs over twice the frame budget (warning to 33 ms, failure beyond), and the frames around it cost no more than the budget plus 1 ms over an idle frame (client only); the addons' memory after a full collect stays under 200 MB |

Results are PASS, WARN (a value drifted but is still near the record), FAIL, SKIP (a trip is being followed) or INFO (timings for the log). The `nav` group moves a simulated player: stand still and set no pin while it runs; your destination is paused and restored afterwards. The same file also runs outside the game, against the real data with a simulated clock. Lengths and step counts were recorded on 2026-12-04; after a deliberate engine change, rerun the tests and update `CASES` in `tools/AutoTest.lua`.

## `/debug`
Toggle. First call starts recording: everything the addon prints, every audit record, your position and floor each second, events, Lua errors that mention Grand Navigator, and a walk recording. Second call stops and opens the log in a copy window (Ctrl+A, Ctrl+C). Also saved to `GrandNavigatorDB.debug`.

## Suggested first test (about ten minutes)
1. `/diag`. Read the FAIL and WARN lines; copy the report if anything is not PASS.
2. Stand in Stormwind. Press Here, walk two blocks along a street and press Here again. Both dots should appear under you on the minimap. A green route should join them.
3. Press Here again at the same spot: the layer steps (the label shows `L2/3`).
4. Set a pin on the world map (then with OpenMap stitched): the route to the pin is drawn from where you stand.
5. Duskwood hill ores: add a waypoint at the ore and one at the road, press `Cliffs` to switch, and compare the two routes. This decides whether the cliff filter is too strict.
6. `/debug`, walk a route, `/debug` again and paste the log.
7. `/reload`, then tell Claude: the saved variables hold every route, floor decision, test path and audit.

## Commands
`/gn help` lists them. The ones the bar does not cover: `/gn pos`, `/gn status`, `/gn cache N`, `/gn overlay` (restart drawing after an error), `/gn rec show NAME`, `/gn go x y [z] [cliffs] [nodrops] [nowater] [inset=N] [swim=N]`, `/gn errors [clear]` (the Lua errors the addon caught in itself). Every command with its arguments is in `docs/REFERENCE.md`.

## Audit
Every route is checked sample by sample: each yard of a route must lie on a polygon whose height is within what a step can climb of the height a step earlier. Falls are checked at their ledge and landing. Routes this engine makes are corridor-bound, so any miss on one of them is an engine fault; on a hand-made path it shows where the line leaves the mesh. The same check can be run offline on the saved variables.

## Floor detection
The client gives no player height, so the layer is inferred: one layer under you means that one; several are narrowed by following the layers you could have walked from, by NPC conversations (creature id and known spawn height) and by `/gn anchor`; `/gn floor N` forces one. It never guesses: ambiguous results are labelled and searches start from every remaining layer.


## Autopath and route info reports

- A pin set on the World Map becomes the destination at once and the route from where you stand to it is drawn. The drawn line follows you as you walk and shows what is left. If you stay more than 8 yd off it for about 0.3 s, a stretch of about 150 yd ahead of you is searched again; if that fails the whole route is planned again. It stops on arrival (5 yd) or with `/gn stop` / the Stop button. Removing the pin stops the route.
- A far destination is also checked against a trip (flights, boats, zeppelins, the tram, portals); if the trip is clearly faster it is followed leg by leg (`/gn trip` lists the legs).
- `/gn info [note]` (or `/gn bad`) / Route info button: writes position, facing, floor state, the on-screen route (every point with the mesh layers under it), the polygons around you and the straight-line audit to the copy window and to `GrandNavigatorDB.bad`. `/reload` afterwards so the file is written.
- `/gn mesh [yards|off] [tri|outline] [all|own]`: mesh view on the minimap, World Map and OpenMap. Outline is the default; `tri` draws every triangle.

## Offline checks

Further checks (the route gate, static and global audits, fuzzing, a documentation check) run outside the game with the maintainer's own tooling, which is not part of this repository.
