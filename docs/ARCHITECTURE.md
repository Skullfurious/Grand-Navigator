# Grand Navigator architecture

This document describes every part of the addon: what it does, what it exposes, what it depends on, and what is known to be weak. It matches version 1.0.0 on client 1.60.1 (build 71139, Interface 16001).

## 1. What the addon does

Grand Navigator (GN) plans routes over a navigation mesh that was precomputed offline. A route is a list of points that all lie on walkable ground, with the floor (layer) of each point known. GN draws routes on the minimap, the World Map and OpenMap, plans multi-leg trips that use flight paths, boats, zeppelins, the Deeprun Tram and portals, and offers a public API for other addons. A set of test and debug tools ships with it and is described in `TEST_KIT.md`.

```
 pin or goal  ──> Nav ──> Transport.Trip? ──> Api.Route ──> Search.Find ──┬─> Coarse (tile graph, reachability)
                   │            │                 │                        ├─> Gates  (precomputed long-route shortcuts)
                   │            │                 │                        ├─> Roads  (road cost)
                   │            │                 │                        └─> findOnce (A* over polygons, funnel)
                   │            │                 └─> Floor (which layer is the player on)      │
                   │            │                                                              v
                   └────────────┴────────────────── Overlay <──────────────── Mesh (tiles, polygons, heights)
                                                                                  ^
                                          data addons: tiles, gates, transport ───┘ (load on demand)
```

## 2. Conventions

- **World frame.** x points north and y points west, in yards, the frame `C_Map.GetWorldPosFromMapPos` returns. A map id is the continent's instance id (0 Eastern Kingdoms, 1 Kalimdor).
- **Tiles.** One tile is a square of T = 1600/3 yards on a side. Tile row `r = 31 - floor(x / T)` and column `c = 31 - floor(y / T)`. The tile index is `r * 64 + c`.
- **Polygon ids.** `gid = tileIndex * 65536 + localPolygon`. A gid names one polygon of one tile anywhere on a map.
- **Layers.** Several polygons can stack over one (x, y): a bridge over a road, the floors of a building. A layer is a group of candidates within `LAYER_GAP` (3 yd) of height.
- **Lua level.** All addon code targets the Lua 5.1 runtime of the client: no `goto`, no integer division, no bit operators, no yielding inside `pcall`.
- **One public global.** `GrandNavigator` is the namespace. `GrandNavigatorAPI` is the public API table. `GrandNavigatorDB` holds saved variables. Everything else is local.
- **Never write a client global.** A global an addon assigns is tainted until `/reload`, even if the old value is put back, and the client's secure code that reads it afterwards runs tainted (secret-value comparisons fail, protected calls are refused). Client functions and tables the addon reads that tests need to replace (`UnitClass`, `UnitFactionGroup`, `UnitIsGhost`, `GetUnitSpeed`, `C_QuestLog`, `C_SuperTrack`, `C_DeathInfo`, `GetQuestUiMapID`, `MenuUtil`, `DEFAULT_CHAT_FRAME`, `Questie`, `LibQuestieDB`) are read with `GN.Global(name)`; the automatic tests substitute them through `GN.fakes` (value to replace, `false` for absent). Player state (combat, taxi, speed...) goes through `GN.Env`. The `env` test fails if a client function was replaced.

## 3. Load order and files

The TOC loads, in order:

