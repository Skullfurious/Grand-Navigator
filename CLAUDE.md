# CLAUDE.md: Grand Navigator

Guide for anyone (human or coding assistant) changing this repository. Read it first. Architecture details are in `docs/ARCHITECTURE.md`, data sources in `NOTICE.md`.

## What this project is

Grand Navigator (GN) is a navigation provider addon for World of Warcraft Forever (client 1.60.1, Interface 16001). It routes over a navigation mesh baked offline from the game's terrain, draws routes on the minimap, World Map and OpenMap, plans trips that combine walking with flights, boats, zeppelins, the tram and portals, and exposes `GrandNavigatorAPI` to other addons. The first consumer is CHUD (Compass HUD), which must keep working when GN is absent.

## Goals

Goals are ordered. A lower goal never justifies breaking a higher one.

1. **Correct routes.** Every route point lies on walkable ground, on the right floor. A route that cannot be walked is a defect, and so is a reachable goal reported as unreachable. Measure with `Audit.Path` (zero off-mesh samples on routes the engine makes) and with the in-game Suite.
2. **Predictable cost.** Searching never freezes a frame. Work is sliced to `GN.budget` (8 ms) and every search is bounded by step count and wall-clock time. Memory stays bounded by the tile cache (14 decoded tiles).
3. **Routes people would choose.** Prefer roads, avoid steep hillsides, use rides when they beat walking by a clear margin. The constants that express this (`Roads.DETOUR`, `HARD_COST`, `STEEP_UP`, `CLIMB_GAIN`, the 0.8 trip threshold in `Nav`) are tuned from play testing; change one only with a recorded before and after on the Suite.
4. **Both continents, both factions.** Alliance is better tested today. Horde fixes need Horde characters; do not mark them verified from the offline harness alone.
5. **A small, stable API.** Other addons depend on `GrandNavigatorAPI`. Additions are allowed; changes to existing fields bump `GN.API_VERSION`.
6. **A repository that can be published.** No Blizzard files, every input listed in `NOTICE.md`, generated data traceable to a build and a recipe.

## Non-goals

- GN does not automate movement, target, cast or interact with the game world. It draws and reports.
- GN does not read or change other addons' data.
- GN does not ship game assets of any kind.

## Fixed rules

1. Change only addons the user created. Other addons in the AddOns folder (OpenMap, Questie, ShortestPathForever, Pathlab and others) are read, never modified.
2. Never write into the game folder, and never ship a file from the game. If a task needs game files, copy what it needs to a temporary folder, work there, delete the copies afterwards, and say that you did.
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
- Wrap client calls that can fail in `pcall`. Do not compare values the client marks secret (`issecretvalue`).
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
| Globals | Bytecode global-write linter | Every edit |
| Regression routes | Offline harness (`rg2.py`), `GN_ROOT` and `GN_ADDONS` exported | Any change to Mesh, Search, Gates, Coarse, Roads |
| Trip plans | Offline harness (`tq.py`) | Any change to Transport |
| Suite cases | `harness/su.py a b` offline; Suite window in game | Before every release |
| In game | `/diag`, then the Suite, then a few pin routes | Anything that touches the client API or drawing |

The offline harness cannot judge drawing, click handling or the client's API behaviour. State plainly what was and was not verified, and ask the user to test the rest in game.

## Working agreements

- Be direct. No flattery, no yes-man answers. Back claims with a measurement or a source.
- Write plain, factual public text. No emojis, no marketing tone. Avoid sentences of the form "not X, but Y".
- Group questions in a bulleted list at the end of a message.
- When explaining multi-step work or a command line, say why each step is taken and what each flag does.
- The user is often away. Do the work that needs no input, say which reading of the request you took, and list what to check on return.
- Commits end with the attribution lines the session supplies. One logical change per commit.

## Current state (2026-12-02)

- Both continents have mesh, gate and tile-graph data. Road data exists for both.
- Open items: planning time for Nethergarde Keep to Lakeshire Pass; route offset near Menethil Harbor against OpenMap art; Horde docks and zeppelins; generic dirt roads missing from road data; tuning of comfort and road constants; Floor accuracy when stacked areas are entered unusually.
- Open decision: whether baked derivatives may be published. It must be settled and recorded in `NOTICE.md` before the first public release.
- The tooling repository (`gn-tools`) is separate and local. Publishing the addon without it leaves the data unreproducible; decide whether to publish it too.

## Release checklist

1. Bump `## Version` in every TOC and `GN.version` in `Core.lua`.
2. Update `CHANGELOG.txt`, `README.md` and `NOTICE.md`.
3. Syntax-check and lint every file; confirm every file named in a TOC exists.
4. Run the regression routes, trip plans and Suite; record the results.
5. Confirm no file from the game is in the tree and that `NOTICE.md` matches the data headers.
6. Build the zip from `git archive` so it has no `.git`.
7. Push, tag and publish only when the user asks.
