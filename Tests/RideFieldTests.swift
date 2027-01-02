import XCTest
import CoreLocation
import SwiftData
@testable import HetLeen

final class RideFieldTests: XCTestCase {
    private func newDraft() -> URL {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:folder) }
        return folder.appendingPathComponent("InProgress.json")
    }

    @MainActor private func send(_ ride:Ride, point:Geo, seconds:TimeInterval, speed:Double) {
        let date = ride.workout.started.addingTimeInterval(seconds)
        ride.receive(CLLocation(coordinate:point.cl, altitude:2, horizontalAccuracy:3,
                                verticalAccuracy:3, course:90, speed:speed, timestamp:date))
        ride.now = date
    }

    @MainActor func testFindingBikesOnlyMovesTheMapDuringRideAndRecovery() throws {
        let file = newDraft()
        var ride = Ride(testFile:file)
        ride.start()
        let pin = ride.track.at(180)
        send(ride,point:pin,seconds:1,speed:5)
        ride.setParking(pin)
        let before = ride.workout
        ride.findBike()
        XCTAssertEqual(ride.mode,.live)
        XCTAssertEqual(ride.focusPoint,pin)
        XCTAssertEqual(ride.workout,before)
        ride.parkAndExplore()
        ride.pause()
        ride = Ride(testFile:file)
        XCTAssertTrue(ride.restoredWalking)
        let snapshot = ride.workout
        ride.panel = .parking
        ride.findBike()
        XCTAssertEqual(ride.mode,.paused)
        XCTAssertTrue(ride.restoredWalking)
        XCTAssertFalse(ride.walkMap)
        XCTAssertEqual(ride.workout,snapshot)
        XCTAssertEqual(ride.focusPoint,pin)
        XCTAssertNil(ride.panel)
        ride.resume()
        XCTAssertEqual(ride.mode,.walking)
        XCTAssertEqual(ride.bike,pin)
        ride.pause()
    }

    @MainActor func testProjectionBeyondFinishDoesNotFreezeRealArrival() throws {
        let route = try Track(points:[Geo(51,3),Geo(51.01,3)])
        let ride = Ride(testFile:newDraft())
        ride.selectTrip(try Trip(title:"Straight",track:route))
        ride.start()
        defer { ride.pause() }
        send(ride,point:route.at(route.length-80),seconds:1,speed:5)
        send(ride,point:Geo(51.01041,3),seconds:26,speed:5)
        XCTAssertGreaterThan(ride.remaining,0)
        XCTAssertNil(ride.workout.arrived[1])
        send(ride,point:route.at(route.length-50),seconds:46,speed:5)
        XCTAssertEqual(ride.remaining,50,accuracy:0.1)
        send(ride,point:route.points.last!,seconds:56,speed:5)
        XCTAssertEqual(ride.remaining,0)
        XCTAssertNotNil(ride.workout.arrived[1])
        send(ride,point:route.at(route.length-70),seconds:74,speed:5)
        XCTAssertEqual(ride.remaining,0)
    }

    @MainActor func testGapDoesNotAnnounceAnotherSegmentsWalkOrPhoto() throws {
        let track = try Track(segments:[[Geo(51,3),Geo(51.01,3)],[Geo(51.1,3),Geo(51.11,3)]])
        let gap = track.chain[track.segmentStarts[1]]
        let trip = try Trip(title:"Two legs",track:track,stops:[
            TripStop(title:"Park",meters:gap+50,freeWalk:true)
        ])
        let ride = Ride(testFile:newDraft())
        let original = UserDefaults.standard.object(forKey:"discover")
        defer { UserDefaults.standard.set(original,forKey:"discover"); ride.pause() }
        ride.navigator.discover = true
        ride.selectTrip(trip)
        ride.start()
        send(ride,point:track.at(gap-60),seconds:1,speed:4)
        XCTAssertNil(ride.upcomingDiscovery)
        send(ride,point:track.segments[0].last!,seconds:16,speed:4)
        XCTAssertLessThan(ride.progress,gap)
        XCTAssertNil(ride.nearestPlannedWalk(within:240))
        XCTAssertNil(ride.walkAhead)
        XCTAssertNil(ride.upcomingDiscovery)
        send(ride,point:track.segments[1][0],seconds:45,speed:4)
        XCTAssertEqual(ride.walkAhead?.walk.stop.id,1)
        XCTAssertEqual(ride.upcomingDiscovery?.id,1)
    }

    @MainActor func testRejectedLocationJumpDisablesBikeReturnUntilNextGoodFix() {
        let ride = Ride(testFile:newDraft())
        ride.start()
        defer { ride.pause() }
        let here = ride.track.at(250)
        send(ride,point:here,seconds:1,speed:0)
        ride.parkAndExplore()
        XCTAssertTrue(ride.nearBike)
        send(ride,point:ride.track.at(550),seconds:2,speed:1)
        XCTAssertEqual(ride.position,here)
        XCTAssertFalse(ride.nearBike)
        XCTAssertFalse(ride.canSaveBike)
        send(ride,point:here,seconds:3,speed:0)
        XCTAssertTrue(ride.nearBike)
        XCTAssertTrue(ride.canSaveBike)
    }

    @MainActor func testDelayedBatchKeepsThisLegButRejectsCachedFixesFromAPause() throws {
        let ride = Ride(testFile:newDraft())
        ride.start()
        // Model a background delivery spanning almost a minute, containing
        // a cached fix from before the cyclist tapped Resume.
        let resumed = Date().addingTimeInterval(-55)
        ride.workout.started = resumed.addingTimeInterval(-90)
        ride.recordingSince = resumed
        let track = ride.track
        func location(_ second:Int) -> CLLocation {
            let point = track.at(100 + 4 * Double(second))
            return CLLocation(coordinate:point.cl,altitude:2,horizontalAccuracy:3,
                              verticalAccuracy:3,course:90,speed:4,
                              timestamp:resumed.addingTimeInterval(Double(second)))
        }
        let fixes = stride(from:2,through:54,by:4).map(location)
        let manager = CLLocationManager()
        ride.locationManager(manager,didUpdateLocations:[location(-2)] + fixes)
        XCTAssertEqual(ride.workout.samples.map(\.time),fixes.map(\.timestamp))
        XCTAssertEqual(ride.movingTime,52,accuracy:0.01)
        let distance = ride.ridden
        ride.locationManager(manager,didUpdateLocations:fixes)
        XCTAssertEqual(ride.ridden,distance,accuracy:0.01)
        XCTAssertEqual(ride.workout.samples.count,fixes.count)
        ride.pause()
    }

    @MainActor func testStationaryBreakKeepsTheSameRideAndExcludesStoppedTime() throws {
        let draft = newDraft()
        let ride = Ride(testFile:draft)
        ride.start()
        let route = ride.track
        let started = ride.workout.started
        send(ride,point:route.at(100),seconds:1,speed:5)
        send(ride,point:route.at(110),seconds:3,speed:5)
        let distance = ride.ridden
        for second in stride(from:5,through:185,by:5) {
            send(ride,point:route.at(110 + (second.isMultiple(of:2) ? 2 : -2)),
                 seconds:Double(second),speed:0)
        }
        XCTAssertEqual(ride.mode,.live)
        XCTAssertEqual(ride.ridden,distance,accuracy:0.01)
        XCTAssertEqual(ride.movingTime,2,accuracy:0.01)
        send(ride,point:route.at(119),seconds:187,speed:5)
        send(ride,point:route.at(129),seconds:189,speed:5)
        XCTAssertEqual(ride.workout.started,started)
        XCTAssertFalse(ride.autoStopped)
        XCTAssertEqual(ride.movingTime,4,accuracy:0.01)
        XCTAssertEqual(ride.elapsed,189,accuracy:0.01)
        ride.pause()
        let restored = Ride(testFile:draft)
        XCTAssertEqual(restored.workout.started,started)
        XCTAssertEqual(restored.movingTime,ride.movingTime)
        XCTAssertEqual(restored.ridden,ride.ridden,accuracy:0.01)
        XCTAssertEqual(try GPX.read(restored.workout.gpx()).length,ride.ridden,accuracy:0.01)
    }

    @MainActor func testShortRideAndInterruptedWalkSaveToOneReplay() throws {
        let draft = newDraft()
        var ride = Ride(testFile:draft)
        ride.start()
        let route = ride.track
        send(ride,point:route.at(100),seconds:1,speed:5)
        send(ride,point:route.at(110),seconds:3,speed:5)
        let cycled = ride.ridden
        ride.parkAndExplore()
        let parked = try XCTUnwrap(ride.bike)
        func north(_ metres:Double) -> Geo { Geo(parked.lat + metres / 111195, parked.lon) }
        send(ride,point:north(10),seconds:13,speed:1)
        send(ride,point:north(20),seconds:23,speed:1)
        ride.waitForPendingBackups()
        // Recover from just the on-disk checkpoint and incremental walking log.
        ride = Ride(testFile:draft)
        XCTAssertTrue(ride.paused && ride.restoredWalking)
        XCTAssertEqual(ride.walkDistance,20,accuracy:0.05)
        ride.resume()
        send(ride,point:north(30),seconds:70,speed:1)
        send(ride,point:north(40),seconds:80,speed:1)
        let walked = ride.walkDistance
        XCTAssertEqual(walked,30,accuracy:0.05)
        let container = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(isStoredInMemoryOnly:true))
        ride.finish(context:container.mainContext,save:true)
        let rows = try container.mainContext.fetch(FetchDescriptor<SavedRide>())
        XCTAssertEqual(rows.count,1)
        let saved = try XCTUnwrap(rows.first)
        XCTAssertEqual(saved.moving,2,accuracy:0.01)
        XCTAssertEqual(saved.distance,cycled,accuracy:0.01)
        XCTAssertEqual(try XCTUnwrap(saved.walkingDistance),walked,accuracy:0.01)
        let replay = try MemoryReplay(ride:saved.recording,walking:saved.walkGPX)
        XCTAssertEqual(replay.length,cycled + walked,accuracy:0.01)
        XCTAssertEqual(replay.walk?.segments.count,2)
        XCTAssertFalse(FileManager.default.fileExists(atPath:draft.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:draft.appendingPathExtension("walk").path))
        XCTAssertEqual(Ride(testFile:draft).mode,.idle)
    }
}
