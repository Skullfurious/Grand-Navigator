# Grand Navigator roadmap

The five features below are the focus. Anything else waits until the maintainer asks for it.

The item being worked on is under "Next" in `AGENTS.md`. When it is done, record the result here and move the next one up.

| # | Feature | State | Next |
|---|---|---|---|
| 1 | Skirt opposing-faction territory (both factions) | In: flight master circles plus 6 cities and 7 towns (`Hazards.AREAS` in `Roads.lua`) | Test in game. Correct positions and sizes; add missed places |
| 2 | Performance | About 9% fewer search steps on 32 offline routes | Stop searching for walk routes that cannot exist (see below) |
| 3 | Trip arrival timer | Exists: distance and time left under the action bar, for routes and rides | Test in game and list what is wrong or missing |
| 4 | Spotlight-style search | First version in: `/gn find` and a key binding (`tools/Spotlight.lua`) | Test in game against the real QuestieDB |
| 5 | Enemy monster avoidance | Not started | Level-aware soft cost from QuestieDB spawn data |

Order: 1, 3 and 4 wait for the maintainer's tests in game, so 2 goes first. After the tests: fixes to 1, 3 and 4, then 5. Features 4 and 5 both read creature spawns from QuestieDB, so 4 builds what 5 needs.

## Tried: where not to go

| Idea | Result |
|---|---|
| Landmark (ALT) heuristic | 1 to 5% fewer search steps but 16 to 18% more CPU, and about 32 to 60 MB of data. An early simplified model looked far better and was wrong |
| Mesh decimation (merging polygons) | 14 to 15% fewer polygons, little speed gain, some routes 8 to 10% longer |
| Skipping the wider corridor after a step limit | No effect |
| Coarser or second LOD bake | Not tested. Poor outlook: can close doors or merge floors, and decimation suggests a small gain |
| Flat/complex region flags | Not tested. Poor outlook for the same reason |

## Open lead for performance

Walk-only searches with no possible route took 34 to 45% of search steps on 32 test routes. A prototype (breadth-first search over the mesh: skip cliffs, drops one way, no uphill exit from steep ground by edge midpoint) caught all 5 such routes and had no false alarms on 350 more pairs. It is not proven safe, was run on one data block per continent, and would need precomputed labels with a safe fallback.

## Parked

- Stormwind harbor jump: the data holds no drop over 13.4 yd (fall damage); a hand-recorded jump list is the likely fix (cause not verified).
- Undercity and Ironforge floors: NPC anchors exist only for southern Eastern Kingdoms. The client gives no player height.
- Road network and culling hidden floors.

## Before the next release

- Decide the version: the files say 1.2.0, which was never tagged, and the changelog has "Unreleased" changes on top of it.
- There is no release workflow. The zip is built and uploaded by hand.

## To test in game (maintainer)

- Features 1, 3 and 4 above, and Ctrl+Space for the search box.
- Routes in the rebuilt Eastern Kingdoms, including the Stormwind gryphon master stairs.
- Translated labels fit; Russian, Korean and Chinese letters show. Themes and "Match All Grand Addons".
