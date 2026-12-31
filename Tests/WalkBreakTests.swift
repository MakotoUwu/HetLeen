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
