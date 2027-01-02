import SwiftData
import XCTest
@testable import HetLeen

// The store on an existing installation may predate walking recordings.
// Keep this fixture independent of changes to the current SavedRide schema.
enum RideHistoryV12 {
    @Model final class SavedRide {
        var date: Date
        var end: Date
        var distance: Double
        var moving: Double
        var gain: Double
        @Attribute(.externalStorage) var recording: Data
        var title: String?

        init(gpx: Data) {
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            date = start
            end = start.addingTimeInterval(2700)
            distance = 12500
            moving = 2570
            gain = 44
            recording = gpx
            title = "Canal ride"
        }
    }
}

final class MemoryReplayTests: XCTestCase {
    @MainActor func testUpgradeFrom12PreservesRideAndGPXOnDisk() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("history.store")
        let recording = Track.loop.gpx(title: "Canal ride")
        try autoreleasepool {
            let old = try ModelContainer(for: RideHistoryV12.SavedRide.self,
                                         configurations: ModelConfiguration(url: url))
            let context = ModelContext(old)
            context.insert(RideHistoryV12.SavedRide(gpx: recording))
            try context.save()
        }
        let current = try ModelContainer(for: SavedRide.self, configurations: ModelConfiguration(url: url))
        let history = try ModelContext(current).fetch(FetchDescriptor<SavedRide>())
        XCTAssertEqual(history.count, 1)
        let ride = try XCTUnwrap(history.first)
        XCTAssertEqual(ride.title, "Canal ride")
        XCTAssertEqual(ride.distance, 12500)
        XCTAssertEqual(ride.recording, recording)
        XCTAssertNil(ride.walkGPX)
        XCTAssertNil(ride.walkingDistance)
        let replay = try MemoryReplay(ride: ride.recording, walking: ride.walkGPX)
        XCTAssertEqual(replay.length, Track.loop.length, accuracy: 0.01)
    }

    func testRideWalkRideUsesTimestampsAndSkipsRecordingGaps() throws {
        func sample(_ p: Geo, _ time: Int, _ newSegment: Bool = false) -> Sample {
            Sample(point:p,time:Date(timeIntervalSince1970:Double(time)),elevation:nil,newSegment:newSegment)
        }
        let a = Geo(51.00,3), b = Geo(51.01,3), c = Geo(51.02,3)
        let d = Geo(51.55,3), e = Geo(51.56,3)
        let recording = Workout.gpx([sample(a,1,true),sample(b,100),sample(d,400,true),sample(e,500)],title:"Ride")
        let walk = Workout.gpx([sample(b,200,true),sample(c,300)],title:"Walk", walking:true)
        let replay = try MemoryReplay(ride:recording, walking:walk)
        XCTAssertEqual(replay.length,3335.85,accuracy:0.1)
        XCTAssertEqual(replay.frame(-1).point,a)
        let halfway = replay.frame(0.5)
        XCTAssertTrue(halfway.walking)
        XCTAssertEqual(halfway.bikeMeters,1111.95,accuracy:0.1)
        XCTAssertEqual(halfway.walkMeters,555.975,accuracy:0.1)
        XCTAssertEqual(halfway.point.lat,51.015,accuracy:0.000001)
        XCTAssertFalse(replay.frame(0.8).walking)
        XCTAssertGreaterThan(replay.frame(0.8).point.lat,d.lat)
        XCTAssertEqual(replay.frame(2).point,e)
        XCTAssertEqual(replay.frame(1).walkMeters,1111.95,accuracy:0.1)
    }

    func testPhotosUseOnlyRecordedVisitsAndRespectDirection() throws {
        let loop = Track.loop
        let ride = try Track(segments:[[loop.stops[12].point,loop.stops[11].point],
                                       [loop.stops[3].point,loop.stops[2].point]])
        let replay = try MemoryReplay(ride:ride.gpx(title:"A partial ride"), walking:nil)
        XCTAssertEqual(replay.stops.map(\.id),[12,3])
        let last = try XCTUnwrap(replay.stops.last)
        XCTAssertLessThan(replay.frame(replay.fraction(at:last)).point.meters(to:last.point),0.1)
        XCTAssertEqual(replay.frame(1).walkMeters,0)
    }

    @MainActor func testWalkBeforeCyclingHasAReplayAndAnExportableTrack() throws {
        let start = Date(timeIntervalSince1970:1_700_000_000)
        let park = Geo(51,3), pond = Geo(51.0001,3)
        var workout = Workout()
        workout.started = start
        workout.record(park,at:start,accuracy:3,speed:0,elevation:nil)
        var walk = WalkLog()
        walk.begin(at:park,time:start)
        XCTAssertTrue(walk.record(pond,at:start.addingTimeInterval(10),accuracy:3,speed:1))
        workout.walks = walk
        XCTAssertTrue(workout.canSave)
        let saved = SavedRide(workout,end:start.addingTimeInterval(12))
        XCTAssertTrue(saved.walkingOnly)
        XCTAssertThrowsError(try GPX.read(saved.recording))
        let path = try XCTUnwrap(saved.walkGPX)
        XCTAssertEqual(try GPX.readWalking(path).points,[park,pond])
        let replay = try MemoryReplay(ride:saved.recording,walking:path)
        XCTAssertNil(replay.bike)
        XCTAssertEqual(replay.origin,park)
        XCTAssertTrue(replay.stops.isEmpty)
        XCTAssertEqual(replay.frame(0).point,park)
        XCTAssertTrue(replay.frame(0.5).walking)
        XCTAssertEqual(replay.frame(0.5).walkMeters,walk.total/2,accuracy:0.01)
        XCTAssertEqual(replay.frame(1).bikeMeters,0)
        XCTAssertEqual(replay.frame(1).point,pond)
    }

    func testLandmarkAtEndOfCyclingLegSeeksBeforeTheWalk() throws {
        let loop = Track.loop
        let park = loop.stops[12].point
        let next = loop.stops[3].point
        func fix(_ point:Geo, _ second:Int, gap:Bool = false) -> Sample {
            Sample(point:point,time:Date(timeIntervalSince1970:Double(second)),elevation:nil,newSegment:gap)
        }
        let bike = Workout.gpx([fix(loop.stops[11].point,1),fix(park,100),
                                fix(next,500,gap:true),fix(loop.stops[4].point,600)],title:"Ride")
        let walk = Workout.gpx([fix(park,101),fix(Geo(park.lat+0.001,park.lon),300)],title:"Walk",walking:true)
        let replay = try MemoryReplay(ride:bike,walking:walk)
        let before = try XCTUnwrap(replay.stops.first { $0.id == 12 })
        let after = try XCTUnwrap(replay.stops.first { $0.id == 3 })
        let arrival = replay.frame(replay.fraction(at:before))
        XCTAssertLessThan(arrival.point.meters(to:park),0.01)
        XCTAssertEqual(arrival.walkMeters,0)
        let departure = replay.frame(replay.fraction(at:after))
        XCTAssertLessThan(departure.point.meters(to:next),0.01)
        XCTAssertGreaterThan(departure.walkMeters,100)
    }

    func testOlderRecordingsAndInvalidWalkStillReplay() throws {
        let loop = Track.loop
        let recording = loop.gpx(title:"Het Leen")
        let replay = try MemoryReplay(ride:recording, walking:Data())
        XCTAssertEqual(replay.length,loop.length,accuracy:0.01)
        XCTAssertEqual(replay.stops.map(\.id),Checkpoint.highlights)
        XCTAssertFalse(replay.frame(0.5).walking)
        XCTAssertThrowsError(try MemoryReplay(ride:Data(),walking:nil))
    }

    func testUntimedSegmentsRemainInFileOrder() throws {
        let a = Geo(51.00,3), b = Geo(51.01,3), c = Geo(51.02,3)
        let ride = try Track(segments:[[a,b],[b,c]])
        let walk = try Track(points:[c,b])
        let replay = try MemoryReplay(ride:ride.gpx(title:"Ride"),walking:walk.gpx(title:"Walk"))
        XCTAssertFalse(replay.frame(0.55).walking)
        XCTAssertTrue(replay.frame(0.85).walking)
        XCTAssertEqual(replay.frame(1).point,b)
    }
}
