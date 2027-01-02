import SwiftData
import XCTest
@testable import HetLeen

// Mirrors the shipping 1.5 store. Keep this independent of the current model.
private enum History15 {
    @Model final class SavedRide {
        var date: Date
        var end: Date
        var distance: Double
        var moving: Double
        var gain: Double
        @Attribute(.externalStorage) var recording: Data
        @Attribute(.externalStorage) var walkGPX: Data?
        var walkingDistance: Double?
        var title: String?
        init(bike:Data,walk:Data) {
            let start = Date(timeIntervalSince1970:1_798_891_200)
            date = start
            end = start.addingTimeInterval(8100)
            distance = 23_450
            moving = 5900
            gain = 42
            recording = bike
            walkGPX = walk
            walkingDistance = 1650
            title = "Ride with friends"
        }
    }
}

final class RecapMigrationTests:XCTestCase {
    @MainActor func test15StoreMigratesPreservingBothTracksAndAcceptsNewPictures() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let url = folder.appendingPathComponent("Rides.store")
        let bike = Track.loop.gpx(title:"My ride")
        let walk = try XCTUnwrap(ParkData.walk).gpx(title:"Footpath")
        try autoreleasepool {
            let store = try ModelContainer(for:History15.SavedRide.self,configurations:ModelConfiguration(url:url))
            let ctx = ModelContext(store)
            ctx.insert(History15.SavedRide(bike:bike,walk:walk))
            try ctx.save()
        }
        try autoreleasepool {
            let store = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(url:url))
            let ctx = ModelContext(store)
            let ride = try XCTUnwrap(ctx.fetch(FetchDescriptor<SavedRide>()).first)
            XCTAssertEqual(ride.title,"Ride with friends")
            XCTAssertEqual(ride.moving,5900)
            XCTAssertEqual(ride.walkingDistance,1650)
            XCTAssertNil(ride.rideSummary)
            XCTAssertNil(ride.journal)
            var photos = RideAlbum()
            try photos.add(Data(contentsOf:resource("forest.jpg")),to:-1)
            try RideAlbum.commit(photos.data(),to:ride)
        }
        let store = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(url:url))
        let ctx = ModelContext(store)
        let ride = try XCTUnwrap(ctx.fetch(FetchDescriptor<SavedRide>()).first)
        XCTAssertEqual(ride.recording,bike)
        XCTAssertEqual(ride.walkGPX,walk)
        XCTAssertEqual(try RideAlbum(data:ride.journal).photos.count,1)
    }

    @MainActor func testStopAndWalkBecomeDistinctPhotoAnchors() throws {
        let start = Date(timeIntervalSince1970:1_798_891_200)
        let path = try Track(points:[Geo(51.0,3.58),Geo(51.003,3.58)])
        var day = Workout()
        day.started = start
        day.distance = 200
        day.moving = 40
        day.samples = zip([0.0,100,100,200],[0.0,20,210,230]).map { metres,seconds in
            Sample(point:path.at(metres),time:start.addingTimeInterval(seconds),elevation:nil,newSegment:seconds == 0 || seconds == 210)
        }
        day.breakLog = BreakLog()
        for seconds in stride(from:20.0,through:170,by:10) {
            day.breakLog?.observe(path.at(100),at:start.addingTimeInterval(seconds),accuracy:3,speed:0)
        }
        var walk = WalkLog()
        walk.begin(at:path.at(100),time:start.addingTimeInterval(180))
        XCTAssertTrue(walk.record(path.at(120),at:start.addingTimeInterval(200),accuracy:3,speed:1))
        day.walks = walk
        let saved = SavedRide(day,end:start.addingTimeInterval(230),checkpoints:path.stops)
        let summary = try XCTUnwrap(saved.rideSummary)
        XCTAssertEqual(summary.walking,20)
        XCTAssertEqual(summary.stopped,150)
        XCTAssertEqual(summary.stops.count,1)
        XCTAssertEqual(summary.moments.map(\.kind),[.stop,.walk])
        XCTAssertEqual(summary.moments[0].fraction,100.0/220,accuracy:0.005)
        XCTAssertEqual(Set(summary.moments.map(\.id)).count,2)
        XCTAssertNil(saved.journal)
    }
}
