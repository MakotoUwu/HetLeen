import XCTest
@testable import HetLeen

final class BuilderTests: XCTestCase {
    private let start = Geo(51.176452,3.581555)
    private let park = Geo(51.167095,3.573513)
    private let dam = Geo(51.1726,3.585655)
    private let pond = Geo(51.16460,3.57366)

    func testAllBundledGraphsSupportCyclingAndWalking() throws {
        for (name, a, b) in [
            ("Eeklo",start,park), ("Gent",Geo(51.051,3.726),Geo(51.045,3.716)),
            ("Mechelen",Geo(51.026,4.48),Geo(51.031,4.474))
        ] {
            let graph = try BuilderGraph.load(name)
            let pack = try XCTUnwrap(MapPack.all().first { $0.name == name })
            for mode in [BuilderGraph.Mode.bike,.walk] {
                let first = try graph.snap(a,mode:mode)
                let last = try graph.snap(b,mode:mode)
                let direct = try graph.route(from:first,to:last,mode:mode,preference:.direct)
                let quiet = try graph.route(from:first,to:last,mode:mode,preference:.quiet)
                let scenic = try graph.route(from:first,to:last,mode:mode,preference:.scenic)
                XCTAssertTrue(direct.allSatisfy(pack.contains))
                XCTAssertGreaterThan(direct.count,5)
                let length = try Track(points:direct).length
                XCTAssertLessThanOrEqual(length,try Track(points:quiet).length+0.01)
                XCTAssertLessThanOrEqual(length,try Track(points:scenic).length+0.01)
            }
        }
    }

    func testWalkAndPinEditsRemainAttachedOnRepeatedPassAndGPXExport() throws {
        let graph = try BuilderGraph.load("Eeklo")
        var draft = BuilderDraft()
        for p in [start,park,dam,park,start] { try draft.place(p,graph:graph) }
        draft.activeWalk = 3
        try draft.place(pond,graph:graph)
        try draft.place(Geo(51.16530,3.57580),graph:graph)
        let first = try BuilderResult(draft,graph:graph,title:"Park",previous:BuilderResult())
        let plan = try XCTUnwrap(first.trip)
        XCTAssertTrue(plan.track.isLoop)
        XCTAssertNil(plan.stops[1].walk)
        let walk = try XCTUnwrap(plan.stops[3].walk)
        XCTAssertGreaterThan(walk.length,100)
        XCTAssertEqual(walk.points.first,walk.points.last)
        XCTAssertEqual(walk.points.first,plan.track.at(plan.stops[3].meters))
        let roundtrip = try Trip.fromGPX(plan.mixedGPX(),title:"Imported")
        XCTAssertNil(roundtrip.stops[1].walk)
        XCTAssertEqual(roundtrip.stops[3].walk?.points,walk.points)

        try draft.place(Geo(51.16531,3.57549),graph:graph,replacing:BuilderPin(stop:3,via:0))
        let moved = try BuilderResult(draft,graph:graph,title:"Park",previous:first)
        XCTAssertNotEqual(moved.walks[3]?.points,walk.points)
        XCTAssertEqual(moved.trip?.track.points,plan.track.points)
        try draft.place(start,graph:graph,replacing:BuilderPin(stop:1))
        XCTAssertThrowsError(try BuilderResult(draft,graph:graph,title:"Park",previous:moved))
        try draft.place(dam,graph:graph,replacing:BuilderPin(stop:1))
        draft.remove(BuilderPin(stop:2))
        let edited = try BuilderResult(draft,graph:graph,title:"Park",previous:moved)
        XCTAssertEqual(edited.trip?.stops[2].walk?.points,moved.walks[3]?.points)
        try draft.place(dam,graph:graph,replacing:BuilderPin(stop:2))
        draft.remove(BuilderPin(stop:1))
        let newAnchor = try BuilderResult(draft,graph:graph,title:"Park",previous:edited)
        XCTAssertEqual(newAnchor.walks[1]?.points.first,graph.point(draft.stops[1].bike))
        XCTAssertEqual(newAnchor.walks[1]?.points.last,graph.point(draft.stops[1].bike))
    }

