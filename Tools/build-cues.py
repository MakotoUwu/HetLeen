#!/usr/bin/env python3
"""Build compact guide indexes from the same local OSM extracts as build-maps.py.

Usage: python Tools/build-cues.py <extracts-directory>
Requires osmium and shapely. Geometry is used only during this build.
"""
from pathlib import Path
import json
import runpy
import sys
import xml.etree.ElementTree as ET

import osmium
from shapely import LineString, STRtree

base = Path(__file__).resolve().parents[1]
offline = base / 'HetLeen' / 'Offline'
surface = runpy.run_path(str(base / 'Tools' / 'build-maps.py'))['SURFACE']


def xy(lon, lat):
    return (lon * 69700, lat * 111195)


class Index(osmium.SimpleHandler):
    def __init__(self, road_names):
        super().__init__()
        self.road_names = road_names
        self.roads, self.tags, self.places = [], [], []

    def add_place(self, tags, lon, lat):
        kind = tags.get('amenity') or tags.get('tourism')
        if kind not in ('cafe', 'viewpoint', 'restaurant', 'picnic_site', 'drinking_water'):
            return
        if tags.get('access') in ('no', 'private'):
            return
        name = tags.get('name', '')
        if name or kind not in ('restaurant', 'cafe'):
            self.places.append(dict(kind=kind, name=name, lat=lat, lon=lon))

    def node(self, node):
        self.add_place(node.tags, node.location.lon, node.location.lat)

    def way(self, way):
        if len(way.nodes) < 2:
            return
        self.add_place(way.tags, way.nodes[0].lon, way.nodes[0].lat)
        if not self.road_names or not way.tags.get('highway') or way.tags.get('highway') in (
            'motorway', 'steps', 'construction', 'proposed'):
            return
        self.roads.append(LineString([xy(n.lon, n.lat) for n in way.nodes]))
        self.tags.append((way.tags.get('name', ''), surface.get(way.tags.get('surface'), '')))


def cues(index):
    root = ET.parse(offline / 'HetLeen.gpx')
    line = LineString([xy(float(p.get('lon')), float(p.get('lat'))) for p in root.iterfind('.//{*}trkpt')])
    tree = STRtree(index.roads)
    output = []
    for m in range(0, int(line.length) - 10, 10):
        points = [line.interpolate(m + d) for d in (0, 5, 10)]
        nearby = tree.query(points[1].buffer(10))
        if not len(nearby):
            continue
        score, i = min((sum(index.roads[i].distance(p) for p in points), i) for i in nearby)
        name, road_surface = index.tags[i] if score < 19 else ('', '')
        if output and (output[-1]['street'], output[-1]['surface']) == (name, road_surface):
            output[-1]['end'] = m + 10
        else:
            output.append(dict(start=m, end=m + 10, street=name, surface=road_surface))
    return output


if __name__ == '__main__':
    places = []
    for region in ('Eeklo', 'Gent', 'Mechelen'):
        index = Index(region == 'Eeklo')
        index.apply_file(str(Path(sys.argv[1]) / f'{region}.osm.pbf'), locations=True)
        places.extend(index.places)
        if index.road_names:
            roads = cues(index)
    (offline / 'GuideIndex.json').write_text(json.dumps(
        dict(roads=roads, places=places), ensure_ascii=False, separators=(',', ':')))
