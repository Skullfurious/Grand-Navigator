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
| `Atlas.lua` | 205 | The radar's atlas: reads the baked walls, ground edges and contour lines (blocks of 64 x 64 yd) |
| `AtlasRegions.lua` | 3 | Which tiles the atlas data addon holds (generated) |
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
| `tools/Radar.lua` | 1178 | The radar's display engine: cells, wall and contour line segments, mask, route, settings; knows nothing of navigation |
| `tools/RadarSource.lua` | 70 | The radar's only link to navigation: player place, the lines of a cell from the atlas, routes |
| `tools/RadarMarks.lua` | 166 | Icons, objective diamonds and short names on the radar, from `Places.Near` |
| `tools/RadarPanel.lua` | 117 | The radar's settings window: live-preview sliders |
| `tools/Menu.lua` | 249 | The right-click menu (arrow, minimap, `/gn menu`): every bar tool, style, look, switches, arrow settings |
| `media/mark_x.tga` | - | The drawn red X at the end of a radar route: 64 x 64, 32 bit with alpha, an illustration made with an image generator for this add-on, cut out and scaled; drawn as one texture at about 28 px (`Radar.MARK_PIXELS`) |
| `media/radar_line.tga` | - | The strip the terrain lines are drawn from: 8 x 32, white, alpha across the width full to 20% of the half width and falling to 0 at 50% (computed, no input data) |
| `media/radar_mask.tga` | - | The radar's soft round mask: 256 x 256, white, alpha 1 inside 55% of the radius falling to 0 at 98% (computed, no input data) |
| `media/arrow_*.tga` | - | Sprite sheets for the arrow (classic, dart, chevron, circle): 1024 x 1024, slots of 128 px, 7 per row (the art is 896 px wide at the top left), 48 frames used, 7.5 degrees apart, frame 0 pointing down the screen, counter-clockwise, frame 24 straight ahead |
| `tools/Debug.lua` | 865 | `/debug`, `/diag`, walk recorder, memory report, status lines |
| `tools/Commands.lua` | 683 | `/gn` slash commands (`GN.Commands` is the table) |
| `tools/Suite.lua` | 430 | In-game suite of hard routes |
| `tools/AutoTest.lua` | 4549 | Automatic tests, run in game and outside it |
| `tools/Bar.lua` | 295 | Action bar |

The data addons (`GrandNavigator_Data_*`) are load-on-demand. The main addon loads them through `C_AddOns.LoadAddOn` when a route needs a region.

## 4. Data addons

| Addon | Content | Size |
|---|---|---|
| `GrandNavigator_Data_EK` | NPC spawn heights used as floor anchors (Eastern Kingdoms) | 24 KB |
| `GrandNavigator_Data_EK_<r>_<c>` | Navmesh tiles of one 12 x 12 block of tiles, Eastern Kingdoms | 4 KB to 8 MB each |
| `GrandNavigator_Data_KA_<r>_<c>` | The same for Kalimdor | 4 KB to 12 MB each |
| `GrandNavigator_Data_Atlas` | Walls, ground edges and contour lines for the radar: Stormwind (tiles 47 to 49 by 29 to 32), loaded when the radar needs it | 0.5 MB |
| `GrandNavigator_Data_Gates` | Gate table: crossings between neighbouring tiles and the precomputed walking legs between gates | 5.8 MB |
| `GrandNavigator_Data_Transport` | Flight masters and legs, boats, zeppelins, trams, lifts, portals, timetables | 20 KB |

All of this is about 100 MB on disk. Every `Block.lua` records the build number and the recipe hash it came from, and `Regions.lua` and `AtlasRegions.lua` repeat both. The data is generated offline by tooling that is not part of this repository, which holds the output only.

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

