#!/usr/bin/env python3
"""Exercise the classifier and decode every tile in the bundled regional maps."""

import gzip
from pathlib import Path
import runpy
import unittest

from mapbox_vector_tile import decode
from pmtiles.reader import MmapSource, Reader, all_tiles
from pmtiles.tile import Compression, TileType


builder = runpy.run_path(str(Path(__file__).with_name("build-maps.py")))
ROOT = builder["ROOT"]
LAYERS = {
    "land", "waterway", "roads", "routes", "walking_routes", "junctions",
    "walking_junctions", "places", "poi",
}
# Main F-routes present in the included snapshot. Other ncn relations
# include the Kunststedenroute, proposed links and alternate alignments.
HIGHWAYS = {
    "Eeklo": {"F42", "F311", "F405", "F422", "F423"},
    "Gent": {"F2", "F4", "F6", "F7", "F40", "F45", "F400", "F401", "F402",
             "F403", "F404", "F405", "F417"},
    "Mechelen": {"F1", "F8", "F17", "F18", "F23", "F44"},
}


class Classification(unittest.TestCase):
    def test_specific_tags_override_general_tags(self):
        road = builder["road"]({
            "highway": "path", "access": "no", "bicycle": "designated",
            "surface": "compacted", "oneway": "yes", "oneway:bicycle": "no",
        })
        self.assertEqual(road["bicycle"], "designated")
        self.assertEqual(road["oneway"], 0)
        self.assertEqual(road["surface"], "gravel")

    def test_missing_tags_and_restrictions(self):
        road = builder["road"]
        self.assertEqual(road({"highway": "footway"})["bicycle"], "unknown")
        self.assertEqual(road({"highway": "track"})["surface"], "unknown")
        self.assertEqual(road({"highway": "path", "access": "private"})["bicycle"], "no")
        self.assertEqual(road({"highway": "path", "bicycle": "dismount"})["bicycle"], "dismount")


class Packs(unittest.TestCase):
    def test_maps(self):
        for name, bounds in builder["REGIONS"].items():
            with self.subTest(region=name):
                folder = "HetLeen/Offline" if name == "Eeklo" else "Maps"
                path = ROOT / folder / f"{name}.pmtiles"
                self.assertLessEqual(path.stat().st_size, 150_000_000)
                with path.open("rb") as file:
                    self.check_map(name, bounds, MmapSource(file))

    def check_map(self, name, bounds, source):
        reader = Reader(source)
        header, metadata = reader.header(), reader.metadata()
        self.assertEqual(header["version"], 3)
        self.assertEqual(header["tile_type"], TileType.MVT)
        self.assertEqual(header["tile_compression"], Compression.GZIP)
        self.assertEqual(metadata["name"], name)
        self.assertIn("OpenStreetMap", metadata["attribution"])
        for key, coordinate in zip(("min_lon", "min_lat", "max_lon", "max_lat"), bounds):
            # Tippecanoe rounds the clipped bounds to the nearest microdegree.
            self.assertLessEqual(abs(header[key + "_e7"] - round(coordinate * 1e7)), 10)

        levels, layers, stops, amenities, surfaces = set(), set(), set(), set(), set()
        highways, ordinary = set(), set()
        count = 0
        for (z, x, y), data in all_tiles(source):
            if z not in levels:
                self.assertEqual(reader.get(z, x, y), data)
            levels.add(z)
            count += 1
            tile = decode(gzip.decompress(data))
            if z != 15:
                continue
            layers.update(tile)
            for feature in tile.get("routes", {}).get("features", []):
                tags = feature["properties"]
                ref = tags.get("ref", "")
                if tags.get("network") == "ncn" and ref.startswith("F") and ref[1:].isdigit():
                    title = tags.get("name", "").lower()
                    if not any(term in title for term in ("wenslijn", "in aanleg", "omleiding")):
                        highways.add(ref)
                elif ref:
                    ordinary.add(ref)
            for layer, key, values in (("junctions", "ref", stops), ("poi", "class", amenities),
                                       ("roads", "surface", surfaces)):
                for feature in tile.get(layer, {}).get("features", []):
                    values.add(feature["properties"].get(key))
        self.assertEqual(count, header["addressed_tiles_count"])
        self.assertEqual(levels, set(range(9, 16)))
        self.assertEqual(layers, LAYERS)
        self.assertTrue(HIGHWAYS[name] <= highways, f"Missing F-routes: {HIGHWAYS[name] - highways}")
        self.assertIn("Kunst", ordinary)
        self.assertTrue({"bicycle_parking", "drinking_water", "cafe", "toilets"} <= amenities)
        self.assertTrue({"paved", "gravel", "cobble", "unpaved", "unknown"} <= surfaces)
        if name == "Eeklo":
            route = {98, 62, 88, 5, 11, 60, 24, 13, 9, 59, 56, 54, 57, 58}
            self.assertFalse(route - {int(ref) for ref in stops if ref.isdigit()})


if __name__ == "__main__":
    unittest.main()
