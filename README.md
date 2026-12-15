# Grand Navigator

![Grand Navigator](docs/banner.png)

Walking and travel navigation for World of Warcraft Forever (client 1.60.1, Interface 16001). Grand Navigator plans routes over a navigation mesh that was precomputed offline, draws them on the minimap, the World Map and OpenMap, and plans multi-leg trips that use flight paths, boats, zeppelins, the Deeprun Tram and portals. Other addons can request routes through a small public API.

Version 1.0.1. Both continents have mesh data. Alliance routes are the best tested; Horde-side docks and zeppelins have open issues (see `docs/ARCHITECTURE.md`, section 9).

## Features

- **Routes that stay on walkable ground.** Every point of a route lies on the mesh, including routes through cities with stacked floors, stairs, ramps and bridges. Each route can be audited sample by sample.
- **Both continents.** Eastern Kingdoms and Kalimdor, with an instant check for goals that cannot be reached on foot and precomputed shortcuts for very long walks.
- **Roads and comfort.** Painted roads cost less than bare ground and steep hillsides cost more, so long routes follow roads and avoid slopes when a gentler way exists.
- **Trip planner.** Flights (only from flight masters the character has discovered), boats, zeppelins, the Deeprun Tram, portals and teleports (the Hearthstone, Astral Recall, the mage teleports and the druid teleport to Moonglade, when ready), with expected waits. A far destination is compared against a trip and the faster one is followed leg by leg.
- **Lifts.** Walking routes ride lifts (Undercity, Thunder Bluff, the Great Lift, Freewind Post, Gnomeregan, the Searing Gorge scaffolds) when the ride beats walking round, costed from each lift's timetable. `/gn nolift` or the Lifts box on the options page turns it off.
- **Long routes start at once.** From 3500 yd the first part of the route is drawn within a fraction of a second while the rest is worked out, and the stretch ahead is smoothed as you walk.
- **Map pin routing.** Set a pin on the World Map and the route appears. A pin on ground that cannot be walked to routes to the nearest reachable spot and says how far short it ends.
- **Floor detection.** The client reports no player height. Grand Navigator infers which layer the player stands on from the mesh, from NPC conversations and from manual anchors.
- **Test kit.** An action bar, a suite of hard routes, `/diag`, `/debug`, a walk recorder, mesh view and route info reports (`docs/TEST_KIT.md`).

## Requirements

- World of Warcraft Forever client 1.60.1 (Interface 16001).
- Optional: OpenMap, for drawing on its stitched map; QuestieDB (installed with Questie), for routes to quests, NPCs and services (`/gn near`).

## Install

1. Copy `GrandNavigator` and every `GrandNavigator_Data_*` folder into `World of Warcraft\_forever_\Interface\AddOns`.
2. Enable all of them on the character selection screen. The five data folders (Eastern Kingdoms, Kalimdor, the shortcut table and the radar atlas of each continent) load on demand: the one for your continent while the loading screen is up (`/gn preload off` turns that off, and they then load when a route first needs them), the other when you first go there. Once loaded, a continent's data stays in memory: 40 to 55 MB for the tiles and 20 MB for the shortcut table. Measured in the client, Grand Navigator held about 190 MB right after login on Eastern Kingdoms and about 270 MB after a long session over both continents, the decoded tiles included.
3. The data takes about 220 MB on disk; the radar's atlas of a continent takes about 30 MB of memory while the radar is on. Decoded tiles take about 7 MB of memory each in dense areas, and at most 14 (over both continents) stay in memory (`/gn cache N` changes the cap).

## Use