    func testStaleNodeAndPinReferencesAreRejected() throws {
        let graph = try BuilderGraph.load("Eeklo")
        var draft = BuilderDraft()
        try draft.place(start,graph:graph)
        let stale = BuilderPin(stop:0,via:1)
        draft.remove(stale)
        XCTAssertThrowsError(try draft.place(pond,graph:graph,replacing:stale))
        draft.stops[0].walk = [Int.max]
        XCTAssertThrowsError(try BuilderResult(draft,graph:graph,title:"Old walk",previous:BuilderResult()))
        draft.stops = [.init(bike:-1)]
        XCTAssertThrowsError(try BuilderResult(draft,graph:graph,title:"Old area",previous:BuilderResult()))
        draft.remove(BuilderPin(stop:0))
        draft.remove(BuilderPin(stop:0))
        XCTAssertTrue(draft.stops.isEmpty)
    }

    func testRejoinAndRejectUnavailableRoutes() throws {
        let path = try BuilderGraph.rejoin(from:start,to:park)
        XCTAssertLessThan(try XCTUnwrap(path.first).meters(to:start),5)
        XCTAssertLessThan(try XCTUnwrap(path.last).meters(to:park),5)
        XCTAssertTrue(zip(path,path.dropFirst()).allSatisfy { $0.meters(to:$1) < 34 })
        XCTAssertThrowsError(try BuilderGraph.rejoin(from:start,to:Geo(51.052,3.72)))
        let graph = try BuilderGraph.load("Eeklo")
        XCTAssertThrowsError(try graph.snap(Geo(0,0),mode:.walk))
        XCTAssertThrowsError(try BuilderGraph(data:Data("HLB1".utf8)))
    }

    func testMappedCyclingSurfacesAcrossBearingAndDirection() throws {
        let graph = try BuilderGraph.load("Eeklo")
        // Kasteeldreef, Zonnebloemstraat and Tourwegel in the bundled extract.
        for (a,b,kind) in [
            (Geo(51.0946119,3.6099355),Geo(51.0947863,3.6096762),"cobble"),
            (Geo(51.1878822,3.5762637),Geo(51.1878432,3.5758936),"gravel"),
            (Geo(51.1063371,3.6304881),Geo(51.1060874,3.6306017),"unpaved")
        ] {
            let middle = a.interpolate(b,0.5)
            XCTAssertEqual(graph.roughSurface(at:middle,course:a.course(to:b)),kind)
            XCTAssertEqual(graph.roughSurface(at:middle,course:b.course(to:a)),kind)
            XCTAssertNil(graph.roughSurface(at:middle,course:a.course(to:b)+90))
        }
        XCTAssertNil(graph.roughSurface(at:Geo(0,0),course:0))
    }

    func testPreferencesAndOneWayAccessOnSmallNetwork() throws {
        var file = Data("HLB1".utf8)
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of:value.littleEndian) { file.append(contentsOf:$0) }
        }
        func vertex(_ lat:Int32, _ lon:Int32, _ edges:[(UInt32,UInt8)]) {
            put(lat); put(lon); put(UInt16(0)); put(UInt8(edges.count))
            for (to,flags) in edges { put(to); put(flags) }
        }
        put(UInt32(4)); put(UInt16(1)); put(UInt8(0))
        // A → B is busy and one-way for bikes. The two detours are
        // a protected gravel path via C and a longer signed cycle route via D.
        vertex(510000000,30000000,[(1,35),(2,17|128),(3,5)])
        vertex(510000000,30020000,[(0,2),(3,5)])
        vertex(510003500,30010000,[(1,17|128)])
        vertex(509994000,30010000,[(1,5),(0,5)])
        let graph = try BuilderGraph(data:file)
        let a = graph.point(0), b = graph.point(1), c = graph.point(2), d = graph.point(3)
        XCTAssertEqual(try graph.route(from:0,to:1,mode:.bike,preference:.direct),[a,b])
        XCTAssertEqual(try graph.route(from:0,to:1,mode:.bike,preference:.quiet),[a,c,b])
        XCTAssertEqual(try graph.route(from:0,to:1,mode:.bike,preference:.scenic),[a,d,b])
        XCTAssertEqual(try graph.route(from:1,to:0,mode:.bike,preference:.direct),[b,d,a])
        XCTAssertEqual(try graph.route(from:1,to:0,mode:.walk,preference:.direct),[b,a])
        XCTAssertThrowsError(try graph.route(from:0,to:2,mode:.walk,preference:.direct))
        // Near A the two paths run within a few metres of each other.
        XCTAssertNil(graph.roughSurface(at:a.interpolate(b,0.04),course:90))
        XCTAssertEqual(graph.roughSurface(at:a.interpolate(c,0.08),course:90),"gravel")
    }
}
