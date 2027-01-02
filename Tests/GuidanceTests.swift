import CoreLocation
import XCTest
@testable import HetLeen

final class GuidanceTests: XCTestCase {
    func testRevisedTimeNeverCutsWalkingOrEarlierBreaks() {
        var plan = Plan()
        plan.lunch = 55
        plan.walk = 85
        let schedule = TimeProposal(plan:plan,estimatedReturn:985,progress:3500,completed:[3])
        let revised = schedule.adjusted(plan)
        XCTAssertEqual(revised.lunch,45)
        XCTAssertEqual(revised.walk,85)
        XCTAssertEqual(revised.breaks[3],plan.breaks[3])
        XCTAssertEqual(revised.breaks[9],0)
        XCTAssertEqual(revised.breaks[7],0)
        XCTAssertEqual(schedule.revisedReturn,960)
        XCTAssertEqual(plan.finish - revised.finish,25)
        XCTAssertTrue(TimeProposal(plan:plan,estimatedReturn:975,progress:22000,completed:[]).changes.isEmpty)
        XCTAssertTrue(TimeProposal(plan:plan,estimatedReturn:955,progress:0,completed:[]).changes.isEmpty)
    }

    func testPinOnlyIncludesPlannedPoint() throws {
        let bridge = Track.loop.stops[7]
        let group = Meeting(title:"Lunch & walk?",point:bridge.point,time:735,groupSize:3,custom:false)
        let items = try XCTUnwrap(URLComponents(url:group.link,resolvingAgainstBaseURL:false)?.queryItems)
        XCTAssertEqual(items.count,2)
        XCTAssertEqual(items.first?.value,"\(bridge.point.lat),\(bridge.point.lon)")
        XCTAssertEqual(items.last?.value,group.title)
        XCTAssertTrue(group.invitation.contains("12:15"))
    }

    @MainActor func testTurnAndRejoin() async throws {
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let turn = ride.track.stops[2].meters
        ride.preview()
        ride.previewMeters = turn - 96
        let next = try XCTUnwrap(ride.turnCue)
        XCTAssertTrue(next.right)
        XCTAssertEqual(next.street,"Magermansdreef")
        XCTAssertEqual(next.distance,96,accuracy:1)
        ride.mode = .live
        ride.position = Geo(51.18288,3.601905)
        ride.workout.progress = turn
        ride.lastFix = Date()
        ride.deviation = 128
        ride.navigator.update(ride)
        for _ in 0..<200 where ride.navigator.calculating { try await Task.sleep(for:.milliseconds(20)) }
        let back = try XCTUnwrap(ride.navigator.rejoin)
        XCTAssertTrue(back.length > 70)
        XCTAssertLessThan(back.points.last!.meters(to:ride.track.at(turn+100)),45)
        ride.deviation = 10
        ride.navigator.update(ride)
        XCTAssertNil(ride.navigator.rejoin)

        // A late result must never put the detour back on a paused map.
        ride.deviation = 128
        ride.navigator.update(ride)
        XCTAssertTrue(ride.navigator.calculating)
        ride.navigator.dismissed.insert(7)
        ride.pause()
        XCTAssertFalse(ride.navigator.calculating)
        XCTAssertFalse(ride.navigator.attempted)
        XCTAssertTrue(ride.navigator.dismissed.contains(7))
        try await Task.sleep(for:.milliseconds(200))
        XCTAssertNil(ride.navigator.rejoin)
        XCTAssertNil(ride.turnCue)
        XCTAssertNil(ride.upcomingDiscovery)
    }

    @MainActor func testPhotoSkipNeverMarksVisit() {
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        ride.preview()
        let bridge = ride.track.stops[7]
        ride.previewMeters = bridge.meters - 350
        XCTAssertEqual(ride.upcomingDiscovery?.id,7)
        ride.navigator.dismissed.insert(7)
        XCTAssertNil(ride.upcomingDiscovery)
        XCTAssertFalse(ride.visited.contains(7))
        XCTAssertEqual(ride.plan.stop(7),10)
        XCTAssertFalse(GuideIndex.local.near(ParkData.center).isEmpty)
    }

    @MainActor func testPowerDoesNotFilterWalking() {
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let gps = CLLocationManager()
        let previous = ride.navigator.saver
        defer { ride.navigator.saver = previous }
        ride.navigator.saver = true
        ride.mode = .live
        ride.navigator.applyPower(gps,ride)
        XCTAssertEqual(gps.distanceFilter,5)
        ride.autoStopped = true
        ride.navigator.applyPower(gps,ride)
        XCTAssertEqual(gps.distanceFilter,10)
        ride.mode = .walking
        ride.navigator.applyPower(gps,ride)
        XCTAssertEqual(gps.distanceFilter,kCLDistanceFilterNone)
    }

    @MainActor func testWalkOverrunPreservesUpcomingLunch() {
        let ride = Ride(testFile:URL.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let original = UserDefaults.standard.data(forKey:"plan")
        defer { UserDefaults.standard.set(original,forKey:"plan") }
        ride.plan.lunchFirst = false
        ride.start()
        let here = ride.track.stops[12]
        ride.workout.progress = here.meters
        ride.workout.arrived[12] = Date().addingTimeInterval(-85*60)
        ride.walk(stopID:12)
        let rideTime = ride.plan.rideMinutes(ride.track.length-here.meters)
        let expected = belgianMinute(ride.now) + rideTime + ride.plan.lunch
        XCTAssertEqual(ride.eta(ride.track.stops.last!),expected)
        ride.plan.returnBy = expected
        XCTAssertEqual(ride.proposal.changes.first?.after,45)
        XCTAssertEqual(ride.proposal.revisedReturn,expected)
    }
}
