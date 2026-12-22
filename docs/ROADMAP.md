# Grand Navigator roadmap

The five features below are the focus. Anything else waits until the maintainer asks for it.

| # | Feature | State | Next |
|---|---|---|---|
| 1 | Skirt opposing-faction territory (both factions) | In: flight master circles plus 6 cities and 7 towns (`Hazards.AREAS` in `Roads.lua`) | Test in game. Correct positions and sizes; add missed places |
| 2 | Performance | About 9% fewer search steps on 32 offline routes | Stop searching for walk routes that cannot exist (see below) |
| 3 | Trip arrival timer | Exists: distance and time left under the action bar, for routes and rides | Test in game and list what is wrong or missing |
| 4 | Spotlight-style search | Partly: `/gn near` finds services and trainers through QuestieDB | A search box covering repair, ammo, trainers, places, enemies and rares |
| 5 | Enemy monster avoidance | Not started | Level-aware soft cost from QuestieDB spawn data |

Suggested order after testing 1 and 3: 4, then 2, then 5. Features 4 and 5 both read creature spawns from QuestieDB, so 4 builds what 5 needs.

## Performance notes

- About a third to half of search steps on the test routes went to walk-only searches with no possible route. A prototype that labels unreachable ground caught them, but it is not proven safe and needs precomputed data.
- Tried and rejected: landmark heuristic (more CPU), mesh decimation (longer routes).

## Parked

Stormwind harbor jump, Undercity and Ironforge floor detection, road network, culling hidden floors, coarser bake.
