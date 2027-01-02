import CoreLocation
import XCTest
@testable import HetLeen

final class WalkAheadTests: XCTestCase {
    @MainActor private func isolatedRide(_ trip:Trip? = nil) -> Ride {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        let ride = Ride(testFile:directory.appendingPathComponent("Ride.json"))
        if let trip { ride.selectTrip(trip) }
        return ride
    }

    private func plan() throws -> Trip {
        let ride = try Track(points:[Geo(51,3),Geo(51.015,3)])
        let walk = try Track(segments:[
            [ride.at(900),Geo(51.008,3.001)],
            [Geo(51.009,3.002),ride.at(900)]
        ])
        return try Trip(title:"Two walks",track:ride,stops:[
            TripStop(title:"Gardens",meters:400,minutes:20,freeWalk:true),
            TripStop(title:"Lake",meters:900,minutes:30,walk:walk)
        ])
    }

    @MainActor func testGuideWalkAndSkipSettingDoNotChangeSavedCopies() throws {
        let original = UserDefaults.standard.object(forKey:"plan")
        defer { UserDefaults.standard.set(original,forKey:"plan") }
        let ride = isolatedRide()
        let guide = try XCTUnwrap(ParkData.walk)
        XCTAssertEqual(ride.plannedWalks.map { $0.stop.id },[12])
        XCTAssertEqual(ride.plannedWalks.first?.path?.segments,guide.segments)
        let copy = try TripLibrary.copyOfGuide(plan:ride.plan)
        ride.plan.skipWalk = true
        XCTAssertTrue(ride.plannedWalks.isEmpty)
        ride.selectTrip(copy)
        XCTAssertEqual(ride.plannedWalks.first?.path?.segments,guide.segments)
        ride.preview()
        ride.previewMeters = copy.track.stops[12].meters - 150
        XCTAssertEqual(ride.walkAhead?.walk.stop.id,12)
    }

    @MainActor func testPreviewUsesRouteDistanceAndKeepsWalkSegmentsSeparate() throws {
        let trip = try plan()
        let ride = isolatedRide(trip)
        XCTAssertEqual(ride.plannedWalks.map { $0.stop.id },[1,2])
        XCTAssertNil(ride.plannedWalks.first?.path)
        ride.preview()
        ride.previewMeters = 199.99
        XCTAssertNil(ride.walkAhead)
        ride.previewMeters = 200
        let free = try XCTUnwrap(ride.walkAhead)
        XCTAssertEqual(free.walk.stop.id,1)
        XCTAssertEqual(free.meters,200,accuracy:0.01)
        XCTAssertNil(free.walk.path)
        XCTAssertFalse(free.atStop)
        ride.previewMeters = 780
        let mapped = try XCTUnwrap(ride.walkAhead)
        XCTAssertEqual(mapped.walk.stop.id,2)
        XCTAssertEqual(mapped.meters,120,accuracy:0.01)
        XCTAssertEqual(mapped.walk.path?.segments,trip.stops[2].walk?.segments)
        XCTAssertEqual(mapped.walk.path?.segments.count,2)
        XCTAssertEqual(ride.workout.distance,0)
        XCTAssertNil(ride.bike)
        XCTAssertFalse(ride.walkMap)
        ride.walk(stopID:2)
        XCTAssertNil(ride.walkAhead)
        XCTAssertEqual(ride.progress,780)
    }

    @MainActor func testWalkReminderIndependentOfPhotoStopsAndSupportsUndo() throws {
        let original = UserDefaults.standard.object(forKey:"discover")
        defer { UserDefaults.standard.set(original,forKey:"discover") }
        let ride = isolatedRide()
        ride.navigator.discover = false
        ride.preview()
        ride.previewMeters = ride.track.stops[12].meters - 190
        XCTAssertEqual(ride.walkAhead?.walk.stop.id,12)
        ride.inspectWalk(12)
        ride.skipDiscovery(12)
        XCTAssertTrue(ride.follow)
        XCTAssertNil(ride.inspectedWalkID)
        XCTAssertNil(ride.walkAhead)
        XCTAssertFalse(ride.visited.contains(12))
        ride.undoLastAction()
        XCTAssertEqual(ride.walkAhead?.walk.stop.id,12)
    }

