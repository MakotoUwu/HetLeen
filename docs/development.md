# Building and testing Het Leen

[Back to the project](../README.md)

Start at the repository root and run the two setup scripts in order.

```sh
Tools/prepare-maplibre.sh
python3 Tools/prepare-route.py
```

Open `HetLeen.xcodeproj` and select an iPhone simulator running iOS 18 or later. The shared scheme includes the app, its Live Activity extension, unit tests and UI tests. The interface tests launch the app several times, so keep the simulator available until they finish. For signing the app and extension together on a physical device, see [Run it in Xcode](../README.md#run-it-in-xcode).

## Run from Terminal

List available simulators, then use the identifier of an installed iPhone.

```sh
xcrun simctl list devices available
```

```sh
UDID="YOUR_IPHONE_SIMULATOR_UDID"
xcodebuild test \
  -project HetLeen.xcodeproj -scheme HetLeen \
  -destination "platform=iOS Simulator,id=$UDID" \
  -parallel-testing-enabled NO
```

Use the test report in Xcode to view the screenshots. If you change targets or build settings, edit [project.yml](../project.yml) and run `xcodegen generate` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) installed. Routine builds use the checked-in project.

## Build the unsigned IPA

After the two setup commands above, run `Tools/build-ipa.sh` on a Mac with Xcode. The script builds the app and Live Activity for an iPhone, removes local source paths from compiler output and checks the package. It saves the unsigned IPA and a SHA-256 checksum in `build/`. Signing happens on the recipient’s computer. Keep provisioning profiles, credentials and personal routes outside the project.

The [release workflow](../.github/workflows/ipa.yml) packages the verified loop, offline maps, routing graphs, guide index and photos. See the [1.5 installation notes](releases/1.5.md). The checksum beside the release applies to that exact build. A separate local build may have a different checksum.

## Why the GPX is checked

The named photo stops, guide text and estimated arrival times all refer to a specific version of the Routen loop. A silent change to that file could put the wrong advice at a junction.

The preparation script rotates the closed track to start at 98, checks the 112 track points and the ordered stops, and compares a fingerprint of the coordinates, heights and junctions. A failed check leaves the previous local file untouched. If Routen revises the route, compare its new geometry with the walking connection and the photo stops before changing the expected fingerprint or tests.

## Offline routing and guide data

The riding map and route builder use MapLibre with local PMTiles and glyphs. The stop editor and parking picker use MapKit. Map tiles provide the visual layer. The builder and off-route guidance need a separate graph of connected paths for each region. Importing tiles alone does not extend routing coverage.

The repository includes the generated files. To refresh them, use the [map build environment](../Maps/README.md) and the same OpenStreetMap snapshot for all three areas. Prepare the cycling GPX first. Point `extracts` at a directory containing `Eeklo.osm.pbf`, `Gent.osm.pbf` and `Mechelen.osm.pbf`. Use the buffered `complete_ways` extracts described in [build-maps.py](../Tools/build-maps.py). That script normally deletes its temporary extracts on exit.

```sh
extracts=/path/to/regional/extracts
python3 Tools/build-routing.py "$extracts"
python3 Tools/build-cues.py "$extracts"
```

The first command writes `HetLeen/Offline/Builder*.bin` with separate cycling and walking access. It also accepts a Belgium PBF directly. The second writes `GuideIndex.json` with nearby places in all three regions and approximate street names and surface tags along the included loop. Recheck the [credits](../SOURCES.md) and snapshot date whenever the source data changes.

## Test the handoff

The bike computer and the map have separate state. Opening a photo or inspecting a junction should never restart recording. During an active ride, switching to walking creates a gap in the recorded cycling track. The next cycling fix starts a new segment, so a straight line across the walk cannot add distance.

1. Start a preview and go to junction 57. Note the distance.
2. Open **Walk at 57**, inspect the pond and return to **Ride**. The distance should match before resuming.
3. Repeat in Ukrainian. Check the walking guide and bottom controls for clipping.
4. Import a multi-segment GPX. Attach a walk and photo to a stop, save and reopen the plan, then check for gaps between track segments. Export the plan and open it as a separate copy.
5. On a device, try an active ride with the Live Activity enabled and the screen locked. Check GPS recovery, the parking pin and the behaviour after reopening an interrupted ride. Repeat with mobile data disabled and test permission denial separately.

## Check the new ride features

1. Build a ride with a walking loop. Move a cycling pin, undo the change, then export and reimport the mixed GPX. Check that the walk starts and ends at the chosen bike stop.
2. Create a **Ride together** invitation. Scan the QR code for the pin and compare it with the shared text, which includes the time. Change the plan and confirm an already created invitation keeps its original time.
3. On Het Leen, extend a walk until the return estimate passes the target. Apply a proposed change and undo it. Check that completed stops and the walk keep their original durations.
4. During a ride, use **Park & Explore** away from a planned stop. Walk, retrace your steps and resume. Replay the saved ride and check both totals. Open an older ride that has no walking trace too.
5. On a physical iPhone, compare **Low power** on and off along the same route. Check spoken turns, vibration patterns, photo cards, off-route guidance, locked-screen recording and battery use. Confirm **Skip** leaves the stop in the plan.

Simulator tests exercise injected positions and state changes. GPS reception in the forest, haptics, background behaviour and battery life need a physical device. Keep personal tracks and location logs out of public issues and pull requests.