- **Pin.** Place a pin on the World Map (or OpenMap) to route from where you stand to it. Remove the pin, or use `/gn stop`, to end the route.
- **Trips.** `/gn trip x y` lists the legs of a trip to world coordinates, or to your pin when no numbers are given.
- **Places by name.** `/gn way Elwynn Forest 42.1 65.8 Goldshire` (or `/way` when no other add-on uses it) routes to map coordinates in a named zone; without a zone it uses the zone you are in. `/gn corpse` routes to your body, and does so by itself when you release as a ghost (`/gn corpse auto off` turns that off). `/gn arrive N` sets how close counts as arrived (5 to 50 yards) and `/gn tolerance N` how far off the line you may walk before the route is planned again (5 to 100). A line under the bar shows the yards and time left (`/gn tracker off` hides it). A direction arrow turns with you toward the next stretch of the line (`/gn arrow unlock` to move it, `/gn arrow off` to hide it).
- **Quests.** With a quest focused (in Questie's tracker or the quest log) and no other goal set, the route goes to that quest by itself: to the objective when it is open, to the turn-in when it is complete. The place is the game's own quest pin (the quest's main place) and, when the game has none, a spawn from QuestieDB (`/gn quest source auto|native|questie`). `/gn quest` routes now, `/gn quest off` turns the automatic following off. A pin, `/gn way` or a corpse run always comes first.
- **Settings.** The game's Options has a Grand Navigator page under AddOns (`/gn options` opens it): the arrow, the radar's main switches and sliders, which rides trips may use, the frame guard and the tools, in three columns with a tooltip on every control. The right-click menu (on the arrow or the minimap) is short: the arrow and radar on or off, the options page, the radar window, the reports and the tests.
- **Radar.** `/gn radar on` lays a see-through line map over the game view, kept centred on you. It draws a solid fill for the ground you cannot walk and the inside of buildings, the walls of buildings at street level (doorways are gaps in them; the walls of upper floors and cellars can be switched on, and nothing changes as your height does), the edge of the ground you cannot walk (cliffs, water), and the contour lines of the terrain and of the street surface, with your route and an arrow for you over them. Every one of these is a setting with its own opacity, so any of them can be switched off, and an optional dark blue backdrop behind everything raises the contrast. The fill is a smooth picture, not a grid of squares. North is up and the mouse goes through it. It is hidden while the world map is open, in instances and on flight paths. The lines are baked for Stormwind so far; elsewhere the radar shows the route, your arrow and the marks only. A cone in front of your arrow shows which way you face; the arrow has two pictures to choose from (a golden arrowhead and the client's minimap arrow) and the cone its own size. The lines are drawn as one texture a piece from the vector atlas, limited by a setting because the client stops drawing a frame that holds too many. Cells outside the view are laid out but not drawn, and a Detail setting leaves out part of the faint layers (every second plain contour line and the shortest walls of other floors; `full` draws everything), and an optional setting merges wall pieces that lie on one line and overlap. Zooming only magnifies what is drawn and adds cells at the edge, so it costs nothing. The radar window has a Diagnostics button (a copyable report of the radar's state), a recorder for the last 20 seconds and a Rebuild button. The radar has a key binding (the ` key the first time, if that key is free; rebind it in Key Bindings > AddOns > Grand Navigator); hold it and turn the mouse wheel to zoom, drag with the left button to look around away from yourself (the view comes back to you after a few seconds, and when the radar is opened or closed). `/gn radar config` opens Radar Settings: a slider for each number (zoom, size, opacities, line widths, arrow size, cone, budget, recentring), a check box for each switch and a button for each choice, applied while you drag them. The menu (right-click the arrow or the minimap) has the radar's switch and a button for that window. With QuestieDB installed the radar also marks quest givers you can take (!), quests ready to turn in (?), the places of your quest objectives (gold diamonds) and services such as vendors, repair, inns, flight masters, banks and trainers, with small names; `/gn radar givers|objectives|services|names on|off` or the radar menu switch each kind.
- **Services.** `/gn near repair` (or `inn`, `flight`, `bank`, `auction`, `stable`, `battle`, `vendor`, `trainer`, `spirit`) routes to the nearest one for your faction; `/gn near trainer mining` or a word alone narrows by name or title. Needs QuestieDB for the places.
- **Route style.** `/gn style fastest|balanced` chooses how routes trade length for roads and hills: Fastest cuts across fields and goes straight over hills, Balanced (the default) takes roads when they aren't much longer and goes round steep hills. The Style button on the bar switches between them.
- **Problems.** If the addon hits a Lua error in its own code it prints one line (`error in <name>: ...`) at most once a minute and keeps working; `/gn errors` lists what it caught and `/gn errors clear` empties the list. `/gn status` and `/gn bad` include them, so paste either when you report a problem. `/gn diag` runs every self-check.
- **Help.** `/gn help` lists every command. The action bar at the top of the screen has a button for each, with a tooltip.

## API for other addons

Grand Navigator exposes a read-and-request API as the global table `GrandNavigatorAPI`, named after the addon the way `OpenMapAPI` is named after OpenMap. Every call below is written in full, for example `GrandNavigatorAPI.Route(...)`. If you call it often, keep your own local alias at the top of your file (`local GNAPI = GrandNavigatorAPI`); the name `API` alone is not defined by Grand Navigator. It plans routes and trips, reports the route Grand Navigator is following, and sends events. It never draws anything of yours and never touches the player's character. The two calls that change Grand Navigator's own state are `GrandNavigatorAPI.Go` and `GrandNavigatorAPI.Stop`.

### Getting started

Add `## OptionalDeps: GrandNavigator` (or `Dependencies:` if you need it) to your `.toc` so it loads first, then check what is there. Every function below is optional to you; test for the ones you use.

```lua
if not (GrandNavigatorAPI and GrandNavigatorAPI.version == 1) then return end   -- version changes only when something breaks
if (GrandNavigatorAPI.revision or 1) < 2 then return end          -- revision 2 added Trip, CanWalk, Current, Go, Stop, On, ToWorld, ToMap; revision 3 added SetArrowColor, GetArrowColor, ResetArrowColors
if not GrandNavigatorAPI.HasData(0) then return end               -- whether the mesh for Eastern Kingdoms is installed (1 = Kalimdor)
```

### Coordinates

Everything uses the game's **world frame**, not the 0 to 1 coordinates of the map UI.

- `map` is the continent id: `0` Eastern Kingdoms, `1` Kalimdor.
- `x` runs north and `y` runs west, in yards. Moving north raises `x`; moving west raises `y`.
- `z` is height in yards. The client does not report the player's height, so a `z` is optional on input and Grand Navigator infers the floor.
- `GrandNavigatorAPI.ToWorld(uiMapID, u, v)` turns the client's map coordinates (0 to 1 across a UI map, as `C_Map.GetPlayerMapPosition` gives them) into `map, x, y`. `GrandNavigatorAPI.ToMap(map, x, y [, uiMapID])` goes back and returns `u, v, uiMapID`; without `uiMapID` it uses the map the player is on. Both return nothing when the client cannot answer.

### Route from one point to another

```lua
-- from = nil means the player. A point is { map = 0, x = ..., y = ..., z = optional }.
local job = GrandNavigatorAPI.Route(
  { map = 0, x = -8855, y = 644 },          -- Stormwind
  { map = 0, x = -9464, y = 62 },           -- Goldshire (to.map may be left out: same map as from)
  { log = false, audit = false },           -- options, see below
  function(res)
    if res.ok then
      print(("%.0f yd, %d points"):format(res.length, #res.points))
      for _, p in ipairs(res.points) do print(p.x, p.y, p.z, p.kind) end
    else
      print("no route:", res.reason)
    end
  end)
-- GrandNavigatorAPI.Cancel(job) abandons it: the callback then never runs
```

`GrandNavigatorAPI.Route` spreads the search over frames (a long route takes a few seconds in game) and calls you back from a normal frame. `GrandNavigatorAPI.RouteSync(from, to, opts)` returns the result at once and freezes the client for that long, plus the time to decode map tiles the first time; use it only in tools.

A route stays on one map. A `to` on another map gives `reason = "other_map"`; use `GrandNavigatorAPI.Trip` for that.

**Options** (`opts`, all optional):

| Option | Meaning |
|---|---|
| `log = false` | Do not write the route to the saved record (`/gn info` reports). The default is on, which is wasteful for routine calls. |
| `audit = false` | Skip the sample-by-sample proof that every yard lies on the mesh. The default runs it and takes time on long routes. |
| `nearest = true` | When the goal cannot be reached, route to the closest reachable spot. The result then has `partial`, the yards short of the goal. |
| `fromZ`, `toZ` | Heights, when a spot has several floors (a bridge over a road, a city's upper levels). |
| `roads = false` | Ignore the road preference. |
| `cliffs`, `drops`, `swim`, `noWater`, `inset`, `steepUp` | Route-shape switches, described at the top of `GrandNavigator/Api.lua`. |
| `limit`, `maxMs` | Cap the search by steps or by time. |

**Result** (`res`):

| Field | Meaning |
|---|---|
| `ok` | `true` when a route was found. |
| `reason` | When not ok: `no_position` (a nil `from` while the client hides the player's position, as in combat or an instance), `bad_args` (a point that is not a table of finite numbers - NaN, infinity and text are refused - a map that is not a number, or options that are not a table), `other_map`, `no_data` (no mesh installed), `start_off_mesh`, `goal_off_mesh`, `unreachable`, `limit` (the search ran out of steps or time, so a route may still exist; check `res.limited`), `tile_missing`, `error`. |
| `points` | `{ { x, y, z, kind, wet }, ... }` from start to goal. `kind` is `nil` for a corner, `"drop"` where a fall starts and `"land"` where it ends (do not draw a line between those two). `wet` is true on points in water. |
| `length`, `length3d` | Yards along the route, flat and with height. |
| `partial` | Yards short of the goal, with `nearest = true`. |
| `audit` | The mesh audit, unless `audit = false`. |

### The route Grand Navigator is following now

Grand Navigator follows a route the user starts (a map pin, `/gn`) or that you start with `GrandNavigatorAPI.Go`. You can read it at any time and react to changes.

```lua
local cur = GrandNavigatorAPI.Current()      -- nil when there is no destination
if cur then
  print(cur.state)             -- "planning", "following", "failed", "waiting", "paused"
  print(cur.destination.map, cur.destination.x, cur.destination.y, cur.destination.src)
  if cur.points then           -- the line still ahead: points[1] is where the player was when it was last redrawn
    print(#cur.points, "points,", cur.left, "yd left, score", cur.score)
  end
end
```

`GrandNavigatorAPI.Current()` returns a copy, so keep it as long as you like. Fields:

| Field | Meaning |
|---|---|
| `destination` | `{ map, x, y, z, src }`. `src` is `"pin"` (a map pin), `"go"` (a slash command), `"api"` (`GrandNavigatorAPI.Go`) or `"trip"` (one leg of a trip being followed). |
| `state` | `"following"` has a route; `"planning"` is searching; `"failed"` found none (`reason` says why); `"waiting"` means the player is on a boat, zeppelin or flight and the route is planned once set down; `"paused"` is combat or an instance (`why` says which). |
| `points` | The points of the line still ahead. The first one follows the player: it is redrawn every yard or so, and the part behind is dropped. |
| `full` | The line as planned, from where the player started. |
| `left`, `map`, `partial` | Yards along `points`, the map of the route, and the yards short of the goal when it ends at the closest reachable spot. |
| `score` | 100 on the line, falling to 0 at 8 yd off it (at that distance Grand Navigator repairs the route). |
| `trip` | While a trip is followed: `{ index, count, text, seconds = time left in the trip, leg }`. `leg` is the current leg in the form `GrandNavigatorAPI.Trip` gives. |

For a steering arrow, `GrandNavigatorAPI.Aim()` is cheaper than rebuilding it from `points`:

```lua
local aim = GrandNavigatorAPI.Aim()          -- nil without a route, on another map, or while the position is hidden
if aim then
  -- aim.east, aim.north: yards to the next point; aim.dist its length; aim.left yards left on the route; aim.off yards off the line; aim.point the next point
  local bearing = math.atan2(aim.east, aim.north)   -- radians clockwise from north
end
```

`GrandNavigatorAPI.Aim(id)` does the same for a route of your own kept by `GrandNavigatorAPI.Track(id, to, opts)`: it plans from the player and plans again whenever the player leaves the line or the map changes (at most every 2.5 s). Remove it with `GrandNavigatorAPI.Untrack(id)`. Read the route with `GrandNavigatorAPI.Aim(id)`, or set `GrandNavigatorAPI.Track(...).onRoute = function(res) ... end` to receive each new plan.

### Events

```lua
local h = GrandNavigatorAPI.On("route", function(snapshot) end)          -- a route was planned; snapshot is what GrandNavigatorAPI.Current() returns
GrandNavigatorAPI.On("destination", function(dest) end)                  -- a destination was set (table) or ended (nil)
GrandNavigatorAPI.On("arrived", function() end)                          -- the player reached the goal
GrandNavigatorAPI.Off(h)
```
`On` returns `nil` for any other event name or for a handler that is not a function. A handler that raises an error is skipped and the others still run.

Handlers run in protected calls, so an error in yours does not stop the others or Grand Navigator. The line that follows the player is not an event; read `GrandNavigatorAPI.Current()` or `GrandNavigatorAPI.Aim()` when you need it.

### Starting and stopping a route

```lua
local ok, why = GrandNavigatorAPI.Go({ map = 0, x = -9464, y = 62 })    -- Grand Navigator plans, draws and follows the route like a map pin; returns false, reason otherwise
GrandNavigatorAPI.Stop()                                                 -- ends whatever route is active, including one the user started
```

`why` is `bad_args`, `no_data`, `combat` or `instance`. A route started this way replaces the user's current one. Do not call it on a timer; it is for the user's own action, such as a button in your addon.

### Trips across maps

```lua
-- from and to are both required, with maps (Stormwind to Auberdine)
GrandNavigatorAPI.Trip({ map = 0, x = -8832.8, y = 478.6 }, { map = 1, x = 6341.4, y = 557.7 }, { faction = "A" }, function(trip)
  if not trip.ok then return print("no trip", trip.reason) end
  print(("about %d s"):format(trip.seconds))
  for _, leg in ipairs(trip.legs) do
    -- leg.kind: "walk", "flight", "boat", "zeppelin", "tram", "portal", "teleport", "lift"
    print(leg.kind, leg.from.name, "->", leg.to.name, leg.seconds, leg.yards)
  end
end)
```

A trip uses flights from the flight masters the character has discovered (a continent whose flight map was never opened is assumed discovered, `trip.assumed` lists those), boats, zeppelins, the Deeprun Tram and portals, with the expected waits. Each leg has `kind`, `from` and `to` (`{ map, x, y, z, name }`), `seconds` (including the wait), `wait` and `ride` for timed rides, and `yards` for walks. Plan each `walk` leg with `GrandNavigatorAPI.Route`. `opts` accepts `faction` (`"A"` or `"H"`), `speed` (yards per second walking), `noFlight`, `noRides` and `allKnown` (treat every flight master as discovered). The trip is a plan only; Grand Navigator follows trips for the user, and you can read the progress in `GrandNavigatorAPI.Current().trip`.

### Quick checks

- `GrandNavigatorAPI.CanWalk(from, to)` returns `true`, or `false` plus `"disconnected"` or `"off_graph"`, or `nil` plus `"no_data"` / `"other_map"` / `"bad_args"` / `"not_ready"`. It reads a coarse tile graph and costs almost nothing, so use it to rule out a hopeless `GrandNavigatorAPI.Route` (islands, closed areas). `false` means the graph has no chain; `true` does not promise a route. `"not_ready"` means a point stands in a tile that nothing has decoded yet, so the graph could only guess its patch: treat it as unknown and ask `Route`.
- `GrandNavigatorAPI.Covers(map, x, y)` is true when a mesh tile exists at that point, and `GrandNavigatorAPI.HasData(map)` when the map's mesh is installed.
- `GrandNavigatorAPI.Player()` gives the player's map, position and floor estimate: `{ map, x, y, known, layers, z, how, hyp }`. `known` is true when the floor is certain; `layers` counts the floors under the player; `z` is the best guess. It returns nil off the mesh.
- `GrandNavigatorAPI.Where(map, x, y, z)` lists the floors under a point, lowest first: `{ { z, gids }, ... }`.
- `GrandNavigatorAPI.Restricted()` returns `true, "combat"` or `true, "instance"` while the client hides the player's position from addons. Grand Navigator plans nothing then, and `GrandNavigatorAPI.Route` with no `from` returns `no_position`.

### Recolouring the arrows

Three kinds of arrow can be recoloured: `"route"` (the arrow that follows the drawn line, gold by default), `"direct"` (no line yet, pointing straight at the goal, orange) and `"party"` (the arrows on the party portraits, class colours by default). Revision 3.

```lua
local GNAPI = GrandNavigatorAPI
if GNAPI and (GNAPI.revision or 1) >= 3 then
  GNAPI.SetArrowColor("route", 0.2, 0.9, 0.4)                    -- r, g, b from 0 to 1; a value outside that is brought into range
  GNAPI.SetArrowColor("direct", { 1, 0.3, 0.3 })                 -- a table { r, g, b } works too
  GNAPI.SetArrowColor("party", function(unit)                    -- or a function(unit) -> r, g, b, asked every tenth of a second for each member
    return UnitIsGroupLeader(unit) and 1 or 0.6, 0.6, 0.6
  end)
  GNAPI.SetArrowColor("route", nil)                              -- nil gives the default back
end
```

- `GrandNavigatorAPI.SetArrowColor(kind, r, g, b)` returns `true`, or `false` plus `"bad_kind"` (not one of the three) or `"bad_args"` (not numbers, NaN or infinity). A function for `"party"` that errors or answers badly falls back to the class colour for that member.
- `GrandNavigatorAPI.GetArrowColor(kind)` returns the `r, g, b` in use. For `"party"` it returns `nil, "class"` while the class colours are used and `nil, "function"` while a function is set.
- `GrandNavigatorAPI.ResetArrowColors()` clears all three.
- The colour is held in memory only: it is gone after `/reload`, so set it again when your addon loads. The last addon to call wins. The arrow's picture is grey art tinted by the colour, so a very dark colour looks dark.

### Behaviour to rely on

- A route starting at the player is planned from the floor Grand Navigator believes the player is on; pass `fromZ` if you know better.
- Every point of a successful route lies on the precomputed mesh. The precomputed mesh is a snapshot of the world, so a route can cross terrain the game has since changed; walk checks (`audit`) prove consistency with the mesh and not with the live world.
- Searches run a few milliseconds per frame and take turns when several are queued, so a long search does not block a short one.
- Memory is shared: at most 14 decoded tiles stay resident across all callers, so asking for routes all over both continents pays the decode time again for each region.
- The API is part of `GrandNavigator`, and `GrandNavigator/Api.lua` lists every call with its arguments at the top of the file.

## Documentation

| File | Content |
|---|---|
| `docs/REFERENCE.md` | Every command, saved variable, saved option, tunable constant (with the A/B results) and message |
| `docs/ARCHITECTURE.md` | Every module, the data formats, the search rules, the error guard, known gaps, review log |
| `docs/TEST_KIT.md` | Action bar, waypoint path, `/diag`, `/debug`, autopath and route info reports |
| `NOTICE.md` | Data sources, third-party code and terms |
| `CURSEFORGE.md` | The text of the CurseForge project page (not in the zip) |
| `docs/logo.jpg`, `docs/banner.png` | The project logo and banner (the addon list icon, `media/icon.tga`, is the logo at 64 x 64) |
| `CHANGELOG.txt` | Version history |
| `CLAUDE.md` | Project guide for contributors and coding assistants |

## Data generation

The navigation data is generated offline by tooling that is not part of this repository, which holds the generated output and the addon code only. Each tile file records its build number and recipe hash.

## License

GNU General Public License v3.0 or later. See `LICENSE` and `NOTICE.md`.
