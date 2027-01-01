#!/usr/bin/env python3
"""Prepare the small offline bike/walk graphs matching the bundled maps.

Usage: python3 Tools/build-routing.py belgium.osm.pbf
Requires pyosmium and osmium-tool. A directory containing the buffered
complete_ways extracts from Tools/build-maps.py can also be supplied.
Output is derived from © OpenStreetMap contributors,
https://www.openstreetmap.org/copyright, ODbL 1.0, like the map archives.

This is a static planning subset. It excludes conditional access and trims
disconnected components. Instead of interpreting complicated turn relations
on device, remove the corresponding approaches from the cycling network.
"""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import struct
import subprocess
from tempfile import TemporaryDirectory

import osmium


ROOT = Path(__file__).resolve().parents[1]
REGIONS = {
    "Eeklo": (3.48, 51.094, 3.70, 51.225),
    "Gent": (3.61, 50.967, 3.835, 51.137),
    "Mechelen": (4.38, 50.953, 4.5725, 51.095),
}
BIKE, WALK, CYCLE_ROUTE, WALK_ROUTE, PROTECTED, BUSY = 1, 2, 4, 8, 16, 32
# The two high bits use the same surface groups as Tools/build-maps.py.
# Zero covers both ordinary paving and absent/unrecognized tags.
ROUGH = {
    **dict.fromkeys(("cobblestone", "cobblestone:flattened", "sett", "unhewn_cobblestone"), 64),
    **dict.fromkeys(("compacted", "gravel", "fine_gravel", "pebblestone", "rock"), 128),
    **dict.fromkeys(("unpaved", "dirt", "earth", "mud", "grass", "sand", "ground", "woodchips"), 192),
}
PUBLIC = {"yes", "designated", "permissive", "official"}
STREETS = {"tertiary", "residential", "unclassified", "living_street", "service"}
MAJOR = {"primary", "secondary", "tertiary"}
PATHS = {"footway", "pedestrian", "path", "cycleway", "steps", "track"}


def allowed(tags, mode, default):
    keys = ["bicycle", "vehicle", "access"] if mode == BIKE else ["foot", "access"]
    if any(key + ":conditional" in tags for key in keys):
        return False
    return next((tags[key] in PUBLIC for key in keys if key in tags), default)


def permissions(tags):
    road = tags.get("highway", "")
    if road not in STREETS | MAJOR | PATHS or tags.get("area") == "yes" or "construction" in tags:
        return 0, 0
    if tags.get("service") in {"driveway", "parking_aisle", "emergency_access", "drive-through"}:
        return 0, 0
    forward = reverse = 0
    for mode, key, defaults in [
        (BIKE, "bicycle", STREETS | {"cycleway"}),
        (WALK, "foot", STREETS | {"footway", "pedestrian", "steps", "path", "track"}),
    ]:
        if not allowed(tags, mode, road in defaults):
            continue
        if "oneway:conditional" in tags or f"oneway:{key}:conditional" in tags:
            continue
        oneway = tags.get(f"oneway:{key}")
        if oneway is None and mode == BIKE:
            oneway = tags.get("oneway", "yes" if tags.get("junction") == "roundabout" else "no")
        if oneway in (None, "no", "0", "false", "yes", "1", "true") and tags.get(key + ":forward", "yes") in PUBLIC:
            forward |= mode
        if oneway in (None, "no", "0", "false", "-1") and tags.get(key + ":backward", "yes") in PUBLIC:
            reverse |= mode
    return forward, reverse


def relations(path):
    routes, blocked, via_ways = defaultdict(int), defaultdict(set), set()
    for rel in osmium.FileProcessor(path, osmium.osm.RELATION):
        tags = rel.tags
        if tags.get("type") == "route" and tags.get("route") in {"bicycle", "hiking", "foot", "walking"}:
            if any(word in tags.get("name", "").lower() for word in ("wenslijn", "in aanleg", "omleiding")):
                continue
            flag = CYCLE_ROUTE if tags["route"] == "bicycle" else WALK_ROUTE
            for member in rel.members:
                if member.type == "w":
                    routes[member.ref] |= flag
        if tags.get("type") != "restriction":
            continue
        if not ("restriction:bicycle" in tags or ("restriction" in tags and "bicycle" not in tags.get("except", ""))):
            continue
        approaches = [member.ref for member in rel.members if member.role == "from"]
        for member in rel.members:
            if member.role == "via":
                if member.type == "n":
                    for way in approaches:
                        blocked[way].add(member.ref)
                elif member.type == "w":
                    via_ways.add(member.ref)
    return routes, blocked, via_ways


def component(adjacency, mode):
    # Keep the largest strongly connected component (Kosaraju).
    graph, reverse = defaultdict(list), defaultdict(list)
    for u, edges in adjacency.items():
        for v, flags in edges:
            if flags & mode:
                graph[u].append(v)
                reverse[v].append(u)
    visited, order = set(), []
    for start in list(graph):
        if start in visited:
            continue
        stack = [(start, False)]
        while stack:
            u, done = stack.pop()
            if done:
                order.append(u)
            elif u not in visited:
                visited.add(u)
                stack.append((u, True))
                stack.extend((v, False) for v in graph[u] if v not in visited)
    best, visited = set(), set()
    for u in reversed(order):
        if u in visited:
            continue
        joined, stack = {u}, [u]
        visited.add(u)
        while stack:
            for v in reverse[stack.pop()]:
                if v not in visited:
                    visited.add(v)
                    joined.add(v)
                    stack.append(v)
        if len(joined) > len(best):
            best = joined
    return best


