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

[Version 1.2](https://github.com/MakotoUwu/HetLeen/releases/tag/v1.2) uses the [release workflow](../.github/workflows/ipa.yml) and [installation notes](releases/1.2.md). It packages the verified loop, offline maps and photos. The checksum beside the release applies to that exact build. A separate local build may have a different checksum.

## Why the GPX is checked

The named photo stops, guide text and estimated arrival times all refer to a specific version of the Routen loop. A silent change to that file could put the wrong advice at a junction.

The preparation script rotates the closed track to start at 98, checks the 112 track points and the ordered stops, and compares a fingerprint of the coordinates, heights and junctions. A failed check leaves the previous local file untouched. If Routen revises the route, compare its new geometry with the walking connection and the photo stops before changing the expected fingerprint or tests.

The main MapLibre view renders local PMTiles and glyphs. The editor and parking picker use MapKit. See [sources](../SOURCES.md) for the data and photo licenses. The [map build notes](../Maps/README.md) explain how to regenerate the regions and run `Tools/test-maps.py` separately from Xcode.

## Test the handoff

The bike computer and the map have separate state. Opening a photo or inspecting a junction should never restart recording. During an active ride, switching to walking creates a gap in the recorded cycling track. The next cycling fix starts a new segment, so a straight line across the walk cannot add distance.

1. Start a preview and go to junction 57. Note the distance.
2. Open **Walk at 57**, inspect the pond and return to **Ride**. The distance should match before resuming.
3. Repeat in Ukrainian. Check the walking guide and bottom controls for clipping.
4. Import a multi-segment GPX. Attach a walk and photo to a stop, save and reopen the plan, then check for gaps between track segments. Export the plan and open it as a separate copy.
5. On a device, try an active ride with the Live Activity enabled and the screen locked. Check GPS recovery, the parking pin and the behaviour after reopening an interrupted ride. Repeat with mobile data disabled and test permission denial separately.

The simulator can test state transitions and injected positions. It cannot establish GPS reception in the forest or battery life on a real outing. Keep personal tracks and location logs out of public issues and pull requests.
