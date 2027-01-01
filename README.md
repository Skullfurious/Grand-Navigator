# Grand Navigator

![Grand Navigator](docs/banner.png)

**Exact navmesh pathfinding, multi-leg travel planning, and active waypoint guidance for World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`).**

Grand Navigator plans walkable routes over a precomputed navigation mesh across **Eastern Kingdoms**, **Kalimdor**, and **Zephras Isle**, draws them on the minimap, World Map, and OpenMap, guides you with a 3D direction arrow and an on-screen active beacon, and exposes a Lua API (`GrandNavigatorAPI`) for companion addons such as **Grand Compass HUD**, **Grand Radar**, and **Grand Spotlight**.

---

## Highlights

- **Walkable Navmesh Routing** — Every waypoint lies on walkable ground, handling multi-floor cities, ramps, bridges, and spiral staircases cleanly.
- **Full World Coverage** — Precomputed meshes for Eastern Kingdoms (`GrandNavigator_Data_EK`), Kalimdor (`GrandNavigator_Data_KA`), and Zephras Isle (`GrandNavigator_Data_ZI`), with instant reachability checks and rebuilt long-route shortcuts (`GrandNavigator_Data_Gates`, 31,648 tile legs) for cross-continent walks.
- **Tightened Balanced Hill-Avoidance, Roads & Lifts** — `Balanced` routing favors painted roads, penalizes steep uphill climbs (above 32° and 50° grades) using true 3D uphill cost and rebuilt shortcut data, and rides lifts (Undercity, Thunder Bluff, Great Lift, Freewind Post, Gnomeregan, Searing Gorge) when faster than walking around.
- **Multi-Leg Trip Planner** — Compares walking against discovered flight paths, boats, zeppelins, the Deeprun Tram, portals, Hearthstone, Astral Recall, and class teleports, accounting for timetables and expected waits.
- **Fast Long-Range Start & Corpse Route Priority** — Long routes draw their opening stretch in a fraction of a second while the remainder streams in frame-sliced (capped at ≤ 2.5 ms/frame via the Frame Guard). Releasing spirit routes to your corpse even when a map pin or waypoint was active (resuming that waypoint after reviving), ignores re-emitted map pin events while you are a ghost, and refines pre-cached loose corpse paths to full walkable routes.
- **Active Beacon, Crisp 3D Arrow & Smart Arrival** — 1.60.2-safe on-screen chevron beacon (`/gn beacon`), full-resolution 1024×1024 lossless RLE TGA 48-frame 3D arrows, 10 yd default arrival distance with direct-distance checks (clearing cleanly even while planning or when a route snaps slightly off-mesh), and automatic clearing when talking to the target NPC.
- **Themes, Shared Hub & Suite Integration** — `/gn` (or `/grandnavigator`) opens Options directly, paired with the shared **Grand Minimap Button** hub, Silent Mode (`/gn silent on`), `/gdebug` (`/gdebug nav`), theme-controlled scanlines (with scrolling/speed) and corner ornaments on the status strip, action bar, and progress bar, live `[Setting]` toggles for **Grand Spotlight**, and weather box registration for **Grand Creator Kit** ambient weather.
- **Standalone Companion Splits** — Party Portrait Arrows now live in **Grand Compass HUD**, and the Spotlight search bar now lives in standalone **Grand Spotlight** (routing through `GrandNavigatorAPI` when Grand Navigator is installed).

---

## Requirements & Companion Addons

- **Required:** World of Warcraft Forever client `1.60.1 / 1.60.2` (Interface `16001`).
- **Optional Companions (all seven Grand addons work standalone):**
  - **Grand Compass HUD** — Rotating compass bar with party portrait arrows that ranks gathering nodes and aims along Grand Navigator's steered routes (`GrandNavigatorAPI.Aim()`).
  - **Grand Creator Kit** — Theme studio for custom colors, scanlines, corner ornaments, and live previews.
  - **Grand Notifier** — Real-time combat, whisper, auction, mail, group, and character alerts with a swipeable tray and movable bell.
  - **Grand Radar** — Standalone Diablo-style vector map overlay that automatically renders Grand Navigator's active route and beacon.
  - **Grand Spotlight** — Standalone quick-search bar (`Ctrl+Space`, `/gspot`) for slash commands, addon settings, live `[Setting]` and `[CVar]` toggles, NPCs, quests, services, and places that routes through Grand Navigator when installed.
  - **Grand Dynamic Interface Events** — Optional snow, rain, ashes and cinders over the interface, by zone and by the weather in the game.
  - **OpenMap** — Draws Grand Navigator routes directly onto OpenMap's stitched world map.
  - **QuestieDB** (bundled with Questie) — Powers quest objective/turn-in routing and `/gn near` service lookups (repair, inn, flight, bank, auction, trainers, vendors).

---

## Installation

1. Copy `GrandNavigator` and all `GrandNavigator_Data_*` folders into `World of Warcraft\_forever_\Interface\AddOns\`:
   - `GrandNavigator`
   - `GrandNavigator_Data_EK` (Eastern Kingdoms mesh)
   - `GrandNavigator_Data_KA` (Kalimdor mesh)
   - `GrandNavigator_Data_ZI` (Zephras Isle mesh)
   - `GrandNavigator_Data_Gates` (long-route shortcut table)
2. Restart the game client and enable all five entries on the character selection screen's AddOns list.
3. Data packs load on demand during loading screens for your active continent (`/gn preload off` defers loading until the first route request). Decoded tiles are cached up to `14` at a time (`/gn cache N` adjusts the cap).

---

## Quick Start & Commands

- **Set a World Map pin** (or OpenMap pin) to route immediately; clear the pin or run `/gn stop` to end it.
- **Open Settings:** type `/gn` (or `/grandnavigator`), use the shared **Grand Minimap Button**, or open `Esc > Options > AddOns > Grand Navigator`.
- **Quick Menu:** right-click the direction arrow or run `/gn menu`.

| Command | Action |
|---|---|
| `/gn` or `/grandnavigator` or `/gn options` | Open the Grand Navigator Options page |
| `/gn menu` | Open the Quick Menu at the cursor |
| `/gn stop` | Stop the active route |
| `/gn way [zone] x y [title]` | Route to map coordinates (also `/way` when free) |
| `/gn quest [on\|off\|source auto\|native\|questie]` | Follow the focused quest automatically |
| `/gn near <kind> [word]` | Route to the nearest `repair`, `inn`, `flight`, `bank`, `auction`, `stable`, `battle`, `vendor`, `trainer`, or `spirit` |
| `/gn corpse [auto on\|off\|prep on\|off]` | Route to your corpse (auto on ghost release; `prep` pre-caches a loose path) |
| `/gn trip [x y] [go] [all] [noflight] [norides]` | Plan or follow a multi-leg trip across rides and continents |
| `/gn style [fastest\|balanced\|next]` | Switch between shortest-path and road/comfort-aware routing |
| `/gn look [solid\|dots\|dashes\|next]` | Choose route line rendering style on maps |
| `/gn arrow [on\|off\|unlock\|lock\|reset\|shape]` | Configure the 3D direction arrow |
| `/gn beacon [on\|off\|hud\|radius N\|alpha N]` | Configure the on-screen active quest/node beacon |
| `/gn silent [on\|off]` | Silence routine chat output (explicit queries like `/gn help` still reply) |
| `/gn guard [on\|off\|share N]` | Configure the per-frame CPU budget guard (default `40%`, max `2.5 ms`) |
| `/gn preload [on\|off\|now]` | Control loading-screen continent preloading |
| `/gn test [all\|verbose\|list\|group]` | Run the in-game regression & edge-case test suite |
| `/gn diag` / `/gn debug` / `/gn info` / `/gn errors` | Diagnostics, debug recorder (also `/gdebug nav`), route snapshot, and caught-error log |
| `/gdebug` | Print a concise status summary for every installed Grand addon (`/gdebug nav` runs `/gn debug`) |
| `/gn help` | Print the full command reference in chat |

---

## Public API (`GrandNavigatorAPI`)

Grand Navigator exposes a read-and-request API as the global table `GrandNavigatorAPI`. It plans routes and trips, reports active route state, and emits lifecycle events without touching protected character actions.

### Getting Started

Add `## OptionalDeps: GrandNavigator` to your `.toc`, check version/revision, and alias locally:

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

