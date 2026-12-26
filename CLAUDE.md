# CLAUDE.md: Grand Navigator

Guide for anyone (human or coding assistant) changing this repository. Read it first. Architecture details are in `docs/ARCHITECTURE.md`, data sources in `NOTICE.md`.

## Where you are, and where builds go

| What | Where |
|---|---|
| Source (edit and commit here) | This folder: `GrandNavigator/` (main addon), `GrandNavigator_Data_*/`, `docs/` |
| Deploy script | `..\deploy.ps1`, one folder above this one. It is not part of this repository |
| Game folder (build output) | The `-AddOns` default inside `..\deploy.ps1` |
| Zip builds | Written next to `..\deploy.ps1` |

Do not read, write or run git in the game's `Interface\AddOns` folder; deploying with the script is the only contact with it. It holds deployed copies, which the next deploy overwrites. `Interface\AddOns\...` paths inside Lua and TOC files are the game client's runtime paths; keep them.

When you give the user a command to run, start the block with `cd` to the full path of the folder it runs in (here `cd D:\dev\mods\wowf\GrandNavigator`), so it can be pasted from anywhere.

Run from this folder, in PowerShell, when the user asks for a deploy or an in-game test:

```powershell
# cd: go to the folder the script path is relative to
cd D:\dev\mods\wowf\GrandNavigator
# -ExecutionPolicy Bypass: lets this unsigned script run, for this one process only
# -File: the script to run; what follows goes to the script
# -DryRun: list what would be copied and removed, and change nothing
powershell -ExecutionPolicy Bypass -File ..\deploy.ps1 GrandNavigator -DryRun
# no switch: copy into the game, then write a timestamped zip
powershell -ExecutionPolicy Bypass -File ..\deploy.ps1 GrandNavigator
```

- `-Clean` deletes this addon's game folders and copies everything fresh, discarding edits made there. Use it only when the user asks.
- `-ZipOnly` packages without touching the game folder. `-NoZip` deploys without packaging.
- If the script reports newer files in the game folder, stop and show the user. `-Force` overwrites them.
- A Lua change needs `/reload`. A new file or a TOC change needs a full client restart.

If `AGENTS.md` exists beside this file, read it too: it holds the maintainer's local test commands.

## Focus and workflow

- Work from `docs/ROADMAP.md`. Do not start other features or explorations unless asked.
- Commit finished, tested changes straight to `main`, one change per commit so it can be reverted. No feature branches. Leave nothing uncommitted.
- Push only when asked. The maintainer deploys and tests in game.

## What this project is

Grand Navigator (GN) is a navigation provider addon for World of Warcraft Forever (client 1.60.1, Interface 16001). It routes over a navigation mesh precomputed offline, draws routes on the minimap and the world maps, plans trips that combine walking with flights, boats, zeppelins, the tram and portals, and exposes `GrandNavigatorAPI` to other addons. Its consumers are Grand Compass HUD and Grand Radar, which must keep working when GN is absent.

## Goals

Goals are ordered. A lower goal never justifies breaking a higher one.

1. **Correct routes.** Every route point lies on walkable ground, on the right floor. A route that cannot be walked is a defect, and so is a reachable goal reported as unreachable. Measure with `Audit.Path` (zero off-mesh samples on routes the engine makes) and with the in-game Suite.
2. **Predictable cost.** Searching never freezes a frame. Work is sliced to `GN.FrameBudget` (at most 2.5 ms a frame: two fifths of the frame as the game runs it, less after a hitch; `/gn guard off` restores the old rule of topping a frame up to 20 ms) and every search is bounded by step count and the milliseconds of work it has done. Memory stays bounded by the tile cache (14 decoded tiles).
3. **Routes people would choose.** Prefer roads, avoid steep hillsides, use rides when they beat walking by a clear margin. The constants that express this (`Roads.DETOUR`, `HARD_COST`, `STEEP_UP`, `CLIMB_GAIN`, the 0.8 trip threshold in `Nav`) are tuned from play testing; change one only with a recorded before and after on the Suite.
4. **Both continents, both factions.** Alliance is better tested today. Horde fixes need Horde characters; do not mark them verified from the offline tests alone.
5. **A small, stable API.** Other addons depend on `GrandNavigatorAPI`. Additions are allowed; changes to existing fields bump `GN.API_VERSION`.
6. **A repository that can be published.** Every input listed in `NOTICE.md`, generated data traceable to a build and a recipe.

## Non-goals

- GN does not automate movement, target, cast or interact with the game world. It draws and reports.
- GN does not read or change other addons' data.