**Atlas tile format (version 5).** The atlas addon's `Block.lua` calls `GrandNavigator.Atlas.Register(map, { build, recipe, format = 5, tiles = { ["r_c"] = text } })`; data of another format is refused. A tile's text is Base64 of: a varint count of blocks; for each block the zigzag-coded change of its block x and block y (a block is 64 x 64 yd at multiples of 64 on the world grid, the radar's cell; it belongs to the tile its middle lies in) and a varint length of its payload; then the payloads, each a zlib stream. A payload holds six lists in yards from the block's lower corner, every piece cut at the block's edges: walls of the main level (a varint count, then per wall, sorted by x then y: x and y of one end in eighths of a yard and zigzag steps to the other end), walls of the other floors (the same), terrain contour lines (a count; per line the zigzag change of its level, a point count, the first point in quarters of a yard and zigzag steps to the others), street contour lines (the same, levels in multiples of 2 yd), ground edges (the same without a level) and the fill (one varint: 1 when the block has unwalkable ground, else 0; the picture itself is in the fill images below). Walls are exact to an eighth of a yard, lines to a quarter; a terrain level is a multiple of 4 yd of ground height (every fifth is an index line), a street level a multiple of 2 yd. Walls have no height.

**How the atlas is made.** The main walkable level is worked out from the navigation polygons. A polygon is open ground when no building surface lies more than 3 yd above it; the polygons of the largest walkable network (walked on foot, steep ground and drops left out) that are open ground are the start, and every polygon joined to them by links whose height changes add up to 4 yd or less is main level too: streets, a building's ground floor, a ramp, a few steps, and not an upper storey or a cellar. A covered polygon with no building floor within 2.5 yd of its height (terrain under a raised city) and water or cliff polygons are left out. Walls come from the placed buildings: every surface steeper than 78 degrees is cut by horizontal planes half a yard apart; the pieces of one plane that lie on one line are joined; the pieces of one line, planes on one axis and positions along it on the other, are cut into rectangles, so a doorway or a window is where the rectangles stop. A rectangle is cut into parts of 1.5 yd, and a part is kept when it stands 0.5 to 1.8 yd above a main-level polygon within 2.5 yd of it. The kept parts of one line are then joined into one line, heights forgotten: parallel faces within 1.2 yd of each other become one line at their mean offset, and pieces closer than 1.6 yd along a line join, so a gap in the result is a doorway wider than that. Contour lines are the 4 yd contours of the terrain's heights, smoothed over 1.6 yd and simplified to 0.45 yd; a ground edge is the outline of the terrain steeper than 50 degrees together with the water polygons of the navigation data, smoothed and simplified to 0.4 yd; both are cut where they run under a building. The walls of the polygons that are not main level (upper storeys, cellars, rooftops) are kept in their own list. The street contour lines are contours of the highest main-level surface in each place, every 2 yd, smoothed over 1.6 yd and simplified to 0.45 yd; the streets of a city are nearly flat, so they show only where the ground rises (ramps, stairs, mounds). The fill is a soft mask: every quarter-yard square of the tile that has no main-level polygon and no water within 2 yd is solid, pieces under 8 square yards are dropped, and the edge is rounded with a Gaussian of half a yard and a steep ramp, so it is about a pixel wide. The masks are stored as 32-bit RLE TGA files in the data addon's `fill` folder, white with the mask as alpha, 1024 x 1024 pixels each, one for every 4 x 4 blocks (256 yd) with north up and west at the left, named `f<x + 100>_<y + 100>.tga` after the group's block numbers divided by 4 (rounded down); Stormwind's 63 files are about 4 MB. The client scales them smoothly, so the edge is not stair-stepped at any zoom. Each tile is made with a 40 yd margin from its neighbours. Trees, fences and other small objects are not in it. The generator is offline tooling and the recipe hash in each data file covers its sources and parameters.

- `Arrow` draws one texture on the screen. `Arrow.Compute` (the maths from player position, facing and the line) and `Arrow.Ease` (smooth turning) and `Arrow.Fade` (a steady-rate fade between bright and the dim look, FADE_OUT 1.2 s going dim, FADE_IN 1.0 s coming back; `Arrow.Compute` only says whether the aim is behind) are plain functions that accept any input and return `nil` when it is unusable. `Arrow.Compute` also returns why it shows nothing (`Arrow.WHY`). A passing reason (no position, no facing, another map) keeps a shown arrow up for `Arrow.GRACE` = 3 s (`Arrow.Holds`); meant reasons (off, no goal, carried, combat/instance) hide it at once. The reason is kept in `Arrow.why` and printed by `/gn info`. `Arrow.Center` saves a centred place. `Menu.Open` always uses `UIParent` as the menu owner so the menu survives the arrow hiding. The shape is `flat` (the rotated minimap arrow) or a sprite sheet: `Arrow.Frame(rel)` picks the frame nearest to the aim, `Arrow.TexCoords(i)` its slot (pulled in half a texel); the texture is swapped only when the shape changes (`paint`). The sheets are light grey with a dark outline so `SetVertexColor` tints them; they are 1024 x 1024 because the client wants power-of-two textures. `trace` writes every change of the arrow's state (shown, held, hidden and why) to `arrowLog` (40 lines, saved), and `Nav.Stop` records who stopped the route (`Nav.lastStop`), both printed by `/gn info`.

- `Radar` is four files (`tools/RadarMarks.lua`, below, is the fourth). `tools/Radar.lua` is the display engine and reads nothing of navigation: it draws what a source gives it (`Radar.SetSource`, which refuses a table lacking `Player`, `Hidden`, `Facing`, `Lines` or `Routes`; the contract is at the top of the file). `tools/RadarSource.lua` is the one source, and the only radar file that touches the atlas, the floor memory or the overlay's route layers. `tools/RadarPanel.lua` is the settings window; it reads and writes `Radar.NUMBERS` settings only. Routes reach the radar through `Source.Routes(map)` (one entry per overlay layer for the map, with its points and colour), so a route from any engine feature that sets an overlay layer is drawn without the radar knowing where it came from.
  The engine's frame is a click-through square child of UIParent (strata LOW, `SetClipsChildren`, `EnableMouse(false)` until `/gn radar unlock`) with a soft round mask (`media/radar_mask.tga`, one mask texture added to every texture the radar draws; `/gn radar fade off` takes it off; `/gn info` shows how many textures carry the mask). The world is cut into cells of `Radar.CELL` (64) yd, which are the atlas's blocks. `Radar.Wanted` lists the cells within the view plus `Radar.AHEAD` yd of the player, nearest `Radar.MAX_CELLS` first. A `GN.Run` job (`runCells`) lays out the missing cells one at a time, the one nearest to where the player will be in `Radar.LOOK_SECONDS` first, asking the source for `Source.Lines`: `walls`, `floors` (walls of other floors), `edges`, `contours` and `index` (every fifth terrain contour level), `streets` and `sindex` (street contour lines and every fifth of them), each a list of segments, and `fill`, `{ file, left, right, top, bottom }` or nil: the picture of the unwalkable ground and the part of it that is the cell. Each segment is one rotated texture drawn from `media/radar_line.tga` (a crisp core with a one pixel soft edge), `wallWidth` (5 by default) pixels wide for walls, floors and edges in `Radar.WALL_COLOR`, `lineWidth` (3) and one more for the index lines for contours in `Radar.CONTOUR_COLOR`, each longer by `Radar.WALL_EXTEND` pixels at both ends so the corners of a chain close; a cell holds at most `Radar.CELL_WALLS` wall and `Radar.CELL_LINES` contour segments of each kind. The fill is one texture a cell (the fill image cut to the cell with texture coordinates, tinted `Radar.FILL_COLOR`, snapped to whole screen pixels). The `backdrop` is one dark blue texture (`Radar.BACKDROP_COLOR`) on the radar frame itself, under every cell, with the soft round mask like the rest; it is off by default. Every layer is a child frame of the cell with its own opacity (`fill`, `walls`, `floors`, `contours`, `streets`), so a slider moves it at once, and a layer set to 0 is not laid out at all. The zoom, the size, which layers are on and the two widths change the cells' key (`Radar.Key`) and the cells are laid out again after the setting has stayed unchanged for `Radar.SETTLE` seconds (0.15). The new cells are laid out over the shown ones, the nearest to where you are heading first, and each replaces the stretched cell under it as soon as it is ready, so a zoom sharpens cell by cell. Nothing the radar draws depends on the player's height, so there is no laying out again when the floor changes. A field is anchored to the world frame and shown at alpha 0 only when complete, then fades in over `Radar.FADE_IN`. While you walk only the world frame moves (one call, to a whole pixel). When the radar goes (switched off, hidden, position lost for good) the finished cells shatter over `radarDecay` seconds (`startLeave` / `stepLeave`: a random delay per cell, then fade and drift away from the player; the arrow and cone fade; the cells are then given back and laid out again when it returns). Cells are laid out from scratch when the map changes. A position lost for under `Radar.LOST_SECONDS` (a zone border) keeps the picture; a flight path hides it without discarding the cells. **Even lines across zooms.** The lines keep their width in pixels, so zoomed out there are more of them to each pixel and the picture grew brighter (its share of lines grows with the square of the yards to a pixel), while zoomed in they thinned to hairlines. `Radar.Dim()` multiplies the opacity of every line layer by `(scale / 2)` to the power of twice `zoomDim` below 2 pixels a yard, and `Radar.Grow(scale)` widens the lines (laid out with the cells) by `(scale / 2)` to the power of `zoomDim`, at most threefold, above it. The fill is not changed. Every change of a setting (the mouse wheel, the menu, a command) is shown on the settings window's sliders at once through `Radar.OnSet`. The route is placed again every 0.5 yd or 0.5 s. Nothing is drawn while the world map is open, in an instance, or without a position. Where the atlas has no block (everywhere but Stormwind for now) the radar draws no lines. **Dragging.** The view is centred on you plus a pan (`Radar.Pan(east, north)`, `Radar.GetPan`, `Radar.Recenter`, kept within `Radar.MAX_PAN` (400) yd). While the radar key is held, `Goals.lua`'s full-screen key frame takes the left mouse button (the cursor's movement pans the view the other way round, so the map follows the cursor) and puts the view back on you when the button or the radar key is let go. Holding the key and dragging does not toggle the radar when the key is released. Cells, route and marks follow the view centre; your arrow and the cone stay on you wherever you are in the view, and the leads from you to the route are not drawn while the view is panned. The pan resets when the map changes, the radar goes off and on `reset`. The `radarDrag` setting (`/gn radar drag on|off`) turns the dragging off. The arrow's size, its picture (`Radar.ARROWS`: four 512 x 512 TGAs in `media/`, chosen by `radarArrowStyle`) and a cone of vision (`media/radar_cone.tga`, turned with the player's facing, sized by `radarConeSize` and tied to neither the arrow nor the zoom) are settings too. **Loading.** The client loads a texture file in the background after `SetTexture` and draws a black square until it has: `buildCell` gives the frame back (`awaitLoaded`, at most `Radar.LOAD_FRAMES` frames) until the cell's fill picture reports `IsObjectLoaded`, so a cell is shown, and the stretched cell under it hidden, only when its picture can be drawn. **Diagnostics.** `Radar.Dump` writes every setting and state as text (`Radar.Diagnose` also saves the last three to `radarDumps`); the recorder (`radarRecord`) keeps the last `Radar.RECORD_SECONDS` of `Radar.StateLine` and `Radar.Note` events; `Radar.Rebuild` lays everything out again. The frame loop notes how its last run ended (`beat`), a shatter that overruns its time by 2 s is ended, and a frame that is hidden while the radar should show is shown again. The mesh view (`/gn mesh`, drawn from `CollectEdges` in `tools/Overlay.lua`) is separate and unchanged.
- `Party` (tools/Party.lua) draws one small arrow per party member (party1 to 4) on the member's portrait, in the class colour and a chosen size (`Party.SCALES`: small 70%, medium 100% default, large, huge of the portrait's width, 14 to 72 px), with the shape chosen for the route arrow (nearest frame). Positions come from `GN.UnitWorld` (`C_Map.GetPlayerMapPosition` for the unit on the player's map and the maps above it) so the bearing uses the same world frame and `Arrow.Angle` as the route arrow. `Party.Target` finds the tile (FlareUI's `FlareUI_Party1` to 4, else `PartyFrame.MemberFrame1` to 4) and only reads and anchors to it. Nothing is drawn in a raid, while `GN.Restricted()` is true, or for a member who is offline or not placed on the player's map. `Party.Members` and `Party.Context` are the two reads of the client, replaced by the tests.

### 5.16 Atlas

`Atlas.lua` serves the radar's atlas (format and origin in section 4). `Atlas.Block(map, bx, by)` returns the decoded block, `{ nw, w, nw2, w2, contours, streets, edges, fill }` in world yards (`w` and `w2`, the main level's walls and the other floors', hold four numbers a wall: x1, y1, x2, y2; a line is `{ level, n, x1, y1, x2, y2, ... }`; `fill` is 1 when the block has unwalkable ground, else 0). `Atlas.FillImage(map, bx, by)` gives the texture path of the block's fill picture and the part of the file that is the block (left, right, top, bottom as texture coordinates), loading the data addon the first time, unpacking the tile text and decoding the block with `C_EncodingUtil.DecompressString`; `nil` when the atlas has none there, remembered so the question is not asked again. At most `Atlas.maxBlocks` (150) blocks and `Atlas.maxTiles` (3) tile texts are held, least recently used first. `Atlas.Has(map, x, y)` asks whether a block exists under a point. `Atlas.Register` is what the data addon calls; bad data is reported through `GN.Fail("atlas", ...)` and counted in `Atlas.stats.bad`, never thrown. `Atlas.Clear` frees the decoded blocks.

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