| File | Lines | Role |
|---|---|---|
| `Locales/Setup.lua` | 15 | Tells the runtime where to put its functions (`GN.L`, `GN.LocText`...) and where the choice is saved (`opts.language`) |
| `Locales/Locale.lua` | 178 | Localization runtime, shared by the Grand addons (one master copy, never edited here). The English text is the key |
| `Locales/deDE.lua`, `esES.lua`, `frFR.lua`, `koKR.lua`, `ptBR.lua`, `ruRU.lua`, `zhCN.lua`, `zhTW.lua` | text | One translation each; a text with none shows in English |
| `ThemeKit.lua` | 410 | Themes, shared by the Grand addons (one master copy, never edited here): built-in themes, reading saved ones, the link to Grand Creator Kit |
| `Core.lua` | 561 | Namespace, job runner, error guard, positions, axis calibration, events, saved data, log |
| `Mesh.lua` | 865 | Tile decoder, polygon geometry, candidate lookup, closed-pocket test |
| `Bridges.lua` | 254 | Generated patches to the precomputed mesh (see 5.2) |
| `Regions.lua` | 6 | Which region data addon holds which block of tiles (generated) |
| `Anchors.lua` | 79 | NPC and player floor anchors |
| `Floor.lua` | 313 | Layer detection for the player (in a lift's shaft: the floors at every stop), floor memory across a `/reload` |
| `Coarse.lua` | 289 | Per-tile patch graph: instant reachability, corridors |
| `CoarseData.lua`, `CoarseVerts.lua` | data | Generated offline |
| `RoadData.lua` | data | Painted road coverage per tile (generated) |
| `TrailData.lua` | data | Where players walk in 46 tiles (the six capitals, the ground round some of them and a few other places), per tile (generated, same format as `RoadData.lua`) |
| `Roads.lua` | 64 | Decodes road coverage, gives a cost factor |
| `Gates.lua` | 348 | Precomputed tile-border crossings and legs for very long routes. A stitched route is smoothed in full (`refine = "full"`, the default) or round its gates and wherever it leaves the mesh only (`"borders"`, what the route you follow uses); `Gates.Polish` searches one 700 yd stretch again |
| `Search.lua` | 1274 | A* over polygons, funnel smoothing, climb and comfort rules, lift rides (board points within 12 yd of a shaft and 3 yd of a stop's height; a ride costs its expected time from `Transport.LiftSecs` at 7 yd/s), wrapper `Search.Find` |
| `Api.lua` | 408 | Public API, tracked routes, current route, events |
| `Transport.lua` | 839 | Trip planner (rides, flights, portals), trip following |
| `tools/Audit.lua` | 121 | Checks a path against the mesh |
| `tools/Overlay.lua` | 891 | Draws routes, dots, mesh, player arrow on the maps |
| `tools/Test.lua` | 399 | The waypoint path and the route switches |
| `tools/Nav.lua` | 914 | Autopath: destination, planning loop, status line, pin handling |
| `tools/Goals.lua` | 440 | Goals besides the pin: `/gn way`, corpse route (with loose background pre-caching, `opts.corpsePrep` and `GrandNavigatorDB.graveyards`), arrival distance, tolerance, tracker line |
| `tools/QuestieData.lua` | 114 | `GN.QDB`: reads QuestieDB's public library (quest givers, objectives, NPC spawns) with every shape checked |
| `tools/Quest.lua` | 311 | Follows the focused quest when no other goal is set |
| `tools/Services.lua` | 245 | `/gn near`: nearest repair vendor, inn, flight master and so on |
| `tools/Theme.lua` | 50 | Picks the theme of the search box (see `ThemeKit.lua`) |
| `tools/Spotlight.lua` | 383 | `/gn find`: the search box for NPCs, enemies, rares, services, ammo vendors and places |
| `tools/Arrow.lua` | 410 | Direction arrow on the screen |
| `tools/Beacon.lua` | 249 | On-screen chevron that points along the route (`/gn beacon`), and `BeaconTarget` for companion overlays such as Grand Radar; saved options `beacon`, `beaconHud`, `beaconRadius`, `beaconAlpha` |
| `tools/Party.lua` | 235 | Arrows on the party members' portraits |
| `tools/Menu.lua` | 215 | Minimap button (`GrandNavigatorMinimapButton`, FlareUI drawer compatible; left-click Options, right-click Quick Menu) and the short right-click menu (`/gn menu`, arrow right-click): arrow and silent mode toggles, options page, reports, tests |
| `tools/UI.lua` | 240 | The widgets of the options page, in the style of Grand Compass HUD: headings with a rule, check boxes, sliders with a typed value, cycle buttons, tooltips |
| `tools/Options.lua` | 246 | The options page in the game's Options under AddOns: the arrow, the beacon, trips, the frame guard and tools in three columns; `/gn options` |
| `media/arrow_*.tga` | - | Sprite sheets for the arrow (classic, dart, chevron, circle): 1024 x 1024, slots of 128 px, 7 per row (the art is 896 px wide at the top left), 48 frames used, 7.5 degrees apart, frame 0 pointing down the screen, counter-clockwise, frame 24 straight ahead |
| `tools/Debug.lua` | 865 | `/debug`, `/diag`, walk recorder, memory report, status lines |
| `tools/Commands.lua` | 683 | `/gn` slash commands (`GN.Commands` is the table) |
| `tools/AutoTest.lua` | 5300 | Unified in-game & offline test suite |
| `tools/Bar.lua` | 295 | Action bar |

The data addons (`GrandNavigator_Data_*`) are load-on-demand: four of them, so the AddOns list shows the main addon and four entries under it. The client reads a whole addon in one call that a job cannot split, so `Preload.lua` asks for the player's continent (its tiles and the gate table) when the player enters the world, while the loading screen is up; if that is off, or a route reaches another continent, the main addon loads the addon when a tile of it is first needed (`Mesh.LoadMap`, `Gates`).

## 4. Data addons

| Addon | Content | Size |
|---|---|---|
| `GrandNavigator_Data_EK` | Navmesh tiles of the Eastern Kingdoms, one file (`B<r>_<c>.lua`) per block of 12 x 12 tiles, 10 files | about 40 MB |
| `GrandNavigator_Data_KA` | The same for Kalimdor, 14 files | about 55 MB |
| `GrandNavigator_Data_ZI` | The same for Zephras Isle, 2 files | about 1.5 MB |
| `GrandNavigator_Data_Gates` | Gate table: crossings between neighbouring tiles and the precomputed walking legs between gates | 5.8 MB |

All of this is about 117 MB on disk. The floor anchors (`AnchorsData.lua`) and the transport table (`TransportData.lua`, flight masters and legs, boats, zeppelins, trams, lifts, portals, timetables, 20 KB) are generated files of the main addon. Every block file records the build number and the recipe hash it came from, and `Regions.lua` repeats both. The data is generated offline by tooling that is not part of this repository, which holds the output only.

**Tile format (version 1).** A tile is Base64 text of a zlib stream. The stream holds varint counts, delta-coded vertices (x and y in 1/2000 of a tile, z in half-yard steps), polygon vertex counts and flags, shared vertex indices, internal links with their portal edges, cross-tile links, and one-way drops (at most 13.4 yd, below the height where fall damage should start) with their ledge and landing points. The local `decode` function in `Mesh.lua` reads them in that order.

## 5. Modules

### 5.1 Core

- `GN.Run(fn, done)` runs `fn` in a coroutine and resumes it every frame for `GN.FrameBudget(base)` milliseconds, where `base` is what the frame costs without the jobs (measured from each frame's length minus the jobs' own time, in `GN.AccountFrame`). With the frame guard on (the default, `GN.GuardOn()`) the jobs together take `GN.JobShare()` of that (two fifths, which is over the cap from 150 fps down), between `GN.minBudget` (1 ms) and `GN.budget` (2.5 ms). A hitch (a frame that ran over what the game and the jobs usually take by more than half again and `GN.hitchSlack` ms, while a job ran) halves the scale on the next budgets (not below `GN.hitchMin`, and never below `GN.hitchFloor` ms) and the scale comes back by `GN.hitchRecover` a frame. `GN.Strained()` is true while the scale is cut or the game runs under 30 fps. The searches are jobs of the one scheduler, so they share the budget and take turns. With the guard off the older rule holds: the jobs top the frame up to `GN.targetFrame` (20 ms, 50 fps), or take `GN.shareOfFrame` (a fifth) of a frame that is already longer. A job never gets more as it ages: a long search is better than a stutter. Limits on a job count its own work (`GN.work()`), not the time spent waiting for frames. `GN.Mark(name)` names the phase running, `GN.prof` keeps slice lengths by phase, frame lengths with and without a job, per-frame handler costs (`GN.Timed`, `GN.Tally`) and data addon load times; `/gn auto` prints it. `GN.Slice()` is the yield point and does nothing outside a job. The runner serves jobs round-robin so a long search cannot starve a short one. `GN.Cancel(job)` drops a job; `GN.RunSync` runs a function to completion without yielding.
- `GN.PlayerWorld()` returns the player's map, x, y through `C_Map`. `GN.World(uiMap, u, v)` converts a map position. `GN.Zone` formats a world point as map coordinates.
- `GN.Vec`, `GN.VecInv`, `GN.Calibrate`, `GN.CalibrateOn` convert between world offsets and east/north offsets. The first axis frame is the expected one; calibration compares it against the client's own map orientation and keeps the best match.
- `GN.DB()` returns the saved table with its sub-tables created. `GN.Log(kind, record)` appends an audit record to a ring of 80.
- `GN.On(event, fn)` registers a handler on one event frame for the whole addon. `GN.Dispatch` calls each handler in `pcall`, so a handler that raises an error does not stop the handlers after it.
- **Error guard (section 5.1.1).** `GN.Fail(name, err)`, `GN.Guard(name, fn)`, `GN.Timed(name, fn)` and the job runner turn Lua errors into a chat line plus a record that `/gn errors` lists.
- `GN.Finite(v)`, `GN.GoodNumber(v)` and `GN.GoodXY(x, y)` say whether a value is a real number (not NaN, not infinity, not a secret value); every public entry point checks its input with them. `GN.Restricted()` is true in combat or in an instance, where the client hides positions and returns secret values. `GN.IsGhost()` and `GN.Facing()` read the unit state through `pcall` and answer `false` / `nil` when the client hides it.

#### 5.1.1 Error guard and secret values

- Every function the client calls on its own (event handlers, `OnUpdate` scripts, hooks, slash commands) runs inside `pcall`: `GN.Dispatch` for events, `GN.Timed` for per-frame handlers, `GN.Guard` for hooks and callbacks, the job runner for jobs and their `done` callbacks, `GN.Cmd` for slash commands. A job cannot use `pcall` around a yield in Lua 5.1, so the runner wraps each resume and `GN.PCall` is used where a job must catch an error.
- A caught error goes to `GN.Fail(name, err)`. It is counted (`GN.errorCount`), kept in `GN.errors` (the last 20 different ones, with the count of each), written to `GrandNavigatorDB.errors` (the last 10, so the next session can show them), and printed to chat once per minute per distinct error as `error in <name>: <message> (/gn errors lists them)`. `/gn errors` lists them, `/gn errors clear` empties the list, `/gn status` and `/gn bad` include them.
- Public API calls (`GrandNavigatorAPI.*`) check their arguments and answer with a reason (`bad_args` and so on); the code that runs after the check is still inside the guards above, so an unexpected failure shows up in chat and the caller's callback still receives a result with `reason = "error"`.
- Secret values: in combat and instances the client returns values that raise an error when compared, used in arithmetic or indexed. GN never reads a client number without passing it through `GN.Finite` / `GN.GoodNumber` (which test `issecretvalue` first), never compares unit state directly (`GN.IsGhost`, `GN.Facing`), and plans nothing while `GN.Restricted()` is true. The automatic tests (the `options` group) and the offline checks feed NaN, infinity, text, tables, functions and far-outside-the-world values to every public call and every slash command.

### 5.2 Mesh

Decodes tiles on demand (inside a job, yielding every few thousand items), keeps up to `Mesh.maxTiles` (14) decoded tiles, counted over all maps, with a least-recently-used cache (a tile stores its links as neighbour ids and, for the shared edge, two vertex ids `ea`/`eb`; `Mesh.Portal(t, k)` gives the edge's coordinates and end heights, and the few links whose edge is not a polygon edge keep explicit points in `xp`; the spatial buckets `Mesh.Buckets(t)` are built on first use), and answers geometric questions: `Mesh.Candidates(map, x, y, z, snap, all)` lists the polygons under a point with their heights, and also the nearby ones (within `snap`) when nothing under the point is within `Mesh.OFF_LAYER` (3 yd) of the requested height, `Mesh.Height` interpolates height by fan triangulation (exact on every edge, so neighbouring polygons agree), `Mesh.Layers` groups candidates by height, `Mesh.Hard` and `Mesh.Steep` classify slopes, `Mesh.Cliff` flags wall-like triangles, `Mesh.IsPocket` finds walkable patches that cannot be walked into (the ground under a city floor).

**Bridges (`Bridges.lua`).** Patches to the precomputed mesh: a thin four-corner polygon laid across a gap that the data left out and that other navigation addons walk across (an 11 yd stretch in Felwood, a canal edge in Stormwind). `Mesh.AddBridges(map, list)` registers them; `decode` appends each one to its tile as an extra polygon, linked both ways to the two polygons it joins by explicit portals. A bridge records the centres of those two polygons and is skipped when they are not where they were (new data), so a stale patch cannot do harm. The file is generated offline (do not edit): a bridge exists for each hole where the two ends are on polygons of one tile at about one height, at most 14 yd apart, with no polygon of any slope between them. Gaps of another kind (a steep run, another layer) get no bridge. 34 bridges.

Pins (`Mesh.Pin`, `Mesh.Unpin`) protect the tiles a running search uses from eviction. A decode in progress is claimed in `pending`; other jobs wait for it, and a claim older than 6 seconds is dropped because a decode that raised an error cannot release its claim.

- `Arrow` draws one texture on the screen. `Arrow.Compute` (the maths from player position, facing and the line) and `Arrow.Ease` (smooth turning) and `Arrow.Fade` (a steady-rate fade between bright and the dim look, FADE_OUT 1.2 s going dim, FADE_IN 1.0 s coming back; `Arrow.Compute` only says whether the aim is behind) are plain functions that accept any input and return `nil` when it is unusable. `Arrow.Compute` also returns why it shows nothing (`Arrow.WHY`). A passing reason (no position, no facing, another map) keeps a shown arrow up for `Arrow.GRACE` = 3 s (`Arrow.Holds`); meant reasons (off, no goal, carried, combat/instance) hide it at once. The reason is kept in `Arrow.why` and printed by `/gn info`. `Arrow.Center` saves a centred place. `Menu.Open` always uses `UIParent` as the menu owner so the menu survives the arrow hiding. The shape is `flat` (the rotated minimap arrow) or a sprite sheet: `Arrow.Frame(rel)` picks the frame nearest to the aim, `Arrow.TexCoords(i)` its slot (pulled in half a texel); the texture is swapped only when the shape changes (`paint`). The sheets are light grey with a dark outline so `SetVertexColor` tints them; they are 1024 x 1024 because the client wants power-of-two textures. `trace` writes every change of the arrow's state (shown, held, hidden and why) to `arrowLog` (40 lines, saved), and `Nav.Stop` records who stopped the route (`Nav.lastStop`), both printed by `/gn info`.

- `Party` (tools/Party.lua) draws one small arrow per party member (party1 to 4) on the member's portrait, in the class colour and a chosen size (`Party.SCALES`: small 70%, medium 100% default, large, huge of the portrait's width, 14 to 72 px), with the shape chosen for the route arrow (nearest frame). Positions come from `GN.UnitWorld` (`C_Map.GetPlayerMapPosition` for the unit on the player's map and the maps above it) so the bearing uses the same world frame and `Arrow.Angle` as the route arrow. `Party.Target` finds the tile (FlareUI's `FlareUI_Party1` to 4, else `PartyFrame.MemberFrame1` to 4) and only reads and anchors to it. Nothing is drawn in a raid, while `GN.Restricted()` is true, or for a member who is offline or not placed on the player's map. `Party.Members` and `Party.Context` are the two reads of the client, replaced by the tests.

## 6. Saved variables (`GrandNavigatorDB`)

The full table of keys, with what writes each and how large it gets, is in `docs/REFERENCE.md`. In short: `log`, `walks`, `paths`, `anchors`, `opts`, `dest`, `taxi`, `taxiSeen`, `floorMemo`, `errors`, and the text of the last `debug`, `diag`, `bad`, `auto`, `autoPartial` and `suite` reports.

## 7. Performance and memory

- A decoded tile costs about 7 MB of Lua memory in dense areas (9.4 MB before 2026-12-04); the cache holds 14 over all maps. `/gn cache N` changes the cap.
- Search work is frame-sliced (see `GN.FrameBudget`): at most 2.5 ms per frame, whatever the age of the search; every loop of a job calls `GN.Slice` often enough that a frame runs over by well under a millisecond (the longest stretch without one is the client loading a data file, which is why the data is loaded during loading screens). A search is bounded by `limit` steps and `maxMs` (25 s of its own work, not of waiting).
- Road tiles cost 16 KB each once decoded.
- `GN.AddonMemory()` reports the memory of GN's own addons. `collectgarbage("count")` reports all addons together.

## 8. Testing

- **Offline.** The addon files can also be loaded against a stubbed client outside the game, where regression routes, trip plans and the suite cases run; this is maintainer tooling and not part of this repository.
- **Automatic, in game and offline.** `tools/AutoTest.lua` holds the automatic tests (`/gn test`, the Tests button). A test is a function run in its own coroutine inside a job, so it can wait for frames; a crash or a failed check is recorded and the next test runs, and every test's cleanup restores what it changed. The nav tests replace `GN.PlayerWorld` and the speed functions with a simulated player, walk it along the planned line and check that the autopath follows, repairs, waits while carried, cancels and times out. The same file runs outside the game with a simulated clock. See `docs/TEST_KIT.md`.
- **Static and fuzz checks** (maintainer tooling, not part of this repository): syntax, unused locals, functions nobody calls, global writes at load, garbage into every public call and slash command, memory and load time per file, and a check that every command, API call, saved option and module is documented.
- **In game.** `/diag` checks the client API, data, position source and projection. `/gn test` runs the unified fast regression + edge-case suite with a compact copyable report.

## 9. Known gaps
- A route whose walk is far longer than the straight line (a pin behind a lake or ridge, e.g. Chillwind Camp to a spot 865 yd away that needs a 2,475 yd walk) costs about 120k search steps: the straight-line estimate points into the obstacle, so the search fills most of the corridor. Weighted estimates, a tile-chain estimate and the precomputed shortcuts were tried offline (2026-12-04); none cut the steps by more than 20% without lengthening the route. A finer precomputed patch graph (about 130 yd cells instead of 533 yd tiles) would give a narrower corridor and is the remaining option.

- Steep ground and pits are avoided on purpose (decision 2026-12-05, from a play test of the Felwood pit at (-9288, 296): walkable but uncomfortable). Runs of steep polygons over `MAX_STEEP_RUN` (20 yd) are refused, and a goal in a closed pit is reached by a jump from the rim when the pit is at most 10 yd deep and the rim within 15 yd (`Search.AddJump`), otherwise it routes to the rim (`Mesh.Enclosed`). Other engines walk these; the benchmark counts long 4 as a GN failure.
- Nethergarde Keep to Lakeshire Pass is slow to plan.
- A route near Menethil Harbor is drawn offset against OpenMap's art; the cause is not settled.
- Horde-side docks and zeppelins have open issues.
- The road list omits generic dirt roads.
- Climbing and comfort constants (`STEEP_UP`, `CLIMB_GAIN`, `HARD_COST`, road detour) were tuned on a small set of routes and need more play testing. An A/B run on the 50 gate routes (2026-12-05) changed one constant at a time: road detour 0.3 and 0.8, heuristic weight 1.0, comfort cost 1.3 and 2.2. None was better than the current values on length, turns, steps and time together (section 8, `docs/REFERENCE.md` section 6).
- Floor detection is a heuristic and is wrong when a player enters a stacked area by a route the mesh does not connect.
- `Mesh.Tile` cannot release a decode claim when a decode errors inside a coroutine; waiters time out after 6 seconds.

## 10. Review log (2026-12-02)

Found and fixed in this review:

| Where | Problem | Fix |
|---|---|---|
| `tools/Overlay.lua` | `failed` was assigned as a global, so the overlay's error flag was visible to (and changeable by) every addon | declared as a file-local |
| `tools/Commands.lua` | two `C.suite` definitions; the later one (five-route printout) replaced the one that opens the Suite window | the printout is `/gn quick`; the Suite window opens with `/gn test suite` |
| `Floor.lua` | `state.wasOff` was read but never set; returning to the mesh without moving 0.4 yd kept stale hypotheses | set when the player is off the mesh |
| `tools/Nav.lua` | called `GN.PlayerWorld()` twice through `select`, with a nil error when the position was unavailable; pin diagnostics ran and printed on every pin | single call; diagnostics only while `/debug` is on |
| `Api.lua`, `Mesh.lua`, `Coarse.lua`, `Core.lua`, `Nav.lua` | stale comments (heuristic weight, tool names, saved variable list, slope message), a duplicate table key, a dead local, a leftover `* (1 - 0)` | corrected |
| `Floor.lua` | unused local `layersOf` | removed |

Still open: the items in section 9.
