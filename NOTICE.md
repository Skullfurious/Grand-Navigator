# Notice: inputs, sources and terms

Grand Navigator is licensed under the GNU General Public License v3.0 or later (`LICENSE`). This file lists what its data and code were made from.

## Generated data

The `GrandNavigator_Data_*` addons and three data files in `GrandNavigator` are generated offline by the author's own tooling. Each tile file records its build number and the recipe hash it was made for.

| Data | What it is |
|---|---|
| `GrandNavigator_Data_EK_*`, `GrandNavigator_Data_KA_*` | Navigation polygons (vertex coordinates, links, one-way drops) per tile, generated with the recipe of Shortest Path Forever's data generator |
| `GrandNavigator_Data_Atlas` | The radar's atlas of Stormwind: the walls of buildings on the main walkable level and of other floors, the unwalkable ground as soft-edged fill images (about 4 MB of TGA files), the contour lines of the terrain and of the street surface and the edge of the ground that cannot be walked, in blocks of 64 x 64 yards. Generated offline by the author's own tooling from the heights of the terrain and the shapes of the buildings, and recorded with a build number and a recipe hash in each file |
| `GrandNavigator_Data_Gates`, `CoarseData.lua`, `CoarseVerts.lua` | Crossings between neighbouring tiles, connectivity of walkable patches, walking lengths between them, computed from the polygons |
| `media/marker_compass.tga`, `media/marker_star.tga`, `media/marker_blade.tga` | The three pictures of the radar's player arrow that are cut from an illustration supplied by the add-on's author (the whole compass star, the star without its ring, the arrowhead with its north spike), scaled to 512 x 512, 32 bit with alpha |
| `media/marker_classic.tga` | The plain arrowhead picture of the radar's player arrow, computed (no input data), 512 x 512 |
| `media/radar_cone.tga` | The cone of vision behind the radar's arrow, computed (no input data) |
| `media/mark_x.tga` | The drawn X at the end of a radar route: an illustration made with an image generator for this add-on, cut out and scaled to 64 x 64 |
| `media/radar_line.tga` | The soft strip the radar's lines are drawn from, computed (no input data) |
| `media/radar_mask.tga` | The radar's soft round mask, computed (no input data) |
| `TrailData.lua` | Where players walk, in 46 tiles (the six capitals, the ground round some of them, Goldshire, Booty Bay and Feathermoon Stronghold): 128 x 128 cells per tile, three levels by how many distinct players walked them (3 to 9, 10 to 49, 50 or more). Converted from the trail layer of Polestar (GPL-3.0-or-later, by Fitz), which was aggregated from players' recordings and holds counts, not positions of individuals |
| `RoadData.lua` | Road coverage (0 to 63) on a 128 x 128 grid per tile; the list of road textures comes from Shortest Path Forever |
| `GrandNavigator_Data_EK` | Heights of NPC spawns used as floor anchors: spawn positions from classic-db idle creature spawns (through the author's CHUD data file), heights computed from the polygons |
| `GrandNavigator_Data_Transport` | Flight masters, boats, zeppelins, trams, lifts, portals and timetables, compiled from Shortest Path Forever's generated tables, InFlight durations and CMaNGOS timetables |

## Third-party code and data

| Source | Used for | Terms |
|---|---|---|
| Shortest Path Forever (and Polestar) | Navigation data recipe, transport timetables, the list of road textures | GPL-3.0-or-later |
| InFlight | Flight durations | MIT |
| CMaNGOS and classic-db | Transport timetables, creature spawn positions | GPL-2.0-or-later as published by those projects; confirm before release |
| Detour / Recast (Mikko Mononen) | The navigation-mesh technique and polygon format that the generated data follows | zlib |

Because GPL-licensed sources feed the data and the generation recipe, Grand Navigator and its data are released under the GPL-3.0-or-later. Each source's copyright stays with its authors.

## Optional integration

OpenMap is an optional dependency. When present, Grand Navigator draws on OpenMap's stitched map through its public `OpenMapAPI`. No OpenMap code is included here.
