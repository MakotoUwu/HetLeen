import CoreLocation
import SwiftData
import XCTest
@testable import HetLeen

final class ExploreTests: XCTestCase {
    @MainActor func testParkAnywhereRetraceAndRecoverEvenWithoutAPlannedStop() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        var ride = Ride(testFile:file)
        var date = Date()
        func send(_ point: Geo) {
            date.addTimeInterval(8)
            ride.receive(CLLocation(coordinate:point.cl, altitude:5, horizontalAccuracy:3, verticalAccuracy:3,
                                    course:0, speed:1.5, timestamp:date))
        }

        ride.start()
        let bike = ride.track.at(700)
        send(ride.track.at(690))
        send(bike)
        let cycling = ride.workout
        ride.parkAndExplore()
        XCTAssertEqual(ride.mode,.walking)
        XCTAssertNil(ride.walkTrack)
        XCTAssertNil(ride.walkStopID)
        XCTAssertEqual(ride.bike,bike)
        let a = Geo(bike.lat + 0.0001, bike.lon)
        let b = Geo(bike.lat + 0.0002, bike.lon)
        let turn = Geo(bike.lat + 0.0002, bike.lon + 0.00015)
        send(a)
        send(b)
        send(turn)
        XCTAssertFalse(ride.nearBike)
        XCTAssertEqual(ride.walkSegments,[[bike,a,b,turn]])
        let distance = ride.walkDistance
        XCTAssertEqual(distance, bike.meters(to:b) + b.meters(to:turn), accuracy:0.01)
        XCTAssertEqual(ride.workout.moving,cycling.moving)
        XCTAssertEqual(ride.workout.samples,cycling.samples)
        XCTAssertEqual(ride.workout.arrived,cycling.arrived)
        ride.retrace()
        XCTAssertEqual(ride.returnSegments,[[turn,b,a,bike]])
        let detour = Geo(turn.lat + 0.0001,turn.lon)
        send(detour)
        XCTAssertEqual(ride.returnSegments,[[turn,b,a,bike]])
        ride.persist()

