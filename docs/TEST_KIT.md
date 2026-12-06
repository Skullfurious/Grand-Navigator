# Grand Navigator test kit

The tools that ship with the addon for checking routes in game. Slash commands are listed by `/gn help`.

## Action bar
Every button has a tooltip saying what it does and which slash command it is. Drag the `GN` tab to move the bar, right-click it to hide it (`/gn bar` shows it, `/gn bar reset` puts it back at the top left). The No flights / zeppelins / boats / tram switches sit behind the Switches button. While Auto tests run, an n / total line under the bar shows progress. Switches light up while they are on; Debug pulses red while recording.

| Group | Buttons |
|---|---|
| Path (blue) | Test, A, B, Here, Undo, Check, Save, Load, Clear |
| Route options (amber) | Cliffs, Drops, Dry, Go, Route, Style, Reset |
| View (green) | Mesh, Nums |
| Floor (purple) | Floor, Anchor, Track |
| Debug (red) | Walk, Debug, Diag, Route info, Status, Test suite, Log, Export, ?, and four switches that remove a ride kind from trip planning: No flights, No zeppelins, No boats, No tram |

## Test mode and waypoints (`/gn test`)
With test mode on, **Ctrl+Shift+Left-click** places a waypoint:
- **Minimap, world map, OpenMap's stitched map:** the point under the cursor. The click is the exact inverse of what the overlay draws, so the dot appears under the cursor.
- **3D world:** the client has no call that turns a cursor position into a terrain position, so the waypoint goes where you stand (or where the mouseover unit stands, if the client reports a position for it).

Each waypoint is snapped onto the mesh. Where layers stack at a spot (a bridge over a road, floors of a building) the layer nearest the previous waypoint, or your floor, is taken; **clicking the same spot again steps to the next layer**. Waypoints are numbered blue dots joined by thin straight lines (what a naive router would walk). The engine's route between each pair is drawn over them in green, audited, and written to the saved log. The path survives `/reload`.

- `Cliffs` switches cliff polygons on and off: the path re-routes at once, so both routes can be compared on the same hill.
- `Drops` allows or forbids safe falls. `Dry` avoids water.
- `Check` audits the straight lines between your waypoints against the mesh (every yard) and lists the engine's route per segment.
- `Save` / `Load` keep named paths.

## `/diag`
Runs every check that can run from here and opens the report (also saved to `GrandNavigatorDB.diag`): client API, data, position source (map position vs UnitPosition), axis frame, click and projection maths, click hooks, action bar, tile decode time and memory, the layers under you, the five built-in test routes against their offline results, a route from where you stand, and a list of any camera or cursor functions the client exposes.

