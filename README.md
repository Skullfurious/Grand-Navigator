# Grand Navigator

Walkable navmesh pathfinding, multi-leg trip planning, and active waypoint guidance for World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`). Grand Navigator plots real ground paths across Eastern Kingdoms, Kalimdor, and Zephras Isle, draws them on the minimap, World Map, and OpenMap, and guides you with a 3D direction arrow and on-screen beacon.

![Routes on the minimap](docs/GrandNavigator.gif)

## What It Does

- **Walkable ground paths:** Every point along a route sits on walkable terrain. It handles ramps, bridges, spiral towers (preferring upper decks on surveyed towers), and multi-floor cities like Stormwind, Ironforge, and Undercity, including stair tracking and all three Undercity lifts.
- **Balanced routing and Avoid Enemies:** Balanced mode prefers roads, avoids steep uphill climbs, rides lifts (Undercity, Thunder Bluff, Great Lift, Freewind Post, Gnomeregan, Searing Gorge) when faster than walking around, and can route around nearby hostile creatures when Avoid Enemies is enabled and the client provides their positions.
- **Multi-leg trip planner:** Compares walking against your known flight paths, boats, zeppelins, the Deeprun Tram, portals, Hearthstone, Astral Recall, and class teleports, factoring in travel and wait times.
- **Fast long-range starts and corpse runs:** Long cross-continent routes draw the opening stretch right away while the rest finishes smoothly in the background under a per-frame CPU budget. Releasing spirit automatically routes to your corpse even if you had another waypoint active, then picks your old destination back up after you revive.
- **3D arrow, beacon, and smart arrival:** Includes a movable 3D direction arrow, an on-screen target beacon, solid/dotted/dashed map line styles, Silent Mode, and automatic route clearing once you arrive or talk to the target NPC.
- **Themes and companion support:** Shares the 24 Grand themes, custom Grand Creator Kit themes, scanlines, corner ornaments, and the Grand Minimap Button. Pairs automatically with OpenMap, QuestieDB (for quest tracking and `/gn near` services), Grand Compass HUD, Grand Radar, and Grand Spotlight.

*(Party Portrait Arrows now live in standalone [Grand Compass HUD](https://github.com/Skullfurious/Grand-Compass-HUD), and the quick-search bar lives in standalone [Grand Spotlight](https://github.com/Skullfurious/Grand-Spotlight).)*

## Installation

1. Copy all five folders into `World of Warcraft\_forever_\Interface\AddOns\`:
   - `GrandNavigator`
   - `GrandNavigator_Data_EK` (Eastern Kingdoms)
   - `GrandNavigator_Data_KA` (Kalimdor)
   - `GrandNavigator_Data_ZI` (Zephras Isle)
   - `GrandNavigator_Data_Gates` (long-route shortcuts)
2. Restart the game client and enable all five entries on the character select screen.
3. Continent data loads on demand during loading screens for wherever you are (`/gn preload off` waits until your first route). Decoded tiles stay cached up to 14 at a time (`/gn cache N` changes the cap).

## Quick Start and Commands

Drop a World Map pin (or OpenMap pin) to start routing immediately, and clear the pin or type `/gn stop` to end it. Right-click the 3D arrow or run `/gn menu` for the quick menu, or open settings with `/gn`, `/grandnavigator`, the **Grand Minimap Button**, or `Esc > Options > AddOns > Grand Navigator`.

| Command | What it does |
|---|---|
| `/gn` or `/grandnavigator` | Open Grand Navigator options |
| `/gn menu` | Open the quick menu at your cursor |
| `/gn stop` | Stop the active route |
| `/gn way [zone] x y [title]` | Route to map coordinates (also `/way` when free) |
| `/gn quest [on\|off\|source auto\|native\|questie]` | Follow your focused quest automatically |
| `/gn near <kind> [word]` | Route to the nearest `repair`, `inn`, `flight`, `bank`, `auction`, `stable`, `battle`, `vendor`, `trainer`, or `spirit` |
| `/gn corpse [auto on\|off\|prep on\|off]` | Route to your corpse |
| `/gn trip [x y] [go] [all] [noflight] [norides]` | Plan or follow a multi-leg trip across rides and continents |
| `/gn style [fastest\|balanced\|next]` | Switch between fastest and road/hill-aware routing |
| `/gn look [solid\|dots\|dashes\|next]` | Change route line style on maps |
| `/gn arrow [on\|off\|unlock\|lock\|reset\|shape]` | Configure the 3D direction arrow |
| `/gn beacon [on\|off\|hud\|radius N\|alpha N]` | Configure the on-screen target beacon |
| `/gn silent [on\|off]` | Silence routine chat messages |
| `/gn guard [on\|off\|share N]` | Adjust the per-frame CPU budget guard |
| `/gn preload [on\|off\|now]` | Control loading-screen continent preloading |
| `/gn diag` / `/gn debug` / `/gn info` / `/gn errors` | Diagnostics, debug recorder (also `/gdebug nav`), route info, and error log |
| `/gn help` | Print all slash commands in chat |

## Other Grand Addons

Every Grand addon works standalone and connects automatically when installed together:

- [Grand Compass HUD](https://github.com/Skullfurious/Grand-Compass-HUD): rotating compass bar, XP fill, party portrait arrows, and world markers.
- [Grand Creator Kit](https://github.com/Skullfurious/Grand-Creator-Kit): custom theme editor with live preview.
- [Grand Notifier](https://github.com/Skullfurious/GrandNotifier): real-time alerts and a swipeable notification tray.
- [Grand Radar](https://github.com/Skullfurious/Grand-Radar): see-through vector overlay map that automatically draws Grand Navigator routes and beacons.
- [Grand Spotlight](https://github.com/Skullfurious/Grand-Spotlight): `Ctrl+Space` quick search that routes straight through Grand Navigator.
- [Grand Dynamic Interface Events](https://github.com/Skullfurious/Grand-Dynamic-Interface-Events): snow, rain, and ashes over your UI.

## Public API (`GrandNavigatorAPI`)

Other addons can read active routes, request paths or multi-leg trips, and subscribe to route events through the global table `GrandNavigatorAPI`. Add `## OptionalDeps: GrandNavigator` to your `.toc`:

