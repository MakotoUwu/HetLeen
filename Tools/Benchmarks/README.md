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

The map keeps its existing camera durations and preview cadence. It caches arrow anchors between zoom steps and skips projection for offscreen anchors. The preview task sleeps when paused, hidden or covered by an in-app panel, and the UI clock stops in the background. Core Location continues delivering ride updates while the screen is locked.