## `/gn auto` (automatic tests)
Checks that need nobody to judge them, next to the manual Test suite. `/gn auto` runs the **focused list** (`Auto.focus` at the top of `tools/AutoTest.lua`: words matched against `group / name`, set to whatever the work in hand needs checked in game, with in-game timings), `/gn auto full` runs every test including the slow routes and the watchdog test (the bar's **Auto tests** button does the same: left-click focused, right-click full), `/gn auto quick` is everything but the slow tests (a minute or two), `/gn auto <group>` runs one group (data, engine, jobs, nav, api, trip, edge, options, report, env), `/gn auto <words>` runs every test whose name contains the words, `/gn auto list` names every test. The report opens in a copy window and is saved in `GrandNavigatorDB.auto`; paste it or `/reload` and tell Claude.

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

Results are PASS, WARN (a value drifted but is still near the record), FAIL, SKIP (a trip is being followed) or INFO (timings for the log). The `nav` group moves a simulated player: stand still and set no pin while it runs; your destination is paused and restored afterwards. The same file runs offline: `python3 auto_run.py [quick|full|group]` in the harness folder runs it against the real data with a simulated clock and exits 1 on any failure. Lengths and step counts were recorded on 2026-12-04; after a deliberate engine change, rerun the harness and update `CASES` in `tools/AutoTest.lua`.

## `/debug`
Toggle. First call starts recording: everything the addon prints, every audit record, your position and floor each second, clicks, events, Lua errors that mention Grand Navigator, and a walk recording. Second call stops and opens the log in a copy window (Ctrl+A, Ctrl+C). Also saved to `GrandNavigatorDB.debug`.

## Suggested first test (about ten minutes)
1. `/diag`. Read the FAIL and WARN lines; copy the report if anything is not PASS.
2. `/gn test` (or the Test button). Stand in Stormwind. Open the map or use the minimap and Ctrl+Shift+Left-click two places along a street. Both dots should appear exactly under the cursor on the minimap. A green route should join them.
3. Stand still and click the same spot again: the layer steps (the label shows `L2/3`).
4. Click somewhere on the world map, then with OpenMap stitched, then in the 3D world.
5. Duskwood hill ores: place a waypoint at the ore and one at the road, press `Cliffs` to switch, and compare the two routes. This decides whether the cliff filter is too strict.
6. `/debug`, walk a route, `/debug` again and paste the log.
7. `/reload`, then tell Claude: the saved variables hold every route, floor decision, test path and audit.

## Commands
`/gn help` lists them. The ones the bar does not cover: `/gn pos`, `/gn status`, `/gn cache N`, `/gn overlay` (restart drawing after an error), `/gn rec show NAME`, `/gn go x y [z] [cliffs] [nodrops] [nowater] [inset=N] [swim=N]`, `/gn errors [clear]` (the Lua errors the addon caught in itself). Every command with its arguments is in `docs/REFERENCE.md`.

## Audit
Every route is checked sample by sample: each yard of a route must lie on a polygon whose height is within what a step can climb of the height a step earlier. Falls are checked at their ledge and landing. Routes this engine makes are corridor-bound, so any miss on one of them is an engine fault; on a hand-made path it shows where the line leaves the mesh. `the offline audit script in the tooling repository` repeats the check offline on the saved variables.

## Floor detection
The client gives no player height, so the layer is inferred: one layer under you means that one; several are narrowed by following the layers you could have walked from, by NPC conversations (creature id and known spawn height) and by `/gn anchor`; `/gn floor N` forces one. It never guesses: ambiguous results are labelled and searches start from every remaining layer.


## Autopath and route info reports

- Ctrl+Shift+Left-click the minimap, World Map or OpenMap (test mode off): the route from where you stand to that spot is drawn. The drawn line follows you as you walk and shows what is left. If you stay more than 8 yd off it for about 0.3 s, a stretch of about 150 yd ahead of you is searched again; if that fails the whole route is planned again. It stops on arrival (5 yd) or with `/gn stop` / the Stop button. The 3D view cannot aim, so click a map.
- A pin set on the World Map becomes the destination at once; removing the pin stops the route.
- A far destination is also checked against a trip (flights, boats, zeppelins, the tram, portals); if the trip is clearly faster it is followed leg by leg (`/gn trip` lists the legs).
- With test mode on, the same click adds a test waypoint instead.
- `/gn info [note]` (or `/gn bad`) / Route info button: writes position, facing, floor state, the on-screen route (every point with the mesh layers under it), the polygons around you and the straight-line audit to the copy window and to `GrandNavigatorDB.bad`. `/reload` afterwards so the file is written.
- `/gn mesh [yards|off] [tri|outline] [all|own]`: mesh view on the minimap, World Map and OpenMap. Outline is the default; `tri` draws every triangle.

## Offline checks (tooling repository, `gn-tools/harness`)

All run without the game, with Lua 5.1 through lupa, against the real addon files and data.

| Script | What it does |
|---|---|
| `auto_run.py [quick\|full\|group]` | The automatic tests above. Run one group per command (a group takes up to about 170 s). |
| `bench/bench_gate.py` | 50 seeded routes against the saved baseline; a lost route or one over 5% longer fails. Required after a change to Mesh, Search, Gates, Coarse, Roads, Floor or Nav. |
| `bench/bench_ab.py run NAME "lua" [map]`, `report [NAME ...]` | A/B test of a routing constant without editing the addon: the Lua snippet runs after load (for example `GrandNavigator.Roads.DETOUR = 0.3`), results are saved per variant and compared on length, turns, steps and time. |
| `static_audit.py` | Syntax, unused locals, functions that nothing calls, files named in the TOC and files missing from it. |
| `globals_audit.py` | Every global the addon writes while loading; only `GrandNavigator`, `GrandNavigatorAPI`, `GrandNavigatorDB` and the slash command names are allowed. |
| `bridges/find_bridges.py scan\|build\|verify` | Finds gaps in the mesh from the other engines' routes and writes `Bridges.lua`; run after a new bake, then the gate and the automatic tests. |
| `fuzz.py` | NaN, infinity, text, tables, functions and huge values into every public API call and the slash commands; none may throw. |
| `memcost.py` | Lua memory and load time per file, to find what costs the most. |
| `docs_check.py` | Commands, API calls, saved options, saved variables and modules against the documentation. |
