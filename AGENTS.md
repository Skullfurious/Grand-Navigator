# Grand Navigator

A navigation provider addon for World of Warcraft Forever (client 1.60.1, Interface 16001). It routes over a navigation mesh precomputed offline, draws routes on the minimap and world maps, plans trips that combine walking with flights, boats, zeppelins, the tram and portals, and exposes `GrandNavigatorAPI`. Its consumers, Grand Compass HUD, Grand Radar and Grand Spotlight, must keep working when it is absent.

Rules shared by every Grand addon are in `..\AGENTS.md` (the maintainer's working folder, not part of this repository). Read it first unless it is already in context.

## Status

- Released: `v1.2.0` (tagged and published on GitHub and CurseForge `1876850`). Development is on `1.2.1` (all five TOC files and `GN.version`) with an `Unreleased` section in `CHANGELOG.txt`.
- Vertical routing: nine tower profiles and city stairs in Floor.lua, survey in docs/STAIRS.md.
- Current work: visible hostile creature costs, two-ended trip checks and long-walk repairs. QuestieDB spawn coverage is still open.
- Latest: registered 10 boolean settings in `GrandThemeLink.settings` (with live language refresh) and registered `GrandNavigatorBar`, `GrandNavigatorStatus`, and `GrandNavigatorProgress` weather bounding boxes in `GrandThemeLink.weather`; wired route status strip, action bar, and progress bar to ThemeKit scanlines and corner ornaments; restored 1024x1024 RLE 3D arrow sprite sheets, fixed autopath arrival clearing (10 yd default, direct-distance and snapped-endpoint checks), and added NPC-talk destination clearing + optional `GrandNavigatorAPI.Go` metadata (revision 5).
- **Next:** roadmap feature 2 ("no walk route exists" label check) evaluated offline across all 3 continents and parked as no-go (0.3% step saving on 50-route benchmark once made sound; see `docs/ROADMAP.md`). Awaiting maintainer decision on next performance lead (e.g., finer ~130 yd patch graph) or in-game tests of features 1 and 3 before feature 5.
- Backlog: `docs/ROADMAP.md`. Do not start other features or explorations unless asked.
- Commit finished, tested changes straight to `main`, one logical change per commit so it can be reverted. No feature branches. Leave nothing uncommitted.

## Where to look

- `docs/ARCHITECTURE.md`: modules and load order (3, 5), data (4), known gaps (9). Read only the section you need.
- `docs/REFERENCE.md`: every command, saved option, constant and error message. `docs/TEST_KIT.md`: the in-game Suite. `NOTICE.md`: data sources and licences.
- In `GrandNavigator/`: engine at the top (`Core`, `Mesh`, `Search`, `Roads`, `Coarse`, `Gates`, `Floor`, `Transport`, `Api`), the rest in `tools/`. Goals, corpse route, tracker line, bindings: `Goals.lua`. Quests: `Quest.lua`, `QuestieData.lua`. Services: `Services.lua`. Drawing: `Overlay.lua`, `Arrow.lua`, `Beacon.lua`.
- `Nav.lua`: the drawn line is the player plus the old plan; the local `stale` rule starts a full search when the line is clearly longer than a fresh one would be.
- Data addons: `GrandNavigator_Data_EK`, `_KA`, `_ZI` (one block file per mesh region) and `_Gates`, each loaded once through `Mesh.LoadMap` or `Gates.Has`. `Preload.lua` loads the player's continent in the loading screen. `AnchorsData.lua` and `TransportData.lua` are plain files of the main addon.
- `ThemeKit.lua` and `Locales/Locale.lua` are copies; change only the masters.
- The radar is the separate addon Grand Radar. It reads `OverlayRoutes`, `OverlayLook` and `BeaconTarget`.

## Goals, in order

A lower goal never justifies breaking a higher one.

1. **Correct routes.** Every point is on walkable ground, on the right floor. An unwalkable route is a defect; so is a reachable goal reported as unreachable. Measure with `Audit.Path` (zero off-mesh samples) and the Suite.
2. **Predictable cost.** Never freeze a frame. Work is sliced to `GN.FrameBudget` (at most 2.5 ms); searches are bounded by steps and milliseconds; memory by the tile cache (14 decoded tiles). Every loop that can run longer than a fraction of a millisecond calls `GN.Slice()`.
3. **Routes people would choose.** Prefer roads, avoid steep hillsides, ride when it clearly beats walking. `Roads.DETOUR`, `HARD_COST`, `STEEP_UP`, `CLIMB_GAIN` and the 0.8 trip threshold in `Nav` were tuned from play; change one only with a recorded before and after on the Suite.
4. **Both continents, both factions.** Horde fixes need Horde characters; offline tests do not verify them.
5. **A small, stable API.** Additions are fine; changing an existing field bumps `GN.API_VERSION`.
6. **A publishable repository.** Every input is in `NOTICE.md`; generated data is traceable to a build and a recipe.

Non-goals: automating movement, targeting, casting or interaction; reading or changing other addons' data beyond their public data.

## Fixed rules

1. Generated data is never edited by hand. Change the generator (the maintainer's offline tooling, outside this repository), regenerate, keep the build number and recipe hash in the header.
2. Tracked files never name that tooling, its paths, or how the data is obtained. Say "generated offline by the author's tooling". Licence credits in `NOTICE.md` stay.
3. If a task needs files from the game folder, copy them to a temporary folder, delete the copies afterwards, and say so.
4. Do not install packages or work around a refused command. Report it.

## Code

- Globals: `GrandNavigator`, `GrandNavigatorAPI`, `GrandNavigatorDB`, `GrandThemeLink` (made by `ThemeKit.lua`), the bindings, slash commands and `GrandNavigator_Binding`. Nothing else, not even for a moment.
- Read client functions through `GN.Global(name)` (`false` when absent). Tests replace them through `GN.fakes` (`swap` in `AutoTest.lua`), never by assigning to `_G`.
- Unit state through `GN.IsGhost()` / `GN.Facing()`, positions through `GN.PlayerWorld()`, outside numbers through `GN.Finite` / `GN.GoodNumber` / `GN.GoodXY`.
- Anything the client calls runs inside the guards in `Core.lua` (`GN.On`, `GN.Guard`, `GN.Timed`, `GN.Run`). Bad input gets a reason (API) or a chat line (commands), never a Lua error. `/gn errors` shows what slipped through.
- A new public function or command gets a hostile-input test in the `options` group and its documentation in the same commit.
- Every error path in a job reports to the user or the log. A silent `pcall` needs a reason in a comment. Comments hold no history.

## Data

- State what a dataset is, its source, how it was built and its size (`NOTICE.md`, file header, `docs/ARCHITECTURE.md` section 4). Quantisation and merging state their error bound.
- Overlapping floors are a first-class case: represent them explicitly and mark unreliable areas.
- A data change needs the Suite and the offline regression routes. Trace a failure to a data or routing cause before changing anything.

## Verifying

- Every commit: zero FAIL and the same WARN list. Test tiers are in `..\AGENTS.md` under "Checks".
- Changes to `Mesh`, `Search`, `Gates`, `Coarse`, `Roads`, `Floor` or `Nav` need the route gate: 50 seeded routes, where a lost route or one over 5% longer fails. Save a new baseline only for a change you meant, with before and after in the changelog.
- Client API or drawing changes, and every release: the user runs `/diag`, the Suite window, then a few pin routes.
- Never ask the user to type a command or read command output, except `/gn debug` (or `/gdebug` / `/gdebug nav`). Diagnostics go to chat through `GN.Trace(tag, fmt, ...)`. A check needed in game becomes a test in the Suite or the automatic tests.
- Back claims with a measurement or a source.

## Release checklist

1. Update `CHANGELOG.txt`, `README.md` and `NOTICE.md` (it must match the data headers).
2. Run every check and the Suite; record the results.
3. When asked: run `..\publish.ps1 GrandNavigator <Version>` (bumps all five TOCs and `GN.version`, promotes `CHANGELOG.txt`, generates `RELEASE_NOTES.md`, commits, tags `vX.Y.Z`, pushes, and triggers `.github/workflows/release.yml` for GitHub Release + CurseForge).
