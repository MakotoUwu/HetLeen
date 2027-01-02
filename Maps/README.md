# Offline maps

The app includes three Belgian regions. Open **Map & layers → Offline maps** to check the available regions before a ride. Streets, waterways, signed cycling routes, walking networks, numbered junctions and local services are available without a tile server.

| Region | Size | West, south, east, north |
| --- | ---: | --- |
| [Eeklo and Het Leen](../HetLeen/Offline/Eeklo.pmtiles) | 5.1 MB | 3.480, 51.094, 3.700, 51.225 |
| [Gent](Gent.pmtiles) | 14.7 MB | 3.610, 50.967, 3.835, 51.137 |
| [Mechelen](Mechelen.pmtiles) | 7.0 MB | 4.380, 50.953, 4.5725, 51.095 |

For another region, choose **Import from Files** or paste a direct HTTPS link to a compatible `.pmtiles` file and tap **Download map**. Each pack needs a unique filename and must fit within 150 MB. A map adds geographic context. The route and its stops belong to your trip.

## Reading Atlas

Atlas is the default on the main map and in the route builder. If you already chose a style, select **Map & layers → Atlas** to try it. The same menu opens the **Map key** and controls cycle highways, signed routes and surface markings separately. Surface markings start enabled in Atlas unless you previously set a preference.

| Mark | Meaning |
| --- | --- |
| Large red dots and a numbered red badge | A signed F route, such as F1 |
| Berry, purple and small blue dots | National or international, regional and local cycling routes respectively |
| Solid blue line | A mapped cycleway |
| Brown dashes | Gravel or unpaved surface |
| Rust dashes | Cycling prohibited or dismount required |
| Solid green or dashed purple line | Your cycling track or walking track |

Signed routes can run along a shared street. A blue cycleway can also carry route dots. Zoom in to see local routes and cycleways from zoom 11, surface detail from 12 and numbered junctions from 14, where the pack contains the data.

## Towns and villages

City and town names use upright capitals. Zoom in for villages, then smaller settlements and streets. The map uses the `places` layer of each compatible pack.

During cycling and preview, the **Near** label uses a [small offline index](../HetLeen/Offline/Places.json) of centres from the three bundled regions. It works with imported GPX routes in these regions. The lookup uses straight-line proximity, with shorter ranges for small places and a 150 m margin when switching. A name can appear even if the route bypasses the centre. No location is sent to a geocoding service. A long turn instruction takes precedence.

## Source and coverage

Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright). These derived regional databases are available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). The checked-in packs use the [Geofabrik Belgium extract](https://download.geofabrik.de/europe/belgium.html) dated 30 December 2026, 21:21:26 UTC. The [generation script](../Tools/build-maps.py) extracts, classifies, clips and simplifies that data.

Signed routes use OpenStreetMap route relations. Junction labels preserve the original numbers, including leading zeros. Coverage varies. An unmarked road may have unknown surface or access. The map cannot account for temporary closures, conditional restrictions or changes since the snapshot. Follow signs on site.

## Rebuild a pack

The maps are already built. To refresh them or add a region, install Python 3.11 or later, [osmium-tool](https://osmcode.org/osmium-tool/) and [Tippecanoe](https://github.com/felt/tippecanoe). This snapshot used Python 3.14, osmium-tool 1.19.1 and Tippecanoe 2.79.0. From the repository root, create a temporary Python environment and download the country extract outside the checkout.

```sh
work=$(mktemp -d)
python3 -m venv "$work/env"
"$work/env/bin/python" -m pip install osmium==4.4.0 shapely==2.2.0 pmtiles==3.8.2 mapbox-vector-tile==2.3.0
curl -fLsS https://download.geofabrik.de/europe/belgium-latest.osm.pbf -o "$work/belgium.osm.pbf"
"$work/env/bin/python" Tools/build-maps.py "$work/belgium.osm.pbf" --regions Eeklo
"$work/env/bin/python" Tools/build-places.py
"$work/env/bin/python" Tools/test-maps.py -v
```

Omit `--regions Eeklo` to refresh every pack. The latest extract may differ from the snapshot above. To add a region, extend `REGIONS` in the script with a unique name and a small WGS84 bounding box, then rebuild with that name. New packs are written to `Maps/`. The default Eeklo pack lives in `HetLeen/Offline/`. Rebuild the app to include changed files.

## Vector layers

Each [PMTiles v3](https://github.com/protomaps/PMTiles) archive holds gzip-compressed Mapbox Vector Tiles at zooms 9–15. Higher zooms reuse the most detailed tiles. The [app style](../HetLeen/VectorStyle.swift) expects these layers.

| Layer | Geometry | Fields |
| --- | --- | --- |
| `land` | Polygon | `class` for buildings, water, settlements and vegetation |
| `waterway` | Line | `class`, optional `name` |
| `roads` | Line | `class`, `type`, optional `name`. Road features also carry `surface`, `bicycle` and numeric `oneway`. |
| `routes`, `walking_routes` | Line | `network`, numeric OSM `relation` ID, optional `ref` and `name` |
| `junctions`, `walking_junctions` | Point | `network`, string `ref` |
| `poi`, `places` | Point | `class`, optional `name` |

Road surfaces use `paved`, `cobble`, `gravel`, `unpaved` or `unknown`. Cycling access uses `designated`, `yes`, `dismount`, `no` or `unknown`. Direction values are 1 for forward, −1 for reverse and 0 otherwise. These summaries support display only. They omit details such as time-dependent rules.
