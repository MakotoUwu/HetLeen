import CoreLocation
import XCTest
@testable import HetLeen

final class WalkBreakTests: XCTestCase {
    private func example() throws -> Trip {
        let line = try Track(points:[Geo(51,3), Geo(51.012,3)])
        let walk = TripStop(title:"Gardens", meters:400, minutes:25, freeWalk:true)
        let trail = try Track(points:[line.at(900), Geo(51.008,3.002), line.at(900)])
        let mapped = TripStop(title:"Lake", meters:900, minutes:15, walk:trail)
        return try Trip(title:"Weekend", track:line, stops:[walk,mapped])
    }

    func testSharedPlanPreservesWalkTypesAndFinalStopTime() throws {
        var trip = try example()
        let arrival = trip.finish
        var last = try XCTUnwrap(trip.stops.last)
        last.freeWalk = true
        last.minutes = 35
        try trip.update(last)
        let copy = try Trip.imported(trip.data())
        XCTAssertEqual(copy.finish, arrival)
        XCTAssertEqual(copy.endOfDay, arrival + 35)
        XCTAssertEqual(copy.stops.map(\.isWalk), [false,true,true,true])
        XCTAssertNil(copy.stops[0].freeWalk)
        XCTAssertNil(copy.stops[1].walk)
        XCTAssertEqual(copy.stops[1].typeIcon, "figure.walk")
        XCTAssertEqual(copy.stops[2].walk?.segments, trip.stops[2].walk?.segments)
        XCTAssertEqual(copy.track.segments, trip.track.segments)
    }

    @MainActor func testFreeWalkPreviewCentersOnStopAndLeavesProgressAlone() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file.appendingPathExtension("trip")) }
        let ride = Ride(testFile:file)
        let trip = try example()
        ride.selectTrip(trip)
        ride.walk(stopID:1)
        XCTAssertFalse(ride.active)
        XCTAssertNil(ride.walkTrack)
        XCTAssertEqual(ride.focusPoint, trip.track.at(400))
        ride.returnToRide()
        ride.preview()
        ride.previewMeters = 390
        XCTAssertEqual(ride.nearestPlannedWalk(within:60)?.id, 1)
        ride.walk()
        XCTAssertTrue(ride.paused && ride.walkMap)
        XCTAssertEqual(ride.walkPoint, trip.track.at(400))
        XCTAssertNil(ride.walkTrack)
        XCTAssertNil(ride.bike)
        ride.advance(15)
        ride.returnToRide()
        XCTAssertEqual(ride.progress, 390)
        XCTAssertNil(ride.walkPoint)
        ride.previewMeters = 890
        ride.walk()
        XCTAssertEqual(ride.walkStopID, 2)
        XCTAssertEqual(ride.walkTrack?.segments, trip.stops[2].walk?.segments)
    }

    @MainActor func testFreeWalkKeepsBikeAndRidingDistanceAcrossRelaunch() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at:file)
            try? FileManager.default.removeItem(at:file.appendingPathExtension("trip"))
        }
        var ride = Ride(testFile:file)
        let trip = try example()
        ride.selectTrip(trip)
        ride.start()
        var date = Date()
        func send(_ point: Geo, seconds: Double = 2) {
            date = date.addingTimeInterval(seconds)
            ride.receive(CLLocation(coordinate:point.cl, altitude:5, horizontalAccuracy:3, verticalAccuracy:3,
                                    course:0, speed:5, timestamp:date))
        }
        XCTAssertNil(ride.nearestPlannedWalk(within:240))
        for m in stride(from:0.0,through:400,by:10) { send(trip.track.at(m)) }
        ride.walk()
        let parked = trip.track.at(400)
        XCTAssertEqual(ride.bike, parked)
        XCTAssertEqual(ride.walkStopID, 1)
        XCTAssertEqual(ride.mode, .walking)
        send(Geo(51.004,3.001), seconds:60)
        XCTAssertEqual(ride.ridden, 400, accuracy:0.1)
        ride.persist()
        ride = Ride(testFile:file)
        XCTAssertTrue(ride.paused && ride.restoredWalking)
        ride.resume()
        XCTAssertNil(ride.walkTrack)
        XCTAssertEqual(ride.walkStopID, 1)
        XCTAssertEqual(ride.bike, parked)
        ride.findBike()
        XCTAssertEqual(ride.focusPoint, parked)
        XCTAssertEqual(ride.mode, .walking)
        send(parked)
        ride.resumeCycling()
        XCTAssertNil(ride.bike)
        XCTAssertNil(ride.walkStopID)
        XCTAssertEqual(ride.progress, 400, accuracy:0.1)
        send(parked)
        send(trip.track.at(410))
        XCTAssertEqual(ride.ridden, 410, accuracy:0.1)
        XCTAssertEqual(ride.workout.samples.filter(\.newSegment).count, 2)
        ride.pause()
    }

    @MainActor func testParkingDoesNotCarryIntoAnotherPlan() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file.appendingPathExtension("trip")) }
        let ride = Ride(testFile:file)
        let trip = try example()
        ride.selectTrip(trip)
        ride.setParking(trip.track.at(400))
        ride.selectTrip(trip)
        XCTAssertNotNil(ride.bike)
        ride.selectTrip(try example())
        XCTAssertNil(ride.bike)
    }

    @MainActor func testLegacyVisitMigrationMatchesOriginalStopBeforeReorder() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name) }
        var trip = try example()
        let key = "visits." + trip.id.uuidString
        let original = trip.stops[1].id.uuidString
        defaults.set([1, -2, 100],forKey:key)
        Ride.migrateVisits(for:trip, defaults:defaults)
        try trip.update(TripStop(title:"Photo", meters:300))
        Ride.migrateVisits(for:trip, defaults:defaults)
        XCTAssertEqual(defaults.stringArray(forKey:key), [original])
        XCTAssertEqual(trip.stops[2].id.uuidString, original)
    }
}

