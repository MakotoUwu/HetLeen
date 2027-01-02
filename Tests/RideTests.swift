import XCTest
import SwiftData
import CoreLocation
@testable import HetLeen

final class RideTests: XCTestCase {
    func testOfficialLoop() throws {
        let t = Track.loop
        XCTAssertEqual(t.points.count,112)
        XCTAssertEqual(t.stops.map(\.number),[98,62,88,5,11,60,24,13,9,59,56,54,57,58,98])
        XCTAssertEqual(t.points.first,Geo(51.176452,3.581555))
        XCTAssertEqual(t.points.first,t.points.last)
        XCTAssertEqual(t.length,23400,accuracy:60)
        XCTAssertEqual(t.stops[12].meters,21675,accuracy:35)
        XCTAssertEqual(t.stops.last!.meters,t.length)
    }
    func testParser() throws {
        let s = "<gpx><rte><rtept lat='51' lon='3'/><rtept lat='51.001' lon='3'/></rte></gpx>"
        XCTAssertEqual(try GPX.read(Data(s.utf8)).length,111.195,accuracy:0.01)
        XCTAssertThrowsError(try GPX.read(Data("<gpx/>".utf8)))
        XCTAssertThrowsError(try GPX.read(Data(s.replacingOccurrences(of:"51.001",with:"NaN").utf8)))
        XCTAssertThrowsError(try GPX.read(Data("<gpx><trkseg><trkpt lat='51' lon='3'/></trkseg><trkseg><trkpt lat='52' lon='3'/></trkseg></gpx>".utf8)))
    }
    func testProgressAndProximity() {
        let t = Track.loop
        for m in stride(from:0.0,to:t.length,by:21.0) {
            let p = t.at(m)
            XCTAssertEqual(t.match(p,near:max(0,m-8)).meters,m,accuracy:0.1)
        }
        for s in t.stops {
            XCTAssertEqual(t.nearby(s.point,progress:s.meters)?.id,s.id)
        }
        XCTAssertNil(t.nearby(t.points[0],progress:850))
        XCTAssertGreaterThan(t.match(ParkData.rental).offset,65)
    }
    func testETAsAccountForBreaksAndPace() {
        var p = Plan()
        let s = Track.loop.stops
        XCTAssertEqual(p.planned(s[0]),675)
        XCTAssertEqual(p.planned(s[12]),808)
        XCTAssertEqual(p.finish,932)
        XCTAssertEqual(p.estimate(s[14],now:675,meters:0,speed:12),932)
        let rest = p.estimate(s[14],now:808,meters:s[12].meters,speed:12)
        XCTAssertEqual(p.estimate(s[14],now:838,meters:s[12].meters,speed:12,spent:1800),rest)
        p.walk -= 15
        XCTAssertEqual(p.finish,917)
        p.pace = 15
        XCTAssertLessThan(p.finish,917)
    }
    func testNoDriftOrGaps() {
        var w = Workout()
        let start = Date()
        func fix(_ m:Double,_ seconds:Double,_ speed:Double,accuracy:Double = 5) {
            w.record(Track.loop.at(m),at:start.addingTimeInterval(seconds),accuracy:accuracy,speed:speed,elevation:nil)
        }
        fix(0,0,0)
        fix(3,1,0)
        fix(12,2,0)
        fix(10,3,4,accuracy:80)
        fix(300,4,3)
        XCTAssertEqual(w.distance,0)
        fix(20,5,4)
        XCTAssertEqual(w.distance,20,accuracy:0.1)
        w.gap()
        fix(300,6,3)
        XCTAssertEqual(w.distance,20,accuracy:0.1)
        fix(311,65,3)
        XCTAssertEqual(w.distance,20,accuracy:0.1)
    }
    func testResourcesAndWalkingLoop() throws {
        let w = try XCTUnwrap(ParkData.walk)
        XCTAssertEqual(w.length,1700,accuracy:20)
        XCTAssertEqual(w.points[0],w.points.last)
        XCTAssertLessThan(w.points[0].meters(to:Track.loop.stops[12].point),3)
        XCTAssertGreaterThan(Landscape.countryside.groups["cycle"]!.count,100)
        XCTAssertGreaterThanOrEqual(Picture.all.count,7)
        for p in Picture.all { XCTAssertNotNil(UIImage(contentsOfFile:resource(p.id+".jpg").path)) }
        for address in [Web.paths, Web.parkMap] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertEqual(url.scheme, "https")
            XCTAssertEqual(url.host, "dms.oost-vlaanderen.be")
            XCTAssertEqual(url.pathExtension, "pdf")
        }
    }
    func testCameraInverse() {
        let c = Camera(center:.zero,scale:0.72,angle:1.12,tilt:0.92,anchor:CGPoint(x:190,y:350),size:CGSize(width:390,height:550))
        let p = CGPoint(x:45,y:12)
        let r = c.invert(c.project(p))
        XCTAssertEqual(p.x,r.x,accuracy:0.01)
        XCTAssertEqual(p.y,r.y,accuracy:0.01)
    }
    func testArrowsStayOnTheSameGroundThroughTurnsAndZoom() throws {
        let route = Track.loop
        let park = route.stops[12].meters
        // This chevron is visible before and after passing junction 57.
        let fixed = 22000.0
        for offset in stride(from: -130.0, through: 160, by: 5) {
            let position = park + offset
            let heading = route.at(position - 66).course(to: route.at(position + 66))
            var camera = Camera(center: route.at(position).local, scale: 0.668,
                                angle: heading * .pi / 180, tilt: 53 * .pi / 180,
                                anchor: CGPoint(x: 200, y: 462), size: CGSize(width: 402, height: 670))
            for zoom in [0.35, 0.668, 0.81, 1.0] {
                camera.scale = zoom
                let arrows = camera.routeArrows(on: route, excluding: [])
                let arrow = try XCTUnwrap(arrows.first { $0.meters == fixed })
                let expected = route.at(fixed).local
                let actual = camera.invert(arrow.center)
                XCTAssertEqual(actual.x, expected.x, accuracy: 0.01)
                XCTAssertEqual(actual.y, expected.y, accuracy: 0.01)
                let forward = camera.project(route.at(fixed + 1).local) - arrow.center
                XCTAssertGreaterThan(forward.x * arrow.direction.x + forward.y * arrow.direction.y, 0)
            }
        }
    }
    func testRouteArrowVerticesAndPinExclusions() throws {
        let p = Geo(0, 0), q = Geo(125 / 111195, 0)
        let route = try Track(points: [p, q, q, Geo(330 / 111195, 0)])
        let camera = Camera(center: p.local, scale: 0.668, angle: 0, tilt: 0,
                            anchor: CGPoint(x: 180, y: 320), size: CGSize(width: 360, height: 480))
        let arrows = camera.routeArrows(on: route, excluding: [])
        XCTAssertEqual(arrows.map(\.meters), [125, 250])
        let point = camera.project(q.local)
        let pin = CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24)
        XCTAssertEqual(camera.routeArrows(on: route, excluding: [pin]).map(\.meters), [250])
    }
    @MainActor func testRideStorageAndExport() throws {
        let store = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        var w = Workout()
        for i in 0..<6 {
            w.record(Track.loop.at(Double(i*6)),at:w.started.addingTimeInterval(Double(i)*2),accuracy:4,speed:3,elevation:Double(i))
        }
        store.mainContext.insert(SavedRide(w,end:Date()))
        try store.mainContext.save()
        let trip = try XCTUnwrap(store.mainContext.fetch(FetchDescriptor<SavedRide>()).first)
        XCTAssertEqual(try GPX.read(trip.recording).length,30,accuracy:0.1)
        XCTAssertEqual(trip.gain,4)
    }
}

