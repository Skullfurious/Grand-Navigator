# CLAUDE.md: Grand Navigator

Guide for anyone (human or coding assistant) changing this repository. Read it first. Architecture details are in `docs/ARCHITECTURE.md`, data sources in `NOTICE.md`.

## What this project is

Grand Navigator (GN) is a navigation provider addon for World of Warcraft Forever (client 1.60.1, Interface 16001). It routes over a navigation mesh baked offline from the game's terrain, draws routes on the minimap, World Map and OpenMap, plans trips that combine walking with flights, boats, zeppelins, the tram and portals, and exposes `GrandNavigatorAPI` to other addons. The first consumer is CHUD (Compass HUD), which must keep working when GN is absent.

## Goals

Goals are ordered. A lower goal never justifies breaking a higher one.

1. **Correct routes.** Every route point lies on walkable ground, on the right floor. A route that cannot be walked is a defect, and so is a reachable goal reported as unreachable. Measure with `Audit.Path` (zero off-mesh samples on routes the engine makes) and with the in-game Suite.
2. **Predictable cost.** Searching never freezes a frame. Work is sliced to `GN.FrameBudget` (about 3 to 5 ms, topping a frame up to 20 ms or taking a fifth of a longer one) and every search is bounded by step count and the milliseconds of work it has done. Memory stays bounded by the tile cache (14 decoded tiles).
3. **Routes people would choose.** Prefer roads, avoid steep hillsides, use rides when they beat walking by a clear margin. The constants that express this (`Roads.DETOUR`, `HARD_COST`, `STEEP_UP`, `CLIMB_GAIN`, the 0.8 trip threshold in `Nav`) are tuned from play testing; change one only with a recorded before and after on the Suite.
4. **Both continents, both factions.** Alliance is better tested today. Horde fixes need Horde characters; do not mark them verified from the offline harness alone.
5. **A small, stable API.** Other addons depend on `GrandNavigatorAPI`. Additions are allowed; changes to existing fields bump `GN.API_VERSION`.
6. **A repository that can be published.** Every input listed in `NOTICE.md`, generated data traceable to a build and a recipe.

## Non-goals

- GN does not automate movement, target, cast or interact with the game world. It draws and reports.
- GN does not read or change other addons' data.

## Fixed rules

1. Change only addons the user created. Other addons in the AddOns folder (OpenMap, Questie, ShortestPathForever, Pathlab and others) are read, never modified.
2. Never write into the game folder. If a task needs files from it, copy what the task needs to a temporary folder, work there, delete the copies afterwards, and say that you did.
3. Generated data is never edited by hand. Change the generator in the tooling repository (`gn-tools`), regenerate, and keep the build number and recipe hash in the header.
4. Do not push, tag or publish a release unless the user asks.
5. The client refuses addons that register for `COMBAT_LOG_EVENT_UNFILTERED`. Do not.
6. Do not call the game's own UI functions from addon code in a way that taints secure frames.
7. Do not install packages or work around a refused command. Report it.

## Code standards

- Lua 5.1 only: no `goto`, no integer division, no bit operators, no yielding inside `pcall`.
- One public global (`GrandNavigator`), plus `GrandNavigatorAPI` and `GrandNavigatorDB`. Everything else is local. Check with a global-write linter after edits.
- Every function has a comment saying what it does and what it returns. Delete stale comments; do not leave history in comments.
- No dead code, unused locals, or settings nobody reads.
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

| Check | How | When |
|---|---|---|
| Syntax | Load each file with `load` under Lua 5.1 | Every edit |
| Globals | `python3 globals_audit.py` in `gn-tools/harness` (global writes at load); `static_audit.py` (unused locals, uncalled functions, TOC files) | Every edit |
| Docs | `python3 docs_check.py`: every command, API call, saved option and module is documented | Every commit that adds one |
| Hostile input | `python3 fuzz.py` and the `options` group: garbage into every public call and slash command | Any new public function or command |
| Offline suite | `python3 auto_run.py full` in `gn-tools/harness`, `GN_ROOT` and `GN_ADDONS` exported; zero FAIL and the same WARN list | Every commit |
| Route gate | `python3 bench_gate.py` in `gn-tools/harness/bench` (about a minute): 50 seeded routes against the saved baseline; a lost route or one over 5% longer fails | Any change to Mesh, Search, Gates, Coarse, Roads, Floor or Nav; save a new baseline (`--save`) only for a change you meant and put before and after in the changelog |
| Trip plans | The `trip` group of the offline suite | Any change to Transport |
| Suite cases | Suite window in game (`/gn suite`) | Before every release |
| In game | `/diag`, then the Suite, then a few pin routes | Anything that touches the client API or drawing |

The offline harness cannot judge drawing, click handling or the client's API behaviour. State plainly what was and was not verified, and ask the user to test the rest in game.

## Working agreements

- Be direct. No flattery, no yes-man answers. Back claims with a measurement or a source.
- Write plain, factual public text. No emojis, no marketing tone. Avoid sentences of the form "not X, but Y".
- Group questions in a bulleted list at the end of a message.
- When explaining multi-step work or a command line, say why each step is taken and what each flag does.
- The user is often away. Do the work that needs no input, say which reading of the request you took, and list what to check on return.
- Commits end with the attribution lines the session supplies. One logical change per commit.

## Current state (2026-12-05)

- Both continents have mesh, gate and tile-graph data. Road data exists for both. Offline suite: 10 groups (`auto_run.py <group>`), 0 failures, one known warning (5 docks whose walk point is wet or on another floor, the Horde issue); route gate: 50 routes, 0 fail.
- Known gaps (details in the project docs `grand_navigator_STATUS_REVIEW_2026-12-05` and `grand_navigator_BENCHMARK_2026-12-05`): mesh seams where neighbouring polygons share a boundary without a link; goals that other engines reach over steep ground or down a cliff, which GN refuses by design; Horde docks and zeppelins; comfort changes (forward-only progress, tolerance, route-line style); the 311 ms "other" slice and the logging slice.
- Goals, corpse route, tracker line, key bindings and the floor memory live in `GrandNavigator/tools/Goals.lua` and `Floor.lua` (parity batch, see `grand_navigator_PARITY_2026-12-05`). Only offline-tested so far; the in-game checklist is in that doc.
- Quest routing lives in `GrandNavigator/tools/Quest.lua` (focus, places, following) and `tools/QuestieData.lua` (reads QuestieDB's public library, contract 2). Tested offline against stand-ins only; the real QuestieDB shapes (`Quest.finishedBy`, `Quest.objectives`, `Npc.spawns`, zone tables) need an in-game check. `tools/Services.lua` (`/gn near`) reads NPC flags and spawns through the same `GN.QDB`; same caveat.
- The tooling repository (`gn-tools`) is separate and local, with the benchmark and the route gate under `harness/bench`. Publishing the addon without it leaves the data unreproducible; decide whether to publish it too.

## Release checklist

1. Bump `## Version` in every TOC and `GN.version` in `Core.lua`.
2. Update `CHANGELOG.txt`, `README.md` and `NOTICE.md`.
3. Syntax-check and lint every file; confirm every file named in a TOC exists.
4. Run the regression routes, trip plans and Suite; record the results.
5. Confirm `NOTICE.md` matches the data headers.
6. Build the zip from `git archive` so it has no `.git`.
7. Push, tag and publish only when the user asks.
