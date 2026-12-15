# Notice: inputs, sources and terms

Grand Navigator is licensed under the GNU General Public License v3.0 or later (`LICENSE`). This file lists what its data and code were made from.

## Generated data

The `GrandNavigator_Data_*` addons and three data files in `GrandNavigator` are generated offline by the author's own tooling. Each tile file records its build number and the recipe hash it was made for.

| Data | What it is |
|---|---|
| `GrandNavigator_Data_EK`, `GrandNavigator_Data_KA` | Navigation polygons (vertex coordinates, links, one-way drops) per tile, generated with the recipe of Shortest Path Forever's data generator |
| `GrandNavigator_Data_Atlas_EK`, `GrandNavigator_Data_Atlas_KA` | The radar's atlas of both continents (643 tiles of the Eastern Kingdoms, 861 of Kalimdor; tiles of open sea have nothing): the walls of buildings on the main walkable level and of other floors, the unwalkable ground as soft-edged fill images (TGA files, 4536 in all), the contour lines of the terrain and of the street surface and the edge of the ground that cannot be walked, in blocks of 64 x 64 yards. Generated offline by the author's own tooling from the heights of the terrain and the shapes of the buildings, and recorded with a build number and a recipe hash in each file (`Block1.lua` and on) |
| `GrandNavigator_Data_Gates`, `CoarseData.lua`, `CoarseVerts.lua` | Crossings between neighbouring tiles, connectivity of walkable patches, walking lengths between them, computed from the polygons |
| `media/marker_classic.tga` | The golden arrowhead picture of the radar's player arrow, computed (no input data), 512 x 512 |
| `media/radar_cone.tga` | The cone of vision behind the radar's arrow, computed (no input data) |
| `media/icon.tga` | The add-on's icon in the addon list: the project logo, an illustration made with an image generator, scaled to 64 x 64 |
| `media/mark_x.tga` | The drawn X at the end of a radar route: an illustration made with an image generator for this add-on, cut out and scaled to 64 x 64 |
| `media/radar_line.tga` | The soft strip the radar's lines are drawn from, computed (no input data) |
| `media/radar_mask.tga` | The radar's soft round mask, computed (no input data) |
| `TrailData.lua` | Where players walk, in 46 tiles (the six capitals, the ground round some of them, Goldshire, Booty Bay and Feathermoon Stronghold): 128 x 128 cells per tile, three levels by how many distinct players walked them (3 to 9, 10 to 49, 50 or more). Converted from the trail layer of Polestar (GPL-3.0-or-later, by Fitz), which was aggregated from players' recordings and holds counts, not positions of individuals |
| `RoadData.lua` | Road coverage (0 to 63) on a 128 x 128 grid per tile; the list of road textures comes from Shortest Path Forever |
| `AnchorsData.lua` | Heights of NPC spawns used as floor anchors: spawn positions from classic-db idle creature spawns (through the author's CHUD data file), heights computed from the polygons |
| `TransportData.lua` | Flight masters, boats, zeppelins, trams, lifts, portals and timetables, compiled from Shortest Path Forever's generated tables, InFlight durations and CMaNGOS timetables |

## Third-party code and data

| Source | Used for | Terms |
|---|---|---|
| Shortest Path Forever | Navigation data recipe, transport timetables, the list of road textures | GPL-3.0-or-later |
| Polestar | The walked-trail layer behind `TrailData.lua`, the reviewed list of road textures | GPL-3.0-only |
| InFlight | Flight durations | MIT |
| CMaNGOS and classic-db | Transport timetables, creature spawn positions | GPL-2.0 (CMaNGOS), GPL-3.0 (classic-db) |

Because GPL-licensed sources feed the data and the generation recipe, Grand Navigator and its data are released under the GPL-3.0-or-later. Each source's copyright stays with its authors.

## Optional integration

OpenMap is an optional dependency. When present, Grand Navigator draws on OpenMap's stitched map through its public `OpenMapAPI`. No OpenMap code is included here.

FlareUI (MIT) party tiles, when present, carry the party arrows. No FlareUI code is included here.

QuestieDB is an optional dependency: when installed, its public library `LibQuestieDB` is read at run time for quest, NPC and service places. No QuestieDB code or data is included here.