extension RideTests {
    @MainActor func testMapLaunchAndRouteInspectionStayIdle() {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let ride = Ride(testFile:file)
        XCTAssertTrue(ride.browsing)
        ride.frame(ParkData.rental)
        XCTAssertTrue(ride.browsing)
        ride.showRoute()
        XCTAssertFalse(ride.browsing)
        XCTAssertFalse(ride.active || ride.follow || ride.isLocating)
        ride.browseMap()
        XCTAssertTrue(ride.browsing)
        let stop = Track.loop.stops[3].point
        ride.showOnMap(stop)
        XCTAssertFalse(ride.browsing)
        XCTAssertEqual(ride.focusPoint,stop)
        ride.browseMap()
        ride.walk()
        XCTAssertTrue(ride.walkMap && !ride.browsing)
        ride.returnToRide()
        XCTAssertFalse(ride.browsing)
        XCTAssertFalse(ride.active)
        XCTAssertFalse(FileManager.default.fileExists(atPath:file.path))
    }

    @MainActor func testMapDoesNotReplacePreviewOrRecoveredRide() {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let preview = Ride(testFile:file)
        preview.preview()
        preview.browseMap()
        XCTAssertTrue(preview.previewing && preview.follow && !preview.browsing)

        let live = Ride(testFile:file)
        live.start()
        live.browseMap()
        XCTAssertTrue(live.mode == .live && live.follow && !live.browsing)
        live.pause()
        let recovered = Ride(testFile:file)
        XCTAssertTrue(recovered.paused && !recovered.browsing)
        recovered.browseMap()
        XCTAssertTrue(recovered.paused && !recovered.browsing)
    }