```lua
local GNAPI = GrandNavigatorAPI
if not (GNAPI and GNAPI.version == 1) then return end
-- rev 2: Trip, CanWalk, Current, Go, Stop, On, ToWorld, ToMap
-- rev 3: SetArrowColor, GetArrowColor, ResetArrowColors
-- rev 4: OverlayRoutes, OverlayLook, BeaconTarget
-- rev 5: Go accepts optional title/label, arrive, npcId, and npcName fields
if (GNAPI.revision or 1) < 2 then return end
if not GNAPI.HasData(0) then return end -- 0 = Eastern Kingdoms, 1 = Kalimdor
```

### Coordinates

All points use WoW world coordinates in yards (`map` continent instance ID, `x` north, `y` west, optional `z` height):
- `GrandNavigatorAPI.ToWorld(uiMapID, u, v)` converts UI map `(0..1)` coordinates to `map, x, y`.
- `GrandNavigatorAPI.ToMap(map, x, y [, uiMapID])` converts world coordinates back to `u, v, uiMapID`.

### Planning a Route

```lua
-- from = nil uses the player's current position.
local job = GrandNavigatorAPI.Route(
  { map = 0, x = -8855, y = 644 }, -- Stormwind
  { map = 0, x = -9464, y = 62 },  -- Goldshire
  { log = false, audit = false },
  function(res)
    if res.ok then
      print(("%.0f yd, %d points"):format(res.length, #res.points))
    else
      print("no route:", res.reason)
    end
  end)
-- GrandNavigatorAPI.Cancel(job) cancels an in-flight search.
```

`Route` runs frame-sliced and invokes the callback on a normal frame. `RouteSync(from, to, opts)` blocks synchronously for offline tooling.

| Option | Meaning |
|---|---|
| `log = false` | Skip writing to the saved audit ring (recommended for routine calls) |
| `audit = false` | Skip sample-by-sample mesh verification |
| `nearest = true` | Route to the closest reachable point if the goal is off-mesh (`res.partial` reports yards short) |
| `fromZ`, `toZ` | Explicit floor heights in stacked areas |
| `roads = false` | Ignore road preference |
| `cliffs`, `drops`, `swim`, `noWater`, `inset`, `steepUp` | Route-shape overrides (see `GrandNavigator/Api.lua`) |
| `limit`, `maxMs` | Cap search steps or active time |

Result fields: `ok`, `reason` (`no_position`, `bad_args`, `other_map`, `no_data`, `start_off_mesh`, `goal_off_mesh`, `unreachable`, `limit`, `tile_missing`, `error`), `points` (`{ x, y, z, kind, wet }`), `length`, `length3d`, `partial`, `audit`.

### Active Route, Events, and Queries

- `Current()`: snapshot of the active route (`destination`, `state`, `points`, `full`, `left`, `map`, `partial`, `score`, `trip`) or `nil`.
- `Aim([id])`: steered, floor-aware direction vector (`east`, `north`, `dist`, `left`, `off`, `point`).
- `Track(id, to, opts)` / `Untrack(id)`: auto-updating route separate from the user's primary destination.
- `Go(to)` / `Stop()`: start or cancel the active route in response to a user action (`Go` accepts `title`/`label`, `arrive`, `npcId`, and `npcName`).
- `On(event, fn)` / `Off(handle)`: events `"route"`, `"destination"`, and `"arrived"`.
- `Trip(from, to, opts, cb)`, `CanWalk(from, to)`, `Covers(map, x, y)`, `HasData(map)`, `Player()`, `Where(map, x, y, z)`, `Restricted()`.
- `SetArrowColor(kind, r, g, b)` / `GetArrowColor(kind)` / `ResetArrowColors()` (rev 3).
- `OverlayRoutes(map)` / `OverlayLook()` / `BeaconTarget()` (rev 4).

## Documentation

- `docs/REFERENCE.md`: slash commands, SavedVariables, options, constants, and messages.
- `docs/ARCHITECTURE.md`: module map, tile formats, search rules, and known gaps.
- `docs/TEST_KIT.md`: path tools, `/diag`, `/debug`, walk recorder, and in-game test suite.
- `CHANGELOG.txt` and `NOTICE.md`: version history and data attribution.

## License

GNU General Public License v3.0 or later. See `LICENSE` and `NOTICE.md`.

Creator:

![Skullfurious](docs/Skullfurious-Idle.gif)
