import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import HetLeen

final class TripTests: XCTestCase {
    private func example() throws -> Trip {
        let track = try Track(segments:[[Geo(51,3),Geo(51.01,3)], [Geo(51.1,3)], [Geo(52,3),Geo(52.01,3)]])
        let walk = try Track(points:[track.at(300),track.at(400),track.at(300)])
        let stop = TripStop(title:"Forest",note:"Meet by the water",meters:300,minutes:25,walk:walk)
        return try Trip(title:"Day out",track:track,stops:[stop],departure:600,pace:12)
    }

    func testEditableStopsOrderedByDistanceAndTime() throws {
        var trip = try example()
        XCTAssertEqual(trip.track.length,2223.9,accuracy:0.1)
        XCTAssertEqual(trip.finish,636)
        var stop = TripStop(title:"Lookout",meters:1800,minutes:10)
        try trip.update(stop)
        XCTAssertEqual(trip.finish,646)
        XCTAssertEqual(trip.stops[2].id,stop.id)
        stop.meters = 200
        try trip.update(stop)
        XCTAssertEqual(trip.stops[1].id,stop.id)
        XCTAssertEqual(trip.track.stops[1].point,trip.track.at(200))
        XCTAssertEqual(trip.track.stops.map(\.id),[0,1,2,3])
        XCTAssertEqual(trip.track.stops[1].title,"Lookout")
        try trip.removeStop(stop.id)
        XCTAssertEqual(trip.finish,636)
        XCTAssertEqual(trip.track.stops.map(\.id),[0,1,2])
        XCTAssertEqual(trip.track.stops[1].title,"Forest")
    }

    func testInvalidEditKeepsOriginalTrip() throws {
        var trip = try example()
        XCTAssertThrowsError(try trip.update(TripStop(title:"Duplicate",meters:300)))
        XCTAssertThrowsError(try trip.update(TripStop(title:" ",meters:100)))
        XCTAssertThrowsError(try trip.update(TripStop(title:"Invalid",meters:.infinity)))
        XCTAssertThrowsError(try trip.update(TripStop(title:"Invalid",meters:100,minutes:-5)))
        XCTAssertThrowsError(try trip.removeStop(trip.stops[0].id))
        XCTAssertEqual(trip.stops.count,3)
        XCTAssertEqual(trip.stops[1].title,"Forest")
    }

    func testShareUsesNewIdentityAndOnlyPlanFields() throws {
        let trip = try example()
        let data = try trip.data()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with:data) as? [String:Any])
        XCTAssertEqual(Set(object.keys),["version","segments","stops","title","id","departure","pace","returnBy"])
        let reopened = try Trip.imported(data)
        XCTAssertNotEqual(reopened.id,trip.id)
        XCTAssertNotEqual(reopened.stops[1].id,trip.stops[1].id)
        XCTAssertEqual(reopened.stops[1].note,"Meet by the water")
        XCTAssertEqual(reopened.track.segments,trip.track.segments)
        XCTAssertEqual(reopened.stops[1].walk?.segments,trip.stops[1].walk?.segments)
        XCTAssertEqual(reopened.finish,trip.finish)
    }

    func testRejectCorruptOrUnsupportedFile() throws {
        let original = try example()
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with:original.data()) as? [String:Any])
        object["version"] = 77
        XCTAssertThrowsError(try Trip.imported(JSONSerialization.data(withJSONObject:object)))
        object["version"] = 1
        object["pace"] = 0
        XCTAssertThrowsError(try Trip.imported(JSONSerialization.data(withJSONObject:object)))
        object["pace"] = 15
        object["segments"] = [[["lat":101,"lon":3],["lat":51,"lon":3]]]
        XCTAssertThrowsError(try Trip.imported(JSONSerialization.data(withJSONObject:object)))
        XCTAssertThrowsError(try TripPhoto.prepare(Data("corrupt".utf8)))
    }

    func testPhotoLosesEmbeddedLocationBeforeSharing() throws {
        let color = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(data:nil,width:40,height:40,bitsPerComponent:8,bytesPerRow:160,
                                          space:color,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let bytes = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(bytes,UTType.jpeg.identifier as CFString,1,nil))
        let gps:[CFString:Any] = [kCGImagePropertyGPSLatitude:51.5,kCGImagePropertyGPSLatitudeRef:"N"]
        CGImageDestinationAddImage(dest,image,[kCGImagePropertyGPSDictionary:gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        func properties(_ data: Data) throws -> [CFString:Any] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData,nil))
            return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any])
        }
        XCTAssertNotNil(try properties(bytes as Data)[kCGImagePropertyGPSDictionary])
        let safe = try TripPhoto.prepare(bytes as Data)
        XCTAssertNil(try properties(safe)[kCGImagePropertyGPSDictionary])
    }

    func testLocalLibraryAndGPXReopen() throws {
        let trip = try example()
        try TripLibrary.save(trip)
        defer { try? TripLibrary.remove(trip.id) }
        XCTAssertTrue(try TripLibrary.summaries().contains { $0.id == trip.id })
        XCTAssertEqual(try TripLibrary.read(trip.id).id,trip.id)
        XCTAssertNotEqual(try TripLibrary.loadFile(TripLibrary.url(trip.id)).id,trip.id)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".gpx")
        try trip.track.gpx(title:"Weekend & friends").write(to:file)
        defer { try? FileManager.default.removeItem(at:file) }
        let imported = try TripLibrary.loadFile(file)
        XCTAssertEqual(imported.track.segments,trip.track.segments)
        XCTAssertEqual(imported.track.length,trip.track.length,accuracy:0.01)
    }

    func testGuideCopyIncludesWalkAndTiming() throws {
        let trip = try TripLibrary.copyOfGuide()
        XCTAssertEqual(trip.track.segments,Track.loop.segments)
        XCTAssertEqual(trip.stops.count,15)
        XCTAssertEqual(trip.finish,Plan().finish)
        XCTAssertNotNil(trip.stops[12].walk)
        XCTAssertEqual(trip.stops[12].minutes,Plan().stop(12))
        XCTAssertNil(trip.stops[12].photo)
        var adjusted = Plan()
        adjusted.departure = 510
        adjusted.skipWalk = true
        let copy = try TripLibrary.copyOfGuide(plan:adjusted)
        XCTAssertEqual(copy.finish,adjusted.finish)
        XCTAssertNil(copy.stops[12].walk)
    }
}