    @MainActor func testBrowsingLocationRespectsAllOfflineMaps() throws {
        let packs = MapPack.all()
        let manager = CLLocationManager()
        for name in ["Gent","Mechelen","Eeklo","Unavailable"] {
            let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            let center = packs.first { $0.name == name }?.center ?? Geo(48,2)
            let fix = CLLocation(coordinate:center.cl,altitude:0,horizontalAccuracy:4,verticalAccuracy:5,timestamp:Date())
            ride.locationManager(manager,didUpdateLocations:[fix])
            XCTAssertTrue(ride.browsing)
            XCTAssertTrue(ride.workout.samples.isEmpty)
            if name == "Unavailable" {
                XCTAssertNil(ride.focusPoint)
                XCTAssertNotNil(ride.message)
            } else {
                XCTAssertEqual(ride.focusPoint,center)
                XCTAssertNil(ride.message)
            }
        }
    }

    @MainActor func testLunchInspectionKeepsCyclingUntilExplicitWalk() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let live = Ride(testFile:file)
        live.start()
        let park = Track.loop.stops[12].point
        let lunch = try XCTUnwrap(ParkData.pois.first(where: { $0.kind == .lunch }))
        let now = Date()
        func fix(_ point: Geo, _ seconds: TimeInterval) {
            live.receive(CLLocation(coordinate:point.cl,altitude:4,horizontalAccuracy:3,verticalAccuracy:4,
                                    course:180,speed:1.5,timestamp:now.addingTimeInterval(seconds)))
        }
        fix(park,0)
        live.showOnMap(lunch.point,walk:true)
        XCTAssertEqual(live.mode, .live)
        XCTAssertFalse(live.walkMap)
        XCTAssertEqual(live.focusPoint, lunch.point)
        XCTAssertNil(live.bike)
        live.walk()
        live.showOnMap(lunch.point,walk:true)
        XCTAssertTrue(live.walkMap && live.mode == .walking)
        XCTAssertEqual(live.focusPoint,lunch.point)
        XCTAssertEqual(live.bike,park)
        let distance = live.ridden
        fix(lunch.point,100)
        live.showOnMap(park)
        XCTAssertTrue(live.walkMap && live.mode == .walking)
        fix(park,200)
        XCTAssertEqual(live.ridden,distance)
        live.returnToRide()
        XCTAssertTrue(live.mode == .live && live.follow && !live.walkMap)
        live.pause()
    }
    @MainActor func testPreviewWaitsForResumeAfterWalk() {
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        ride.preview()
        ride.advance(4)
        let position = ride.progress
        ride.showOnMap(ParkData.pois[3].point,walk:true)
        XCTAssertTrue(ride.paused && ride.walkMap)
        ride.advance(30)
        ride.returnToRide()
        ride.advance(2)
        XCTAssertTrue(ride.paused && !ride.walkMap && ride.follow)
        XCTAssertEqual(ride.progress,position)
        ride.resume()
        ride.advance(1)
        XCTAssertGreaterThan(ride.progress,position)
    }
    @MainActor func testSimulatedRideWalkResumeAndRestore() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        var live = Ride(testFile:file)
        let loop = Track.loop
        live.start()
        var date = Date()
        func send(_ p:Geo,_ speed:Double = 4) {
            date = date.addingTimeInterval(2)
            live.receive(CLLocation(coordinate:p.cl,altitude:5,horizontalAccuracy:4,verticalAccuracy:3,
                                    course:90,speed:speed,timestamp:date))
        }
        let access = ParkData.approach
        for meters in stride(from:0.0,through:access.length,by:8.0) { send(access.at(meters)) }
        send(access.points.last!)
        XCTAssertFalse(live.offRoute)
        XCTAssertLessThan(live.progress,35)
        let approachDistance = live.ridden
        XCTAssertEqual(approachDistance,access.length,accuracy:8)
        let park = loop.stops[12].meters
        for m in stride(from:0.0,through:park,by:8) { send(loop.at(m)) }
        send(loop.at(park))
        XCTAssertNotNil(live.workout.arrived[12])
        for _ in 0..<8 { send(loop.at(park),0) }
        XCTAssertTrue(live.autoStopped)
        live.walk()
        let d = live.ridden
        for p in try XCTUnwrap(ParkData.walk).points { send(p,1.2) }
        XCTAssertEqual(live.ridden,d)
        XCTAssertNotNil(live.bike)
        live.persist()
        let recovered = Ride(testFile:file)
        XCTAssertTrue(recovered.paused)
        XCTAssertEqual(recovered.ridden,d)
        XCTAssertEqual(recovered.bike,live.bike)
        XCTAssertTrue(recovered.restoredWalking)
        live = recovered
        live.resume()
        XCTAssertTrue(live.mode == .walking && live.walkMap)
        live.findBike()
        XCTAssertEqual(live.bike,live.focusPoint)
        XCTAssertTrue(live.mode == .walking)
        send(loop.at(park))
        XCTAssertEqual(live.ridden,d)
        live.resumeCycling()
        XCTAssertTrue(live.mode == .live && !live.walkMap)
        for m in stride(from:park,through:loop.length,by:8) { send(loop.at(m)) }
        send(loop.points.last!)
        XCTAssertTrue(live.remaining < 5)
        XCTAssertEqual(live.visited,Set(0...14))
        XCTAssertEqual(live.ridden-approachDistance,loop.length,accuracy:140)
        XCTAssertEqual(live.ridden,loop.length + access.length,accuracy:145)
        let finishDistance = live.ridden
        for m in stride(from:access.length,through:0,by:-8) { send(access.at(m)) }
        XCTAssertEqual(live.remaining,0)
        XCTAssertEqual(live.next.id,loop.stops.last?.id)
        XCTAssertFalse(live.offRoute)
        XCTAssertEqual(live.ridden - finishDistance,access.length,accuracy:10)
        live.pause()
    }
    func testApproachAndBend() {
        XCTAssertEqual(ParkData.approach.length,690,accuracy:4)
        XCTAssertLessThan(ParkData.approach.points.last!.meters(to:Track.loop.points[0]),2)
        let t = Track.loop
        XCTAssertNil(t.nextBend(after:t.length))
        XCTAssertTrue(stride(from:0.0,to:t.length,by:50).contains { t.nextBend(after:$0) != nil })
    }
}

