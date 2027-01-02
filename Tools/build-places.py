#!/usr/bin/env python3
"""Index the bundled settlements for offline use, including off-screen centres.

Map data © OpenStreetMap contributors, ODbL 1.0. See Maps/README.md for the
source, coverage and Python packages. Run after rebuilding the PMTiles packs.
"""

import gzip
import json
from math import atan, degrees, pi, sinh
from pathlib import Path

from mapbox_vector_tile import decode
from pmtiles.reader import MmapSource, Reader, all_tiles


ROOT = Path(__file__).resolve().parents[1]
OFFLINE = ROOT / "HetLeen" / "Offline"
KINDS = {"city", "town", "village", "hamlet"}


def settlements(path):
    with path.open("rb") as archive:
        source = MmapSource(archive)
        zoom = Reader(source).header()["max_zoom"]
        for (z, x, y), data in all_tiles(source):
            if z != zoom:
                continue
            tile = gzip.decompress(data)
            if b"places" not in tile:
                continue
            layer = decode(tile, default_options={"y_coord_down": True}).get("places")
            if not layer:
                continue
            extent = layer["extent"]
            for feature in layer["features"]:
                properties = feature["properties"]
                name = properties.get("name", "").strip()
                kind = properties.get("class")
                if kind not in KINDS or not name or feature["geometry"]["type"] != "Point":
                    continue
                dx, dy = feature["geometry"]["coordinates"]
                # Convert global tile coordinates from Web Mercator to WGS84.
                u = (x + dx / extent) / (1 << z)
                v = (y + dy / extent) / (1 << z)
                lat = degrees(atan(sinh(pi * (1 - 2 * v))))
                yield name, kind, round(lat, 6), round(u * 360 - 180, 6)


def main():
    packs = [OFFLINE / "Eeklo.pmtiles", *sorted((ROOT / "Maps").glob("*.pmtiles"))]
    # Duplicates in tile buffers and overlapping packs share a global point.
    # Keep different places with the same name.
    points = set()
    for path in packs:
        places = set(settlements(path))
        if not places:
            raise ValueError(f"No settlements found in {path.name}")
        print(f"{path.stem}: {len(places)}")
        points.update(places)
    entries = [dict(name=name, kind=kind, lat=lat, lon=lon)
               for name, kind, lat, lon in sorted(points)]
    lines = [json.dumps(entry, ensure_ascii=False, separators=(",", ":")) for entry in entries]
    (OFFLINE / "Places.json").write_text("[\n" + ",\n".join(lines) + "\n]\n", encoding="utf-8")
    print(f"Wrote {len(entries)} settlements to HetLeen/Offline/Places.json")


if __name__ == "__main__":
    main()
