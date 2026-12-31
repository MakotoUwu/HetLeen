import XCTest
@testable import HetLeen

final class RouteLibraryTests: XCTestCase {
    @MainActor func testMapReceivesNativeGestureCallbacks() {
        XCTAssertTrue(Atlas.instancesRespond(to:NSSelectorFromString("mapView:regionWillChangeWithReason:animated:")))
        XCTAssertTrue(Atlas.instancesRespond(to:NSSelectorFromString("mapView:regionDidChangeWithReason:animated:")))
    }

    func testSummaryCacheAndPreviewUpdateAfterEdits() throws {
        var trip = try TripLibrary.copyOfGuide()
        defer { try? TripLibrary.remove(trip.id) }
        try TripLibrary.save(trip)
        func summary() throws -> TripLibrary.Summary {
            try XCTUnwrap(TripLibrary.summaries().first { $0.id == trip.id })
        }
        XCTAssertEqual(try summary().walkCount,1)
        XCTAssertTrue(try summary().offline)
        XCTAssertGreaterThan(try summary().walkLength,1000)
        trip.title = "A second stop"
        try trip.update(TripStop(title:"Wildflowers",meters:100,minutes:15,freeWalk:true))
        try TripLibrary.save(trip)
        XCTAssertTrue(try summary().keywords.contains("Wildflowers"))
        XCTAssertEqual(try summary().walkCount,2)
        XCTAssertEqual(try summary().outline.walks.count,2)
        XCTAssertEqual(try summary().minutes,trip.endOfDay-trip.departure)
        XCTAssertEqual(try summary().title,trip.title)
        let longWalk = try Track(points:[trip.track.at(300),Geo(51.18,3.9)])
        XCTAssertFalse(MapPack.covers(trip.track,walks:[longWalk],in:MapPack.all()))
    }

    func testArrowCacheSkipsGapsAndKeepsExactAnchors() throws {
        let route = try Track(segments:[[Geo(51,3),Geo(51+450/111195.0,3)],
                                        [Geo(52,4),Geo(52.02,4)]])
        var cache = ArrowCache()
        let first = cache.visible(on:route,progress:0,zoom:14)
        let later = cache.visible(on:route,progress:730,zoom:14)
        XCTAssertEqual(first.map(\.point),later.map(\.point))
        XCTAssertEqual(first.first?.point,route.at(900))
        let closer = cache.visible(on:route,progress:730,zoom:17.5)
        XCTAssertGreaterThan(closer.count,first.count)
        XCTAssertTrue(closer.contains { $0.point == route.at(900) })
    }

    func testSpatialSearchMatchesExhaustiveSearch() throws {
        let curve = (0..<420).map { i -> Geo in
            let a = Double(i) * 0.027
            return Geo(51.02 + 0.04*sin(a*2), 3.56 + 0.08*sin(a))
        }
        let route = try Track(segments:[Array(curve[0..<155]),[Geo(51.0,3.57)],Array(curve[160...])])
        for i in 0...140 {
            let p = Geo(51.08-Double(i%11)*0.011,3.55+0.1*cos(Double(i)))
            let near:Double? = i.isMultiple(of:2) ? Double(i)*100 : nil
            let east = 111195*cos(p.lat * .pi/180)
            var score = Double.infinity, result = -1.0
            for j in 0..<(route.points.count-1) where !route.isGap(before:j+1) {
                let a = route.points[j], b = route.points[j+1]
                let x = (b.lon-a.lon)*east, y = (b.lat-a.lat)*111195
                let u = (p.lon-a.lon)*east, v = (p.lat-a.lat)*111195
                let f = min(1,max(0,(u*x+v*y)/max(0.00001,x*x+y*y)))
                let m = route.chain[j]+f*(route.chain[j+1]-route.chain[j])
                let cost = hypot(u-f*x,v-f*y)+(near.map { min(65,abs(m-$0)*0.02) } ?? 0)
                if cost < score { score = cost; result = m }
            }
            XCTAssertEqual(route.match(p,near:near).meters,result,accuracy:0.000001)
        }
    }

    func testMixedFileThroughFilesIntegration() throws {
        let trip = try TripLibrary.copyOfGuide()
        let file = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString+".gpx")
        defer { try? FileManager.default.removeItem(at:file) }
        try trip.mixedGPX().write(to:file)
        let copy = try TripLibrary.loadFile(file)
        XCTAssertEqual(copy.track.segments,trip.track.segments)
        XCTAssertEqual(copy.stops.count,trip.stops.count)
        XCTAssertEqual(copy.stops[12].walk?.segments,trip.stops[12].walk?.segments)
        XCTAssertThrowsError(try TripLibrary.loadTrack(file))
    }
}