extension RideTests {
    func testGPXRoundTripPreservesPausesWithoutArtificialLinks() throws {
        var workout = Workout()
        let first = [Geo(50,4), Geo(50.0005,4)]
        let second = [Geo(50.0005,4.02), Geo(50.0005,4.021)]
        for (i, point) in (first + second).enumerated() {
            if i == 2 { workout.gap() }
            workout.record(point, at: workout.started.addingTimeInterval(Double(i) * 15),
                           accuracy: 3, speed: 5, elevation: nil)
        }
        let route = try GPX.read(workout.gpx(title: "Walk & ride <test>"))
        XCTAssertEqual(route.segments, [first, second])
        XCTAssertEqual(route.length, workout.distance, accuracy: 0.001)
        XCTAssertGreaterThan(route.match(Geo(50.0005,4.01)).offset, 600)
        XCTAssertEqual(route.bearing(route.chain[1] - 1), 0, accuracy: 0.01)
        XCTAssertEqual(route.bearing(route.chain[2] + 1), 90, accuracy: 0.01)
        XCTAssertNil(route.nextBend(after: 0))
        let copy = try JSONDecoder().decode(Track.self, from: JSONEncoder().encode(route))
        XCTAssertEqual(copy.chain, route.chain)
        XCTAssertEqual(try GPX.read(copy.gpx(title: "Loop")).segments, [first, second])
    }

    func testExportRetainsNamedStopsOnSegmentInteriorsAndLoopSeam() throws {
        let route = try Track(points: [Geo(48, 2), Geo(48, 2.01), Geo(48.01, 2), Geo(48, 2)])
        let stop = TripStop(title: "Lunch & walk <here>", meters: 68)
        let trip = try Trip(title: "Loop", track: route, stops: [stop])
        let copy = try GPX.read(trip.track.gpx(title: trip.title))
        XCTAssertEqual(copy.stops.map(\.title), trip.stops.map(\.title))
        XCTAssertEqual(copy.stops[1].meters, 68, accuracy: 0.001)
        XCTAssertEqual(copy.stops.last?.meters, copy.length)
        XCTAssertEqual(copy.segments, trip.track.segments)
    }

