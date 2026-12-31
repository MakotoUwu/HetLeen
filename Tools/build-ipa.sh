#!/bin/bash
# Build an unsigned device app from a clean checkout after the two setup steps.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${1:-"$PWD/build"}
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/HetLeenBuild.XXXXXXXX")
echo "Building the iPhone app in $work"
xcodebuild -quiet -project HetLeen.xcodeproj -scheme HetLeen \
    -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
    -derivedDataPath "$work" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    COMPILER_INDEX_STORE_ENABLE=NO STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all \
    'OTHER_SWIFT_FLAGS=$(inherited) -file-prefix-map "$(SRCROOT)=." -debug-prefix-map "$(SRCROOT)=."' build
app="$work/Build/Products/Release-iphoneos/HetLeen.app"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")
name="HetLeen-$version-unsigned.ipa"
python3 Tools/package-device.py "$app" "$out/$name"
cd "$out"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
