import XCTest
@testable import HetLeen

final class RideBreakTests: XCTestCase {
    private func location(_ meters: Double) -> Geo { Geo(51 + meters / 111195, 3) }
    private func date(_ second: Int) -> Date { Date(timeIntervalSinceReferenceDate:Double(second)) }

    func testShortSignalsAndMovingFixesDoNotCountAsBreaks() {
        var log = BreakLog()
        for second in [0, 30, 60, 89] {
            log.observe(location(0), at:date(second), accuracy:5, speed:0)
        }
        for second in 90...130 {
            log.observe(location(0), at:date(second), accuracy:5, speed:3)
        }
        log.end()
        XCTAssertTrue(log.breaks(near:[]).isEmpty)
    }

    func testStationaryJitterProducesOneNamedBreakAtLastReliableFix() throws {
        var log = BreakLog()
        for second in stride(from:0, through:90, by:15) {
            log.observe(location(second.isMultiple(of:30) ? -3 : 3),
                        at:date(second), accuracy:6, speed:0.12)
        }
        let stops = [
            Checkpoint(id:1,number:2,point:location(40),meters:200,customTitle:"Canal"),
            Checkpoint(id:2,number:3,point:location(7),meters:233,customTitle:"Café")
        ]
        let pending = try XCTUnwrap(log.breaks(near:stops).first)
        XCTAssertEqual(pending.start,date(0))
        XCTAssertEqual(pending.duration,90)
        XCTAssertLessThan(pending.point.meters(to:location(0)),1)
        XCTAssertEqual(pending.name,"Café")
        log.observe(location(0),at:date(45),accuracy:5,speed:4)
        log.observe(location(10),at:date(110),accuracy:5,speed:4)
        log.end()
        XCTAssertEqual(log.breaks(near:stops),[pending])
        XCTAssertNil(log.breaks(near:[]).first?.name)
    }

    func testNoInventedStopAcrossSignalLossOrUnreliableFixes() {
        var log = BreakLog()
        for second in [0,30,60,75,90,105,120,150,180] {
            let poor = (75...105).contains(second)
            log.observe(location(0),at:date(second),accuracy:poor ? 32 : 4,speed:0)
        }
        XCTAssertTrue(log.breaks(near:[]).isEmpty)
    }

    func testSlowMovementWithNoReportedSpeedDoesNotDragTheAnchor() {
        var log = BreakLog()
        for second in 0...240 {
            log.observe(location(Double(second)*0.5),at:date(second),accuracy:4,speed:-1)
        }
        XCTAssertTrue(log.breaks(near:[]).isEmpty)
    }

    func testWalkingBoundaryAndDraftRestoreKeepBreaksDistinct() throws {
        var log = BreakLog()
        for second in [0,35,70,105] {
            log.observe(location(0),at:date(second),accuracy:6,speed:-1)
        }
        log.end()
        log.observe(location(0),at:date(125),accuracy:6,speed:0)
        log.observe(location(0),at:date(160),accuracy:6,speed:0)
        let data = try JSONEncoder().encode(log)
        var restored = try JSONDecoder().decode(BreakLog.self,from:data)
        for second in [195,225] {
            restored.observe(location(0),at:date(second),accuracy:6,speed:0)
        }
        let distant = Checkpoint(id:1,number:2,point:location(100),meters:100,customTitle:"Remote")
        let breaks = restored.breaks(near:[distant])
        XCTAssertEqual(breaks.map(\.id),[0,1])
        XCTAssertEqual(breaks.map(\.duration),[105,100])
        XCTAssertTrue(breaks.allSatisfy { $0.name == nil })
    }
}