    func testPlanDecodesLegacySettingsAndSupportsZeroStops() throws {
        let legacy = #"{"departure":675,"returnBy":960,"pace":12,"breaks":{"3":10,"7":10,"9":5},"walk":60,"lunch":55}"#
        var plan = try JSONDecoder().decode(Plan.self, from: Data(legacy.utf8))
        let original = plan.finish
        XCTAssertEqual(plan.walkOffset, 55)
        plan.lunchFirst = false
        XCTAssertEqual(plan.lunchOffset, 60)
        XCTAssertEqual(plan.walkOffset, 0)
        XCTAssertEqual(plan.finish, original)
        plan.lunch = 0
        XCTAssertEqual(plan.finish, original - 55)
        plan.skipWalk = true
        XCTAssertEqual(plan.stop(12), 0)
        XCTAssertEqual(plan.lunchOffset, 0)
        XCTAssertEqual(plan.finish, original - 115)
    }

    @MainActor func testCustomTripRestoreOnFootAndResumeToFinish() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: file.appendingPathExtension("trip"))
        }
        let track = try Track(points: [Geo(48, 2), Geo(48.003, 2)])
        let walk = try Track(points: [track.at(120), Geo(48.001, 2.002), track.at(120)])
        let stop = TripStop(title: "Picnic", meters: 120, minutes: 20, walk: walk)
        let trip = try Trip(title: "Our day", track: track, stops: [stop], departure: 540, pace: 18)
        var ride = Ride(testFile: file)
        ride.selectTrip(trip)
        XCTAssertFalse(ride.browsing)
        XCTAssertEqual(ride.eta(ride.track.stops[2]), trip.finish)
        ride = Ride(testFile: file)
        XCTAssertTrue(ride.browsing)
        XCTAssertEqual(Atlas.browseCenter(ride,packs:MapPack.all()),Track.loop.points.first)
        ride.showRoute()
        XCTAssertFalse(ride.browsing)
        XCTAssertEqual(ride.trip?.id, trip.id)
        XCTAssertEqual(ride.pace, 18)
        ride.start()
        ride.selectTrip(nil)
        XCTAssertEqual(ride.trip?.id, trip.id)
        var date = Date()
        func send(_ point: Geo, accuracy: Double = 3) {
            date = date.addingTimeInterval(2)
            ride.receive(CLLocation(coordinate: point.cl, altitude: 5, horizontalAccuracy: accuracy,
                                    verticalAccuracy: 3, course: 0, speed: 5, timestamp: date))
        }
        for m in stride(from: 0.0, through: 120, by: 10) { send(track.at(m)) }
        XCTAssertFalse(ride.outsideMap || ride.offRoute)
        XCTAssertNil(ride.accessDistance)
        XCTAssertEqual(ride.workout.distance, 120, accuracy: 0.1)
        XCTAssertEqual(ride.stopMinutes(1), 20)
        let arrival = try XCTUnwrap(ride.workout.arrived[1])
        ride.now = arrival
        let finish = ride.eta(ride.track.stops[2])
        ride.now = arrival.addingTimeInterval(300)
        XCTAssertEqual(ride.eta(ride.track.stops[2]) % 1440, finish % 1440)
        let pin = Geo(48.001, 2.0002)
        ride.setParking(pin)
        ride.walk(stopID: 1)
        send(walk.at(12))
        ride.persist()

        ride = Ride(testFile: file)
        XCTAssertTrue(ride.paused && ride.restoredWalking)
        XCTAssertFalse(ride.browsing)
        XCTAssertEqual(ride.walkStopID, 1)
        XCTAssertEqual(ride.walkTrack?.points, walk.points)
        XCTAssertEqual(ride.visited, [0, 1])
        XCTAssertEqual(ride.trip?.stops[1].id, stop.id)
        ride.resume()
        send(walk.at(82))
        ride.findBike()
        XCTAssertEqual(ride.mode, .walking)
        XCTAssertEqual(ride.focusPoint, pin)
        XCTAssertEqual(ride.ridden, 120, accuracy: 0.1)
        for m in stride(from: 72.0, through: 0, by: -8) { send(walk.at(m)) }
        ride.resumeCycling()
        send(track.at(120))
        for m in stride(from: 130.0, through: track.length, by: 10) { send(track.at(m)) }
        send(track.at(track.length))
        XCTAssertEqual(ride.remaining, 0)
        send(track.at(220), accuracy: 90)
        XCTAssertEqual(ride.position, track.points.last)
        for m in stride(from: track.length, through: 110, by: -10) { send(track.at(m)) }
        XCTAssertEqual(ride.remaining, 0)
        XCTAssertEqual(ride.visited, [0, 1, 2])
        let store = try ModelContainer(for: SavedRide.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        ride.finish(context: store.mainContext, save: true)
        let saved = try XCTUnwrap(store.mainContext.fetch(FetchDescriptor<SavedRide>()).first)
        XCTAssertEqual(saved.title, trip.title)
        let exported = try GPX.read(saved.recording)
        XCTAssertEqual(exported.segments.count, 2)
        XCTAssertEqual(exported.length, saved.distance, accuracy: 0.001)
        let next = Ride(testFile: file)
        XCTAssertEqual(next.mode, .idle)
        XCTAssertEqual(next.trip?.id, trip.id)
        next.selectTrip(nil)
        XCTAssertNil(Ride(testFile: file).trip)
    }

    @MainActor func testRejectsWeakOutOfOrderAndImpossibleFixes() {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let ride = Ride(testFile: file)
        ride.start()
        let time = Date()
        func send(_ distance: Double, seconds: Double, accuracy: Double = 3) {
            ride.receive(CLLocation(coordinate: ride.track.at(distance).cl, altitude: 0, horizontalAccuracy: accuracy,
                                    verticalAccuracy: 3, course: 0, speed: 4, timestamp: time.addingTimeInterval(seconds)))
        }
        send(0, seconds: 0)
        send(700, seconds: 1)
        send(20, seconds: 2, accuracy: 48)
        send(10, seconds: -2)
        XCTAssertEqual(ride.lastFix, time)
        XCTAssertEqual(ride.ridden, 0)
        ride.now = time.addingTimeInterval(22)
        XCTAssertTrue(ride.stale)
        XCTAssertFalse(ride.canSaveBike)
        send(20, seconds: 5)
        XCTAssertEqual(ride.ridden, 20, accuracy: 0.1)
        ride.pause()
    }
}

