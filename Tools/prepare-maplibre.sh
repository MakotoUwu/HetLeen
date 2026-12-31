#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# Checksum from maplibre-gl-native-distribution 7.2.0 Package.swift.
work=$(mktemp -d)
trap 'rm -f "$work/MapLibre.zip"; rmdir "$work"' EXIT
curl -fLsS --retry 2 "https://github.com/maplibre/maplibre-native/releases/download/ios-v7.2.0/MapLibre.dynamic.xcframework.zip" -o "$work/MapLibre.zip"
echo "9c46aad2afedfb1fc55f2903508498f045ba45b70f84d2850897ff2b01b995e0  $work/MapLibre.zip" | shasum -a 256 -c -
mkdir -p Vendor
ditto -xk "$work/MapLibre.zip" Vendor
