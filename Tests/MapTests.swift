import XCTest
@testable import HetLeen

final class MapTests: XCTestCase {
    func testOfflineCoverage() throws {
        let packed = MapPack.all()
        XCTAssertTrue(Set(["Eeklo","Gent","Mechelen"]).isSubset(of:Set(packed.map(\.name))))
        let home = try XCTUnwrap(packed.first { $0.name == "Eeklo" })
        XCTAssertFalse(home.removable)
        for track in [Track.loop,ParkData.approach,try XCTUnwrap(ParkData.walk)] {
            XCTAssertTrue(track.points.allSatisfy(home.contains))
        }
        XCTAssertFalse(home.contains(Geo(51.0277,4.4817)))
        XCTAssertTrue(packed.contains { $0.contains(Geo(51.0277,4.4817)) })
    }

    func testRejectsTruncatedFilesAndOutOfBoundsOffsets() throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pmtiles")
        defer { try? FileManager.default.removeItem(at:url) }
        let sample = try Data(contentsOf:resource("Eeklo.pmtiles"))
        try sample.prefix(126).write(to:url)
        XCTAssertThrowsError(try MapPack(url))
        try sample.prefix(130).write(to:url)
        XCTAssertThrowsError(try MapPack(url))
        var bad = sample
        bad.replaceSubrange(56..<64,with:Array(repeating:UInt8(255),count:8))
        try bad.write(to:url)
        XCTAssertThrowsError(try MapPack(url))
    }

    @MainActor func testInstallLocalPackAndRejectDuplicate() async throws {
        let temp = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".pmtiles")
        let target = MapPack.directory.appendingPathComponent(temp.lastPathComponent)
        try FileManager.default.copyItem(at:resource("Eeklo.pmtiles"),to:temp)
        defer {
            try? FileManager.default.removeItem(at:temp)
            try? FileManager.default.removeItem(at:target)
        }
        try await MapPack.install(temp)
        let pack = try XCTUnwrap(MapPack.all().first { $0.id == temp.lastPathComponent })
        XCTAssertTrue(pack.removable)
        do { try await MapPack.install(temp); XCTFail("An existing pack was replaced") }
        catch MapPack.Problem.duplicate {}
        do { try await MapPack.install(URL(string:"http://example.invalid/map.pmtiles")!); XCTFail("Unencrypted URL accepted") }
        catch MapPack.Problem.address {}
    }

    func testEachThemeUsesLocalSourcesAndOptionalLayers() throws {
        let packs = MapPack.all()
        for theme in MapTheme.allCases {
            for extra in [true,false] {
                let style = VectorStyle(theme:theme,networks:true,surfaces:extra,trails:extra,amenities:true,version:0)
                let url = try style.write(packs:packs)
                defer { try? FileManager.default.removeItem(at:url) }
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any])
                XCTAssertTrue((json["glyphs"] as? String)?.hasPrefix("file://") == true)
                let sources = try XCTUnwrap(json["sources"] as? [String:[String:String]])
                XCTAssertEqual(sources.count,packs.count)
                for source in sources.values { XCTAssertTrue(source["url"]?.hasPrefix("pmtiles://file://") == true) }
                let layers = try XCTUnwrap(json["layers"] as? [[String:Any]])
                let ids = layers.compactMap{$0["id"] as? String}
                XCTAssertEqual(Set(ids).count, layers.count)
                XCTAssertEqual(ids.contains("area-0-gravel"),extra)
                XCTAssertEqual(ids.contains("area-0-walk-net"),extra)
                XCTAssertTrue(ids.contains("area-0-bike-net"))
            }
        }
    }

    func testCycleHighwaysAndOtherNetworksToggleIndependently() throws {
        typealias JSON = [String:Any]
        let pack = try XCTUnwrap(MapPack.all().first { $0.name == "Mechelen" })
        for theme in MapTheme.allCases {
            for (highways, networks) in [(true,true), (true,false), (false,true), (false,false)] {
                let style = VectorStyle(theme:theme, networks:networks, surfaces:true, trails:true,
                                        amenities:false, version:0, highways:highways)
                let url = try style.write(packs:[pack])
                defer { try? FileManager.default.removeItem(at:url) }
                let spec = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? JSON)
                let layers = try XCTUnwrap(spec["layers"] as? [JSON])
                func layer(_ key: String) -> JSON? {
                    layers.first { ($0["id"] as? String) == "area-0-" + key }
                }
                XCTAssertEqual(layer("bike-net") != nil, networks)
                XCTAssertEqual(layer("junctions-ref") != nil, networks)
                XCTAssertNotNil(layer("walk-net"))
                XCTAssertNotNil(layer("access"))
                for suffix in ["-rim", "", "-ref"] {
                    XCTAssertEqual(layer("f-highway" + suffix) != nil, highways)
                }
                guard highways else { continue }
                let line = try XCTUnwrap(layer("f-highway"))
                let rim = try XCTUnwrap(layer("f-highway-rim"))
                let ref = try XCTUnwrap(layer("f-highway-ref"))
                let layout = try XCTUnwrap(ref["layout"] as? JSON)
                XCTAssertEqual(layout["text-field"] as? String, "{ref}")
                XCTAssertEqual(layout["text-font"] as? [String], ["Noto"])
                let paint = try XCTUnwrap(line["paint"] as? JSON)
                XCTAssertEqual(paint["line-color"] as? String, theme == .night ? "#69C7FF" : "#0874BA")
                let filter = try XCTUnwrap(line["filter"] as? NSArray)
                for component in [line,rim,ref] {
                    XCTAssertEqual(component["source-layer"] as? String, "routes")
                    XCTAssertEqual(component["filter"] as? NSArray, filter)
                }
            }
        }
    }

    @MainActor func testActivityKeepsParkingAndCyclingSeparate() {
        let draft = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:draft) }
        let ride = Ride(testFile:draft)
        ride.start()
        ride.workout.progress = Track.loop.stops[12].meters
        ride.lastFix = Date(); ride.position = ParkData.pois[4].point; ride.accuracy = 6
        XCTAssertEqual(ride.bannerState.icon,"bicycle")
        ride.walk()
        XCTAssertEqual(ride.bannerState.icon,"figure.walk")
        XCTAssertNotNil(ride.bike)
        ride.pause()
        XCTAssertTrue(ride.bannerState.paused)
        ride.resume()
        XCTAssertEqual(ride.bannerState.icon,"figure.walk")
        ride.resumeCycling()
        XCTAssertEqual(ride.bannerState.icon,"bicycle")
        XCTAssertNil(ride.bike)
    }
}
