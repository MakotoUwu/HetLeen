![Het Leen, by bike and on foot. A map of the loop around Eeklo, Belgium.](docs/images/hero.jpg)

# Het Leen

**[Download the iPhone app · v1.7.1](https://github.com/MakotoUwu/HetLeen/releases/download/v1.7.1/HetLeen-1.7.1-unsigned.ipa)** &nbsp; · &nbsp; [Install with Sideloadly](docs/releases/1.7.1.md) &nbsp; · &nbsp; [Release and checksum](https://github.com/MakotoUwu/HetLeen/releases/tag/v1.7.1)

Requires iOS 18 or later. Sign the unsigned IPA with your Apple Account on a Mac or Windows PC. A free account needs a refresh every seven days. You can skip Xcode when using [Sideloadly](https://sideloadly.io/faq).

I built this iPhone app for bike rides with friends. At Het Leen, some of the paths we want to explore are only accessible on foot. I wanted to park the bikes, walk around the ponds and pick up the ride where we left off.

The built-in guide pairs a **23.4 km cycling loop** in East Flanders with a **1.7 km forest walk** at junction 57. Import your own GPX, add a walk at a stop and take the same idea anywhere. The bike computer keeps your place while you explore on foot. Walking distance stays out of your cycling stats.

[Українською](docs/uk.md) · [Watch the demos](docs/demos/README.md) · [Run it in Xcode](#run-it-in-xcode) · [Plan a ride](#plan-your-own-ride) · [Offline maps](Maps/README.md) · [Credits](SOURCES.md)

![Three iPhone screens showing the riding view, a photo guide to Beirtjesbrug and the purple walking route through the forest.](docs/images/views.jpg)

**Watch version 1.6** &nbsp; [See cycling routes underneath the line](docs/demos/1.6/Atlas.mp4) &nbsp; · &nbsp; [Live arrivals](docs/demos/1.6/Arrivals.mp4) &nbsp; · &nbsp; [Recap and photo journal](docs/demos/1.6/Recap.mp4) &nbsp; · &nbsp; [All demos](docs/demos/README.md)

## Which way am I facing?

Twist two fingers on the main map to look around. Slide them vertically to change the tilt. The compass needle points north. Tap it to put north at the top without moving the centre, or use the location button to follow your ride again. If the map is locked, tap the padlock first.

The blue fan shows the direction of the top edge of your phone while exploring, walking or stopped. The arrow follows your travel direction while cycling. The fan needs a real location and a reliable compass reading. It hides when the sensor is unavailable. The compass stops when you leave the map or lock the screen, independently of GPS recording.

## Landmarks along the loop

On the Het Leen route, tap a square marker or open **Highlights → Along the loop**. The nine cards cover places such as the Bauwens mill near Daasdonk, the Sint-Maurus church in Beke and the Waarschoot memorial. Each includes a detail to look for and a link to the [Flemish heritage inventory](SOURCES.md#landmarks). Text and pins work offline. Links require internet access.

Distances show the straight-line separation between the site and the nearest point on the GPX. Reaching a site on public roads may take longer. These are optional places to explore and never modify your plan or ETAs. Zoom in if a marker would cover your route pins. To hide these icons, turn off **Map & layers → Het Leen landmarks**.

## One recording for the day

Start the ride when you leave. Atlas keeps the red cycle highway dots visible through the green route. At a café, leave the session running. The recorder separates your cycling time from longer stops. When you leave the bike to explore, switch to **Walk**.

Tap **Finish ride → Save to rides** to open a recap. Replay the actual GPS tracks, drag the scrubber, or tap a pin to find its journal entry. In the journal, tap a location to see it on the map. Select the photo button beside a stop to add photos, or **Add photos** for the whole ride. The app stores reduced-size copies on your iPhone. It leaves the originals alone and excludes journal photos from GPX files and the share card.

Stops are estimates. The app needs at least 90 seconds of consistent GPS at one place while recording in cycling mode. Missing signals, a manual pause or Low power can leave gaps. Short pauses still count toward total time. Older rides retain their statistics and tracks without an invented stop count.

## Explore nearby in 1.5

On the walk at junction 57, tap **Nearby** to see the way back to the bike and places like the pond and lookout tower. Tap a row to show a walking path on the map. Refresh after moving. The list uses the offline guide within 1.6 km and estimates walking time at 4.5 km/h. When the app can’t find a path, it shows only the straight-line distance. Place coverage is concentrated around Het Leen.

Photo stops take up less screen space while moving. **Undo** gives you ten seconds to bring back a skipped stop or return to a walk after tapping **Resume ride** by mistake. A weak GPS fix near the bike prompts you to check the pin. You decide when to resume cycling.

If you recorded only a walk, choose **Rides → Export walk · GPX**. For a recording with both cycling and walking, open **Rides → Export GPX** or **Use as route**. Choose **Ride & walks** to keep the legs in separate tracks, or **Cycling only**. An exported recording includes precise locations and timestamps. Review it before sharing.

## A ride with friends

Start with **Routes → Build a route**. Pick **Eeklo**, **Gent** or **Mechelen** and tap the map to place stops. Drag a pin to change the route. **Quiet** favours paths and smaller streets, **Scenic** favours signed routes and **Direct** looks for the shortest connection. Tap **Add walk here**, choose places to visit on foot and tap **Back to ride**. The walking loop returns to the bike. Use **Close loop** if you want to cycle back to the start too.

Planning works offline within one included region at a time. Extra PMTiles files add map detail only. For other areas, [import a GPX](#plan-your-own-ride).

| When | What to try |
| --- | --- |
| Meeting friends | Open **Plan → Ride together**. Pick a stop, time and group size. The QR code opens a fixed pin in Apple Maps. **Share invitation** includes the time too. Nobody’s live position is shared. |
| Walking stops | A dashed purple line shows each saved walk on your cycling map. From 200 m out, tap the purple reminder to see the walk and tap again to follow your ride. Tap **Start walk** once you park. If you already chose **Park & Explore**, tap **Show walk** to see the whole path. |
| Finding your bearings | Towns and cities appear in large capitals. A green **Near** label follows your position as you ride, even when the centre is off screen. It uses the three built-in offline maps. |
| Following a route | Tap the speaker for spoken turns and vibrations. One pulse means left, two mean right. Look for rough surfaces ahead and an orange path back to the route when a local connection is available. |
| Approaching a stop | A card can appear up to 400 m ahead. **Explore** opens the stop and nearby places. **Skip** hides the card for this ride and keeps the stop in the plan. Distances to nearby places are straight-line estimates. |
| Taking a spontaneous walk | Tap **Park & Explore** while recording. Check the bike pin, then walk. **Retrace** shows your recorded path back. At the bike, tap **Resume ride**. Cycling distance stays where you left it. |
| Running late | On the built-in Het Leen route, **Plan → Make up time** suggests shorter lunch or photo stops while keeping the walk. Review the new return time before applying changes. You can undo them. |
| Every 5 km | A little forest scene appears over the distance for a few seconds. Only cycling counts. Turn it off under **Ride guidance → Celebrate every 5 km**. |
| Screen while riding | The screen stays awake during a live ride with Het Leen open, even at a stop. Pause, walk, finish or leave the app to restore Auto-Lock. To change this, tap the sliders and open **Recording → Keep screen awake**. |
| Saving power | **Ride guidance → Low power** reduces map refreshes and requests fewer cycling GPS updates. Short movements may be missed. Walking keeps its usual GPS settings. |
| After the ride | Open **Rides → Ride recap** to follow your recording and revisit guide photos where available. In **Share card**, choose **Still** for an image or **Motion** for a seven-second video. Pick **Map** to trace your ride and walk over real roads and place names, or **Illustration** for the forest scene. Both show the recorded route, title, date and stats. If a chat app stalls, use **Copy image** and paste it into the chat, or **Save video** and attach the MP4 from Files. |

## Try the walk

Het Leen opens on the map. Tap the suggested ride or your last route to see its stops. Tap **×** on the suggestion to hide it on future launches. Bring it back in **Map settings → Suggest a ride on the map**. An unfinished recording reopens paused.

Try the original Het Leen route in the simulator. Preview runs without GPS and leaves your ride history untouched.

1. Open **Routes → Het Leen → Preview**. Drag the slider to about **21.7 km**, near junction 57.
2. Tap the walking figure, or open **Ride stats → Walk at 57**. The purple line leads through the park. Tap **Pond** for a photo and a short walking guide.
3. Close the guide and tap **Ride → Resume**. The cycling preview continues from the same distance.

On a live ride, the app can save your bike’s location with a recent, accurate GPS fix. You can also place or move the pin manually. **Find bikes** shows the parking location and the straight-line distance. Confirming **Resume cycling** clears the pin and starts a new cycling segment.

## Plan your own ride

1. Open **Routes → Import GPX or trip**. A cycling GPX from cycle.travel works. You can also start from **Rides → Use as route**, which uses the geometry of a previous recording, or **Customize Het Leen** for a copy of the guide.
2. Choose **Add walk → Free walk** to explore without a trail file. Tap the cycling line or drag the slider to choose a stop, then give it a name and set aside time. With **Import walking GPX**, the app proposes a nearby stop based on the start of your walk. Review the pin and the return path. If the walk starts over 150 m from the ride, attach it manually to a stop after checking the connection.
3. Choose a cycling speed and allow time for each stop. **Save & open route** keeps the trip on your phone. In **Plan**, **From start** shows how far into the day each stop falls. **Clock preview** lets you try a departure time. The original guide uses Belgian time. Custom trips use the iPhone’s clock.
4. Tap a saved route to switch. Search by route or stop, filter **Ride & walk**, or use **…** to edit, duplicate or delete. Finish an active ride or preview before switching. Each route keeps its own visited stops and parking pin.
5. In **Plan → Share trip**, choose **Interactive trip** for a complete `.hetleen` file. **Export GPX** shares the bike path and waypoints. **Ride & walks · GPX** includes separate tracks labeled cycling and walking. Use the interactive file to keep free walks, timing, photos and notes. When building a plan from a recording, review the start and end locations before sharing.

A single GPX can include both activities. Supply a cycling track and separate tracks with a walking type such as `<type>walking</type>` or `<type>hiking</type>`. A gap or a track name alone cannot identify a walk. Unmarked tracks are treated as cycling. A walking-only file belongs in **Add walk**.

Imports accept GPX tracks and routes up to 12 MB and `.hetleen` plans up to 24 MB. Separate GPX track segments stay separate. The app draws the supplied route without adding shortcuts across gaps.

## Live arrivals

Tap **Start ride** whenever you set off. The app keeps the saved plan unchanged and uses your actual start for this ride. Tap the arrival strip below the speedometer for all stop times. Tap a map time or pin to compare the latest estimate with the initial one. At wide zoom levels some times hide to keep pins clear.

The forecast starts at your planned speed. Once the app has enough cycling data, it gives the last three moving minutes 75% of the weight and the full moving average 25%. It uses distance along the route and includes breaks before each stop. A longer walk or an unplanned pause pushes later arrivals back without changing your cycling speed. Estimates assume you follow the route and exclude detours back to it.

## Read the map

**Map & layers** offers Atlas, Blueprint, Contrast, Explore, Ride and Night styles. Blue lines and F numbers identify cycle highways in the installed map data. Turn these on or off separately from signed routes, the walking network, road surfaces and nearby services. A highlight does not guarantee that a route is open or separated from traffic. Use **Map key** to read the markings. Choose a centred camera, look ahead along the route or tilt the map into perspective. Slide two fingers up or down to adjust the tilt. Tap **2D** to flatten the view. **Lock map gestures** prevents accidental changes.

The **Map** background on ride cards uses the same local data as the riding map. One offline region must contain the full recording including walks. Review the preview before sharing, as streets and place names can identify where you started and finished. You can always switch back to **Illustration**.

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
| Offline planning | [BuilderGraph.swift](HetLeen/BuilderGraph.swift) finds paths for bikes and walkers. [BuilderDraft.swift](HetLeen/BuilderDraft.swift) connects them in one trip. |
| Ride guidance | [Navigator.swift](HetLeen/Navigator.swift) handles turns, surface hints and rejoining. [DayTools.swift](HetLeen/DayTools.swift) handles invitations and schedule changes. |
| Local map | [VectorMap.swift](HetLeen/VectorMap.swift) controls the MapLibre camera and overlays. [VectorStyle.swift](HetLeen/VectorStyle.swift) styles the layers. [MapPacks.swift](HetLeen/MapPacks.swift) manages regional files. |
| Ride lifecycle | [Recording.swift](HetLeen/Recording.swift) handles Core Location updates, pauses, the walk, recovery and GPX export. |
| Ride replay | [WalkLog.swift](HetLeen/WalkLog.swift) records walks separately. [MemoryReplay.swift](HetLeen/MemoryReplay.swift) combines the activities for playback. |
| Field guide | [Guide.swift](HetLeen/Guide.swift) pairs junctions with photographs, walking directions and local references. |
| Live Activity | [LiveStatus.swift](HetLeen/LiveStatus.swift) updates the [Lock Screen and Dynamic Island views](LiveActivity/Widget.swift). |

Run **Product → Test** with **⌘U**. The [unit tests](Tests) cover GPX segments, trip files, timing and simulated GPS movement. The [UI tests](UITests) cover the walk, route editing and both languages. See [development notes](docs/development.md) for the route checks and device test plan. The [GPS matching benchmark](Tools/Benchmarks/README.md) measures the time to match a location to the route.

## Offline use and privacy

The main riding map, saved routes, guide photos and walking tracks work offline after setup. The route editor and parking picker use Apple Maps and may need data for street detail. Official park documents, menus and map downloads need a connection.

Active GPS recording can continue in the background. An optional **Live Activity** shows your next stop and distance on the Lock Screen and on supported iPhones’ Dynamic Island. Anyone looking at the locked screen may see those details.

Ride history stays on the device. A shared `.hetleen` plan excludes the recorded GPS activity and bike parking pin. Review your planned stops, notes, photos and any exported GPS tracks before sharing them.

Turn prompts follow bends in the GPX. Street names on the Het Leen loop are approximate. Surface hints, nearby places and paths back to the route depend on the bundled OpenStreetMap data. Closures and opening hours can change. Follow posted signs and [check park access](https://oost-vlaanderen.be/ontspannen/recreatiedomeinen/het-leen/praktisch/openingsuren-en-toegang.html) before setting out.

---

Route by [Routen](https://www.routen.be/het-leen-fietsroute) · Map data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright) · Beirtjesbrug photo by [Spotter2](https://commons.wikimedia.org/wiki/File:De_Beirtjesbrug_in_Waarschoot_in_2016.jpg), [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). [All sources and image credits](SOURCES.md).