extension RideTests {
    // A 9 km route at 15 km/h takes 12 minutes per leg, with separate
    // allowances for the walk, café and a stop at the destination.
    @MainActor private func timedTrip(hour:Int = 11, minute:Int = 0) throws -> (ride:Ride, file:URL) {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        let file = directory.appendingPathComponent("ride.json")
        let track = try Track(points:[Geo(0,0), Geo(9000.0/111195,0)])
        let walk = try Track(points:[track.at(3000),Geo(3000.0/111195,0.004),track.at(3000)])
        let stops = [
            TripStop(title:"Forest",meters:3000,minutes:20,walk:walk),
            TripStop(title:"Café",meters:6000,minutes:5),
            TripStop(title:"Finish",meters:track.length,minutes:8)
        ]
        let trip = try Trip(title:"Saturday",track:track,stops:stops,departure:540,pace:15)
        let ride = Ride(testFile:file)
        ride.selectTrip(trip)
        let calendar = Calendar(identifier:.gregorian)
        let start = try XCTUnwrap(calendar.date(from:DateComponents(year:2026,month:2,day:3,hour:hour,minute:minute)))
        ride.start()
        ride.workout.started = start
        ride.now = start
        return (ride,file)
    }

    @MainActor private func cycle(_ ride:Ride, minutes:Int, metersPerSecond:Double) {
        let start = ride.now, initial = ride.progress
        let track = ride.track
        for seconds in stride(from:0, through:minutes*60, by:10) {
            let meters = initial + Double(seconds) * metersPerSecond
            ride.now = start.addingTimeInterval(Double(seconds))
            ride.workout.record(track.at(meters), at:ride.now, accuracy:3, speed:metersPerSecond, elevation:nil)
            ride.workout.progress = meters
        }
    }

    @MainActor func testLiveScheduleMovesEveryStopWithoutChangingSavedTrip() throws {
        let (ride,file) = try timedTrip()
        let stops = ride.track.stops
        let live = ride.schedule
        XCTAssertTrue(live.live)
        XCTAssertEqual(live.departure,660)
        XCTAssertEqual(ride.etaSpeed,15)
        XCTAssertEqual(stops.map { live.baseline($0) },[660,672,704,721])
        XCTAssertEqual(stops.map { live.eta($0) },[660,672,704,721])
        XCTAssertEqual(live.finish,729)
        let saved = try JSONDecoder().decode(Trip.self,from:Data(contentsOf:file.appendingPathExtension("trip")))
        XCTAssertEqual(saved.departure,540)
        let preview = Ride(testFile:file.appendingPathExtension("preview"))
        preview.selectTrip(saved)
        XCTAssertFalse(preview.schedule.live)
        XCTAssertEqual(preview.schedule.finish,609)
        preview.preview()
        preview.advance(10)
        XCTAssertFalse(preview.schedule.live)
        XCTAssertEqual(stops.map { preview.eta($0) },[540,552,584,601])
    }

