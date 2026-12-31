Added
- Shared Settings & Weather Registration: registered Grand Navigator's key boolean toggles in `GrandThemeLink.settings` (with live language updates) so addons like Grand Spotlight can search and toggle them safely, and registered `GrandNavigatorBar`, `GrandNavigatorStatus`, and `GrandNavigatorProgress` bounding boxes in `GrandThemeLink.weather` for ambient weather interactions.
- Theme Scanlines and Corner Ornaments: the route status strip, action bar, and auto-test progress bar now follow the active ThemeKit theme's colors, scanline settings (enable, opacity, spacing, tint color), and corner ornaments toggle, updating live with Grand Creator Kit previews.
- Shared Grand Minimap Button: one movable, theme-colored button on the minimap with a hover/click tray that opens settings for every installed Grand addon (or opens Grand Navigator Options directly when installed alone). Drag to move around the minimap, right-click to hide, or toggle Grand Minimap Button on the options page (synced across all Grand addons).
- Standardized slash commands to `/gn` and `/grandnavigator` (replacing `/grandnav`), and added the shared `/gdebug` command (`/gdebug` prints a concise status for each installed Grand addon; `/gdebug nav` runs `/gn debug`).

Changed
- Balanced routing now penalizes steep uphill climbs much more strongly: uphill steps use true 3D distance, `HARD_COST` rose from 1.6 to 2.6, uphill grades above 32 degrees add progressive comfort cost (`UPHILL_GAIN` 4.5), and unflagged climbs over 50 degrees incur a 6x penalty.
- Stitched long routes (`Gates.lua`) now forward route style, comfort and road options and refine windows by route cost (`Search.PathCost`) instead of raw 2D length.
- Rebuilt the precomputed shortcut table (`GrandNavigator_Data_Gates/GateData.lua`, 31,648 tile legs) offline with the tightened uphill rules and strict-steep checks.
- On the 50-route offline benchmark (49 solved, 0 lost, Balanced style): total route length changed from 75,274 to 74,662 yd (-0.8%), steep climbs fell from 24 to 18 (-25.0%), uphill yards on 40-50 degree ground fell from 1,850.2 to 1,188.9 (-35.7%), and uphill segments >=35 / >=40 / >=45 / >=50 degrees fell from 1,428.7 / 875.8 / 438.1 / 75.6 yd to 692.7 / 373.6 / 169.5 / 29.6 yd (-51.5% / -57.3% / -61.3% / -60.8%).

Fixed
- Restored the four 3D arrow sprite sheets (`media/arrow_*.tga`) to full 1024x1024 resolution (128x128 per frame, lossless RLE TGA) after they were downscaled to 256x256 in v1.2.0 and looked blurry/pixelated in game.
- Raised the default arrival distance from 5 to 10 yards, added direct-distance arrival checks in the autopath update loop (so destinations clear within arrival distance even while planning, when a route fails, or when a route snaps slightly off-mesh), and added automatic clearing when talking to the target NPC.
- Extended `GrandNavigatorAPI.Go` (version 1, revision 5) to accept optional `title`/`label`, `arrive`, `npcId`, and `npcName` fields so external callers like Grand Spotlight get NPC-talk clearing and custom arrival metadata.
- `Search.SteepRisk` now ignores downhill slides and drops, and its follow-up `strictSteep` search preserves `steepUp = false` on non-climbing routes so downhill steep polygons no longer trigger an uphill climbing route replacement.
- Releasing spirit now routes to your corpse even when a pre-death map pin or waypoint was active, and resumes that pin or waypoint when you are alive again if it is still set.
- Re-emitted map pin events while running back as a ghost (zone changes, reloads, or refreshes from other addons) no longer override the active corpse route.
- A pre-cached loose corpse path is always refined in the background and replaced by the full walkable route once ready.
- Standing directly on an indoor corner vertex advances smoothly down the next segment instead of aiming at your own feet.
- `GrandNavigatorAPI.Aim()` (with no id) now returns the same steered, floor-aware aim used by Grand Navigator's arrow.

Removed
- Built-in Spotlight search box (`tools/Spotlight.lua`, `/gn find`, `GRANDNAVIGATOR_FIND`, and the default `Ctrl+Space` binding) moved to the separate standalone addon Grand Spotlight (`Ctrl+Space`, `/gspot`), which routes through `GrandNavigatorAPI` when Grand Navigator is installed.
- Party Portrait Arrows (`tools/Party.lua`, `/gn arrow party`, options, and `"party"` kind in `GrandNavigatorAPI.SetArrowColor`) moved to Grand Compass HUD so party member direction indicators live with the HUD and work standalone.
