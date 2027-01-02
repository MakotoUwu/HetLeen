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
