# Grand Navigator roadmap

The five features below are the focus. Anything else waits until the maintainer asks for it.

The item being worked on is under "Next" in `AGENTS.md`. When it is done, record the result here and move the next one up.

| # | Feature | State | Next |
|---|---|---|---|
| 1 | Skirt opposing-faction territory (both factions) | In: flight master circles plus 6 cities and 7 towns (`Hazards.AREAS` in `Roads.lua`) | Test in game. Correct positions and sizes; add missed places |
| 2 | Performance | About 9% fewer search steps on 32 offline routes; "no walk route exists" label check tested offline across all continents and parked (no-go: 0.3% step saving on 50-route benchmark once made sound) | Decide next performance lead (e.g., finer ~130 yd patch graph for detour corridors, or tuning `firstLimit` / corridor handoff) or move to feature 5 after in-game tests of 1 and 3 |
| 3 | Trip arrival timer | Exists: distance and time left under the action bar, for routes and rides | Test in game and list what is wrong or missing |
| 4 | Spotlight-style search | Moved to the separate standalone addon `GrandSpotlight` (`Ctrl+Space`, `/gspot`), which routes through `GrandNavigatorAPI` | Maintained in `GrandSpotlight` |
| 5 | Enemy monster avoidance | Live avoidance implemented | Level-aware cost from readable enemy positions. QuestieDB spawn coverage remains open |

Order: 1 and 3 wait for the maintainer's tests in game, so 2 goes first. After the tests: fixes to 1 and 3, then 5. A future extension could read creature spawns from QuestieDB via `tools/QuestieData.lua`.

## Tried: where not to go

| Idea | Result |
|---|---|
| Landmark (ALT) heuristic | 1 to 5% fewer search steps but 16 to 18% more CPU, and about 32 to 60 MB of data. An early simplified model looked far better and was wrong |
| Mesh decimation (merging polygons) | 14 to 15% fewer polygons, little speed gain, some routes 8 to 10% longer |
| Skipping the wider corridor after a step limit | No effect |
| Coarser or second LOD bake | Not tested. Poor outlook: can close doors or merge floors, and decimation suggests a small gain |
| Flat/complex region flags | Not tested. Poor outlook for the same reason |
| Precomputed "no walk route exists" labels | **No-go.** Tested offline across all 3 continents (26 blocks, 1,757 tiles, 8.42M polygons). The earlier edge-midpoint prototype had real false alarms (see breakdown below). A corrected sound check achieved 0 false alarms across 1,500+ pairs and cost 0.79 MB base64 (17 KB RAM for 14 cached tiles, 0.11 us/lookup), yet saved only 0.0% steps on the 11 AutoTest routes, 0.3% steps (0.5% ms) on the 50-route benchmark, and 9.2% steps (6.2% ms) on the 68-route edge benchmark |

## Offline evaluation: "no walk route exists" check

Evaluated offline across all 3 continents and all 26 data blocks (Eastern Kingdoms: 10 blocks, 736 tiles, 3,432,242 polygons; Kalimdor: 14 blocks, 988 tiles, 4,858,761 polygons; Zephras Isle: 2 blocks, 33 tiles, 129,021 polygons; 26,023,192 links, 19,652 cross-block links, 0 dropped cross-tile links, 145,587 drops, 81 bridges, 16 lift links). Predictions were verified against real `Search.Find(..., { steepUp = false })` on 212 benchmark routes (11 AutoTest, 50 seeded gate, 68 edge, 80 random, 3 hand-picked/report), 747 targeted adversarial pairs (steep-midpoint disagreements, all 81 bridges, 11 lift routes, 143 multi-floor city pairs, 232 cross-block boundary pairs, 140 steep-endpoint pairs), and 505 claimed-unreachable stress pairs spanning all 26 blocks.

### False alarms and root causes