    @MainActor func testForecastLearnsCyclingPaceAndRespondsToRecentSlowdown() throws {
        let (ride,_) = try timedTrip()
        let stops = ride.track.stops
        cycle(ride,minutes:3,metersPerSecond:5)
        let fast = ride.schedule
        XCTAssertEqual(ride.etaSpeed,18,accuracy:0.5)
        XCTAssertEqual(fast.eta(stops[1]),670,accuracy:1)
        XCTAssertEqual(fast.eta(stops[2]),700,accuracy:1)
        XCTAssertEqual(fast.eta(stops[3]),715,accuracy:1)
        cycle(ride,minutes:3,metersPerSecond:2.5)
        XCTAssertEqual(ride.workout.average,13.5,accuracy:0.01)
        XCTAssertLessThan(ride.etaSpeed,ride.workout.average)
        XCTAssertGreaterThanOrEqual(ride.etaSpeed,8.9)
        let slower = ride.schedule
        for stop in stops.dropFirst() {
            XCTAssertGreaterThan(slower.eta(stop),fast.eta(stop))
            XCTAssertEqual(slower.baseline(stop),fast.baseline(stop))
        }
    }

    @MainActor func testPauseAndRecoveryKeepRideOriginAndCyclingPace() throws {
        let (ride,file) = try timedTrip()
        cycle(ride,minutes:3,metersPerSecond:5)
        let next = ride.track.stops[1]
        let original = ride.eta(next)
        ride.pause()
        ride.now = ride.now.addingTimeInterval(420)
        XCTAssertEqual(ride.eta(next),original+7)
        let restored = Ride(testFile:file)
        restored.now = ride.now
        XCTAssertTrue(restored.paused)
        XCTAssertEqual(restored.schedule.departure,660)
        XCTAssertEqual(restored.eta(next),original+7)
        XCTAssertEqual(restored.etaSpeed,ride.etaSpeed,accuracy:0.01)
    }

    @MainActor func testWalkUsesStopAllowanceBeforeDelayingRemainingETAs() throws {
        let (ride,_) = try timedTrip()
        cycle(ride,minutes:10,metersPerSecond:5)
        let arrival = ride.now, stops = ride.track.stops
        ride.workout.arrived[1] = arrival
        let cafe = ride.eta(stops[2])
        let pace = ride.etaSpeed
        ride.walk(stopID:1)
        let walk = try XCTUnwrap(ride.walkTrack)
        for seconds in stride(from:0, through:600, by:10) {
            ride.now = arrival.addingTimeInterval(Double(seconds))
            _ = ride.workout.walks?.record(walk.at(Double(seconds)),at:ride.now,accuracy:3,speed:1)
        }
        XCTAssertGreaterThan(ride.workout.walks?.total ?? 0,550)
        XCTAssertEqual(ride.etaSpeed,pace,accuracy:0.01)
        XCTAssertEqual(ride.eta(stops[2]),cafe)
        ride.now = arrival.addingTimeInterval(25*60)
        XCTAssertEqual(ride.eta(stops[1]),670)
        XCTAssertEqual(ride.eta(stops[2]),cafe+5)
        ride.workout.progress = 6200
        XCTAssertEqual(ride.schedule.time(stops[2]),"—")
        XCTAssertEqual(ride.eta(stops[1]),670)
    }

    @MainActor func testSavedTripCrossesMidnight() throws {
        let (ride,_) = try timedTrip(hour:23,minute:55)
        let schedule = ride.schedule
        XCTAssertEqual(schedule.departure,1435)
        XCTAssertEqual(clock(schedule.eta(ride.track.stops[1])),"00:07")
        XCTAssertEqual(clock(schedule.finish),"01:04")
        XCTAssertEqual(clock(-5),"23:55")
    }

    @MainActor func testParkingJustBeforeWalkStartsItsAllowanceOnce() throws {
        let (ride,_) = try timedTrip()
        ride.workout.progress = 2945
        ride.now.addTimeInterval(12*60)
        let stops = ride.track.stops
        let arrival = ride.now
        ride.walk(stopID:1)
        XCTAssertEqual(ride.workout.arrived[1],arrival)
        XCTAssertEqual(ride.nextArrival?.id,2)
        let cafe = ride.eta(stops[2])
        ride.now.addTimeInterval(15*60)
        XCTAssertEqual(ride.eta(stops[2]),cafe)
        ride.now.addTimeInterval(8*60)
        XCTAssertEqual(ride.eta(stops[2]),cafe+3)
        XCTAssertEqual(ride.schedule.time(Track.loop.stops[14]),"—")
    }