extension WalkBreakTests {
    func testStandaloneGPSPinKeepsAccuracyAndLegacyPinIsStillReadable() throws {
        var source = Workout(), copy = Workout()
        source.parking = Geo(51.16,3.55)
        source.parkingAccuracy = 17
        copy.restoreParking(try XCTUnwrap(source.parkingValues))
        XCTAssertEqual(copy.parking,source.parking)
        XCTAssertEqual(copy.parkingAccuracy,17)
        copy.restoreParking([51.15,3.54])
        XCTAssertEqual(copy.parking,Geo(51.15,3.54))
        XCTAssertNil(copy.parkingAccuracy)
        XCTAssertEqual(copy.parkingValues,[51.15,3.54])
    }

    @MainActor func testBikeReturnUsesLiveAndParkingUncertainty() {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let r = Ride(testFile:file)
        r.position = r.track.at(220)
        r.lastFix = Date()
        r.accuracy = 4
        r.setParking(r.track.at(225),uncertainty:22)
        XCTAssertFalse(r.nearBike)
        r.setParking(r.track.at(225),uncertainty:4)
        XCTAssertTrue(r.nearBike)
        let savedFix = r.lastFix
        r.receive(CLLocation(coordinate:r.track.at(220).cl,altitude:0,horizontalAccuracy:70,
                             verticalAccuracy:3,course:0,speed:0,timestamp:Date().addingTimeInterval(1)))
        XCTAssertFalse(r.nearBike)
        XCTAssertFalse(r.canSaveBike)
        XCTAssertEqual(r.lastFix,savedFix)
        r.receive(CLLocation(coordinate:r.track.at(220).cl,altitude:0,horizontalAccuracy:4,
                             verticalAccuracy:3,course:0,speed:0,timestamp:Date().addingTimeInterval(2)))
        XCTAssertTrue(r.nearBike)
        r.accuracy = 19
        XCTAssertFalse(r.nearBike)
        XCTAssertEqual(r.bikeReturnTitle,t("Check the bike pin","Перевірте позначку"))
        r.accuracy = 3
        r.lastFix = Date().addingTimeInterval(-45)
        XCTAssertFalse(r.nearBike)
    }

