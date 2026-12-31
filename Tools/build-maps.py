#!/usr/bin/env python3
"""Build offline cycling and walking maps from a Geofabrik OSM extract."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import shutil
import subprocess
from tempfile import TemporaryDirectory

import osmium
from shapely import from_geojson, to_geojson


ROOT = Path(__file__).resolve().parents[1]
# West, south, east and north in WGS84 degrees.
REGIONS = {
    "Eeklo": (3.48, 51.094, 3.70, 51.225),
    "Gent": (3.61, 50.967, 3.835, 51.137),
    "Mechelen": (4.38, 50.953, 4.5725, 51.095),
}
NETWORKS = ("icn", "ncn", "rcn", "lcn", "iwn", "nwn", "rwn", "lwn")
PLACES = {"city": 9, "town": 9, "village": 11, "suburb": 12, "hamlet": 13}
POIS = {
    "bicycle_parking": 15, "bicycle_repair_station": 12, "bicycle_rental": 13,
    "bicycle": 13, "drinking_water": 12, "toilets": 13, "cafe": 14,
    "restaurant": 14, "picnic_site": 13, "viewpoint": 13, "shelter": 14, "bench": 15,
}
ROADS = {
    "motorway": ("motorway", "trunk"),
    "major": ("primary", "secondary", "tertiary"),
    "minor": ("unclassified", "residential", "living_street", "road"),
    "service": ("service", "busway"),
    "cycleway": ("cycleway",),
    "path": ("path", "bridleway"),
    "footway": ("footway", "pedestrian", "steps"),
    "track": ("track",),
}
HIERARCHY = {road: key for key, roads in ROADS.items() for road in roads}
MIN_ZOOM = {
    "motorway": 9, "major": 9, "minor": 11, "service": 14, "cycleway": 11,
    "path": 13, "footway": 14, "track": 13, "rail": 10,
}
SURFACES = {
    "paved": ("paved", "asphalt", "concrete", "concrete:plates", "concrete:lanes",
              "paving_stones", "paving_stones:lanes", "chipseal"),
    "cobble": ("cobblestone", "cobblestone:flattened", "sett", "unhewn_cobblestone"),
    "gravel": ("compacted", "gravel", "fine_gravel", "pebblestone", "rock"),
    "unpaved": ("unpaved", "dirt", "earth", "mud", "grass", "sand", "ground", "woodchips"),
}
SURFACE = {value: key for key, values in SURFACES.items() for value in values}
AREAS = ("natural", "landuse", "waterway", "leisure", "building", "amenity", "shop", "tourism")


def land(tags):
    if tags.get("building", "no") != "no":
        return "building", 15
    natural, use, leisure = tags.get("natural"), tags.get("landuse"), tags.get("leisure")
    if natural == "water" or use in ("reservoir", "basin") or tags.get("waterway") == "riverbank":
        return "water", 9
    if natural == "wood" or use == "forest":
        return "wood", 9
    if leisure in ("park", "garden", "recreation_ground", "golf_course", "pitch", "nature_reserve"):
        return "park", 11
    if use in ("grass", "meadow", "allotments") or natural in ("grassland", "heath", "scrub"):
        return "grass", 12
    if use in ("orchard", "vineyard", "farmland", "farmyard"):
        return "farmland", 11
    if use == "residential":
        return "residential", 9
    if use in ("industrial", "retail", "commercial"):
        return "industrial", 10
    return None


def road(tags):
    highway = tags.get("highway", "")
    kind = HIERARCHY.get(highway.removesuffix("_link"))
    if kind is None and tags.get("railway") in ("rail", "narrow_gauge", "light_rail", "tram"):
        return {"class": "rail", "type": tags["railway"]}
    if not kind or tags.get("area") == "yes":
        return None
    # Preserve explicit restrictions. Missing tags do not imply permission.
    access = tags.get("bicycle") or tags.get("vehicle") or tags.get("access")
    if access in ("private", "no", "use_sidepath"):
        access = "no"
    elif access in ("permissive", "official"):
        access = "yes"
    elif access not in ("yes", "designated", "dismount"):
        access = "unknown"
    direction = tags.get("oneway:bicycle") or tags.get("oneway")
    if direction is None and tags.get("junction") == "roundabout":
        direction = "yes"
    return {
        "class": kind, "type": highway, "surface": SURFACE.get(tags.get("surface"), "unknown"),
        "bicycle": access, "name": tags.get("name"),
        "oneway": -1 if direction == "-1" else int(direction in ("yes", "1", "true")),
    }


def route_memberships(path):
    """Keep every relation on shared ways, including overlapping cycle and foot routes."""
    ways = defaultdict(list)
    relations = osmium.FileProcessor(path, osmium.osm.RELATION)
    for relation in relations.with_filter(osmium.filter.TagFilter(("type", "route"))):
        tags = relation.tags
        route = tags.get("route")
        if route not in ("bicycle", "hiking", "foot", "walking"):
            continue
        layer = "routes" if route == "bicycle" else "walking_routes"
        network = tags.get("network", "")
        props = {
            "network": network if network in NETWORKS else "unknown",
            "name": tags.get("name"), "ref": tags.get("ref"), "relation": relation.id,
        }
        for member in relation.members:
            if member.type == "w" and member.role not in ("platform", "stop"):
                ways[member.ref].append((layer, props))
    return ways


def features(path):
    """Yield (layer, minimum zoom, GeoJSON geometry, properties) tuples."""
    memberships = route_memberships(path)
    geom = osmium.geom.GeoJSONFactory()
    keys = (*AREAS, "highway", "railway", "place", *(k + "_ref" for k in NETWORKS))
    source = osmium.FileProcessor(path).with_areas(osmium.filter.KeyFilter(*AREAS))
    for obj in source.with_filter(osmium.filter.KeyFilter(*keys)):
        tags = obj.tags
        name = tags.get("name")
        if obj.is_way():
            highway = road(tags)
            water = tags.get("waterway")
            routes = memberships.get(obj.id, ())
            if not (highway or water or routes) or len(obj.nodes) < 2:
                continue
            try:
                line = geom.create_linestring(obj)
            except (osmium.InvalidLocationError, RuntimeError):
                # Incomplete or degenerate geometries at the edge of an extract.
                continue
            if highway:
                yield "roads", MIN_ZOOM[highway["class"]], line, highway
            if water in ("canal", "river", "stream", "ditch", "drain"):
                big = water in ("canal", "river")
                yield "waterway", 9 if big else 13, line, {
                    "class": "ditch" if water == "drain" else water, "name": name,
                }
            for layer, props in routes:
                yield layer, 9 if layer == "routes" else 11, line, props
            continue
        if obj.is_node():
            point = geom.create_point(obj)
            place = tags.get("place")
            if place in PLACES and name:
                yield "places", PLACES[place], point, {"class": place, "name": name}
            for network in NETWORKS:
                ref = tags.get(network + "_ref")
                if ref:
                    layer = "junctions" if network.endswith("cn") else "walking_junctions"
                    yield layer, 10 if layer == "junctions" else 11, point, {
                        "network": network, "ref": ref,
                    }
        elif obj.is_area():
            try:
                polygon = geom.create_multipolygon(obj)
            except (osmium.InvalidLocationError, RuntimeError):
                # Large relations can have missing rings outside the buffered region.
                continue
            category = land(tags)
            if category:
                kind, zoom = category
                yield "land", zoom, polygon, {"class": kind}
        else:
            continue
        poi = next((tags.get(k) for k in ("amenity", "tourism", "shop") if tags.get(k) in POIS), None)
        if poi and tags.get("access") not in ("private", "no"):
            if obj.is_area():
                point = to_geojson(from_geojson(polygon).representative_point())
            yield "poi", POIS[poi], point, {"class": poi, "name": name}


def build(work, region, timestamp):
    target = ROOT / ("HetLeen/Offline" if region == "Eeklo" else "Maps")
    source = work / f"{region}.osm.pbf"
    features_file = work / f"{region}.geojsonseq"
    counts = Counter()
    with features_file.open("w", encoding="utf-8") as stream:
        for layer, zoom, geometry, props in features(source):
            feature = {
                "type": "Feature",
                "tippecanoe": {"layer": layer, "minzoom": zoom},
                "geometry": json.loads(geometry),
                "properties": {k: v for k, v in props.items() if v is not None},
            }
            stream.write(json.dumps(feature, separators=(",", ":"), ensure_ascii=False) + "\n")
            counts[layer] += 1
    print(f"{region} before clipping: {dict(counts)}", flush=True)
    if any(not counts[k] for k in ("roads", "junctions", "routes", "walking_routes", "poi")):
        raise ValueError(f"Incomplete {region} source data. Check the supplied PBF.")

    output = work / f"{region}.pmtiles"
    bounds = ",".join(map(str, REGIONS[region]))
    subprocess.run([
        "tippecanoe", "--quiet", "--no-tile-stats", "--minimum-zoom=9", "--maximum-zoom=15",
        "--drop-rate=1", "--no-feature-limit", "--no-tile-size-limit", "--buffer=8",
        f"--clip-bounding-box={bounds}", f"--name={region}",
        f"--description=Het Leen cycling and walking map · Geofabrik Belgium {timestamp}",
        "--attribution=© OpenStreetMap contributors · https://www.openstreetmap.org/copyright · ODbL 1.0",
        "--output", output.name, features_file.name,
    ], cwd=work, check=True)
    features_file.unlink()
    target.mkdir(exist_ok=True)
    shutil.move(output, target / output.name)
    print(f"Wrote {(target / output.name).relative_to(ROOT)}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pbf", type=Path, help="Local Belgium .osm.pbf extract")
    parser.add_argument("--regions", nargs="+", choices=REGIONS, default=list(REGIONS))
    args = parser.parse_args()
    timestamp = osmium.FileProcessor(args.pbf).header.get("osmosis_replication_timestamp")
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        extracts = []
        for name in dict.fromkeys(args.regions):
            west, south, east, north = REGIONS[name]
            # Keep a margin for ways and area assembly before clipping each layer.
            extracts.append({
                "output": f"{name}.osm.pbf",
                "bbox": [west - .008, south - .008, east + .008, north + .008],
            })
        (work / "osmium.json").write_text(json.dumps({"extracts": extracts}))
        subprocess.run([
            "osmium", "extract", "-s", "complete_ways", "-c", "osmium.json", str(args.pbf.resolve()),
        ], cwd=work, check=True)
        for region in dict.fromkeys(args.regions):
            build(work, region, timestamp)


if __name__ == "__main__":
    main()