    @MainActor func testConstantSpeedKeepsTheSameETAAcrossMinuteBoundaries() throws {
        let (ride,_) = try timedTrip()
        cycle(ride,minutes:3,metersPerSecond:5)
        let track = ride.track
        let expected = ride.schedule.mapTimes
        for _ in 0..<18 {
            ride.now.addTimeInterval(10)
            ride.workout.progress += 50
            ride.workout.record(track.at(ride.progress),at:ride.now,accuracy:3,speed:5,elevation:nil)
            XCTAssertEqual(ride.schedule.mapTimes,expected)
        }
    }

    @MainActor func testLateFixAndPauseDoNotDiluteMovingSpeed() throws {
        let (ride,_) = try timedTrip()
        cycle(ride,minutes:3,metersPerSecond:5)
        let estimate = ride.schedule
        XCTAssertEqual(estimate.mapTimes[1],estimate.eta(ride.track.stops[1]))
        ride.now.addTimeInterval(900)
        ride.workout.record(ride.track.at(915),at:ride.now,accuracy:4,speed:4,elevation:nil)
        XCTAssertEqual(ride.schedule.speed,estimate.speed,accuracy:0.01)
        XCTAssertEqual(ride.schedule.finish,estimate.finish+15)
        ride.workout.arrived[1] = ride.now
        ride.workout.progress = 3000
        XCTAssertNil(ride.schedule.mapTimes[1])
        XCTAssertEqual(ride.schedule.finish-ride.eta(ride.track.stops.last!),8)
    }

    @MainActor func testBelgianGuideApproachAndChangingBreaks() {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ride = Ride(testFile:file)
        let original = UserDefaults.standard.data(forKey:"plan")
        defer {
            UserDefaults.standard.set(original,forKey:"plan")
            try? FileManager.default.removeItem(at:file)
        }
        ride.start()
        ride.plan = Plan()
        let start = ride.workout.started
        ride.now = start
        let initial = ride.schedule
        XCTAssertEqual(initial.departure,belgianMinute(start))
        ride.accessDistance = 1200
        XCTAssertEqual(ride.schedule.finish,initial.finish+6)
        ride.plan.breaks[7] = 15
        XCTAssertEqual(ride.schedule.finish,initial.finish+11)
        ride.accessDistance = nil
        XCTAssertEqual(ride.schedule.finish,initial.finish+5)
    }

    @MainActor func testUnchangedDraftDoesNotRewriteAndChangedPauseFlushes() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let files = FileManager.default
        defer { try? files.removeItem(at: file) }
        let ride = Ride(testFile: file)
        ride.start()
        let sentinel = Date(timeIntervalSince1970: 1_700_000_000)
        try files.setAttributes([.modificationDate: sentinel], ofItemAtPath: file.path)
        ride.persist()
        XCTAssertEqual(try files.attributesOfItem(atPath: file.path)[.modificationDate] as? Date, sentinel)
        let start = ride.track.at(0)
        ride.receive(CLLocation(coordinate: start.cl, altitude: 0, horizontalAccuracy: 3,
                                verticalAccuracy: 3, course: 0, speed: 4, timestamp: Date()))
        ride.visited.insert(3)
        ride.pause()
        let restored = Ride(testFile: file)
        XCTAssertEqual(restored.visited, [0, 3])
        XCTAssertEqual(restored.workout.samples.first?.point, start)
        XCTAssertNil(restored.workout.previous)
    }

    @MainActor func testVisitedMarkerFollowsItsIdentityAcrossEdits() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file.appendingPathExtension("trip")) }
        let ride = Ride(testFile: file)
        let track = try Track(points: [Geo(48, 2), Geo(48.003, 2)])
        let stop = TripStop(title: "Picnic", meters: 120)
        var trip = try Trip(title: "Our day", track: track, stops: [stop])
        ride.selectTrip(trip)
        ride.visited = [1]
        try trip.update(TripStop(title: "Photo", meters: 70))
        ride.selectTrip(trip)
        XCTAssertEqual(ride.visited, [2])
        try trip.removeStop(stop.id)
        ride.selectTrip(trip)
        XCTAssertTrue(ride.visited.isEmpty)
    }
}