def build(path, region):
    west, south, east, north = REGIONS[region]
    routes, blocked, via_ways = relations(path)
    gates, coords, labels, adjacency = {}, {}, {}, defaultdict(list)
    source = osmium.FileProcessor(path).with_locations()
    for obj in source.with_filter(osmium.filter.KeyFilter("highway", "barrier", "access", "foot", "bicycle", "vehicle")):
        tags = obj.tags
        if obj.is_node():
            gate = tags.get("barrier", "no")
            mask = 0
            for mode in (BIKE, WALK):
                if allowed(tags, mode, gate in {"no", "bollard", "cycle_barrier", "entrance", "kerb"}):
                    mask |= mode
            if mask != BIKE | WALK:
                gates[obj.id] = mask
            continue
        if not obj.is_way():
            continue
        fwd, rev = permissions(tags)
        if not (fwd or rev):
            continue
        kind = tags["highway"]
        style = routes.get(obj.id, 0) | ROUGH.get(tags.get("surface"), 0)
        if kind in PATHS or kind == "living_street":
            style |= PROTECTED
        if kind in MAJOR or tags.get("maxspeed") in {"70", "90"}:
            style |= BUSY
        name = tags.get("name")
        prev = None
        for node in obj.nodes:
            if not node.location.valid() or not (west <= node.lon <= east and south <= node.lat <= north):
                prev = None
                continue
            a, b = prev, node.ref
            prev = b
            coords[b] = (node.lat, node.lon)
            if name:
                labels.setdefault(b, name)
            if a is None or a == b:
                continue
            mask = gates.get(a, 3) & gates.get(b, 3)
            if obj.id in via_ways:
                mask &= WALK
            f = fwd & mask & (WALK if b in blocked.get(obj.id, ()) else 3)
            r = rev & mask & (WALK if a in blocked.get(obj.id, ()) else 3)
            if f:
                adjacency[a].append((b, f | style))
            if r:
                adjacency[b].append((a, r | style))

    bike, walk = component(adjacency, BIKE), component(adjacency, WALK)
    assert len(bike) > 1000 and len(walk) > 1000
    ids = sorted(bike | walk)
    # Subdivide long straight edges for precise taps. Synthetic nodes belong
    # only to their original edge. Crossings without an OSM node never join.
    result, midpoint = defaultdict(list), {}
    for a in ids.copy():
        for b, flags in adjacency[a]:
            if a not in bike or b not in bike:
                flags &= ~BIKE
            if a not in walk or b not in walk:
                flags &= ~WALK
            if not flags & 3:
                continue
            pair = min(a, b), max(a, b)
            if pair not in midpoint:
                p, q = (coords[n] for n in pair)
                length = math.hypot((p[0]-q[0])*111195, (p[1]-q[1])*70000)
                count = math.ceil(length / 32)
                midpoint[pair] = []
                for i in range(1, count):
                    j = -len(ids)
                    midpoint[pair].append(j)
                    ids.append(j)
                    coords[j] = tuple(x + (y-x) * i/count for x, y in zip(p, q))
                    labels[j] = labels.get(a, "")
            sequence = midpoint[pair]
            u = a
            for v in [*(sequence if a < b else reversed(sequence)), b]:
                result[u].append((v, flags))
                u = v

    index = {item: i for i, item in enumerate(ids)}
    names = sorted({labels.get(item, "") for item in ids} | {""})
    name_ids = {name: i for i, name in enumerate(names)}
    output = ROOT / "HetLeen" / "Offline" / f"Builder{region}.bin"
    with output.open("wb") as out:
        out.write(struct.pack("<4sIH", b"HLB1", len(ids), len(names)))
        for name in names:
            out.write(name.encode("utf-8") + b"\0")
        for item in ids:
            lat, lon = coords[item]
            edges = result[item]
            out.write(struct.pack("<iiHB", round(lat*1e7), round(lon*1e7), name_ids[labels.get(item, "")], len(edges)))
            for dest, flags in edges:
                out.write(struct.pack("<IB", index[dest], flags))
    print(region, len(ids), "vertices,", output.stat().st_size, "bytes", flush=True)


def build_all(directory):
    for name in REGIONS:
        build(directory / f"{name}.osm.pbf", name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    args = parser.parse_args()
    if args.source.is_dir():
        build_all(args.source)
    else:
        with TemporaryDirectory() as tmp:
            extracts = [
                {"output": f"{name}.osm.pbf", "bbox": [w-.008, s-.008, e+.008, n+.008]}
                for name, (w, s, e, n) in REGIONS.items()
            ]
            config = Path(tmp) / "osmium.json"
            config.write_text(json.dumps({"extracts": extracts}))
            subprocess.run(["osmium", "extract", "-s", "complete_ways", "-c",
                            str(config), str(args.source.resolve())], cwd=tmp, check=True)
            build_all(Path(tmp))
