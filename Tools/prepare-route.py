#!/usr/bin/env python3
"""Prepare the official Het Leen GPX for a local iPhone build."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET


SOURCE = "https://www.routen.be/route/5069/download/gpx"
OUTPUT = Path(__file__).resolve().parents[1] / "HetLeen/Offline/HetLeen.gpx"
GPX = "http://www.topografix.com/GPX/1/1"
JUNCTIONS = "98 62 88 5 11 60 24 13 9 59 56 54 57 58 98".split()
# The guide, photos and timing depend on this exact loop. Review any upstream
# route change against those resources before updating the fingerprint.
GEOMETRY_SHA256 = "a6e143e3b7e1f6465ac6b180b34ea67e2579b07dfca9a355d727fcccff5b1330"


def location(point):
    return float(point.attrib["lat"]), float(point.attrib["lon"])


def rotate(loop, start):
    if loop[0] != loop[-1]:
        raise ValueError("Expected a closed loop.")
    return loop[start:-1] + loop[:start + 1]


def prepare(data):
    if len(data) > 1_048_576 or b"<!DOCTYPE" in data:
        raise ValueError("Unexpected GPX size or document type.")
    root = ET.fromstring(data)
    ns = {"": GPX}
    segments = root.findall("trk/trkseg", ns)
    if root.tag != f"{{{GPX}}}gpx" or len(root.findall("trk", ns)) != 1 or len(segments) != 1:
        raise ValueError("Expected a GPX 1.1 file with a single continuous track.")

    stops = [(w.findtext("name", "", ns), location(w)) for w in root.findall("wpt", ns)]
    points = [(location(p), int(p.findtext("ele", "", ns))) for p in segments[0].findall("trkpt", ns)]
    if len(stops) != len(JUNCTIONS) or len(points) != 112:
        raise ValueError("The expected Het Leen route has 15 waypoints and 112 track points.")

    names = [name for name, _ in stops]
    if "98" not in names:
        raise ValueError("Missing start junction 98.")
    stops = rotate(stops, names.index("98"))
    if [name for name, _ in stops] != JUNCTIONS:
        raise ValueError("The junction order has changed.")
    coords = [coord for coord, _ in points]
    if stops[0][1] not in coords:
        raise ValueError("Junction 98 is missing from the track.")
    points = rotate(points, coords.index(stops[0][1]))
    normalized = json.dumps([stops, points], separators=(",", ":")).encode()
    if hashlib.sha256(normalized).hexdigest() != GEOMETRY_SHA256:
        raise ValueError("Route geometry has changed. Review the route before building.")

    # Only carry the verified coordinates, names and elevations into the app.
    result = ET.Element("gpx", xmlns=GPX, version="1.1", creator="https://routen.be")
    for name, (lat, lon) in stops:
        waypoint = ET.SubElement(result, "wpt", lat=str(lat), lon=str(lon))
        ET.SubElement(waypoint, "name").text = name
    track = ET.SubElement(result, "trk")
    ET.SubElement(track, "name").text = "Het Leen • Eeklo 98"
    segment = ET.SubElement(track, "trkseg")
    for (lat, lon), elevation in points:
        point = ET.SubElement(segment, "trkpt", lat=str(lat), lon=str(lon))
        ET.SubElement(point, "ele").text = str(elevation)
    return ET.tostring(result, encoding="utf-8", xml_declaration=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("gpx", nargs="?", type=Path, help="Use a local Routen GPX instead of downloading it.")
    args = parser.parse_args()
    try:
        if args.gpx:
            data = args.gpx.read_bytes()
        else:
            data = subprocess.check_output([
                "curl", "--disable", "-fsSL", "--proto", "=https", "--max-time", "30",
                "--max-filesize", "1048576", SOURCE,
            ])
        verified = prepare(data)
        with TemporaryDirectory(dir=OUTPUT.parent) as folder:
            pending = Path(folder) / OUTPUT.name
            pending.write_bytes(verified)
            pending.replace(OUTPUT)
    except (OSError, subprocess.CalledProcessError, ET.ParseError, ValueError, KeyError) as error:
        parser.exit(1, f"Could not prepare the route. {error}\n")
    print(f"Prepared {OUTPUT.name} with 112 track points, starting and ending at junction 98.")


if __name__ == "__main__":
    main()
