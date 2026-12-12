# Grand Navigator architecture

This document describes every part of the addon: what it does, what it exposes, what it depends on, and what is known to be weak. It matches version 0.2.0 on client 1.60.1 (build 71139, Interface 16001).

## 1. What the addon does

Grand Navigator (GN) plans routes over a navigation mesh that was precomputed offline. A route is a list of points that all lie on walkable ground, with the floor (layer) of each point known. GN draws routes on the minimap, the World Map and OpenMap, plans multi-leg trips that use flight paths, boats, zeppelins, the Deeprun Tram and portals, and offers a public API for other addons. A set of test and debug tools ships with it and is described in `TEST_KIT.md`.

```
 click or pin ──> Nav ──> Transport.Trip? ──> Api.Route ──> Search.Find ──┬─> Coarse (tile graph, reachability)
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
| `Core.lua` | 561 | Namespace, job runner, error guard, positions, axis calibration, events, saved data, log |
| `Mesh.lua` | 865 | Tile decoder, polygon geometry, candidate lookup, closed-pocket test |
| `Bridges.lua` | 254 | Generated patches to the precomputed mesh (see 5.2) |
| `Regions.lua` | 6 | Which region data addon holds which block of tiles (generated) |
| `Anchors.lua` | 79 | NPC and player floor anchors |
| `Floor.lua` | 274 | Layer detection for the player, floor memory across a `/reload` |
| `Coarse.lua` | 289 | Per-tile patch graph: instant reachability, corridors |
| `CoarseData.lua`, `CoarseVerts.lua` | data | Generated offline |
| `RoadData.lua` | data | Painted road coverage per tile (generated) |
| `TrailData.lua` | data | Where players walk in 46 tiles (the six capitals, the ground round some of them and a few other places), per tile (generated, same format as `RoadData.lua`) |
| `Roads.lua` | 64 | Decodes road coverage, gives a cost factor |
| `Gates.lua` | 242 | Precomputed tile-border crossings and legs for very long routes |
| `Search.lua` | 1065 | A* over polygons, funnel smoothing, climb and comfort rules, wrapper `Search.Find` |
| `Api.lua` | 408 | Public API, tracked routes, current route, events |
| `Transport.lua` | 839 | Trip planner (rides, flights, portals), trip following |
| `tools/Audit.lua` | 121 | Checks a path against the mesh |
| `tools/Overlay.lua` | 891 | Draws routes, dots, mesh, player arrow on the maps |
| `tools/Test.lua` | 519 | Test mode: waypoints, click handling |
| `tools/Nav.lua` | 842 | Autopath: destination, planning loop, status line, pin handling |
| `tools/Goals.lua` | 440 | Goals besides the pin: `/gn way`, corpse route, arrival distance, tolerance, tracker line |
| `tools/QuestieData.lua` | 114 | `GN.QDB`: reads QuestieDB's public library (quest givers, objectives, NPC spawns) with every shape checked |
| `tools/Quest.lua` | 311 | Follows the focused quest when no other goal is set |
| `tools/Services.lua` | 245 | `/gn near`: nearest repair vendor, inn, flight master and so on |
| `tools/Places.lua` | 344 | What the radar marks: NPC grid per continent (read in a job), which quests a giver offers you now, the quest log's turn-ins and objectives, the four switches |
| `tools/Arrow.lua` | 410 | Direction arrow on the screen |
| `tools/Party.lua` | 235 | Arrows on the party members' portraits |
| `tools/Radar.lua` | 1221 | The radar's display engine: cells, fill and wall rectangles, mask, route, settings; knows nothing of navigation |
| `tools/RadarSource.lua` | 423 | The radar's only link to navigation: player place, walkable surface, walls, unwalkable rectangles, routes |
| `tools/RadarMarks.lua` | 166 | Icons, objective diamonds and short names on the radar, from `Places.Near` |
| `tools/RadarPanel.lua` | 117 | The radar's settings window: live-preview sliders |
| `tools/Menu.lua` | 249 | The right-click menu (arrow, minimap, `/gn menu`): every bar tool, style, look, switches, arrow settings |
| `media/mark_x.tga` | - | The drawn red X at the end of a radar route: 64 x 64, 32 bit with alpha, an illustration made with an image generator for this add-on, cut out and scaled; drawn as one texture at about 28 px (`Radar.MARK_PIXELS`) |
| `media/radar_line.tga` | - | The strip the terrain lines are drawn from: 8 x 32, white, alpha across the width a Gaussian core (20% of the half width) inside a glow (38%, 62% of the half width), 0 at the edges (computed, no input data) |
| `media/radar_mask.tga` | - | The radar's soft round mask: 256 x 256, white, alpha 1 inside 55% of the radius falling to 0 at 98% (computed, no input data) |
| `media/arrow_*.tga` | - | Sprite sheets for the arrow (classic, dart, chevron, circle): 1024 x 1024, slots of 128 px, 7 per row (the art is 896 px wide at the top left), 48 frames used, 7.5 degrees apart, frame 0 pointing down the screen, counter-clockwise, frame 24 straight ahead |
| `tools/Debug.lua` | 865 | `/debug`, `/diag`, walk recorder, memory report, status lines |
| `tools/Commands.lua` | 683 | `/gn` slash commands (`GN.Commands` is the table) |
| `tools/Suite.lua` | 430 | In-game suite of hard routes |
| `tools/AutoTest.lua` | 4462 | Automatic tests, run in game and outside it |
| `tools/Bar.lua` | 295 | Action bar |

The data addons (`GrandNavigator_Data_*`) are load-on-demand. The main addon loads them through `C_AddOns.LoadAddOn` when a route needs a region.

## 4. Data addons

| Addon | Content | Size |
|---|---|---|
| `GrandNavigator_Data_EK` | NPC spawn heights used as floor anchors (Eastern Kingdoms) | 24 KB |
| `GrandNavigator_Data_EK_<r>_<c>` | Navmesh tiles of one 12 x 12 block of tiles, Eastern Kingdoms | 4 KB to 8 MB each |
| `GrandNavigator_Data_KA_<r>_<c>` | The same for Kalimdor | 4 KB to 12 MB each |
| `GrandNavigator_Data_Gates` | Gate table: crossings between neighbouring tiles and the precomputed walking legs between gates | 5.8 MB |
| `GrandNavigator_Data_Transport` | Flight masters and legs, boats, zeppelins, trams, lifts, portals, timetables | 20 KB |

All of this is about 99 MB on disk. Every `Block.lua` records the build number and the recipe hash it came from, and `Regions.lua` repeats both. The data is generated offline by tooling that is not part of this repository, which holds the output only.

**Tile format (version 1).** A tile is Base64 text of a zlib stream. The stream holds varint counts, delta-coded vertices (x and y in 1/2000 of a tile, z in half-yard steps), polygon vertex counts and flags, shared vertex indices, internal links with their portal edges, cross-tile links, and one-way drops with their ledge and landing points. The local `decode` function in `Mesh.lua` reads them in that order.

## 5. Modules

### 5.1 Core

- `GN.Run(fn, done)` runs `fn` in a coroutine and resumes it every frame for `GN.FrameBudget(base)` milliseconds: the jobs top the frame up to `GN.targetFrame` (20 ms, 50 fps), or take `GN.shareOfFrame` (a fifth) of a frame that is already longer, between `GN.minBudget` (2 ms) and `GN.budget` (5 ms), where `base` is what the frame costs without them (measured from each frame's length minus the jobs' own time). A job never gets more as it ages: a long search is better than a stutter. Limits on a job count its own work (`GN.work()`), not the time spent waiting for frames. `GN.Mark(name)` names the phase running, `GN.prof` keeps slice lengths by phase, frame lengths with and without a job, per-frame handler costs (`GN.Timed`, `GN.Tally`) and data addon load times; `/gn auto` prints it. `GN.Slice()` is the yield point and does nothing outside a job. The runner serves jobs round-robin so a long search cannot starve a short one. `GN.Cancel(job)` drops a job; `GN.RunSync` runs a function to completion without yielding.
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

### 5.3 Regions and Anchors

`Regions.lua` is generated. `Anchors.lua` registers NPC spawn heights per creature id. When the player opens a vendor, trainer, quest giver, flight master or bank, `Anchors.Interact` finds the nearest spawn of that creature within 28 yd and tells Floor the player's height is that spawn's height within 4.5 yd. Players can add anchors with `/gn anchor`.

### 5.4 Floor

The client gives no player height. `Floor.Update` follows a set of hypotheses (one polygon per layer under the player). While the player moves, each hypothesis is followed along the mesh with a bounded breadth-first search; hypotheses with no link to the new position are dropped. A jump of more than 70 yd, a map change or an empty hypothesis set resets them. Anchors narrow the set. When more than one layer remains, `Floor.Prefer` picks the highest layer whose connected patch holds at least 120 polygons, because ground under cities and roofs is a worse guess. State is exposed through `Floor.state` and `API.Player()`.

### 5.5 Coarse

One node per connected walkable patch inside a tile (up to 8 per tile), one edge per pair of patches joined across a tile border. `Coarse.Path` returns a chain of nodes or a reason (`disconnected`, `off_graph`), `Coarse.Corridor` widens a chain into a set of allowed tiles, `Coarse.NodeDist` serves the trip planner. A node lookup that is not an exact hit is not cached.

The graph is a hint. `Search.Find` double-checks a "disconnected" verdict with a bounded real search before reporting a goal as unreachable.

### 5.6 Roads

`RoadData.lua` holds, per map and tile, 128 x 128 cells of road paint level (0 to 63) as run-length coded Base64. Row 0 is the north edge and column 0 the west edge. `Roads.lua` decodes a tile into a 16384-byte string the first time it is asked. `Roads.Factor(map, x, y)` returns `1 + DETOUR * (1 - coverage / 63)` with `DETOUR = 0.5`, so bare ground costs 50 percent more than a full road, and 1 for maps without road data. With roads on, `Search` raises the heuristic weight to `Roads.HW` (1.5).

`TrailData.lua` has the same layout for those 46 tiles: a cell that 3 to 9, 10 to 49 or 50 or more distinct players have walked has level 16, 28 or 40. `Roads.At` returns the larger of the road level and the trail level, so bare ground costs `Roads.DETOUR` more than a walked path (a walked path is never as cheap as a painted road: level 40 of 63). Heights are not kept, so the discount applies on every floor at that spot.

The road list covers named road textures. Generic dirt tracks are not on it, so many roads in Elwynn carry no preference.

### 5.7 Gates

For each map a graph of gates (points where walkable ground crosses a tile border) with the precomputed walking length between every pair of gates of a tile, and the precomputed path for each pair. `Gates.Plan` runs A* over that graph and returns a chain of tiles and gates. `Gates.Route` stitches a route: a real search from the start to the first gate, the precomputed legs, a real search from the last gate to the goal, then two passes of window-wise re-searching that replace stretches that are clearly shorter. A chain whose first or last stretch cannot be walked has that gate banned and is retried up to six times.

### 5.8 Search

`findOnce(map, from, to, opts)` is A* over polygons, with edge costs measured between portal midpoints and a heuristic of straight distance times `hweight`. It then pulls the corridor taut with a funnel pass so every point lies on the mesh. Rules built into the cost model:

- Water costs `SWIM` (3) per yard. Falls follow the one-way drop table and cost the fall time at gravity.
- Ground of 40 degrees or more (`Mesh.Hard`) costs `HARD_COST` (1.6) times, or `opts.comfort`.
- Steep polygons are down-only unless the climb is gentle enough for stairs and ramps, in which case entering them costs `STEEP_UP` (2.5) times. A route may use at most `STEEP_LOOSE` (20 yd) of rise inside one run of steep polygons (50 degrees and more; ground of 40 to 50 degrees is walkable and only costs `HARD_COST`); longer runs are banned and the search repeats.
- Steep climbs that cannot be walked (2026-12-11, Stranglethorn Cape, seen in game): the run limit only compared the heights of the edges a run was entered by, so one big steep polygon was a free climb of any height. After a route is found `Search.SteepRisk` walks along it and looks for a steep polygon that itself spans more than `STEEP_SAFE` (4 yd). If it finds one, one more search runs (`steepUp` set, `strictSteep`: steep polygons over 4 yd are refused; at most 15000 steps and 4 s) and its route replaces the first when it is complete and at most `STEEP_DETOUR` (4) times as long; otherwise the first route stays and carries `steepRisk = true`, which Nav tells the player in chat and in the status line.
- Roads multiply cost per yard by `Roads.Factor`.
- Smoothing (the last pass of a route, `finish`): the funnel leaves the zigzag of the corridor, and the search's cost for a corridor is only an estimate (one entry point per polygon), so a corridor can be 5 to 10% longer than a straight line through the same ground. A route point is dropped when the straight line to a point up to `Search.LOOK` ahead stays on walkable ground, followed sample by sample: a corridor polygon, or any other polygon that is no cliff, steep, hard or water, within `Search.STEP_DZ` of the height the walker is at. (An earlier version compared the ground with the line between the two end points; a hollow between them refused every shortcut.)

`Search.Find` is the wrapper every caller uses:

1. `opts.steepUp` set: run `findOnce` once.
2. Over 600 yd apart with coarse data: ask `Coarse.Path`. No chain with a bounded real search that also fails means `unreachable`. A bounded search that merely runs out of steps or time falls through to a full search without the tile graph.
3. A chain exists: for routes over 3500 yd straight, or where the gate plan is more than 2.2 times the straight distance, `Gates.Route` answers. Otherwise the corridor search runs with rings of 1 and 3 tiles. A corridor route with more than 4 climbs is compared against a search with no corridor and 3 times the step limit.
4. The down-only search runs first (ban loop included, step limit 6000 + 30 per yard of straight line). A complete route no longer than `CLIMB_GAIN` (2.5) times the straight line is returned at once, since a climbing route cannot be shorter than the straight line. Otherwise one climbing search runs (no ban loop); the down-only route (limit sized to the climbing search) wins unless it is longer than `CLIMB_GAIN` times the climbing route, and a climbing route that stands is searched again with its steep runs banned and marked `climbed`. A result stopped by its step or time limit carries `limited`; the autopath retries such a search once with 600000 steps before reporting the pin as cut off.


5. A second opinion (`Search.SECOND_STEPS`, `SECOND_YD`): the search puts each shared edge's cost point where the line to the goal crosses it, which leans toward a few big polygons and can choose a corridor 4 to 6% longer than a straight walk over small ones (Azurelode Mine to Southshore left 90 degrees off the goal: 719 yd against 687). A finished route from a cheap search (at most 12000 steps in all stages, ends within 1500 yd, not a corridor search) is therefore searched again with the edge's middle as the cost point (`opts.midEdge`); both finished lines are costed the same way (`Search.PathCost`: length times the road premium and the hard-ground or swim factor, sampled every 6 yd) and the line that costs at least 1% less stands (`r.second`). On the 50 benchmark routes the middle rule alone was up to 11% longer on some and shorter on others; taking the cheaper never loses. `opts.single` turns it off.

6. Goals in water (`SHORE_YARDS` 45, `SHORE_EXTRA` 60, `SHORE_MAX` 6 in `ends`): a goal with no height whose polygons are all water also takes the nearest dry, non-steep, non-cliff polygons within 45 yd as goals, each costing its distance at the swim cost plus 60 yd. A quest spot in the water under a wall is then reached on the shore above it; the swim round the headland wins only when the walk is more than 60 yd dearer. The result carries `shore` (yards from the route's end to the goal) and `Nav` ends the route there as it does for a pin that cannot be reached.

Options: `allow`, `ban`, `noCoarse`, `noGates`, `maxMs`, `limit`, `steepUp`, `nearest` (route to the closest reachable point and report `partial`), `comfort`, `roads`, `hweight`, `inset`, `swim`, `cliffs`, `drops`, `noWater`, `fromPolys`, `toPolys`.

### 5.9 Api

The public surface, version 1. See the header of `Api.lua` for each function. `API.Route` and `API.RouteSync` plan a route (the first needs a callback, the second blocks). `plan` bounds the step count by distance, starts from the floor `Floor` estimates, runs `Search.Find`, audits the result and logs it. `API.Track`, `API.Aim` and `API.Untrack` keep a route fresh while the player moves; a tracked route is replanned when the player is more than 14 yd off it, at most every 2.5 seconds. Revision 2 (additive within version 1) adds `API.Current` (a copy of `Nav.dest` and `GN.lastRoute`, with the trip being followed), `API.Aim()` for Grand Navigator's own route, `API.Go`/`API.Stop`, the events `route`, `destination` and `arrived` (fired from `Nav.lua` through `API.Fire`, handlers in `pcall`), `API.Trip` (a plain-table form of `Transport.Check`, built in `Transport.lua` by `T.CleanTrip`), `API.CanWalk` (the coarse tile graph), `API.ToWorld`/`API.ToMap`, `API.Cancel` and `API.Restricted`. Revision 3 adds `API.SetArrowColor`, `API.GetArrowColor` and `API.ResetArrowColors`: they call `Arrow.SetColor`/`Arrow.Color` (kinds `route` and `direct`, an override table that is held in memory only and falls back to `Arrow.COLOR_ROUTE`/`COLOR_DIRECT`) and `Party.SetColor`/`Party.Color` (one colour or a `function(unit)`, guarded by `pcall`, falling back to the class colour); both read the colour on every update, so a change shows within a tenth of a second. `API.Route` refuses a malformed point (`bad_args`) and a goal on another map (`other_map`). The README has the guide for other addon authors; the automatic tests in the `api` group exercise every call.

### 5.10 Transport

`T.Teleports` lists the casts available now (the Hearthstone and Astral Recall to the bind place the addon learned from `HEARTHSTONE_BOUND`, the mage teleports to the capitals, the druid teleport to Moonglade): the item or spell must be there and within 120 s of ready, and a mage teleport needs a Rune of Teleportation. `T.Plan` adds one arrival stop per cast, reached from the start at the cooldown left plus 15 s. `T.Plan` runs Dijkstra over stops. Walk edges between stops use the straight distance, replaced by `Coarse.NodeDist` or the gate plan length where available. Ride edges (boats, zeppelins, tram, lifts, portals, passages) come from the data addon with expected waits. Flight edges exist only between flight masters the character has discovered; `T.Refresh` records those from `C_TaxiMap.GetAllTaxiNodes` when the taxi map opens (states Reachable and Current), and prints how many are available. The client shows one continent's taxi map at a time, so a continent is assumed fully discovered until it is witnessed (one of its masters is recorded, or its taxi map was opened; `db.taxiSeen`); the plan reports the assumed continents in `assumed`. The planner yields to the frame between Dijkstra steps when it runs inside a job. `T.Trip` runs the plan as a job and replaces each walking estimate with a real search, replanning without any leg the mesh cannot walk. `T.Follow` steps through the legs, calling `Nav.GoTo` for walking legs and showing a status line for rides.

Test switches `noflight`, `nozeppelin`, `noboat`, `notram`, `noteleport` (saved in `db.opts.noTransport`) remove a ride kind from the plan.

### 5.11 tools/Audit

`Audit.Path` samples a path every yard and requires a polygon under each sample at a height a step could climb. It reports samples, off-mesh count and percentage, longest off run and the largest corner height gap.

### 5.12 tools/Overlay

Own frames only: one child of the Minimap and one child of the World Map canvas, plus mesh-view frames. Layers are named point lists (`route`, `draft`, `walk`, `test`). Each layer is drawn with the map it was planned on, so legs on another continent are drawn on that continent's map. On OpenMap's stitched map, points go through `OpenMapAPI.CanvasFromWorldPos`. World-map drawing: each segment is projected to canvas pixels even when an end lies far outside the shown map, then clipped (`Overlay.ClipBox`) to a box 20% larger than the canvas; a segment is dropped only when no part of it is in the box or an end has no position on the map. (Until 2026-12-07 a segment with one end outside was dropped whole, which hid the green ride lines.) The lines' frame sits above the map's area pins (exploration, fog of war, quest blob, scenario blob, highlight, by `GetPinFrameLevelsManager`) and `OpenMapAPI.ArtTopLevel()`, never lower than canvas level + 500, and its level is set only when it changes. The layer's lines are children of the canvas, so they scale with it: the pass runs every 0.1 s, and every frame while the canvas scale, size or shown map changes, so widths and dots are never drawn for a stale scale. `Overlay.PlayerArrow` draws the player's arrow above the route. Every change to a layer is recorded in `Overlay.history` (`/gn why` prints it). If a draw pass raises an error, the overlay stops and prints how to restart it (`/gn overlay`).

### 5.13 tools/Test and tools/Nav

**Radar marks.** `Places` reads QuestieDB's public library (`GN.QDB`) once per continent in a job: every NPC of the player's faction (or neutral) with a quest-giver flag or a service flag goes into a 128 yd grid, at most 8 spawns each. `Places.Near(map, x, y, radius)` answers with a reused list, nearest first, one mark per 6 yd spot (turn-in, then giver, then service, then objective): a quest giver is marked when one of its quests is available (`Places.Available`: not in the log, not done, level and maximum level, a quest more than `Places.TRIVIAL` = 8 levels below you left out, race, class, the quest before it and the quests it excludes), a turn-in where a complete quest in the log is finished, an objective at the spawns of each incomplete objective (`Quest.Points`, at most 50), a service by its kind. The log is read again on `QUEST_LOG_UPDATE` only when its set of quests or their completeness changed. `Radar.Marks` draws them on its own frame, a child of the radar frame that slides with the world like the route frame: client icons at 16 pixels at any zoom, objectives as small gold diamonds, the 16 nearest names in small type, every 0.5 s, after 3 yd of walking or when the zoom, map or `Places.Version()` changes. Marks near the edge of the view fade out. Switches: `radarGivers`, `radarObjectives`, `radarServices`, `radarNames` (default on, `false` when off). Quest givers that are game objects, and quests that need an item to start, are not included.

`Test` handles Ctrl+Shift+click on the minimap, the World Map and OpenMap. In test mode the click adds a waypoint; otherwise `Nav.GoTo` starts an autopath. `Nav` keeps one destination, plans it (checking for a faster trip when the destination is far; a destination on another continent goes straight to the trip planner), trims the drawn line to the player as they walk, repairs a 150 yd stretch when the player leaves the line, replans in full when the repair fails, and reports route state in a status line. A map pin becomes the destination immediately. If the pin cannot be reached on foot, `Nav` routes to the nearest reachable point in the same search and says how far short it ends; arriving there ends the route. A repair searches for the point `Nav.REPAIR` (150) yd along the line from where the player stands, inside a long segment when need be. A search that outlives its watchdog (repair 8 s, trip 60 s, route 90 s) is cancelled; a repair then falls back to a full plan and the others report failure and retry after the player has moved 300 yd. `Search.Find` sets one `deadline` for the whole call, passed to every search it makes. Nothing is planned or repaired while the player is carried (on a flight path, boat, zeppelin or the tram): `Nav` samples the player's displacement every 0.5 s and treats movement faster than 4 yd/s with a walking speed under 1 yd/s, and no fall, as carried, with a 2 s grace. A destination set while carried waits (`waitLand`) and is planned when the player is set down. Stopping a route cancels the trip search, the leg previews and the "calculating" line. The destination survives `/reload`. **Stale lines.** The drawn line is the player's place plus the old plan: a repair (a search of about `Nav.REPAIR` yd joined to the old line) and the easing back to the line (`blendTarget`) never plan the whole route again, so a hook in the first plan can survive them. Every tick (not in combat, not while planning, at most every `Nav.FRESH_EVERY` = 4 s) the local `stale(d, line, off, straight)` compares the line left with a fresh search's likely length: (1) the player is more than `Nav.BLEND` off the line, the pin within `Nav.FRESH_MAX` (500 yd) and the line longer than `Nav.STALE_RATIO` times the straight distance plus `Nav.STALE_YD` (2026-12-05); (2) the pin is 60 to 3000 yd away, the last full search took at most `Nav.FRESH_MS` (1000 ms of its own work, `Nav.job.cpu`, not the wait for frames) and the line is longer than `(max(1, d.baseRatio) + Nav.STALE_SLACK) * straight + Nav.STALE_YD2`, `baseRatio` being the length over the straight distance at the end of that search (2026-12-07, from the Wetlands report: a 1576 yd line for a pin 1334 yd away that a search from the spot did in 1377). Either one starts a full plan (`plan(false)`). When that plan finds nothing shorter the drawn line stays (it is kept if the player is within 3 yd of it and it is at most 4 yd longer than the new route) and the next check waits `Nav.FRESH_BACKOFF` (45 s).

### 5.14 tools/Debug, Commands, Suite, Bar

`Debug` provides `/debug` (recording), `/diag` (self-check report), the walk recorder, and `GN.AddonMemory()`. `Commands` implements `/gn`. `Suite` runs a list of hard routes (walled cities, long walks, flights, boats, tram, water), draws each, times it and asks for a verdict; its log is for pasting. `Bar` is the action bar; each button has a tooltip naming its slash command.

`Menu` is one right-click menu: `Menu.Entries(context)` builds it as plain data (title, button, check, radio, divider, sub), `Menu.Fill` hands that to the client's menu object (`MenuUtil.CreateContextMenu`), and `Menu.Open` falls back to `UIDropDownMenu` on a client without it. Right-click on the arrow (its settings come first) or on the minimap (its own tracking menu is closed first; a switch in the menu leaves the minimap alone) opens it, and so does `/gn menu`. The action bar is hidden once (`opts.barMenu`) because everything on it is in the menu; a checkbox and `/gn bar` bring it back.

### 5.15 tools/Goals, QuestieData, Quest, Services, Arrow

- `Goals` turns a place name or a corpse into a call to `Nav.GoTo`: `/gn way`, `/way` (only when no other addon has registered it), the corpse route (automatic on release as a ghost, walked and never planned as a trip), the arrival distance (`Goals.ARRIVE_DEFAULT` 5), the tolerance (`Goals.OFF_DEFAULT` 8) and the tracker line. Nothing in it searches. A setting equal to its default is not written to the saved variables.
- `QuestieData` (`GN.QDB`) is the only code that touches QuestieDB. It reads the library `LibQuestieDB` (contract 2) when it is loaded and ready and gives `nil, reason` otherwise. Spawn areas are turned into maps with QuestieDB's own zone tables. Every field is type-checked before use.
- `Quest` follows the focused quest. `Quest.Focused()` reads the focus (Questie's tracker, then the game's super-tracked quest), `Quest.Resolve` finds the places (objective while open, turn-in when complete; the game's own quest pins when QuestieDB is absent), and `Quest.Step` runs from a timer (`Quest.EVERY`, 1 s): it sets a goal only when there is none and does not replace a pin, `/gn way`, `/gn go` or corpse run, except at the moment a quest is focused (the focus differs from the one at the last look, `st.seen`): the newest request wins, and the first look after login only notes the focus. It looks again at a quest with no place after `Quest.RETRY` (30) seconds. Arrival is `Quest.ARRIVE` (15 yd). This is the `quest focus` driver of `Nav`.
- `Services` answers `/gn near`: it filters NPCs by service flag (`Enum.npcFlags` masks, which differ by client flavor), faction and name, builds its list in slices over a few frames on first use, keeps it in memory only, and routes to the nearest. `Services.Find(kind, cb)` and `Services.Go` are usable by other code.
- `Arrow` draws one texture on the screen. `Arrow.Compute` (the maths from player position, facing and the line) and `Arrow.Ease` (smooth turning) and `Arrow.Fade` (a steady-rate fade between bright and the dim look, FADE_OUT 1.2 s going dim, FADE_IN 1.0 s coming back; `Arrow.Compute` only says whether the aim is behind) are plain functions that accept any input and return `nil` when it is unusable. `Arrow.Compute` also returns why it shows nothing (`Arrow.WHY`). A passing reason (no position, no facing, another map) keeps a shown arrow up for `Arrow.GRACE` = 3 s (`Arrow.Holds`); meant reasons (off, no goal, carried, combat/instance) hide it at once. The reason is kept in `Arrow.why` and printed by `/gn info`. `Arrow.Center` saves a centred place. `Menu.Open` always uses `UIParent` as the menu owner so the menu survives the arrow hiding. The shape is `flat` (the rotated minimap arrow) or a sprite sheet: `Arrow.Frame(rel)` picks the frame nearest to the aim, `Arrow.TexCoords(i)` its slot (pulled in half a texel); the texture is swapped only when the shape changes (`paint`). The sheets are light grey with a dark outline so `SetVertexColor` tints them; they are 1024 x 1024 because the client wants power-of-two textures. `trace` writes every change of the arrow's state (shown, held, hidden and why) to `arrowLog` (40 lines, saved), and `Nav.Stop` records who stopped the route (`Nav.lastStop`), both printed by `/gn info`.

- `Radar` is four files (`tools/RadarMarks.lua`, below, is the fourth). `tools/Radar.lua` is the display engine and reads nothing of navigation: it draws what a source gives it (`Radar.SetSource`, which refuses a table lacking `Player`, `Hidden`, `Facing`, `Surface`, `Walls`, `Blocked` or `Routes`; the contract is at the top of the file). `tools/RadarSource.lua` is the one source, and the only radar file that touches the mesh, the floor memory or the overlay's route layers. `tools/RadarPanel.lua` is the settings window; it reads and writes `Radar.NUMBERS` settings only. Routes reach the radar through `Source.Routes(map)` (one entry per overlay layer for the map, with its points and colour), so a route from any engine feature that sets an overlay layer is drawn without the radar knowing where it came from.
  The engine's frame is a click-through square child of UIParent (strata LOW, `SetClipsChildren`, `EnableMouse(false)` until `/gn radar unlock`) with a soft round mask (`media/radar_mask.tga`, one mask texture added to every texture the radar draws, so the fade works on fills and walls alike; `/gn radar fade off` takes it off; `/gn info` shows how many textures carry the mask). The world is cut into cells of `Radar.CELL` (64) yd. `Radar.Wanted` lists the cells within the view plus `Radar.AHEAD` yd of the player, nearest `Radar.MAX_CELLS` first. A `GN.Run` job (`runCells`) lays out the missing cells one at a time, the one nearest to where the player will be in `Radar.LOOK_SECONDS` first, asking the source for the unwalkable rectangles (`Source.Blocked`) and the wall segments (`Source.Walls`). `Source.Surface` collects the polygons of `Mesh.Reach` once, indexed by radar cell (found again after `Radar.REACH_YARDS`); `Source.Coverage` tests samples every `radarDetail` yd against the convex polygons of that cell and of the three cells to its east and north (cliff polygons are not ground; one extra row and column of samples lie in the next cell, because the outline of a cell needs them), and keeps the grid of the last cell in the surface, so the fill and the walls of a cell cost one pass over the polygons. `Source.Blocked` leaves out samples in tiles that do not exist and joins runs of unwalkable samples into rectangles (`Source.Rects`). `Source.Walls` is `Source.Outline` of the same grid: the edges between a sample with ground and one without are linked into chains (ground on the left), each chain has its stairs rounded (`Source.WALL_SMOOTH` passes of a three-point average; the chain's ends and its real corners, where a run of `PIN_RUN` samples or more meets another, stay put) and is then straightened to `Source.WALL_TOLERANCE` (0.6 sample, Douglas and Peucker), and islands or holes of `Source.WALL_SPECK` (12) samples round or less are dropped. A cell owns the edges on its east and north sides and inside it, so a wall that crosses a border is drawn once. The walls follow the fill exactly, and there is no line inside open ground (the polygon outline the radar used before drew the long edge of a polygon next to two shorter neighbours as a wall, which put lines through open ground). The grid is a union by construction: where two unwalkable areas touch or overlap they are one region, and the rectangles only divide it (at most `Radar.CELL_FILL` a cell). Fill rectangles lie on whole screen pixels so they do not shimmer; walls are `Radar.WALL_PIXELS` (7) wide rotated rectangles, each `Radar.WALL_EXTEND` pixels longer at both ends, drawn from `media/radar_line.tga` (a bright narrow core inside a dim glow across the width) tinted `Radar.WALL_COLOR`, so one texture a segment gives a soft line. `Source.Blocked` also returns the steep ground (polygons `Mesh.Steep` marks, not covered by a walkable polygon) as a second list, drawn on a third child frame in `Radar.SLOPE_COLOR`. it is part of the cells' key. The arrow's size and a cone of vision (`media/radar_cone.tga`, turned with the player's facing) are settings too. The mesh view (`Overlay.EdgesJob`) is separate and unchanged: it still draws polygon outlines, leaving out edges on a tile border with ground across them (`noSeams`). `Source.Roads` (optional) marks the samples of walkable ground where `Roads.At` is `Source.ROAD_LEVEL` (16) or more and joins them into rectangles, drawn on a child frame between the fill and the slopes in `Radar.ROAD_COLOR`; a map without road data has none. Fill, road, slope and wall opacity are the alpha of four child frames, so a slider moves them at once; the zoom, size, detail and the on/off of fill and walls change the cells' key (`Radar.Key`) and the cells are laid out again after the setting has stayed unchanged for `Radar.SETTLE` seconds. A field is anchored to the world frame and shown at alpha 0 only when complete, then fades in over `Radar.FADE_IN`; nothing is swapped. While you walk only the world frame moves (one call, to a whole pixel). When the radar goes (switched off, hidden, position lost for good) the finished cells shatter over `radarDecay` seconds (`startLeave` / `stepLeave`: a random delay per cell, then fade and drift away from the player; the arrow and cone fade; the cells are then given back and laid out again when it returns). Cells are laid out again when the map changes or the height stays more than `Radar.FLOOR_GAP` (40) yd from the cells' height for `Radar.FLOOR_SECONDS`; a hillside climbed does not. A position lost for under `Radar.LOST_SECONDS` (a zone border) keeps the picture; a flight path hides it without discarding the cells. The route is placed again every 0.5 yd or 0.5 s (a few dozen rectangles). Nothing is drawn while the world map is open, in an instance, or without a position.
- `Party` (tools/Party.lua) draws one small arrow per party member (party1 to 4) on the member's portrait, in the class colour and a chosen size (`Party.SCALES`: small 70%, medium 100% default, large, huge of the portrait's width, 14 to 72 px), with the shape chosen for the route arrow (nearest frame). Positions come from `GN.UnitWorld` (`C_Map.GetPlayerMapPosition` for the unit on the player's map and the maps above it) so the bearing uses the same world frame and `Arrow.Angle` as the route arrow. `Party.Target` finds the tile (FlareUI's `FlareUI_Party1` to 4, else `PartyFrame.MemberFrame1` to 4) and only reads and anchors to it. Nothing is drawn in a raid, while `GN.Restricted()` is true, or for a member who is offline or not placed on the player's map. `Party.Members` and `Party.Context` are the two reads of the client, replaced by the tests.

## 6. Saved variables (`GrandNavigatorDB`)

The full table of keys, with what writes each and how large it gets, is in `docs/REFERENCE.md`. In short: `log`, `walks`, `paths`, `anchors`, `opts`, `dest`, `taxi`, `taxiSeen`, `floorMemo`, `errors`, and the text of the last `debug`, `diag`, `bad`, `auto`, `autoPartial` and `suite` reports.

## 7. Performance and memory

- A decoded tile costs about 7 MB of Lua memory in dense areas (9.4 MB before 2026-12-04); the cache holds 14 over all maps. `/gn cache N` changes the cap.
- Search work is frame-sliced (see `GN.FrameBudget`): about 3 to 5 ms per frame, whatever the age of the search. A search is bounded by `limit` steps and `maxMs` (25 s of its own work, not of waiting).
- Road tiles cost 16 KB each once decoded.
- `GN.AddonMemory()` reports the memory of GN's own addons. `collectgarbage("count")` reports all addons together.

## 8. Testing

- **Offline.** The addon files can also be loaded against a stubbed client outside the game, where regression routes, trip plans and the suite cases run; this is maintainer tooling and not part of this repository.
- **Automatic, in game and offline.** `tools/AutoTest.lua` holds the automatic tests (`/gn auto`, the Auto tests button). A test is a function run in its own coroutine inside a job, so it can wait for frames; a crash or a failed check is recorded and the next test runs, and every test's cleanup restores what it changed. The nav tests replace `GN.PlayerWorld` and the speed functions with a simulated player, walk it along the planned line and check that the autopath follows, repairs, waits while carried, cancels and times out. The same file runs outside the game with a simulated clock. See `docs/TEST_KIT.md`.
- **Static and fuzz checks** (maintainer tooling, not part of this repository): syntax, unused locals, functions nobody calls, global writes at load, garbage into every public call and slash command, memory and load time per file, and a check that every command, API call, saved option and module is documented.
- **In game.** `/diag` checks the client API, data, position source, projection and click hooks. The Suite window runs the hard routes and records the player's verdict.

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
| `tools/Commands.lua` | two `C.suite` definitions; the later one (five-route printout) replaced the one that opens the Suite window, so `/gn suite` never opened it | the printout is now `/gn quick` |
| `Floor.lua` | `state.wasOff` was read but never set; returning to the mesh without moving 0.4 yd kept stale hypotheses | set when the player is off the mesh |
| `tools/Nav.lua` | called `GN.PlayerWorld()` twice through `select`, with a nil error when the position was unavailable; pin diagnostics ran and printed on every pin | single call; diagnostics only while `/debug` is on |
| `Api.lua`, `Mesh.lua`, `Coarse.lua`, `Core.lua`, `Nav.lua` | stale comments (heuristic weight, tool names, saved variable list, slope message), a duplicate table key, a dead local, a leftover `* (1 - 0)` | corrected |
| `Floor.lua` | unused local `layersOf` | removed |

Still open: the items in section 9.