All API points use the game's **world coordinate frame** (yards):
- `map` — continent instance ID (`0` Eastern Kingdoms, `1` Kalimdor, etc.).
- `x` — north in yards; `y` — west in yards; `z` — optional height in yards (inferred when omitted).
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
-- GrandNavigatorAPI.Cancel(job) abandons an in-flight search.
```

`GrandNavigatorAPI.Route` runs frame-sliced and invokes the callback on a normal frame. `GrandNavigatorAPI.RouteSync(from, to, opts)` blocks synchronously and is intended for offline/dev tooling only.

**Options (`opts`, all optional):**

| Option | Meaning |
|---|---|
| `log = false` | Skip writing to the saved audit ring (recommended for routine API calls). |
| `audit = false` | Skip sample-by-sample mesh verification. |
| `nearest = true` | Route to the closest reachable point when the goal is off-mesh (`res.partial` reports yards short). |
| `fromZ`, `toZ` | Explicit floor heights in stacked areas. |
| `roads = false` | Ignore painted road preference. |
| `cliffs`, `drops`, `swim`, `noWater`, `inset`, `steepUp` | Route-shape overrides (see top of `GrandNavigator/Api.lua`). |
| `limit`, `maxMs` | Cap search steps or active work time. |

**Result (`res`):** `ok`, `reason` (`no_position`, `bad_args`, `other_map`, `no_data`, `start_off_mesh`, `goal_off_mesh`, `unreachable`, `limit`, `tile_missing`, `error`), `points` (`{ x, y, z, kind, wet }`), `length`, `length3d`, `partial`, `audit`.

### Active Route, Steering & Tracking

- `GrandNavigatorAPI.Current()` — Returns a snapshot of the active route (`destination`, `state`, `points`, `full`, `left`, `map`, `partial`, `score`, `trip`), or `nil`.
- `GrandNavigatorAPI.Aim([id])` — Steered, floor-aware direction vector (`east`, `north`, `dist`, `left`, `off`, `point`) for the active route (matching Grand Navigator's arrow) or a tracked route.
- `GrandNavigatorAPI.Track(id, to, opts)` / `GrandNavigatorAPI.Untrack(id)` — Maintain an auto-updating route independent of the user's primary destination.
- `GrandNavigatorAPI.Go(to)` / `GrandNavigatorAPI.Stop()` — Start or cancel the active route in response to a user action. `Go` accepts optional `title`/`label`, `arrive`, `npcId`, and `npcName` fields (rev 5) for custom arrival distance and automatic clearing when talking to the target NPC.

### Events

```lua
local h = GrandNavigatorAPI.On("route", function(snapshot) end)
GrandNavigatorAPI.On("destination", function(dest) end)
GrandNavigatorAPI.On("arrived", function() end)
GrandNavigatorAPI.Off(h)
```

### Multi-Leg Trips, Queries & Overlay Hooks

- `GrandNavigatorAPI.Trip(from, to, opts, cb)` — Plans multi-leg trips (`walk`, `flight`, `boat`, `zeppelin`, `tram`, `portal`, `teleport`, `lift`) across maps.
- `GrandNavigatorAPI.CanWalk(from, to)` — Fast coarse-graph reachability pre-check.
- `GrandNavigatorAPI.Covers(map, x, y)` / `GrandNavigatorAPI.HasData(map)` — Check mesh tile or continent availability.
- `GrandNavigatorAPI.Player()` / `GrandNavigatorAPI.Where(map, x, y, z)` — Current floor estimate and stacked floor layers at a point.
- `GrandNavigatorAPI.Restricted()` — Returns `true, "combat"|"instance"` when client APIs hide positions.
- `GrandNavigatorAPI.SetArrowColor(kind, r, g, b)` / `GetArrowColor(kind)` / `ResetArrowColors()` — Recolor `"route"` or `"direct"` arrows (rev 3).
- `GrandNavigatorAPI.OverlayRoutes(map)` / `OverlayLook()` / `BeaconTarget()` — Read-only overlay hooks consumed by companion renderers like **Grand Radar** (rev 4).

---

## Documentation

| File | Contents |
|---|---|
| `docs/REFERENCE.md` | Every slash command, SavedVariable, saved option, tunable constant, and message |
| `docs/ARCHITECTURE.md` | Module map, tile formats, search rules, error guard, and known gaps |
| `docs/TEST_KIT.md` | Waypoint path tools, `/diag`, `/debug`, walk recorder, and in-game test suite |
| `CHANGELOG.txt` | Version history |
| `NOTICE.md` | Data sources, third-party code, and attribution |

---

## License

GNU General Public License v3.0 or later. See `LICENSE` and `NOTICE.md`.