## Full deploy

`full-deploy.ps1` (double-click `full-deploy.cmd`) pushes `main` when everything is committed, deploys into the game, writes a new zip beside `..\deploy.ps1` and deletes this addon's older zips there. It takes `-DryRun` and `-Clean`. Because it pushes, run it only when the user asks for a full deploy.

## Fixed rules

1. Change only addons the user created. Other addons are read, never modified.
2. Never write into the game folder by hand. Deploying goes through `..\deploy.ps1` (see Where you are). If a task needs files from the game folder, copy what the task needs to a temporary folder, work there, delete the copies afterwards, and say that you did.
3. Generated data is never edited by hand. Change the generator (the maintainer's offline tooling, kept outside this repository), regenerate, and keep the build number and recipe hash in the header.
4. Do not push, tag or publish a release unless the user asks.
5. The client refuses addons that register for `COMBAT_LOG_EVENT_UNFILTERED`. Do not.
6. Do not call the game's own UI functions from addon code in a way that taints secure frames.
7. Do not install packages or work around a refused command. Report it.

## Code standards

- Lua 5.1 only: no `goto`, no integer division, no bit operators, no yielding inside `pcall`.
- One public global (`GrandNavigator`), plus `GrandNavigatorAPI` and `GrandNavigatorDB`. Everything else is local. Check with a global-write linter after edits.
- Every function has a comment saying what it does and what it returns. Delete stale comments; do not leave history in comments.
- No dead code, unused locals, or settings nobody reads.
- Never write a client global, not even for a moment: tainted globals break the client's own code. Addon code reads client functions through `GN.Global(name)` (`false` when absent); tests replace them through `GN.fakes` (the `swap` helper in `AutoTest.lua`), never by assigning to `_G`. `globals_audit.py` lists every global the addon writes; the only ones are `GrandNavigator`, `GrandNavigatorAPI`, `GrandNavigatorDB`, the bindings, the slash commands and `GrandNavigator_Binding`.
- Wrap client calls that can fail in `pcall`. Do not compare, index or do arithmetic on values the client marks secret (`issecretvalue`): read unit state through `GN.IsGhost()` / `GN.Facing()`, positions through `GN.PlayerWorld()`, and check every number from outside with `GN.Finite` / `GN.GoodNumber` / `GN.GoodXY`.
- Anything the client calls (events, scripts, hooks, slash commands, callbacks) runs inside the guards in `Core.lua` (`GN.On`, `GN.Guard`, `GN.Timed`, `GN.Run`). A new hook uses `GN.Guard(name, fn)`. A public function answers bad input with a reason (API) or a chat line (commands), never a Lua error; `/gn errors` shows what slipped through. New public functions get a hostile-input test in the `options` group.
- Per-frame code allocates little. Searches run inside `GN.Run` and call `GN.Slice()` in their loops.
- Every error path in a job reports to the user or the log. A silent `pcall` needs a reason in a comment.
- Syntax-check every file after editing. A Lua change needs `/reload`; a new file or a TOC change needs a full client restart.

## Data standards

- Say what a dataset is, where it came from, how it was built and how big it is (`NOTICE.md`, the file header, `docs/ARCHITECTURE.md` section 4).
- Quantisation and merging state their error bound in the generator and in the docs.
- Overlapping floors are a first-class case. Represent them explicitly and mark areas where data is unreliable.
- A data change needs a validation run: the Suite and the offline regression routes. A failure is traced to a data cause or a routing cause before anything changes.

## How to verify work

| Check | What | When |
|---|---|---|
| Syntax | Load each file with `load` under Lua 5.1 | Every edit |
| Globals and dead code | Global writes at load; unused locals, uncalled functions, TOC files | Every edit |
| Docs | Every command, API call, saved option and module is documented | Every commit that adds one |
| Hostile input | Garbage into every public call and slash command, and the `options` group | Any new public function or command |
| Offline suite | Every group of the automatic tests: zero FAIL and the same WARN list | Every commit |
| Route gate | 50 seeded routes against the saved baseline; a lost route or one over 5% longer fails | Any change to Mesh, Search, Gates, Coarse, Roads, Floor or Nav; save a new baseline only for a change you meant and put before and after in the changelog |
| Trip plans | The `trip` group of the offline suite | Any change to Transport |
| Suite cases | Suite window in game (`/gn test suite`) | Before every release |
| In game | `/diag`, then the Suite, then a few pin routes | Anything that touches the client API or drawing |

How to run the offline checks is in `AGENTS.md` (local, not part of this repository).

The offline checks cannot judge drawing, click handling or the client's API behaviour. State plainly what was and was not verified, and ask the user to test the rest in game.

## Working agreements

- Be direct. No flattery, no yes-man answers. Back claims with a measurement or a source.
- Write plain, factual public text. No emojis, no marketing tone. Avoid sentences of the form "not X, but Y".
- Group questions in a bulleted list at the end of a message.
- When explaining multi-step work or a command line, say why each step is taken and what each flag does.
- The user never types slash commands except `/gn debug`. Do not ask them to run a command or read command output. Diagnostics go to chat through `GN.Trace(tag, fmt, ...)`, which writes only while debug is on. A check that has to be made in game becomes a test in the Suite or the automatic tests, and the user is asked to run that test.
- The user is often away. Do the work that needs no input, say which reading of the request you took, and list what to check on return.
- Commits end with the attribution lines the session supplies. One logical change per commit.

## Where things live

- Data addons: `GrandNavigator_Data_EK`, `_KA`, `_ZI` (one block file per mesh region, one addon per continent) and `_Gates`. Each is loaded once through `Mesh.LoadMap` or `Gates.Has`; `Preload.lua` loads the player's continent in the loading screen so no job pays for a data file. The anchors and the transport tables are plain files of the main addon (`AnchorsData.lua`, `TransportData.lua`). A new data addon or TOC change needs a full client restart.
- Frame budget: `GN.budget` is 2.5 ms. Every loop of a job that can run longer than a fraction of a millisecond calls `GN.Slice()`; a new loop without one is a defect, found by profiling the gaps between `GN.Slice` calls offline.
- Mesh, gate, tile-graph and road data exist for both continents. Generated data is described in `NOTICE.md` and `docs/ARCHITECTURE.md` section 4.
- Goals, corpse route, tracker line, key bindings and floor memory: `GrandNavigator/tools/Goals.lua`, `Floor.lua`. Quest routing: `tools/Quest.lua`, `tools/QuestieData.lua`. Nearby services: `tools/Services.lua`.
- Route arrow: `tools/Arrow.lua`. Party arrows: `tools/Party.lua`. On-screen beacon: `tools/Beacon.lua`. The radar is no longer part of this addon: it is the separate addon Grand Radar, which reads `GrandNavigatorAPI.OverlayRoutes`, `OverlayLook` and `BeaconTarget`.
- Route staleness: the drawn line is the player plus the old plan. The local `stale` rule in `tools/Nav.lua` triggers a full search when the line is clearly longer than a fresh one would be.
- Drawing, click handling and the client's API behaviour cannot be judged by the offline checks. Anything in those areas is unverified until it has been tried in game; say so.

## Release checklist

1. Bump `## Version` in every TOC and `GN.version` in `Core.lua`.
2. Update `CHANGELOG.txt`, `README.md` and `NOTICE.md`.
3. Syntax-check and lint every file; confirm every file named in a TOC exists.
4. Run the regression routes, trip plans and Suite; record the results.
5. Confirm `NOTICE.md` matches the data headers.
6. Commit, confirm `git status --short` is clean, then build the zip with `..\deploy.ps1 GrandNavigator -ZipOnly`. The script packages the files on disk, so a clean tree is what keeps untracked work out.
7. Push, tag and publish only when the user asks.

## Localization (standing rule)

Every text a player sees is translated. Do this for each new or changed feature without being asked; a feature is not finished until it is done.

1. Never put plain English in the UI, chat replies, tooltips, alerts, menus, setup tour or key binding names. Use `L["English text"]`, `LocText` for text set once on a widget, and `LocKey("English text")` for text kept in a table.
2. Use whole sentences with `%s`/`%d` in one key. Never join translated pieces. Text kept in tables at load time is translated when it is shown.
3. Set fonts through `LocFont`/`LocaleFont`, never a bare `SetFont`, so Chinese, Korean and Russian letters appear.
4. In the same change, write the translation in every file in `GrandNavigator\Locales\`, matching the terms already used there. When an English text changes, its key changes in every language. When a text goes away, remove its key.
5. Changing the language must update the new text without a reload, and long translations must fit the control.
6. Check from the folder above this one: `python locale-kit\locales.py check GrandNavigator --strict`. It must report no problems. Rules, fixed terms and steps for new languages are in `..\locale-kit` (`README.md`, `GLOSSARY.md`, `TRANSLATE.md`), which is not part of this repository. A new helper that translates its own arguments goes into `..\locale-kit\projects\GrandNavigator.json`.
7. Errors, logs and debug output meant for the author stay in English.
