# Grand Navigator reference

Every slash command, saved variable, saved option, tunable constant and error message in one place. `README.md` is the user guide and the API guide, `docs/ARCHITECTURE.md` explains how the parts work, `docs/TEST_KIT.md` covers the test tools, and `CLAUDE.md` holds the working rules. This file is checked by the maintainer's tooling: a command, API function, saved option or module that is missing from the documentation is reported.

## 1. Slash commands

`/gn` (also `/grandnav`) opens the Options page directly. `/gn help` prints the command list in the game. `/diag` and `/debug` are also registered on their own. Every command accepts bad input without a Lua error: it prints a usage line or an explanation instead.

### Routing

| Command | What it does |
|---|---|
| A pin set on the World Map | Route from where you stand to the pin. Removing the pin stops the route. |
| `stop` | Ends the route being followed. |
| `way [zone] x y [title]` | Route to map coordinates in a named zone (the zone you are in when none is given). `/way` does the same when no other addon owns it. An unknown or ambiguous zone is refused with the names that fit. |
| `corpse [auto on\|off]` | Route to your corpse. Automatic when you release as a ghost (on by default). A corpse is always walked, never planned as a trip. |
| `go [x y [z]] [cliffs] [nodrops] [nowater] [climb] [inset=N] [swim=N]` | Route from you to world coordinates (no numbers: your map pin). With no flags it starts the autopath; with flags it draws one route using those options. |
| `trip [x y] [go] [all] [noflight] [norides] [speed=N]` | Lists the legs of a trip (flights, boats, zeppelins, tram, portals). `go` follows it. |
| `quest [on\|off\|source auto\|native\|questie]` | Route to the focused quest now; `on`/`off` turns the automatic following of the focused quest on or off; `source` chooses where the place comes from. |
| `near <kind> [word]` | Route to the nearest repair, inn, flight, bank, auction, stable, battle, vendor, trainer or spirit service, narrowed by a word; a word alone looks through every service. Needs QuestieDB. |
| `style [fastest\|balanced\|next]` | How routes trade length for roads and hills. |
| `look [solid\|dots\|dashes\|next]` | How route lines are drawn on the maps (saved; solid is the default). |
| `ends [on\|off]` | The dots at the two ends of a route on the world map (saved; off by default). The route line is always drawn, and the minimap and the radar keep their dots. |
| `arrive [yards]` | How close counts as arrived (5 to 50, default 5). |
| `tolerance [yards]` | How far off the line before the route is planned again (5 to 100, default 8). |
| `tracker [on\|off]` | The line under the bar with yards and time left. |
| `guard [on\|off\|share N]` | The frame guard: how much of a frame searches and the radar's layout may take (`share`, 5 to 100 percent, 40 by default; never more than 2.5 ms), and easing off for a moment after a hitch. Off, the jobs top a frame up to 20 ms as before, still held to 2.5 ms. |
| `preload [on\|off\|now]` | Loads the map data of the continent you are on during loading screens, so a route never waits for the client to read it (on by default; it keeps 40 to 55 MB in memory). `now` loads it here and says how long the client took. Off, the data loads when a route first needs it. |
| `arrow [on\|off\|unlock\|lock\|reset\|shape [name]\|party [on\|off\|size [name]]]` | The direction arrow. `shape` shows or sets its picture: `flat` (the game's minimap arrow), `classic`, `dart`, `chevron` or `circle` (3D sprite sheets, 48 frames 7.5 degrees apart). `party` puts a small arrow on each party member's portrait (FlareUI's tiles, else the game's own), in the member's class colour, pointing at where they are; on by default. `party size` shows or sets how big: `small`, `medium` (default), `large` or `huge`. |
| `radar [on\|off\|config\|scale N\|alpha N\|size N\|backdrop N\|fill N\|walls N\|floors N\|contours N\|streets N\|wallWidth N\|lineWidth N\|drag [on\|off]\|recenter\|arrow N\|cone N\|coneSize N\|budget N\|recenter N\|style NAME\|detail [balanced\|full\|light]\|seam [on\|off]\|merge [on\|off]\|cull [on\|off]\|decay N\|shatter [on\|off]\|fade [on\|off]\|mark [pirate\|classic]\|givers [on\|off]\|objectives [on\|off]\|services [on\|off]\|names [on\|off]\|unlock\|lock\|reset\|diag\|record [on\|off]\|rebuild]` | A see-through line map over the game view, kept centred on you. It lays an optional dark blue backdrop behind everything (`backdrop`, off by default, for contrast), draws the unwalkable ground and the inside of buildings as a soft-edged fill (`fill`), the walls of buildings on the main walkable level (`walls`; streets and the ground floors of buildings, and a doorway is a gap), the walls of upper floors and cellars (`floors`, off by default), the edge of the ground you cannot walk (steeper than 50 degrees, or water) as a soft glowing line, the contour lines of the terrain (`contours`) and the contour lines of the street surface (`streets`); each is an opacity from 0 (off) to 1, and `wallWidth` and `lineWidth` set how wide the lines are in pixels; the lines are magnified with the zoom (their width follows it); `drag on\|off` switches the dragging of the view (hold the radar key and drag with the left button; the view stays where you leave it and eases back on you after `recenter` seconds) and `recenter` puts the view back on you at once; your route is drawn over them and an arrow marks you in the middle. The lines are baked for Stormwind; elsewhere none are drawn. North is up and the mouse goes through it. Hidden while the world map is open, in an instance and on a flight path. Off by default. `config` opens a settings window with a slider for each number below, applied while you drag: the opacities at once, the zoom and size after a short pause. `scale` is pixels a yard (1.5 to 12, default 2), `size` the side of the square in pixels (200 to 1400, default 650), `alpha` the opacity of the lines and route together (0.1 to 1, default 1), `route` the opacity of the route and of the X that marks where it ends (0.1 to 1, default 0.6), `routeSize` the thickness of the route and its dots and the size of the X (0.4 to 2, default 0.7), `icons`, `labels` and `player` the opacity of the quest and service icons (default 0.8), their names (0.55) and your arrow (0.7); `walls` the opacity of the walls and ground edges (0 to 1, default 0.9; 0 turns them off), `contours` the opacity of the contour lines, every fifth stronger (0 to 1, default 0.35; 0 turns them off), `arrow` the size of your arrow in pixels (16 to 120, default 46; drawn with a black outline), `style` which picture it is (`classic`, the default, a golden arrowhead drawn at 512 x 512, or `minimap`, the client's own minimap arrow) and `cone` the opacity of the cone of vision drawn in front of the arrow to show which way you face (0 to 1, default 0.55; 0 turns it off; sky blue, 80 degrees wide) and `coneSize` its length in pixels (40 to 800, default 140; it does not change with the arrow or the zoom) `detail` how much of the faint layers is laid out: `balanced` (the default: every second plain contour and street line, and no walls of other floors under 2 yards), `full` (everything) or `light` (index lines only, none of the other-floor walls under 4 yards), the walls on the main level and the edges of the ground are always whole; `merge on\|off` joins wall pieces that lie on one line (within a quarter of a yard) and touch or overlap (gaps under half a yard) into one piece before they are laid out, for the walls and the walls of other floors (off by default); `cull on\|off` hides the cells outside the view, which are laid out but not drawn (on by default); `budget` the most line pieces drawn at once (2000 to 40000, default 12000; the client stops drawing a frame that holds too many, which happened at about 17,800 pieces, so the cells nearest to you are laid out in full and the farther ones with what is left, other-floor walls and contour lines first), and `decay` the seconds the radar takes to shatter away when it goes (0 to 2, default 0.8; 0 makes it vanish at once): switched off, hidden by the world map or a flight, or its position lost for good: the finished cells break apart, each after a random moment, and fade and drift away from you, and the arrow fades with them; with `shatter off` (Radar Settings) the cells fade away whole instead, over the same time. The routes on the radar are drawn in the look chosen for the maps (`/gn look`: solid, dots or dashes), and a route grows outward from you when it is new or the radar is shown. `fade` softens everything out toward the edge of the square (on by default). `wait on|off` switches the waiting of a new cell for its fill picture to load (on by default; no black square while zooming, at the cost of a frame or more); `diag` opens a copyable report of every radar setting and state (cells, the swap in progress, the job, the frame loop, memory, errors) and keeps it in the saved variables (`radarDumps`, the last three); `record on|off` keeps the last 20 seconds of states and events for that report (the settings window has a button for the report and a check box for the recording); `rebuild` lays the radar out again from nothing without a /reload. `unlock` shows it so it can be dragged, `lock` makes it click-through again, `reset` puts it back in the middle with default settings. Every setting is in the Radar Settings window (`config`, or the menu's Radar Settings button); the menu itself has the radar's switch and that button. |
| `options` | Opens this addon's page in the game's Options (under AddOns) — also triggered by typing `/gn` with no arguments: the arrow, beacon, trips, the frame guard and the tools. |
| `menu` | The short right-click menu at the cursor (also: right-click the minimap button or the arrow): arrow and silent mode toggles, the options page, reports and tests. |
| `silent [on\|off]` | Silences routine chat output from Grand Navigator (saved; explicit interactive commands like `/gn help` and `/gn silent` still reply). |
| `avoid [on\|off]` | Softly routes around opposing-faction towns and guard hubs (on by default; saved as `avoidEnemies = false` when off). |

### Test and debug

| Command | What it does |
|---|---|
| `a`, `b`, `draw add\|undo\|clear\|route\|check\|save N\|load N\|list` | The hand-made waypoint path. |
| `test [all\|verbose\|list\|group\|words]` | Unified test suite. Plain `test` runs the fast curated in-game regression + edge-case set (~21 tests) with a compact report (counts + FAIL/WARN only). `all` runs every test across all groups. `verbose` includes per-check details. `list` lists all tests. A group (`data`, `engine`, `jobs`, `nav`, `api`, `trip`, `edge`, `options`, `report`, `env`, `game`) or words run matching tests. |
| `quick` | The five-route printout. |
| `diag` (`/diag`) | Runs every check and opens the report (saved in `GrandNavigatorDB.diag`). |
| `debug` (`/debug`) | Starts recording; again to stop and open the log (saved in `GrandNavigatorDB.debug`). |
| `info [note]` (also `bad`) | Route info: position, route, mesh around you, opened for copying. |
| `errors [clear]` | The Lua errors the addon caught in itself. |
| `status`, `pos`, `log [n]`, `export`, `why [n]` | Status report; position and tile; the last log records; the last route as text; what drew or removed each overlay layer. |
| `rec start [N]\|stop\|show N\|list` | Record and compare a walk. |
| `floor [N]`, `anchor`, `track [on\|off]` | Floor layers under you (N forces one), store a floor anchor, floor sampling. |
| `mesh [yards\|off]`, `labels on\|off`, `clear`, `overlay`, `bar [show\|hide\|reset]`, `cache N` | Display and memory settings. |
| `taxi` | What the client says about flight paths right now. |
| `noflight`, `nozeppelin`, `noboat`, `notram`, `noteleport`, `nolift` | Toggle one ride kind off for the trip planner (saved). `nolift` stops routes from riding lifts (Undercity, Thunder Bluff, the Great Lift and others). |

## 2. Public API

`GrandNavigatorAPI`, revision 4 additions included, is documented call by call in `README.md` ("API for other addons") and at the top of `GrandNavigator/Api.lua`. Calls: `Route`, `RouteSync`, `Cancel`, `Track`, `Untrack`, `Aim`, `Current`, `Go`, `Stop`, `Trip`, `CanWalk`, `Covers`, `HasData`, `Player`, `Where`, `Restricted`, `ToWorld`, `ToMap`, `SetArrowColor`, `GetArrowColor`, `ResetArrowColors`, `OverlayRoutes`, `OverlayLook`, `BeaconTarget`, `On`, `Off`, `Fire` (internal use). Failures are answered with a `reason`, never thrown.

## 3. Saved variables (`GrandNavigatorDB`)

| Key | Written by | Content |
|---|---|---|
| `log` | `GN.Log` | Ring of the last 80 audit records (routes, floor decisions, checks). |
| `walks` | `/gn rec` | Recorded walks: name to samples. Grows with each recording; delete by editing the file with the game closed. |
| `paths` | `/gn draw save` | Hand-made waypoint paths by name. |
| `anchors` | `/gn anchor` | Floor anchors the player added. |
| `opts` | many | Settings, see section 4. |
| `dest` | `Nav` | The destination of the route in progress, so a `/reload` carries on with it. |
| `bind` | `Transport` | Where the Hearthstone goes: map, x, y and the client's bind name, learned when the client reports the bind; ignored when the name no longer matches. |
| `taxi`, `taxiSeen` | `Transport.Refresh` | Flight masters recorded when the taxi map opened; continents whose taxi map was seen. |
| `floorMemo` | `Floor` | Last known floor, written at most every 5 s while tracking and at logout. |
| `errors` | `GN.Fail` | The last 10 errors the addon caught (name, message, count, time). |
| `debug`, `diag`, `bad`, `suite` | `/debug`, `/diag`, `/gn info`, the Suite | Text of the last reports (`bad` keeps the last 20). |
| `auto`, `autoPartial` | `/gn test` | The last automatic test report; the results so far of a run that was cut short. |

## 4. Saved options (`GrandNavigatorDB.opts`)

A setting equal to its default is removed from the file.

| Key | Set by | Meaning |
|---|---|---|
| `style` | `/gn style` | `fastest` or `balanced` (default). A saved `roads` (the style was removed 2026-12-06) reads as balanced. |
| `look` | `/gn look` | `dots` or `dashes` (solid, the default, is not saved). |
| `worldEnds` | `/gn ends`, the options page | `true` when the world map shows a dot at each end of a route (off by default; the minimap and the radar keep theirs). |
| `noTransport` | `/gn noflight` etc. | Ride kinds switched off for the trip planner. |
| `arrow`, `arrowAt` | `/gn arrow` | `false` when the arrow is hidden; saved position after it was moved or centred (options page: Center On The Screen / Left To Right). |
| `radar`, `radarScale`, `radarAlpha`, `radarRoute`, `radarRouteSize`, `radarSize`, `radarBackdrop`, `radarFill`, `radarWalls`, `radarFloors`, `radarContours`, `radarStreets`, `radarWallWidth`, `radarLineWidth`, `radarDrag`, `radarIcons`, `radarLabels`, `radarPlayer`, `radarArrow`, `radarCone`, `radarConeSize`, `radarBudget`, `radarRecenter`, `radarArrowStyle`, `radarWait`, `radarDetail`, `radarSeam`, `radarMerge`, `radarCull`, `radarRecord`, `radarDecay`, `radarFade`, `radarShatter`, `radarMark`, `radarGivers`, `radarObjectives`, `radarServices`, `radarNames`, `radarAt` | `/gn radar`, the radar settings window, the menu | `true` when the radar is on; `false` when the edge fade is off; its pixels a yard, opacity, size, fill, wall, other-floor, contour and street opacity, line widths, whether the view can be dragged, arrow size, cone opacity and size and shatter time (a default is not saved); the name of the arrow picture when it is not `classic`; `false` when the cells do not wait for their fill pictures to load; `"full"` or `"light"` when the detail is not `balanced`; `true` when wall pieces are merged; `false` when the cells out of view are drawn too; `true` while the recorder is on; `"classic"` when the end of a route is marked with two crossed bars instead of the drawn X; where it was dragged to. |
| `arrowShape`, `arrowSize`, `arrowLabel`, `arrowDim`, `arrowSmooth`, `partyArrows`, `partyArrowScale` | the options page | Shape (default `classic`), defaults not saved; Size in pixels (default 44); `false` when the distance label, the dimming, the smoothing of route changes or the party arrows are off; the party arrows' size name (default `medium`, not saved). |
| `arrowLog` (in the saved variables, not an option) | `/gn info` | The last 40 changes of the arrow's state as text lines. |
| `minimapMenu`, `minimapAngle` | the options page, minimap button | `false` when the minimap button is hidden; saved angle in radians around the minimap rim after dragging. |
| `silent` | `/gn silent`, the options page, the menu | `true` when routine chat output is silenced. |
| `avoidEnemies` | `/gn avoid`, the options page | `false` when opposing-faction town avoidance is turned off (on by default). |
| `barMenu` | the action bar | Set once when the bar was hidden because its tools moved into the menu. |
| `bar` | the bar | Position, hidden flag and layout version of the action bar. |
| `arrive`, `tolerance` | `/gn arrive`, `/gn tolerance` | Yards. |
| `corpseAuto` | `/gn corpse auto` | `false` when the automatic corpse route is off. |
| `radarKeyDone` | the first login after the radar binding was added | `true` once the ` key was offered to the radar (bound when it had no action); it is not set again, so the key stays the player's to change in Key Bindings. |
| `tracker` | `/gn tracker` | `false` when the tracker line is hidden. |
| `preload` | `/gn preload`, the options page | `false` when the map data is not loaded during loading screens. |
| `frameGuard`, `jobShare` | `/gn guard`, the options page | `false` when the frame guard is off; the share of a frame the jobs may take, as a fraction, when it is not 0.4. |
| `quest`, `questSource` | `/gn quest` | `false` when quest following is off; `native` or `questie` when forced. |
| `draft`, `test` | waypoint path, route options | The waypoint draft and the route switches (cliffs, drops, noWater). |

## 5. Messages

| Message | Meaning |
|---|---|
| `error in <name>: <message> (/gn errors lists them)` | The addon caught a Lua error in its own code and kept going. Printed once a minute per distinct error. Send `/gn errors` output with a report. |
| `unknown command '<x>' (/gn help)` | Not a command. |
| `no position` / `no position from the map API` | The client hides the player's position (combat, instance, loading screen). |
| `needs QuestieDB` style lines from `/gn near`, `/gn quest` | QuestieDB is missing, still starting or has a different contract; the reason is printed. |

## 6. Tunable constants and how they were tested

Change one only with a before and after on the route gate.

| Constant | Value | Where | Notes |
|---|---|---|---|
| `Roads.DETOUR` | 0.5 | `Roads.lua` | Extra cost of bare ground against full road. |
| `Roads.HW` | 1.5 | `Roads.lua` | Heuristic weight with roads on. |
| `HARD_COST` (balanced) | 1.6 | `Search.lua` | Cost factor for ground of 40 degrees or more. |
| `STEEP_UP`, `CLIMB_GAIN`, `MAX_STEEP_RUN` | 2.5, 2.5, 20 yd | `Search.lua` | Climb rules. The run limit is for polygons of 50 degrees and more. |
| `Search.LOOK`, `Search.STEP_DZ` | 24 points, 1.0 yd | `Search.lua` | Final smoothing: how many route points ahead a straight shortcut is tried, and the most rise or fall per yard walked along it. |
| `Search.SECOND_STEPS`, `Search.SECOND_YD` | 12000 steps, 1500 yd | `Search.lua` | The second opinion: a search that cost no more than this many steps in all stages, between ends no further apart than this, is run again with the middle of each shared edge as its cost point (`opts.midEdge`) and the line that costs less (`Search.PathCost`, measured on the finished line) stands. `opts.single` turns it off. |
| `Nav.OFF`, `Nav.ARRIVE`, `Nav.REPAIR` | 8, 5, 150 yd | `tools/Nav.lua` | Off-line distance, arrival, repair stretch. |
| `Nav.REPAIR_WAIT` | 1.4 s | `tools/Nav.lua` | How long easing back must keep failing before a repair search starts. |
| `Nav.FRESH_MAX`, `Nav.STALE_RATIO`, `Nav.STALE_YD`, `Nav.FRESH_EVERY` | 500 yd, 1.25, 15 yd, 8 s | `tools/Nav.lua` | A line more than this much longer than the straight way, with the walker off it, is searched again from scratch (pins within 500 yd). |
| `Nav.STALE_SLACK`, `Nav.STALE_YD2`, `Nav.STALE_MIN`, `Nav.FRESH_FAR`, `Nav.FRESH_MS`, `Nav.FRESH_BACKOFF` | 0.08, 20 yd, 60 yd, 3000 yd, 1000 ms, 45 s | `tools/Nav.lua` | A line longer than the ratio of the last full search plus the slack is searched again, whether or not the walker is on it (pins 60 to 3000 yd away, last search under 1000 ms of work); a search that finds nothing shorter waits 45 s. |
| `Arrow.BEHIND`, `Arrow.DIM_ALPHA`, `Arrow.FADE_OUT`, `Arrow.FADE_IN` | 100 degrees, 0.35, 1.2 s, 1.0 s | `tools/Arrow.lua` | An aim further than BEHIND from straight ahead fades the arrow to DIM_ALPHA over FADE_OUT seconds (the whole way); it comes back to full over FADE_IN seconds. `Arrow.Fade(cur, want, dt)` is the step. |
| `Quest.ARRIVE`, `Quest.SAME_SPOT`, `Quest.IN_AREA`, `Quest.RETRY` | 15, 40, 60 yd, 30 s | `tools/Quest.lua` | Quest following. |
| `Mesh.maxTiles` | 14 | `Mesh.lua` | Decoded tile cache. |
| `Search.HOLD_TILES` | 6 | `Search.lua` | Tiles a `Search.Find` call keeps pinned across its stages until the call is over (they count against `Mesh.maxTiles`). |

A/B run, 2026-12-05, 50 gate routes, both maps, Balanced style (A = current values; length is against A on the routes both solved; turn = degrees of heading change per 100 yd; steps = median search steps):

| Variant | Solved | Length median / worst | Turn per 100 yd | Steps | Verdict |
|---|---|---|---|---|---|
| A (current) | 47 | 0 / 0 | 57.7 | 1563 | baseline |
| `Roads.DETOUR` 0.3 | 47 | 0 / +1.9% | 58.6 | 876 | same length, fewer steps; milliseconds did not fall, so no change |
| `Roads.DETOUR` 0.8 | 47 | +1.2% / +15.9% | 68.4 | 3021 | worse |
| `Roads.HW` 1.0 | 46 | +0.6% / +17.8% | 68.7 | 3839 | worse, loses a route |
| `HARD_COST` 1.3 | 47 | 0 / +1.5% | 60.1 | 1391 | no gain |
| `HARD_COST` 2.2 | 47 | 0 / +2.9% | 58.5 | 1859 | no gain |

In A, 3 of the 50 routes are unsolved: case 7 answers `unreachable` at once, cases 22 and 43 stop at the benchmark's 150000-step limit (about 5.6 s). The variants solve the same 47 (`Roads.HW` 1.0 loses one more). Result: the current constants stay.