- **Edge-midpoint prototype without bridges or lifts:** 59/81 (72.8%) false alarms on bridge crossings, 3/11 (27.3%) on lift routes, and 13/143 (9.1%) in multi-floor cities.
- **Edge-midpoint prototype with bridges and lifts (`u = 0.5`):** 7/143 (4.9%) false alarms in multi-floor cities, 3/140 (2.1%) and 5/120 (4.2%) on steep-midpoint disagreement pairs, and 3/140 (2.1%) on steep endpoints. Cause: `Search.lua` crosses shared edges at the ray-to-goal intersection clamped to `[0.1, 0.9]`, so on sloped steep-polygon edges it can enter near `u = 0.9` and exit near `u = 0.1`. Across the 3 continents, 676,966 non-steep polygons are reachable from the main component and 153,262 can reach it under `[0.1, 0.9]` while marked unreachable by `u = 0.5`.
- **Implementation pitfalls verified:** checking only the first candidate instead of all `ends()` candidates caused 1/143 false alarm in cities; skipping a fallback on steep start/goal polygons caused 4/140 (2.9%) false alarms; running before `Mesh.Enclosed` pit jumps caused 10/376 (2.7%) false alarms on unreachable-labeled goals that `Search.Find` reaches by rim jump.
- **Sound model (monotone-height widest-path over `[0.1, 0.9]` intervals + bridges + lifts + unconditional drops from steep + cliff-drop exits, 2-bit Main-SCC labels `F`/`B`, checking all `ends()` candidates, falling back on steep endpoints, running after `Mesh.Enclosed`):** **0 false alarms** across all 212 benchmark routes, 747 adversarial pairs (including 232 cross-block seams), and 505 claimed-unreachable pairs across all 26/26 blocks.

### Savings and why the verdict is no-go

- Failed walk-only stages took 32.0% of steps on the 11 AutoTest routes (422,364 / 1,320,778; 31.0% ms), 39.2% on the 50 gate routes (978,860 / 2,499,570; 37.1% ms), and 40.4% on the 68 edge routes (1,042,614 / 2,578,848; 39.5% ms).
- Most of those failures happened on **walk-reachable** routes that hit `firstLimit` (`6000 + 15 * straight`) or a narrow coarse corridor before finding a detour (4/4 in AutoTest, 11/16 in the 50 gate routes). Under the sound `[0.1, 0.9]` model, interleaved non-steep ledges (`< 50 deg`) and steep polygons (`>= 50 deg`) connect 81.0% of EK non-steep polygons, 67.8% of KA, and 67.2% of ZI into each continent's main strongly connected component.
- **Measured sound savings (2-bit Main-SCC labels):**
  - 11 AutoTest routes: 0 routes, 0 steps (0.0%), 0 ms (0.0%).
  - 50 seeded gate routes: 1 route (`short 1`), 8,192 / 2,499,570 steps (0.3%), 101 / 20,164 ms (0.5%).
  - 68 edge routes: 2 routes (`cross 3`, `hill 3`), 236,958 / 2,578,848 steps (9.2%), 1,446 / 23,215 ms (6.2%).
  - Combined (129 routes): 3 routes, 245,150 / 6,399,196 steps (3.8%), 1,547 / 52,258 ms (3.0%). Full condensation-DAG labels caught 0 additional routes on all 212 benchmarks.

### Cost

- **Offline build (all 3 continents, 26 blocks):** ~152 s total (~45.5 s tile decode, ~45.2 s graph build, ~62.2 s monotone-height forward/backward solve: 26.5 s EK, 35.1 s KA, 0.7 s ZI).
- **2-bit label size (4 polygons/byte):** 2,056.5 KB (2.01 MB) raw -> 604.7 KB (0.59 MB) per-tile zlib -> 809.3 KB (0.79 MB) per-tile Base64 (EK 314.0 KB, KA 480.4 KB, ZI 14.9 KB). Full per-polygon SCC + condensation DAG is 10.1 MB Base64 plus 3.36M DAG edges.
- **Runtime cost (Lua 5.1, packed binary string per tile):** 0.013 ms/tile decode (0.19 ms for 14 tiles), 0.11 us/lookup, ~1.2 KB avg / 5.5 KB max per tile (~17 KB across the 14-tile cache, zero table allocations).
- **Verdict:** **No-go.** The sound check adds maintenance coupling (must rebuild whenever mesh, bridges, lifts, or slope rules change) for only 0.3% step savings on normal routes. **Next step for performance:** target the actual cause of wasted walk-only steps (detour-heavy reachable routes hitting `firstLimit` or wide corridors), such as a finer (~130 yd) patch graph, or move to feature 5 after in-game testing of features 1 and 3.

## Parked

- Stormwind harbor jump: the data holds no drop over 13.4 yd (fall damage); a hand-recorded jump list is the likely fix (cause not verified).
- Undercity and Ironforge floors: NPC anchors exist only for southern Eastern Kingdoms. The client gives no player height.
- Road network and culling hidden floors.

## Before the next release

- Decide the version: the files say 1.2.0, which was never tagged, and the changelog has "Unreleased" changes on top of it.
- There is no release workflow. The zip is built and uploaded by hand.

## To test in game (maintainer)

- Features 1 and 3 above.
- Routes in the rebuilt Eastern Kingdoms, including the Stormwind gryphon master stairs.
- Translated labels fit; Russian, Korean and Chinese letters show. Themes and "Match All Grand Addons".