        ride = Ride(testFile:file)
        XCTAssertTrue(ride.paused && ride.restoredWalking)
        ride.resume()
        XCTAssertTrue(ride.retracing)
        XCTAssertEqual(ride.bike,bike)
        XCTAssertNil(ride.bikeDistance)
        XCTAssertEqual(ride.returnSegments,[[turn,b,a,bike]])
        send(a)
        send(bike)
        XCTAssertTrue(ride.nearBike)
        XCTAssertEqual(ride.walkSegments,[[bike,a,b,turn,detour],[a,bike]])
        XCTAssertEqual(ride.walkDistance, distance + turn.meters(to:detour) + a.meters(to:bike), accuracy:0.01)
        ride.resumeCycling()
        XCTAssertNil(ride.bike)
        XCTAssertTrue(ride.walkSegments.isEmpty && !ride.retracing)
        XCTAssertEqual(ride.progress,cycling.progress)
        XCTAssertEqual(ride.ridden,cycling.distance)
        send(bike)
        send(ride.track.at(710))
        XCTAssertEqual(ride.ridden,cycling.distance + 10,accuracy:0.05)
        XCTAssertEqual(ride.workout.samples.filter(\.newSegment).count,2)
        ride.pause()
    }

    @MainActor func testSpontaneousAndPlannedWalksHaveSeparateTrailsAndSeparateExport() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at:file)
            try? FileManager.default.removeItem(at:file.appendingPathExtension("trip"))
        }
        let ride = Ride(testFile:file)
        let route = try Track(points:[Geo(51,3), Geo(51.01,3)])
        let start = route.at(400)
        let path = try Track(points:[start,Geo(start.lat,start.lon + 0.005)])
        let trip = try Trip(title:"Canal",track:route,stops:[TripStop(title:"Walk",meters:400,minutes:20,walk:path)])
        ride.selectTrip(trip)
        ride.start()
        var date = Date()
        func send(_ point: Geo) {
            date.addTimeInterval(8)
            ride.receive(CLLocation(coordinate:point.cl, altitude:0, horizontalAccuracy:3, verticalAccuracy:3,
                                    course:0, speed:1.5, timestamp:date))
        }
        send(route.at(390))
        send(start)
        ride.parkAndExplore()
        XCTAssertNil(ride.walkTrack)
        send(path.at(10))
        send(start)
        ride.resumeCycling()
        send(start)
        send(route.at(410))
        ride.walk(stopID:1)
        XCTAssertEqual(ride.walkTrack?.segments,path.segments)
        XCTAssertEqual(ride.walkDistance,0)
        XCTAssertEqual(ride.bike,route.at(410))
        send(route.at(425))
        send(route.at(410))
        ride.retrace()
        XCTAssertEqual(ride.returnSegments,[[route.at(410),route.at(425),route.at(410)]])
        ride.stopRetracing()
        XCTAssertTrue(ride.returnSegments.isEmpty)
        ride.resumeCycling()
        let store = try ModelContainer(for:SavedRide.self, configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        ride.finish(context:store.mainContext,save:true)
        let saved = try XCTUnwrap(store.mainContext.fetch(FetchDescriptor<SavedRide>()).first)
        let foot = try XCTUnwrap(saved.walkGPX)
        let walk = try GPX.readWalking(foot)
        XCTAssertEqual(walk.segments.count,2)
        XCTAssertEqual(walk.length,50,accuracy:0.01)
        XCTAssertEqual(try XCTUnwrap(saved.walkingDistance),walk.length,accuracy:0.01)
        XCTAssertTrue(String(decoding:foot,as:UTF8.self).contains("<type>walking</type>"))
        XCTAssertEqual(try GPX.read(saved.recording).length,20,accuracy:0.01)
        XCTAssertEqual(saved.distance,20,accuracy:0.01)
    }

    func testWalkingFiltersDriftAndPreservesGPSGapsInBothDirections() {
        var trail = WalkLog()
        let zero = Date()
        func point(_ meters: Double) -> Geo { Geo(51 + meters/111195, 3) }
        func fix(_ meters: Double, _ seconds: Double, accuracy: Double = 4, speed: Double = 1) -> Bool {
            trail.record(point(meters),at:zero.addingTimeInterval(seconds),accuracy:accuracy,speed:speed)
        }
        trail.begin(at:point(0),time:zero)
        XCTAssertFalse(fix(2,1))
        XCTAssertFalse(fix(50,2))
        XCTAssertFalse(fix(8,4,accuracy:32))
        XCTAssertFalse(fix(8,5,speed:0))
        XCTAssertTrue(fix(8,6))
        XCTAssertFalse(fix(14,3))
        XCTAssertTrue(fix(100,60))
        XCTAssertTrue(fix(110,70,speed:-1))
        XCTAssertEqual(trail.distance,18,accuracy:0.01)
        trail.setReturning(true)
        XCTAssertEqual(trail.segments(returning:true),[[point(110),point(100)],[point(8),point(0)]])
    }

    @MainActor func testNoFixAsksForPinAndPreviewNeverRecords() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let ride = Ride(testFile:file)
        ride.preview()
        ride.parkAndExplore()
        XCTAssertFalse(ride.walkMap)
        XCTAssertNil(ride.workout.walks)
        let store = try ModelContainer(for:SavedRide.self, configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        ride.finish(context:store.mainContext,save:false)
        ride.start()
        ride.parkAndExplore()
        XCTAssertNil(ride.bike)
        XCTAssertEqual(ride.panel,.parking)
        ride.setParking(ride.track.at(500))
        ride.findBike()
        XCTAssertEqual(ride.focusPoint,ride.track.at(500))
        XCTAssertEqual(ride.mode,.walking)
        ride.pause()
    }
}

extension ExploreTests {
    func testOfflineExploreUsesWalkingNetworkAndKeepsParkHighlights() throws {
        let trail = try XCTUnwrap(ParkData.walk)
        let origin = trail.at(240)
        let bike = try XCTUnwrap(trail.points.first)
        let nearby = WalkNearby.search(from:origin,bike:bike)
        let parking = try XCTUnwrap(nearby.bike)
        let graph = try BuilderGraph.load("Eeklo")
        let start = try graph.snap(origin,mode:.walk,radius:40)
        let end = try graph.snap(bike,mode:.walk,radius:40)
        let path = try graph.route(from:start,to:end,mode:.walk,preference:.direct)
        XCTAssertEqual(parking.path,path)
        XCTAssertEqual(parking.meters,try Track(points:path).length,accuracy:0.01)
        XCTAssertEqual(parking.minutes,Int(ceil(parking.meters / 75)))
        XCTAssertEqual(nearby.places.map(\.meters),nearby.places.map(\.meters).sorted())
        for landmark in [ParkLandmark.tower,.pond,.arboretum] {
            let place = try XCTUnwrap(nearby.places.first { $0.title == landmark.name })
            XCTAssertNotNil(place.path)
            XCTAssertNotNil(place.minutes)
        }
        XCTAssertEqual(nearby.places.filter { $0.title == "De Bosserie" }.count,1)
    }

    func testNearbyFallsBackWithoutDrawingOrTimingAnUnknownPath() throws {
        let origin = Geo(48.8,2.35)
        let bike = Geo(48.801,2.35)
        let nearby = WalkNearby.search(from:origin,bike:bike)
        XCTAssertTrue(nearby.places.isEmpty)
        let pin = try XCTUnwrap(nearby.bike)
        XCTAssertNil(pin.path)
        XCTAssertNil(pin.minutes)
        XCTAssertEqual(pin.meters,origin.meters(to:bike),accuracy:0.01)
        XCTAssertNil(WalkNearby.search(from:origin,bike:nil).bike)
    }
}
