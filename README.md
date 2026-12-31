![Het Leen, by bike and on foot. A map of the loop around Eeklo, Belgium.](docs/images/hero.jpg)

# Het Leen

**[Download the iPhone app · v1.2](https://github.com/MakotoUwu/HetLeen/releases/download/v1.2/HetLeen-1.2-unsigned.ipa)** &nbsp; · &nbsp; [Install with Sideloadly](docs/releases/1.2.md) &nbsp; · &nbsp; [Release and checksum](https://github.com/MakotoUwu/HetLeen/releases/tag/v1.2)

Requires iOS 18 or later. Sign the unsigned IPA with your Apple Account on a Mac or Windows PC. A free account needs a refresh every seven days. You can skip Xcode when using [Sideloadly](https://sideloadly.io/faq).

I built this iPhone app for bike rides with friends. At Het Leen, some of the paths we want to explore are only accessible on foot. I wanted to park the bikes, walk around the ponds and pick up the ride where we left off.

The built-in guide pairs a **23.4 km cycling loop** in East Flanders with a **1.7 km forest walk** at junction 57. Import your own GPX, add a walk at a stop and take the same idea anywhere. The bike computer keeps your place while you explore on foot. Walking distance stays out of your cycling stats.

[Українською](docs/uk.md) · [Watch the demos](docs/demos/README.md) · [Run it in Xcode](#run-it-in-xcode) · [Plan a ride](#plan-your-own-ride) · [Offline maps](Maps/README.md) · [Credits](SOURCES.md)

![Three iPhone screens showing the riding view, a photo guide to Beirtjesbrug and the purple walking route through the forest.](docs/images/views.jpg)

**Watch the app in action** &nbsp; [Park and walk · 21 s](docs/demos/03-Free-walk.mp4) &nbsp; · &nbsp; [Two-finger tilt · 12 s](docs/demos/06-Map-tilt.mp4) &nbsp; · &nbsp; [All seven clips](docs/demos/README.md)

## Try the walk

Try the original Het Leen route in the simulator. Preview runs without GPS and leaves your ride history untouched.

1. Open **Map → Preview**. Drag the slider to about **21.7 km**, near junction 57.
2. Tap the walking figure, or open **Ride stats → Walk at 57**. The purple line leads through the park. Tap **Pond** for a photo and a short walking guide.
3. Close the guide and tap **Ride → Resume**. The cycling preview continues from the same distance.

On a live ride, the app can save your bike’s location with a recent, accurate GPS fix near the stop. Check the pin before walking away. You can place it manually or move it. **Find bikes** shows the parking location and the straight-line distance. Once you’re back, confirm **Resume cycling** to clear the pin and start a new segment.

## Plan your own ride

1. Open **Routes → Import GPX or trip**. A cycling GPX from cycle.travel works. You can also start from **Rides → Use as route**, which uses the geometry of a previous recording, or **Customize Het Leen** for a copy of the guide.
2. Choose **Add walk → Free walk** to explore without a trail file. Tap the cycling line or drag the slider to choose a stop, then give it a name and set aside time. With **Import walking GPX**, the app proposes a nearby stop based on the start of your walk. Review the pin and the return path. If the walk starts over 150 m from the ride, attach it manually to a stop after checking the connection.
3. Enter your departure, pace and target return. **Save & open route** keeps this trip on the phone. **Plan** shows arrival estimates, notes and photos. The original guide uses Belgian time. Custom trips use the iPhone’s clock.
4. Tap a saved route to switch. Search by route or stop, filter **Ride & walk**, or use **…** to edit, duplicate or delete. Finish an active ride or preview before switching. Each route keeps its own visited stops and parking pin.
5. In **Plan → Share trip**, choose **Interactive trip** for a complete `.hetleen` file. **Export GPX** shares the bike path and waypoints. **Ride & walks · GPX** includes separate tracks labeled cycling and walking. Use the interactive file to keep free walks, timing, photos and notes. When building a plan from a recording, review the start and end locations before sharing.

A single GPX can include both activities. Supply a cycling track and separate tracks with a walking type such as `<type>walking</type>` or `<type>hiking</type>`. A gap or a track name alone cannot identify a walk. Unmarked tracks are treated as cycling. A walking-only file belongs in **Add walk**.

Imports accept GPX tracks and routes up to 12 MB and `.hetleen` plans up to 24 MB. Separate GPX track segments stay separate. The app draws the supplied route without adding shortcuts across gaps.

## Read the map

**Map & layers** offers Explore, Ride and Night styles. Blue lines and F numbers identify cycle highways in the installed map data. Turn these on or off separately from signed routes, the walking network, road surfaces and nearby services. A highlight does not guarantee that a route is open or separated from traffic. Use **Map key** to read the markings. Choose a centred camera, look ahead along the route or tilt the map into perspective. Slide two fingers up or down to adjust the tilt. Tap **2D** to flatten the view. **Lock map gestures** prevents accidental changes.

The app includes [offline vector maps](Maps/README.md) around **Eeklo, Gent and Mechelen**. For another region, open **Map & layers → Offline maps** and import a compatible PMTiles file or download one by direct HTTPS link. Outside saved coverage the GPX line remains visible without the street map. A warning appears on the route card when the cycling and walking tracks do not all fit in a single saved region.

## Run it in Xcode

Use a Mac with Xcode, Swift 6, Python 3.9+ and curl. The app targets iOS 18 or later. The Xcode project and regional maps are checked in. No map API key is required.

From the repository root, run

```sh
Tools/prepare-maplibre.sh
python3 Tools/prepare-route.py
open HetLeen.xcodeproj
```

The first script downloads MapLibre Native for iOS and checks its SHA-256 digest before unpacking it into `Vendor/`. The second fetches the [official cycling GPX from Routen](https://www.routen.be/het-leen-fietsroute), moves the start of the loop to junction 98 and verifies the route against the guide. Both downloads stay local. If you have the original GPX, use `python3 Tools/prepare-route.py /path/to/route.gpx` for the second step.

**Simulator** — Select the **HetLeen** scheme and an iPhone simulator, then press **⌘R**. Use the scheme’s app language setting to switch between English and Ukrainian.

**Your iPhone** — Sign in with your Apple Account in Xcode. In the **HetLeen project → Build Settings**, search for `LEEN_BUNDLE_ID` and replace `com.example.HetLeen` with a unique identifier for both Debug and Release. The Live Activity extension inherits it and appends `.Live`. For **both** targets, **HetLeen** and **RideLive**, open **Signing & Capabilities**, keep automatic signing enabled and choose your **Personal Team**. Select your connected iPhone and press **⌘R**.

## Look inside

| Area | Where to start |
| --- | --- |
| Route geometry | [Route.swift](HetLeen/Route.swift) parses GPX, matches fixes to route segments and estimates arrivals. |
| Trip planner | [Trip.swift](HetLeen/Trip.swift) models stops and walks. [TripLibrary.swift](HetLeen/TripLibrary.swift) handles local plans and sharing. |
| Local map | [VectorMap.swift](HetLeen/VectorMap.swift) controls the MapLibre camera and overlays. [VectorStyle.swift](HetLeen/VectorStyle.swift) styles the layers. [MapPacks.swift](HetLeen/MapPacks.swift) manages regional files. |
| Ride lifecycle | [Recording.swift](HetLeen/Recording.swift) handles Core Location updates, pauses, the walk, recovery and GPX export. |
| Field guide | [Guide.swift](HetLeen/Guide.swift) pairs junctions with photographs, walking directions and local references. |
| Live Activity | [LiveStatus.swift](HetLeen/LiveStatus.swift) updates the [Lock Screen and Dynamic Island views](LiveActivity/Widget.swift). |

Run **Product → Test** with **⌘U**. The [unit tests](Tests) cover GPX segments, trip files, timing and simulated GPS movement. The [UI tests](UITests) cover the walk, route editing and both languages. See [development notes](docs/development.md) for the route checks and device test plan. The [GPS matching benchmark](Tools/Benchmarks/README.md) measures the time to match a location to the route.

## Offline use and privacy

The main riding map, saved routes, guide photos and walking tracks work offline after setup. The route editor and parking picker use Apple Maps and may need data for street detail. Official park documents, menus and map downloads need a connection.

Active GPS recording can continue in the background. An optional **Live Activity** shows your next stop and distance on the Lock Screen and on supported iPhones’ Dynamic Island. Anyone looking at the locked screen may see those details.

Ride history stays on the device. A shared `.hetleen` plan excludes the recorded GPS activity and bike parking pin. Review your planned stops, notes, photos and any exported GPS tracks before sharing them.

This is a personal field guide. It has no live closures or automatic rerouting. Follow posted signs and [check park access](https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/praktisch/openingsuren-en-toegang.html) before setting out.

---

Route by [Routen](https://www.routen.be/het-leen-fietsroute) · Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) · Beirtjesbrug photo by [Spotter2](https://commons.wikimedia.org/wiki/File:De_Beirtjesbrug_in_Waarschoot_in_2016.jpg), [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). [All sources and image credits](SOURCES.md).
