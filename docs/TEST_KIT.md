# Grand Navigator test kit

The tools that ship with the addon for checking routes in game. Slash commands are listed by `/gn help`.

## Action bar
Every button has a tooltip saying what it does and which slash command it is. Drag the `GN` tab to move the bar, right-click it to hide it (`/gn bar` shows it, `/gn bar reset` puts it back at the top). Switches light up while they are on; Debug pulses red while recording.

| Group | Buttons |
|---|---|
| Path (blue) | Test, A, B, Here, Undo, Check, Save, Load, Clear |
| Route options (amber) | Cliffs, Drops, Dry, Go, Route, Reset |
| View (green) | Mesh, Nums |
| Floor (purple) | Floor, Anchor, Track |
| Debug (red) | Walk, Debug, Diag, Bad route, Status, Test suite, Log, Export, ?, and four switches that remove a ride kind from trip planning: No flights, No zeppelins, No boats, No tram |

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
`/gn help` lists them. The ones the bar does not cover: `/gn pos`, `/gn status`, `/gn cache N`, `/gn overlay` (restart drawing after an error), `/gn rec show NAME`, `/gn go x y [z] [cliffs] [nodrops] [nowater] [inset=N] [swim=N]`.

## Audit
Every route is checked sample by sample: each yard of a route must lie on a polygon whose height is within what a step can climb of the height a step earlier. Falls are checked at their ledge and landing. Routes this engine makes are corridor-bound, so any miss on one of them is an engine fault; on a hand-made path it shows where the line leaves the mesh. `the offline audit script in the tooling repository` repeats the check offline on the saved variables.

## Floor detection
The client gives no player height, so the layer is inferred: one layer under you means that one; several are narrowed by following the layers you could have walked from, by NPC conversations (creature id and known spawn height) and by `/gn anchor`; `/gn floor N` forces one. It never guesses: ambiguous results are labelled and searches start from every remaining layer.


## Autopath and bad route reports

- Ctrl+Shift+Left-click the minimap, World Map or OpenMap (test mode off): the route from where you stand to that spot is drawn. The drawn line follows you as you walk and shows what is left. If you stay more than 8 yd off it for about 0.3 s, a stretch of about 45 yd around you is searched again; if that fails the whole route is planned again. It stops on arrival (5 yd) or with `/gn stop` / the Stop button. The 3D view cannot aim, so click a map.
- A pin set on the World Map becomes the destination at once; removing the pin stops the route.
- A far destination is also checked against a trip (flights, boats, zeppelins, the tram, portals); if the trip is clearly faster it is followed leg by leg (`/gn trip` lists the legs).
- With test mode on, the same click adds a test waypoint instead.
- `/gn bad [note]` / Bad button: writes position, facing, floor state, the on-screen route (every point with the mesh layers under it), the polygons around you and the straight-line audit to the copy window and to `GrandNavigatorDB.bad`. `/reload` afterwards so the file is written.
- `/gn mesh [yards|off] [tri|outline] [all|own]`: mesh view on the minimap, World Map and OpenMap. Outline is the default; `tri` draws every triangle.

