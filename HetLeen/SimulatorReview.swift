#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import SwiftData
import CoreLocation
import QuartzCore

/// Runs real views and the normal location pipeline against an isolated, in-memory ride.
@MainActor enum SimulatorReview {
    static var sections: String {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of:"-ReviewSections"), i+1 < args.count else { return "" }
        return args[i+1]
    }
    static var reviewsMap: Bool { ["cartography","atlasTour","recapFilm"].contains(sections) }
    static let directory = URL.documentsDirectory
    static func mark(_ name:String) {
        try? String(Date().timeIntervalSince1970).write(to:directory.appendingPathComponent("clip-"+name),atomically:true,encoding:.utf8)
    }
    static func sleep(_ seconds:Double) async { try? await Task.sleep(for:.seconds(seconds)) }
    static func post(_ name:String, _ value:Int? = nil) {
        NotificationCenter.default.post(name:Notification.Name(name),object:value)
    }

    // Only sample the requested map state. An old frame can arrive between
    // asking SwiftUI to switch and Atlas applying the new configuration.
    private struct Leg: Encodable {
        let walking: Bool
        var framesMS = [Double]()
        var styleLoadsMS = [Double]()
    }
    private static var current: Leg?
    private static var startTime = 0.0
    static func mapFrame(walking:Bool) {
        guard current?.walking == walking else { return }
        current?.framesMS.append((CACurrentMediaTime() - startTime) * 1000)
    }
    static func styleLoaded() {
        guard current != nil else { return }
        current?.styleLoadsMS.append((CACurrentMediaTime() - startTime) * 1000)
    }
    private struct Stats: Encodable {
        let count: Int
        let median, p95, worst: Double?
        init(_ times:[Double]) {
            let sorted = times.sorted()
            count = sorted.count
            median = sorted.isEmpty ? nil : (sorted[(count - 1)/2] + sorted[count/2]) / 2
            p95 = sorted.isEmpty ? nil : sorted[Int(ceil(0.95 * Double(count))) - 1]
            worst = sorted.last
        }
    }
    private struct MotionReport: Encodable {
        let legs: [Leg]
        let firstFrameMS, frameGapsMS: Stats
        let styleLoads: Int
    }
    private static func measureSwitches(_ ride: Ride) async {
        ride.showRoute()
        await sleep(1.3)
        var legs = [Leg]()
        defer { current = nil }
        for _ in 0..<4 {
            for walking in [true,false] {
                guard !Task.isCancelled else { return }
                current = Leg(walking:walking)
                startTime = CACurrentMediaTime()
                if walking { ride.walk() } else { ride.returnToRide() }
                await sleep(1.3)
                if let current { legs.append(current) }
                current = nil
            }
        }
        guard !Task.isCancelled else { return }
        // MapLibre can stop redrawing a stationary scene. Never count time
        // between two legs as a frame gap or infer display FPS from callbacks.
        let gaps = legs.flatMap { leg in
            zip(leg.framesMS,leg.framesMS.dropFirst()).map { before,after in after - before }
        }
        let report = MotionReport(legs:legs,firstFrameMS:Stats(legs.compactMap { $0.framesMS.first }),
                                  frameGapsMS:Stats(gaps),styleLoads:legs.reduce(0) { $0 + $1.styleLoadsMS.count })
        do {
            let data = try JSONEncoder().encode(report)
            try data.write(to:directory.appendingPathComponent("motion.json"),options:.atomic)
            if legs.contains(where:{ $0.framesMS.isEmpty }) { mark("missing-frames") }
        } catch { mark("failed-motion") }
    }

    static func run(_ ride:Ride,_ context:ModelContext) async {
        guard !sections.isEmpty else { return }
        if ["walkAhead","walkArrival","nearFinish"].contains(sections) {
            ride.showRoute()
            ride.start()
            let remaining = sections == "walkAhead" ? 199.9 : 7.0
            let distance = sections == "nearFinish" ? ride.track.length - 508 : ride.track.stops[12].meters - remaining
            ride.workout.progress = distance
            ride.workout.distance = distance
            ride.workout.moving = distance/5
            ride.workout.started = Date().addingTimeInterval(-ride.workout.moving)
            ride.receive(CLLocation(coordinate:ride.track.at(distance).cl,altitude:4,horizontalAccuracy:3,
                                    verticalAccuracy:3,course:ride.track.bearing(distance),
                                    speed:remaining < 35 ? 0 : 5,timestamp:Date()))
            return
        }
        if sections == "milestones" {
            // Each threshold is crossed by two real location callbacks. Only
            // the distance between test sections is advanced artificially.
            ride.showRoute()
            ride.start()
            for target in [5000.0,10000.0] {
                // The cut between sections isn't a real GPS jump.
                ride.lastFix = nil
                ride.workout.gap()
                ride.workout.distance = target - 6
                ride.workout.progress = target - 6
                ride.workout.moving = (target-6)/5
                ride.workout.started = Date().addingTimeInterval(-ride.workout.moving)
                for metres in [target-6,target+4] {
                    let point = ride.track.at(metres)
                    ride.receive(CLLocation(coordinate:point.cl,altitude:4,horizontalAccuracy:3,
                                          verticalAccuracy:3,course:ride.track.bearing(metres),
                                          speed:5,timestamp:Date()))
                    await sleep(metres < target ? 2.3 : 4.0)
                    if Task.isCancelled { return }
                }
            }
            return
        }
        if sections == "recapFilm" || sections == "recapTest" {
            await recap(ride,context)
            return
        }
        if sections == "arrivals" {
            do { try await reviewArrivals(ride,context) } catch { mark("failed") }
            return
        }
        if reviewsMap {
            await sleep(2)
            guard let view = Atlas.reviewMap else { mark("missing-map"); return }
            let city = Geo(51.0300,4.4862)
            func hold(_ scene: String, _ seconds: Double) async {
                await sleep(seconds)
                try? view.reviewPosition.write(to:directory.appendingPathComponent("position-"+scene),atomically:true,encoding:.utf8)
                mark(scene)
                for _ in 0..<600 {
                    if Task.isCancelled || FileManager.default.fileExists(atPath:directory.appendingPathComponent("next-"+scene).path) { return }
                    await sleep(0.08)
                }
            }
            if sections == "atlasTour" {
                func shot(_ scene:String, _ point:Geo, _ zoom:Double, _ pitch:Double = 0, ease:Bool = true) async {
                    view.reviewCamera(at:point,zoom:zoom,pitch:pitch,animated:ease)
                    await hold(scene,ease ? 2.3 : 1.6)
                }
                let highway = Geo(51.0301,4.4907)
                await shot("wide",city,12,ease:false)
                await shot("city",city,13.5)
                await shot("close",highway,15)
                await shot("detail",highway,16)
                await shot("tilt",highway,16,54)
                await shot("look",highway,14,54)
                await shot("zemst",Geo(50.99043,4.47190),14.5,ease:false)
                await shot("rural",Geo(51.074966,4.423282),14.5,ease:false)
                ride.showRoute()
                await sleep(1.6)
                await shot("ride",Track.loop.at(700),14,ease:false)
                ride.walk()
                await hold("walk",2)
                mark("done")
                return
            }
            view.reviewCamera(at:city,zoom:13.35,pitch:0)
            await hold("mechelen",1.8)
            view.reviewCamera(at:city,zoom:14.15,pitch:52,heading:0,animated:true)
            await hold("tilt",2.1)
            view.reviewCamera(at:Geo(51.1766,3.5765),zoom:13.75,pitch:0)
            await hold("eeklo",1.6)
            ride.showRoute()
            await sleep(1.3)
            view.reviewCamera(at:Track.loop.at(700),zoom:14.0,pitch:0)
            await hold("route",1.3)
            ride.panel = .maps
            await hold("picker",1.1)
            ride.panel = nil
            mark("done")
            return
        }
        let defaults = UserDefaults.standard
        let keys = ["theme","camera","pitch","surfaces","locked","liveActivity","plan","rideSaver","voiceTurns","hapticTurns","discover",
                    "suggestRide","trails","highways","networks","amenities"]
        let original = keys.map { defaults.object(forKey:$0) }
        defer { for (k,v) in zip(keys,original) { defaults.set(v,forKey:k) } }
        if sections == "map" || sections == "motion" {
            defaults.set(MapTheme.explore.rawValue,forKey:"theme")
            for key in ["suggestRide","highways","networks","amenities"] { defaults.set(true,forKey:key) }
            for key in ["trails","surfaces"] { defaults.set(false,forKey:key) }
        }
        defaults.set("perspective",forKey:"camera")
        defaults.set(false,forKey:"liveActivity")
        defaults.set(false,forKey:"locked")
        ride.navigator.voice = false
        ride.navigator.discover = true
        ride.navigator.saver = false
        ride.plan = Plan()
        let loop = Track.loop
        var time = Date()
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(identifier:"Europe/Brussels")!
        let guideDate = calendar.startOfDay(for:Date().addingTimeInterval(86400)).addingTimeInterval(TimeInterval(ride.plan.departure*60))
        func fix(_ p:Geo,_ heading:Double,_ speed:Double,_ interval:Double) {
            time.addTimeInterval(interval)
            ride.receive(CLLocation(coordinate:p.cl,altitude:10,horizontalAccuracy:3,verticalAccuracy:3,course:heading,speed:speed,timestamp:time))
            ride.now = time
        }
        func start(at m:Double, walked:Bool = false) {
            ride.start()
            time = guideDate.addingTimeInterval(m*0.3 + (m > 10000 ? 600 : 0))
            let p = loop.at(m)
            fix(p,loop.bearing(m),4,1)
            if !walked { return }
            ride.workout.distance = m
            ride.workout.moving = m / 4
        }
        func rideOn(_ from:Double, _ to:Double, frames:Int = 16, seconds:Double = 2) async {
            for i in 1...frames {
                let m = from+(to-from)*Double(i)/Double(frames)
                fix(loop.at(m),loop.bearing(m),4,abs(to-from)/Double(frames)/4)
                await sleep(seconds/Double(frames))
            }
        }
        await sleep(3)
        if sections == "motion" {
            await measureSwitches(ride)
            if !Task.isCancelled { mark("done") }
            return
        }
        mark("ready")
        while !FileManager.default.fileExists(atPath:directory.appendingPathComponent("clip-go").path) {
            if Task.isCancelled { return }
            await sleep(0.10)
        }

        if sections == "quiet" {
            let m = loop.stops[7].meters
            start(at:m-310,walked:true)
            await sleep(1.6)
            await rideOn(m-310,m-250,frames:12,seconds:2.6)
            fix(loop.at(m-250),0,0,1)
            fix(loop.at(m-250),0,0,10)
            await sleep(2.3)
            ride.skipDiscovery(7)
            await sleep(1.8)
            ride.undoLastAction()
            await sleep(2.0)
            await rideOn(m-250,m-218,frames:10,seconds:1.8)
        }
        if (sections == "nearby" || sections == "return"), let trail = ParkData.walk {
            let m = loop.stops[12].meters
            start(at:m,walked:true)
            await sleep(1.4)
            ride.parkAndExplore()
            await sleep(1.1)
            for i in 1...20 {
                let d = Double(i)*12
                fix(trail.at(d),trail.bearing(d),1.4,9)
                await sleep(0.11)
            }
            if sections == "nearby" {
                await sleep(1)
                ride.panel = .nearby
                let result = await Task.detached { WalkNearby.search(from:trail.at(240),bike:loop.at(m)) }.value
                await sleep(3.6)
                if let place = result.places.first(where:{$0.title == ParkLandmark.pond.name}) ?? result.places.first {
                    ride.showOnMap(place.point,walk:true)
                    ride.nearbyDestination = place
                }
                await sleep(3.4)
                ride.overview()
                await sleep(1.4)
            } else {
                ride.retrace()
                await sleep(1.3)
                for i in (1...19).reversed() {
                    fix(trail.at(Double(i)*12),180,1.4,9)
                    await sleep(0.10)
                }
                time.addTimeInterval(12)
                ride.receive(CLLocation(coordinate:loop.at(m).cl,altitude:10,horizontalAccuracy:26,
                                        verticalAccuracy:4,course:0,speed:0,timestamp:time))
                ride.now = time
                await sleep(2.3)
                fix(loop.at(m),0,0,6)
                await sleep(1.9)
                ride.resumeCycling()
                await sleep(2.2)
                ride.undoLastAction()
                await sleep(2.0)
            }
        }
        if sections == "export", let trail = ParkData.walk {
            let split = loop.stops[12].meters
            var day = Workout()
            day.started = guideDate
            day.distance = loop.length
            day.moving = loop.length / 4
            day.gain = 27
            var foot = WalkLog()
            foot.begin(at:nil,time:nil)
            for m in stride(from:0.0,through:trail.length,by:8) {
                _ = foot.record(trail.at(m),at:guideDate.addingTimeInterval(split/4 + 30 + m/1.3),
                                accuracy:3,speed:1.3)
            }
            foot.end()
            day.walks = foot
            for i in loop.points.indices {
                let m = loop.chain[i]
                day.samples.append(Sample(point:loop.points[i],time:guideDate.addingTimeInterval(m/4 + (m > split ? 1800 : 0)),
                                          elevation:nil,newSegment:i == 0 || (m > split && loop.chain[i-1] <= split)))
            }
            context.insert(SavedRide(day,end:guideDate.addingTimeInterval(day.moving+1800),title:"Het Leen"))
            try? context.save()
            ride.tab = 3
            await sleep(2.4)
            post("rideExportDemo")
            await sleep(3.6)
            post("rideExportClose")
            await sleep(1.3)
            post("rideExportDemo",1)
            await sleep(3.2)
            post("rideExportClose")
            await sleep(0.9)
        }
        if sections == "map" {
            await sleep(2)
            ride.showRoute()
            await sleep(2)
            ride.walk()
            await sleep(2)
            ride.returnToRide()
            await sleep(2)
            ride.browseMap()
            await sleep(2)
            withAnimation(.snappy) { defaults.set(false,forKey:"suggestRide") }
            await sleep(2)
        }
        if sections.contains("1") {
            ride.tab = 4
            await sleep(1)
            mark("01-Route-builder")
            await sleep(1.4)
            post("builderDemo")
            await sleep(16)
            mark("01-end")
        }
        if sections.contains("2") {
            ride.tab = 1
            await sleep(0.8)
            mark("02-Ride-together")
            await sleep(1.6)
            ride.panel = .meetup
            await sleep(2.1)
            post("reviewMeeting",7)
            await sleep(2.4)
            post("reviewMeeting")
            await sleep(3.1)
            ride.panel = nil
            await sleep(1.6)
            mark("02-end")
            ride.strategy.clear()
            ride.tab = 0
        }
        if sections.contains("3") {
            let m = loop.stops[2].meters
            start(at:m-117, walked:true)
            await sleep(1.8)
            mark("03-Navigation")
            await rideOn(m-117,m-32,frames:12,seconds:3.4)
            // Continue on Magermansdreef beyond the signed turn.
            let p = Geo(51.18249,3.600973)
            let q = Geo(51.18288,3.601905)
            for i in 1...10 {
                let pos = loop.at(m-32).interpolate(p,Double(i)/10)
                fix(pos,56,4.1,2.5)
                await sleep(0.18)
            }
            for i in 1...6 {
                fix(p.interpolate(q,Double(i)/6),56,4.1,3.5)
                await sleep(0.2)
            }
            await sleep(1.2)
            if let back = ride.navigator.rejoin { ride.frame(back.at(back.length/2)) }
            else { mark("no-rejoin") }
            await sleep(3.4)
            ride.follow = true; ride.resetMap = UUID()
            fix(loop.at(m+90),loop.bearing(m+90),4.2,52)
            await rideOn(m+90,m+126,frames:6,seconds:2.1)
            mark("03-end")
            ride.finish(context:context,save:false)
        }
        if sections.contains("9") {
            do {
                let example = try await Task.detached {
                    let graph = try BuilderGraph.load("Eeklo")
                    let begin = try graph.snap(Geo(51.1880772,3.5781889),mode:.bike)
                    let end = try graph.snap(Geo(51.1878432,3.5758936),mode:.bike)
                    let path = try graph.route(from:begin,to:end,mode:.bike,preference:.direct)
                    return try Trip(title:"Zonnebloemstraat",track:Track(points:path))
                }.value
                ride.selectTrip(example)
                ride.start()
                time = guideDate
                let route = example.track
                fix(route.at(26),route.bearing(26),4,6)
                await sleep(2.2)
                if ride.navigator.surfaceNote == nil { mark("missing-surface") }
                mark("09-Surface")
                for m in stride(from:32.0,through:98,by:5) {
                    fix(route.at(m),route.bearing(m),4,1.25)
                    await sleep(0.30)
                }
                await sleep(0.65)
                mark("09-end")
                ride.finish(context:context,save:false)
                ride.selectTrip(nil)
            } catch { mark("failed-surface") }
        }
        if sections.contains("4") {
            let m = loop.stops[7].meters
            start(at:m-445,walked:true)
            await sleep(1.4)
            mark("04-Discover")
            await rideOn(m-445,m-348,frames:14,seconds:3.7)
            await sleep(1.2)
            ride.panel = .checkpoint(7)
            await sleep(4.1)
            ride.panel = nil
            await sleep(1.1)
            withAnimation(.snappy) { _ = ride.navigator.dismissed.insert(7) }
            await sleep(1.3)
            mark("04-end")
            ride.finish(context:context,save:false)
        }
        if sections.contains("5"), let trail = ParkData.walk {
            let m = loop.stops[12].meters
            start(at:m-49,walked:true)
            await sleep(1.5)
            mark("05-Park-and-explore")
            await rideOn(m-49,m,frames:7,seconds:1.7)
            await sleep(0.75)
            ride.parkAndExplore()
            await sleep(2.1)
            for i in 1...25 {
                let d = Double(i)*12
                fix(trail.at(d),trail.bearing(d),1.5,8)
                await sleep(0.15)
            }
            await sleep(0.65)
            ride.retrace()
            await sleep(1.8)
            for i in (0...24).reversed() {
                let d = Double(i)*12
                fix(trail.at(d),(trail.bearing(d)+180).truncatingRemainder(dividingBy:360),1.5,8)
                await sleep(0.16)
            }
            await sleep(1.8)
            if !ride.nearBike { mark("far") }
            ride.resumeCycling()
            await rideOn(m,m+58,frames:8,seconds:2.4)
            mark("05-end")
            ride.finish(context:context,save:false)
        }
        if sections.contains("6") {
            ride.tab = 1
            await sleep(0.9)
            mark("06-Day-plan")
            await sleep(1.5)
            ride.panel = .plan
            await sleep(1.8)
            for _ in 0..<5 { ride.plan.walk += 5; await sleep(0.32) }
            await sleep(1.1)
            ride.panel = nil
            await sleep(3.5)
            withAnimation(.snappy) { ride.strategy.adjust(ride) }
            await sleep(3)
            mark("06-end")
            ride.plan = Plan()
            ride.strategy.clear()
            ride.tab = 0
        }
        if sections.contains("7") {
            start(at:6040,walked:true)
            await sleep(1.6)
            mark("07-Battery")
            await rideOn(6040,6080,frames:7,seconds:1.7)
            ride.panel = .guidanceOptions
            await sleep(1.6)
            withAnimation { ride.navigator.voice = true }
            await sleep(1.45)
            withAnimation { ride.navigator.saver = true }
            await sleep(3)
            ride.panel = nil
            await sleep(0.75)
            await rideOn(6080,6150,frames:12,seconds:3.3)
            mark("07-end")
            ride.navigator.saver = false
            ride.navigator.voice = false
            ride.finish(context:context,save:false)
        }
        if sections.contains("8") {
            ride.tab = 3
            await sleep(0.75)
            mark("08-Memories")
            post("memoryDemo")
            await sleep(12.2)
            mark("08-end")
        }
        mark("done")
    }

    // Exercise the real save and recap path with a repeatable in-memory day.
    private static func recap(_ ride:Ride,_ context:ModelContext) async {
        let loop = Track.loop
        let film = sections == "recapFilm"
        ride.showRoute()
        func hold(_ key:String, after delay:Double) async {
            await sleep(delay)
            mark(key)
            for _ in 0..<600 {
                if Task.isCancelled || FileManager.default.fileExists(atPath:directory.appendingPathComponent("next-"+key).path) { return }
                await sleep(0.08)
            }
        }
        if film {
            await sleep(2)
            guard let map = Atlas.reviewMap else { mark("missing-map"); return }
            for (name,m,z,p) in [("route",790.0,13.7,0.0),("close",790,15.6,0),("perspective",790,16,53),
                                 ("canal",19000,15.4,0),("finishRoad",23200,16,0)] {
                map.reviewCamera(at:loop.at(m),zoom:z,pitch:p,animated:name == "close" || name == "perspective")
                await hold(name,after:2)
            }
        }
        ride.start()
        let start = Calendar.current.startOfDay(for:Date()).addingTimeInterval(11*3600+20*60)
        let walkingPoint = loop.stops[12]
        var day = Workout()
        day.started = start
        day.breakLog = BreakLog()
        let pause = [3:480,7:360,9:300]
        var offset = 0.0
        for i in loop.points.indices {
            let point = loop.points[i]
            let m = loop.chain[i]
            let date = start.addingTimeInterval(m/4.2+offset)
            day.samples.append(Sample(point:point,time:date,elevation:nil,newSegment:i == 0))
            guard let stop = loop.stops.first(where:{ $0.meters <= m && day.arrived[$0.id] == nil }) else { continue }
            day.arrived[stop.id] = date
            if let delay = pause[stop.id] {
                for n in stride(from:0,through:delay,by:10) {
                    day.breakLog?.observe(stop.point,at:date.addingTimeInterval(Double(n)),accuracy:4,speed:0)
                }
                day.breakLog?.end()
                offset += Double(delay)
            } else if stop.id == walkingPoint.id, let walk = ParkData.walk {
                var log = WalkLog()
                log.begin(at:nil,time:nil)
                for distance in stride(from:0.0,through:walk.length,by:6) {
                    _ = log.record(walk.at(distance),at:date.addingTimeInterval(70+distance/1.12),accuracy:4,speed:1.12)
                }
                log.end()
                day.walks = log
                offset += walk.length/1.12+150
            } else { continue }
            day.samples.append(Sample(point:point,time:start.addingTimeInterval(m/4.2+offset),elevation:nil,newSegment:true))
        }
        day.distance = loop.length
        day.progress = loop.length
        day.moving = loop.length/4.2
        day.gain = 36
        ride.workout = day
        ride.now = start.addingTimeInterval(day.moving+offset)
        ride.position = loop.points.last
        ride.accuracy = 4
        ride.lastFix = max(Date().addingTimeInterval(60),ride.now)
        ride.visited = Set(day.arrived.keys)
        ride.overview()
        guard film else { return }
        await hold("arrived",after:1.5)
        ride.finish(context:context,save:true)
        guard let saved = ride.finishedRide, let summary = saved.rideSummary else { mark("no-save"); return }
        var album = [(Int,Data)]()
        for entry in summary.moments {
            let photoKeys = entry.kind == .walk ? ["park","tower","pond"] :
                entry.kind == .stop ? [[ "forest" ],[ "bridge","lieve" ],[ "canal" ]][min(entry.id,2)] : []
            for key in photoKeys {
                if let data = try? Data(contentsOf:resource(key+".jpg")) { album.append((entry.id,data)) }
            }
        }
        RecapJournal.seed(saved,photos:album)
        try? context.save()
        await hold("play",after:2.5)
        await hold("routeDone",after:7.2)
        post("recapDemoJournal")
        await hold("journal",after:1)
        post("recapDemoOpen",1)
        await hold("photo",after:1.1)
        post("recapDemoClose")
        await sleep(0.85)
        post("recapDemoReturn")
        await hold("return",after:0.95)
        mark("done")
    }

    // A saved trip, a different actual start, and two stretches of simulated GPS.
    private static func reviewArrivals(_ ride:Ride,_ context:ModelContext) async throws {
        let loop = Track.loop
        let stops = [0,3,7,9,12,14].map { i in
            let p = loop.stops[i]
            return TripStop(title:p.title, note:p.notes, meters:p.meters,minutes:Plan().stop(i),
                            walk:i == 12 ? ParkData.walk : nil)
        }
        let trip = try Trip(title:"Het Leen",track:loop,stops:stops,departure:540,pace:15)
        ride.selectTrip(trip)
        let cal = Calendar.current
        let start = cal.startOfDay(for:Date().addingTimeInterval(86400)).addingTimeInterval(11*3600+20*60)
        var time = start, distance = 0.0
        func sample(_ rate:Double) {
            let geo = loop.at(distance)
            ride.receive(CLLocation(coordinate:geo.cl,altitude:5,horizontalAccuracy:3,verticalAccuracy:2,
                                    course:loop.bearing(distance),speed:rate,timestamp:time))
            ride.now = time
        }
        func rideSection(_ rate:Double) async {
            for _ in 0..<18 {
                distance += 10 * rate
                time.addTimeInterval(10)
                sample(rate)
                await sleep(0.1)
            }
        }
        func hold(_ scene:String) async {
            await sleep(1.2)
            let schedule = ride.schedule
            let values = ride.track.stops.map { schedule.time($0) }.joined(separator:" ")
            try? (schedule.paceLabel+" "+values).write(to:directory.appendingPathComponent("eta-"+scene),atomically:true,encoding:.utf8)
            mark(scene)
            for _ in 0..<600 {
                if Task.isCancelled || FileManager.default.fileExists(atPath:directory.appendingPathComponent("next-"+scene).path) { return }
                await sleep(0.08)
            }
        }
        ride.tab = 1
        await hold("relative")
        ride.previewClockID = trip.id
        await hold("clock")
        ride.tab = 0
        await hold("before")
        ride.start()
        ride.workout.started = start
        sample(0)
        await hold("started")
        ride.showTabs = true
        ride.tab = 1
        await hold("actual")
        await rideSection(5)
        await hold("fast")
        await rideSection(2.5)
        await hold("slow")
        ride.tab = 0
        ride.showTabs = false
        ride.overview()
        await hold("map")
        ride.panel = .tripStop(1)
        await hold("stop")
        ride.panel = nil
        await sleep(0.65)
        ride.panel = .detail
        await hold("stats")
        ride.panel = nil
        await sleep(0.65)
        ride.finish(context:context,save:false)
        ride.selectTrip(nil)
        ride.start()
        var local = cal
        local.timeZone = TimeZone(identifier:"Europe/Brussels")!
        time = local.date(bySettingHour:11,minute:20,second:0,of:start) ?? start
        ride.workout.started = time
        distance = 0
        sample(0)
        await sleep(0.8)
        ride.overview()
        await hold("guideMap")
        ride.showTabs = true
        ride.tab = 1
        await hold("guide")
        ride.panel = .checkpoint(12)
        await hold("park")
        ride.panel = nil
        await sleep(0.65)
        ride.finish(context:context,save:false)
        mark("done")
    }
}
#endif