    @MainActor func testUndoRestoresRetracePinAndRideAfterCyclingFixes() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let ride = Ride(testFile:file)
        var date = Date()
        func send(_ meters:Double) {
            date.addTimeInterval(6)
            ride.receive(CLLocation(coordinate:ride.track.at(meters).cl,altitude:5,horizontalAccuracy:3,
                                   verticalAccuracy:3,course:12,speed:1.4,timestamp:date))
        }
        ride.start()
        send(390); send(400)
        ride.parkAndExplore()
        send(410); send(420)
        ride.retrace()
        let previous = ride.workout
        ride.resumeCycling()
        XCTAssertNotNil(ride.undoID)
        send(430); send(440)
        ride.receive(CLLocation(coordinate:ride.track.at(458).cl,altitude:5,horizontalAccuracy:31,
                                verticalAccuracy:3,course:12,speed:1.4,timestamp:date.addingTimeInterval(6)))
        ride.undoLastAction()
        XCTAssertNil(ride.undoID)
        XCTAssertTrue(ride.mode == .walking && ride.retracing && ride.walkMap)
        XCTAssertEqual(ride.bike,previous.parking)
        XCTAssertEqual(ride.workout.parkingAccuracy,3)
        XCTAssertEqual(ride.workout.samples,previous.samples)
        XCTAssertEqual(ride.workout.progress,previous.progress)
        XCTAssertEqual(ride.workout.distance,previous.distance)
        XCTAssertEqual(ride.walkSegments.last?.last,ride.track.at(440))
        let recovered = Ride(testFile:file)
        XCTAssertTrue(recovered.restoredWalking && recovered.retracing)
        XCTAssertEqual(recovered.bike,ride.bike)
        ride.resumeCycling()
        ride.pause()
        ride.undoLastAction()
        XCTAssertTrue(ride.paused && !ride.walkMap && ride.undoID == nil)
    }

    @MainActor func testWalkingJournalKeepsAcceptedFixesAfterPartialWrite() throws {
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let log = file.appendingPathExtension("walk")
        defer {
            try? FileManager.default.removeItem(at:file)
            try? FileManager.default.removeItem(at:log)
        }
        let ride = Ride(testFile:file)
        let zero = Date()
        func send(_ m:Int, _ time:Int) {
            ride.receive(CLLocation(coordinate:ride.track.at(Double(m)).cl,altitude:5,horizontalAccuracy:3,
                                  verticalAccuracy:3,course:12,speed:1.3,timestamp:zero.addingTimeInterval(Double(time))))
        }
        ride.start()
        for i in 0..<200 { send(500+i*8,i*6) }
        ride.parkAndExplore()
        let original = try Data(contentsOf:file)
        for i in 0..<60 { send(2100+i*8,1200+i*6+(i>27 ? 80 : 0)) }
        ride.waitForPendingBackups()
        XCTAssertEqual(try Data(contentsOf:file),original)
        var lines = try Data(contentsOf:log)
        XCTAssertLessThan(lines.count,original.count)
        XCTAssertEqual(lines.split(separator:10).count,60)
        lines.append(Data("{incomplete".utf8))
        try lines.write(to:log)
        let restored = Ride(testFile:file)
        XCTAssertTrue(restored.restoredWalking && restored.paused)
        XCTAssertEqual(restored.walkSegments,ride.walkSegments)
        XCTAssertEqual(restored.walkDistance,ride.walkDistance,accuracy:0.01)
        restored.persist()
        XCTAssertFalse(FileManager.default.fileExists(atPath:log.path))
        // Simulate a crash between replacing the base and removing the log.
        try lines.write(to:log)
        let twice = Ride(testFile:file)
        XCTAssertEqual(twice.walkSegments,ride.walkSegments)
        XCTAssertEqual(twice.walkDistance,ride.walkDistance,accuracy:0.01)
    }

    @MainActor func testPhotoCardAndSkipUndoStaySeparateFromVisits() {
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        ride.navigator.discover = true
        ride.preview()
        ride.previewMeters = ride.track.stops[7].meters - 275
        XCTAssertTrue(ride.compactDiscovery)
        ride.pause()
        XCTAssertFalse(ride.compactDiscovery)
        ride.skipDiscovery(7)
        XCTAssertNotNil(ride.undoID)
        XCTAssertNil(ride.upcomingDiscovery)
        ride.undoLastAction()
        XCTAssertEqual(ride.upcomingDiscovery?.id,7)
        XCTAssertFalse(ride.visited.contains(7))
        XCTAssertNil(ride.undoID)
    }
}
