# GPS matching benchmark

Run the current matcher from the repository root on a Mac with Swift. Follow [the setup instructions](../../README.md#run-it-in-xcode) first to prepare the cycling GPX. This benchmark uses the Het Leen loop and a generated long track. It does not read ride history.

```sh
work=$(mktemp -d)
xcrun swiftc -O HetLeen/Route.swift Tools/Benchmarks/main.swift -o "$work/match"
"$work/match" HetLeen/Offline/HetLeen.gpx
```

The executable reports the median of five runs per fixture in microseconds per location fix, plus a checksum over matched distances and offsets. The 1.1 column below comes from a separate run with the previous implementation on the same machine.

| Input | Fixes per run | 1.1 | 1.2 |
| --- | ---: | ---: | ---: |
| Local Het Leen GPX, 112 vertices | 2,000 | 0.708 µs | 0.204 µs |
| Generated long GPX geometry, 59,990 vertices | 400 | 230.510 µs | 4.968 µs |

Measured in the macOS build VM with optimized Swift. Both checksums matched. The unit suite also checks individual fixes against an exhaustive search including repeated crossings and recording gaps. The benchmark excludes parsing, indexing, UI, screen power and the GPS sensor. Timings will vary. Measure battery impact on a phone over comparable rides.

The map caches arrow anchors between zoom steps and skips projection for offscreen anchors. The preview task sleeps when paused, hidden or covered by an in-app panel, and the UI clock stops in the background. Core Location continues delivering ride updates while the screen is locked.

## Ride and Walk transitions

Use a dedicated iPhone simulator with a Debug build. The review harness creates an isolated ride and requires no GPS access. Pass `-ReviewSections motion` in Xcode or run the commands below with a single booted simulator. Change the identifier if you used a custom bundle ID.

```sh
bundle=com.example.HetLeen
xcrun simctl launch --terminate-running-process booted "$bundle" -AppleLanguages '(en)' -isolatedTrips -ReviewSections motion
container=$(xcrun simctl get_app_container booted "$bundle" data)
```

After the eight switches finish, open the newly written `$container/Documents/motion.json`. Check the file's modification date on repeat runs. Use the same simulator, region, language, map settings and accessibility options for both builds. Run each three times with screen recording off. Keep first switches in the results.

- `styleLoads` counts completed basemap style loads while switching. Expect zero when staying within the same region.
- `firstFrameMS` measures the time between a mode request and the first MapLibre frame callback with the new mode. Verify that its count is eight. The frame can still be loading tiles.
- `frameGapsMS` describes intervals between callbacks during each leg. MapLibre can stop drawing a stationary scene. Inspect the individual `legs` alongside a separate recording before drawing conclusions about visual smoothness.

These measurements exclude touch delivery and do not establish device frame rate, power usage or GPS behavior. Verify those on an iPhone. In Xcode, run `GuideUITests/testRideWalkRoundTripAndPreview` to check that switching back preserves the paused preview's position.
