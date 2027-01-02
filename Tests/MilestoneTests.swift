import CoreLocation
import XCTest
@testable import HetLeen

final class MilestoneTests: XCTestCase {
    private func draft() -> URL {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:directory) }
        return directory.appendingPathComponent("Ride.json")
    }

    @MainActor private func fix(_ ride:Ride, _ metres:Double, _ time:Date,
                                speed:Double = 5, accuracy:Double = 3) -> CLLocation {
        CLLocation(coordinate:ride.track.at(metres).cl,altitude:0,horizontalAccuracy:accuracy,
                   verticalAccuracy:4,course:90,speed:speed,timestamp:time)
    }

    @MainActor func testThresholdsUseMetresAndOnlyReportTheLatestNewCrossing() {
        XCTAssertNil(RideMilestone.crossing(from:4990,to:4999.99,after:nil))
        XCTAssertEqual(RideMilestone.crossing(from:4999,to:5000,after:nil),5)
        XCTAssertNil(RideMilestone.crossing(from:5000,to:5001,after:nil))
        XCTAssertNil(RideMilestone.crossing(from:4999,to:5001,after:5))
        XCTAssertNil(RideMilestone.crossing(from:10100,to:4900,after:10))
        XCTAssertEqual(RideMilestone.crossing(from:9999,to:15012,after:5),15)
    }

    @MainActor func testAcceptedCyclingDistanceSurvivesRecoveryWithoutReplaying() {
        let file = draft()
        let ride = Ride(testFile:file)
        ride.start()
        let now = Date()
        ride.workout.started = now.addingTimeInterval(-900)
        ride.workout.distance = 4995
        ride.receive(fix(ride,100,now.addingTimeInterval(-6)))
        ride.receive(fix(ride,102,now.addingTimeInterval(-5),speed:0))
        ride.receive(fix(ride,110,now.addingTimeInterval(-4),accuracy:90))
        XCTAssertEqual(ride.ridden,4995)
        XCTAssertNil(ride.milestoneKM)
        ride.receive(fix(ride,110,now.addingTimeInterval(-3)))
        XCTAssertGreaterThan(ride.ridden,5000)
        XCTAssertLessThan(ride.progress,500)
        XCTAssertEqual(ride.milestoneKM,5)
        ride.pause()

        let restored = Ride(testFile:file)
        XCTAssertTrue(restored.paused)
        XCTAssertEqual(restored.workout.lastMilestoneKM,5)
        XCTAssertNil(restored.milestoneKM)
        restored.resume()
        restored.receive(fix(restored,120,now.addingTimeInterval(-2)))
        XCTAssertNil(restored.milestoneKM)
        restored.workout.distance = 9995
        restored.receive(fix(restored,130,now))
        XCTAssertEqual(restored.milestoneKM,10)
        restored.pause()
    }

    @MainActor func testPausedFixesAndAWalkCannotCompleteACyclingMilestone() {
        let ride = Ride(testFile:draft())
        ride.start()
        let now = Date()
        ride.workout.started = now.addingTimeInterval(-900)
        ride.workout.distance = 4995
        ride.receive(fix(ride,100,now.addingTimeInterval(-9)))
        ride.pause()
        ride.receive(fix(ride,110,now.addingTimeInterval(-7)))
        ride.parkAndExplore()
        ride.receive(fix(ride,120,now,speed:1.4))
        XCTAssertGreaterThan(ride.walkDistance,5)
        XCTAssertEqual(ride.ridden,4995)
        XCTAssertNil(ride.milestoneKM)
        XCTAssertNil(ride.workout.lastMilestoneKM)
        ride.pause()
    }

    @MainActor func testUndoOfResumeDoesNotAwardTheSameDistanceTwice() {
        let ride = Ride(testFile:draft())
        ride.start()
        let now = Date()
        ride.workout.distance = 4995
        ride.receive(fix(ride,390,now))
        ride.parkAndExplore()
        ride.receive(fix(ride,400,now.addingTimeInterval(5),speed:1.4))
        ride.resumeCycling()
        ride.receive(fix(ride,410,now.addingTimeInterval(10)))
        ride.receive(fix(ride,420,now.addingTimeInterval(12)))
        XCTAssertEqual(ride.milestoneKM,5)
        ride.undoLastAction()
        XCTAssertEqual(ride.mode,.walking)
        XCTAssertEqual(ride.ridden,4995)
        XCTAssertEqual(ride.workout.lastMilestoneKM,5)
        XCTAssertNil(RideMilestone.crossing(from:ride.ridden,to:5001,after:ride.workout.lastMilestoneKM))
        ride.pause()
    }

    @MainActor func testDelayedBatchRecordsDistanceWithoutALateCelebration() {
        let ride = Ride(testFile:draft())
        ride.start()
        let now = Date()
        ride.workout.started = now.addingTimeInterval(-900)
        ride.recordingSince = ride.workout.started
        ride.workout.distance = 4995
        let batch = [fix(ride,100,now.addingTimeInterval(-42)),
                     fix(ride,110,now.addingTimeInterval(-40)),fix(ride,120,now)]
        ride.locationManager(CLLocationManager(),didUpdateLocations:batch)
        XCTAssertGreaterThan(ride.ridden,5000)
        XCTAssertEqual(ride.workout.lastMilestoneKM,5)
        XCTAssertNil(ride.milestoneKM)
        ride.pause()
    }

    @MainActor func testPreviewSeekIsSilentAndPlaybackNeverChangesTheWorkout() {
        let ride = Ride(testFile:draft())
        ride.preview()
        ride.previewMeters = 5100
        ride.advance(0.1)
        XCTAssertNil(ride.milestoneKM)
        ride.previewMeters = 9995
        ride.advance(0.1)
        XCTAssertEqual(ride.milestoneKM,10)
        ride.previewMeters = 4995
        ride.advance(0.1)
        XCTAssertEqual(ride.milestoneKM,10)
        XCTAssertNil(ride.workout.lastMilestoneKM)
        XCTAssertEqual(ride.workout.distance,0)
    }
}
