import ImageIO
import SwiftData
import XCTest
@testable import HetLeen

final class RecapJournalTests: XCTestCase {
    func testImportDownsamplesAndDeduplicatesWithinOneStop() throws {
        let image = try Data(contentsOf:resource("forest.jpg"))
        var album = try RideAlbum(data:nil)
        try album.add(image,to:3)
        try album.add(image,to:3)
        try album.add(image,to:7)
        XCTAssertEqual(album.photos.map(\.moment),[3,7])
        let first = try XCTUnwrap(album.photos.first)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(first.jpeg as CFData,nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any])
        XCTAssertLessThanOrEqual(try XCTUnwrap(props[kCGImagePropertyPixelWidth] as? Int),1280)
        XCTAssertLessThanOrEqual(try XCTUnwrap(props[kCGImagePropertyPixelHeight] as? Int),1280)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        XCTAssertTrue(first.jpeg.starts(with:[0xff,0xd8]))
        XCTAssertThrowsError(try album.add(Data([0,1,2]),to:3))
        let recovered = try RideAlbum(data:album.data())
        XCTAssertEqual(recovered.photos.map(\.id),album.photos.map(\.id))
        XCTAssertEqual(recovered.photos.first?.jpeg,first.jpeg)
        XCTAssertThrowsError(try RideAlbum(data:Data([1,2,3])))
    }

    @MainActor func testJournalSurvivesRelaunchAndRemovalLeavesGPXIntact() throws {
        let folder = URL.temporaryDirectory.appending(path:UUID().uuidString,directoryHint:.isDirectory)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let url = folder.appendingPathComponent("Ride.store")
        let workout = Workout()
        let original = workout.gpx()
        try autoreleasepool {
            let store = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(url:url))
            let context = ModelContext(store)
            let ride = SavedRide(workout,end:Date())
            var album = RideAlbum()
            try album.add(Data(contentsOf:resource("lieve.jpg")),to:RideAlbum.wholeRide)
            try album.add(Data(contentsOf:resource("park.jpg")),to:12)
            XCTAssertThrowsError(try RideAlbum.commit(album.data(),to:ride))
            XCTAssertNil(ride.journal)
            context.insert(ride)
            try context.save()
            try RideAlbum.commit(album.data(),to:ride)
        }
        let reopened = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(url:url))
        let context = ModelContext(reopened)
        let ride = try XCTUnwrap(try context.fetch(FetchDescriptor<SavedRide>()).first)
        var album = try RideAlbum(data:ride.journal)
        XCTAssertEqual(album.photos.map(\.moment),[RideAlbum.wholeRide,12])
        XCTAssertEqual(ride.recording,original)
        let ids = album.photos.map(\.id)
        for id in ids {
            album.remove(id)
            try RideAlbum.commit(album.data(),to:ride)
        }
        XCTAssertNil(ride.journal)
        XCTAssertEqual(ride.recording,original)
    }
}
