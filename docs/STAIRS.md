# Stairs and lift exits

The client gives horizontal position. Height is inferred from connected walkable surfaces, recent movement, explicit heights and stationary NPC anchors. A stationary player on overlapping surfaces can remain ambiguous.

## Spiral towers

Two offline surveys sampled all 1,757 populated tiles via the navigation mesh API. The first grouped polygon centres in 8-yard squares. The second used offset 16-yard squares. Candidate sites needed stacked floors, a rise near 35 yards and intermediate surfaces separated by roughly 16 yards. The following nine sites have compact winding walks between overlapping floor positions. Models with different rise, missing landings, a shifted footprint or incomplete mesh coverage can escape this test. Sites are identified by geometry, not by model ID.

| Map | Approximate centre X, Y | Upper deck Z | Test pin X, Y |
|---|---|---:|---|
| Eastern Kingdoms, Sentinel Hill | -10502, 1025 | 96 | -10508, 1026 |
| Eastern Kingdoms | 2448, 1594 | 73 | 2449, 1587 |
| Eastern Kingdoms | 64, 83 | 93 | 67, 77 |
| Kalimdor | 3102, 150 | 64 | 3107, 155 |
| Zephyr Isles | 2466, 358 | 776 | 2471, 361 |
| Zephyr Isles | 2258, 1025 | 707 | 2263, 1021 |
| Zephyr Isles | 2577, 1948 | 823 | 2583, 1953 |
| Zephyr Isles | 4057, 1796 | 1020 | 4063, 1795 |
| Zephyr Isles | 2268, 721 | 727 | 2273, 723 |

For a pin within 10 yards of the centre, prefer a dry, walkable deck within 2.5 yards of its measured height. Lower alternatives remain available. A specified height wins. An NPC ID with a known stationary spawn within 4.5 yards can supply that height. The actual stair path comes from the local mesh, so a rotated building needs no copied waypoints.

## City test sites

World coordinates below mark overlapping floors connected by a tested walk. Each test uses the same X and Y for both ends, with different heights. City interiors do not assume that every destination is upstairs.

| City | X, Y | Lower to upper Z |
|---|---|---|
| Stormwind | -8812, 337 | 96.4 to 111.1 |
| Stormwind | -8892, 612 | 95.7 to 103.8 |
| Stormwind | -8862, 672 | 98.2 to 106.1 |
| Stormwind | -8862, 744 | 95.6 to 101.0 |
| Stormwind | -8850, 828 | 98.6 to 105.6 |
| Ironforge | -4872, -1150 | 506.0 to 513.7 |
| Ironforge | -5016, -1006 | 504.1 to 511.3 |
| Ironforge | -4734, -997 | 504.3 to 511.6 |
| Ironforge | -4725, -1117 | 502.3 to 507.9 |
| Ironforge | -4716, -955 | 505.6 to 512.9 |
| Undercity | 1540, 262 | -62.1 to -54.5 |
| Undercity | 1594, 226 | -62.1 to -54.3 |
| Undercity | 1595, 253 | -62.0 to -53.0 |
| Undercity | 1654, 220 | -61.9 to -54.9 |
| Ruins above Undercity | 1625, 382 | 66.6 to 87.1 |

The tracker follows plausible mesh connections backwards for up to 38 yards, or 48 below Undercity. A consistent ascent or descent must beat competing interpretations. Jumps interrupt the trail. A landing tries connected ground before a directed drop. Railings still depend on collision coverage in the mesh.

Undercity has west, east and south lifts. While inside the shaft the tracker retains both stops. An exit must be closer to one doorway by at least four yards and match a surface within three yards of its height. Test both directions and walking past each entrance without boarding.

## Offline replay

Replay both directions at each site with drops disabled. Divide each segment into at least one interval using the integer part of its length divided by 1.25, 1.7, 2.1 or 2.7 yards. Compare the height of every known sample to the interpolated path, allowing four yards. Repeat from a known starting floor and from no starting height. The survey produced 192 replays per starting condition. All 192 resolved with a known start. Without a starting height, 183 resolved and nine remained ambiguous. Five of those were in Stormwind at (-8892, 612) and (-8862, 672). Four were in Ironforge at (-4734, -997), (-4872, -1150) and (-5016, -1006). All 40 Undercity and ruins replays resolved. No known sample exceeded the four-yard error threshold.

These checks use the navigation mesh for both the path and the simulated positions. They cannot validate live collisions, packet timing or lift motion.
