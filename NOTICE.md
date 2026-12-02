# Notice: inputs, sources and terms

Grand Navigator is licensed under the GNU General Public License v3.0 or later (`LICENSE`). This file lists what its data and code were made from.

## No Blizzard files

This repository contains no files from the World of Warcraft client or from any Blizzard Entertainment product. It holds no game archives, no extracted client files, no models, textures, maps, sounds, icons, fonts or interface files, and no copy of any client table. The addon's TOC references one stock icon by its in-game path (`Interface\Icons\INV_Misc_Map_01`), which the client resolves itself.

## Data generated from the author's own installation

The `GrandNavigator_Data_*` addons and three data files in `GrandNavigator` were produced by the author's tooling on the author's own computer, from the author's own installed client and from the public sources listed below. Extraction works on temporary copies that are deleted afterwards. Only computed results are in this repository.

| Data | What it is | How it was made |
|---|---|---|
| `GrandNavigator_Data_EK_*`, `GrandNavigator_Data_KA_*` | Navigation polygons (vertex coordinates, links, one-way drops) per terrain tile | Baked with the recipe of Shortest Path Forever's baker from the terrain geometry of client build 1.60.1.71139 |
| `GrandNavigator_Data_Gates`, `CoarseData.lua`, `CoarseVerts.lua` | Crossings between neighbouring tiles, connectivity of walkable patches, walking lengths between them | Computed from the polygons above |
| `RoadData.lua` | Road coverage (0 to 63) on a 128 x 128 grid per tile | Computed from the terrain's texture blend maps; the list of which textures are roads comes from Shortest Path Forever |
| `GrandNavigator_Data_EK` | Heights of NPC spawns, used as floor anchors | Spawn positions from classic-db idle creature spawns (through the author's CHUD data file); heights computed from the polygons above |
| `GrandNavigator_Data_Transport` | Flight masters, boats, zeppelins, trams, lifts, portals and timetables | Compiled from Shortest Path Forever's generated tables (which carry facts from the client's taxi and transport tables), InFlight durations and CMaNGOS timetables |

The numbers in these files describe where ground is. They are not copies of Blizzard files. They are, however, derived from Blizzard's terrain data, and whether publishing such derivatives is acceptable is a decision for the author. **Open decision:** the author must confirm that decision before the first public release, and this file must record the outcome.

## Third-party code and data

| Source | Used for | Terms |
|---|---|---|
| Shortest Path Forever (and Polestar) | Navmesh baker recipe, transport timetables, the list of road textures | GPL-3.0-or-later |
| InFlight | Flight durations | MIT |
| CMaNGOS and classic-db | Transport timetables, creature spawn positions | GPL-2.0-or-later as published by those projects; confirm before release |
| OpenMap (`casc.py`) | Reading game archives locally during data extraction (tooling only, not shipped) | MIT |
| Detour / Recast (Mikko Mononen) | The navigation-mesh technique and polygon format that the baked data follows | zlib |

Because GPL-licensed sources feed the data and the baker recipe, Grand Navigator and its data are released under the GPL-3.0-or-later. Each source's copyright stays with its authors.

## Trademarks

World of Warcraft and Blizzard Entertainment are trademarks of Blizzard Entertainment, Inc. Grand Navigator is an independent project and is not affiliated with or endorsed by Blizzard Entertainment.

## Optional integration

OpenMap is an optional dependency. When present, Grand Navigator draws on OpenMap's stitched map through its public `OpenMapAPI`. No OpenMap code is included here.