    @MainActor func testLiveWalkNeedsReliableOnRoutePositionAndExplicitStart() throws {
        let ride = isolatedRide(try plan())
        ride.start()
        defer { ride.pause() }
        func fix(_ metres:Double,secondsAgo:Double) {
            ride.receive(CLLocation(coordinate:ride.track.at(metres).cl,altitude:0,horizontalAccuracy:3,
                                    verticalAccuracy:3,course:0,speed:6,timestamp:Date().addingTimeInterval(-secondsAgo)))
        }
        fix(780,secondsAgo:15)
        XCTAssertEqual(try XCTUnwrap(ride.walkAhead).meters,120,accuracy:0.1)
        XCTAssertEqual(ride.ridden,0)
        let before = ride.workout
        ride.inspectWalk(2)
        XCTAssertEqual(ride.inspectedWalkID,2)
        XCTAssertEqual(ride.mode,.live)
        XCTAssertFalse(ride.walkMap)
        XCTAssertEqual(ride.workout,before)
        ride.overview()
        XCTAssertNil(ride.inspectedWalkID)
        ride.deviation = 90
        XCTAssertNil(ride.walkAhead)
        ride.deviation = 0
        ride.accessDistance = 50
        XCTAssertNil(ride.walkAhead)
        ride.accessDistance = nil
        ride.accuracy = 80
        XCTAssertNil(ride.walkAhead)
        ride.accuracy = 3
        ride.now = Date().addingTimeInterval(30)
        XCTAssertNil(ride.walkAhead)
        ride.now = Date()
        ride.pause()
        XCTAssertNil(ride.walkAhead)
        ride.resume()
        fix(880,secondsAgo:0)
        XCTAssertNotNil(ride.workout.arrived[2])
        XCTAssertTrue(try XCTUnwrap(ride.walkAhead).atStop)
        XCTAssertEqual(ride.mode,.live)
        XCTAssertFalse(ride.walkMap)
        XCTAssertNil(ride.bike)
        ride.walk(stopID:2)
        XCTAssertNil(ride.walkAhead)
        XCTAssertEqual(ride.mode,.walking)
        XCTAssertNotNil(ride.bike)
        ride.resumeCycling()
        XCTAssertEqual(ride.mode,.live)
        XCTAssertNil(ride.walkAhead)
    }

    @MainActor func testNoCountdownAcrossAGapInCyclingTrack() throws {
        let track = try Track(segments:[
            [Geo(51,3),Geo(51.005,3)],
            [Geo(51.1,3),Geo(51.105,3)]
        ])
        let gap = track.chain[track.segmentStarts[1]]
        let stop = TripStop(title:"Next segment",meters:gap+60,freeWalk:true)
        let ride = isolatedRide(try Trip(title:"Split route",track:track,stops:[stop]))
        ride.preview()
        ride.previewMeters = gap-60
        XCTAssertNil(ride.walkAhead)
        ride.previewMeters = gap+10
        XCTAssertEqual(ride.walkAhead?.walk.stop.id,1)
    }

    @MainActor func testSameTripEditsRefreshWalkLocationsAndOrder() throws {
        var trip = try plan()
        let ride = isolatedRide(trip)
        var mapped = trip.stops[2]
        mapped.meters = 250
        try trip.update(mapped)
        ride.selectTrip(trip)
        XCTAssertEqual(ride.plannedWalks.map { $0.stop.meters },[250,400])
        XCTAssertEqual(ride.plannedWalks.first?.path?.segments,mapped.walk?.segments)
        ride.preview()
        ride.previewMeters = 220
        XCTAssertEqual(ride.walkAhead?.walk.stop.id,1)
    }
}
