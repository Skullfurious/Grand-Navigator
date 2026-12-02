# Grand Navigator

Walking and travel navigation for World of Warcraft Forever (client 1.60.1, Interface 16001). Grand Navigator plans routes over a navigation mesh that was baked offline from the game's terrain, draws them on the minimap, the World Map and OpenMap, and plans multi-leg trips that use flight paths, boats, zeppelins, the Deeprun Tram and portals. Other addons can request routes through a small public API.

Status: pre-release (0.2.0). Both continents have mesh data. Alliance routes are the best tested; Horde-side docks and zeppelins have open issues (see `docs/ARCHITECTURE.md`, section 9).

## No Blizzard files in this repository

This repository contains no files from the World of Warcraft client and none from any other Blizzard product: no game archives, extracted client files, models, textures, maps, sounds, icons or fonts. The `GrandNavigator_Data_*` folders hold numbers that the author's own tooling computed on the author's own computer (polygon coordinates, tile connectivity, road coverage, transport timetables). `NOTICE.md` lists every input, where it came from and its license.

## Features

- **Routes that stay on walkable ground.** Every point of a route lies on the mesh, including routes through cities with stacked floors, stairs, ramps and bridges. Each route can be audited sample by sample.
- **Both continents.** Eastern Kingdoms and Kalimdor, with an instant check for goals that cannot be reached on foot and baked shortcuts for very long walks.
- **Roads and comfort.** Painted roads cost less than bare ground and steep hillsides cost more, so long routes follow roads and avoid slopes when a gentler way exists.
- **Trip planner.** Flights (only from flight masters the character has discovered), boats, zeppelins, the Deeprun Tram, lifts and portals, with expected waits. A far destination is compared against a trip and the faster one is followed leg by leg.
- **Map pin routing.** Set a pin on the World Map and the route appears. A pin on ground that cannot be walked to routes to the nearest reachable spot and says how far short it ends.
- **Floor detection.** The client reports no player height. Grand Navigator infers which layer the player stands on from the mesh, from NPC conversations and from manual anchors.
- **Test kit.** An action bar, a suite of hard routes, `/diag`, `/debug`, a walk recorder, mesh view and bad-route reports (`docs/TEST_KIT.md`).

## Requirements

- World of Warcraft Forever client 1.60.1 (Interface 16001).
- Optional: OpenMap, for drawing on its stitched map.

## Install

1. Copy `GrandNavigator` and every `GrandNavigator_Data_*` folder into `World of Warcraft\_forever_\Interface\AddOns`.
2. Enable all of them on the character selection screen. The data folders load on demand and use no memory until a route needs them.
3. The data takes about 99 MB on disk. Decoded tiles take about 3.5 MB of memory each in dense areas, and at most 14 stay in memory (`/gn cache N` changes the cap).

## Use

- **Pin.** Place a pin on the World Map. Remove it to stop.
- **Click.** Ctrl+Shift+Left-click the minimap, the World Map or OpenMap to route from where you stand to that spot. `/gn stop` cancels.
- **Trips.** `/gn trip x y` lists the legs of a trip to world coordinates, or to your pin when no numbers are given.
- **Help.** `/gn help` lists every command. The action bar at the top of the screen has a button for each, with a tooltip.

## API for other addons

```lua
local API = GrandNavigatorAPI
if API and API.version == 1 and API.HasData(0) then
  -- from = nil means the player; coordinates are world yards (x north, y west), map 0 is Eastern Kingdoms, 1 is Kalimdor
  API.Route(nil, { map = 0, x = -8855, y = 644 }, {}, function(res)
    if res.ok then
      for _, p in ipairs(res.points) do print(p.x, p.y, p.z, p.kind) end -- kind: nil corner, "drop" a fall starts, "land" it ends
    else
      print("no route", res.reason)
    end
  end)
end
```

`API.RouteSync`, `API.Track`, `API.Aim`, `API.Untrack`, `API.Player`, `API.Where`, `API.Covers` and `API.HasData` are described at the top of `GrandNavigator/Api.lua`. The API never draws UI and never changes the player's state.

## Documentation

| File | Content |
|---|---|
| `docs/ARCHITECTURE.md` | Every module, the data formats, the search rules, known gaps, review log |
| `docs/TEST_KIT.md` | Action bar, test mode, `/diag`, `/debug`, autopath and bad-route reports |
| `NOTICE.md` | Data sources, third-party code and terms |
| `CHANGELOG.txt` | Version history |
| `CLAUDE.md` | Project guide for contributors and coding assistants |

## Data generation

The data is built by a separate tooling repository (`gn-tools`: baker driver, tile export, gate and patch graph builders, road extractor, transport exporter, offline test harness). This repository holds the generated output and the addon code only. Each tile file records the client build and the baker recipe it came from.

## License

GNU General Public License v3.0 or later. See `LICENSE` and `NOTICE.md`.

World of Warcraft and Blizzard Entertainment are trademarks of Blizzard Entertainment, Inc. This project is independent and is not affiliated with or endorsed by Blizzard Entertainment.
