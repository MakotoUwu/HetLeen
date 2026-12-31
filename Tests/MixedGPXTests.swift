import XCTest
@testable import HetLeen

final class MixedGPXTests: XCTestCase {
    private let ride = """
        <trk><type>Cycling</type><trkseg>
        <trkpt lat="51" lon="3"/><trkpt lat="51.01" lon="3"/>
        </trkseg></trk>
        """
    private let walk = """
        <trk><name>Pond &amp; tower</name><type> HIKING </type><trkseg>
        <trkpt lat="51.005" lon="3"/><trkpt lat="51.005" lon="3.003"/>
        <trkpt lat="51.005" lon="3"/></trkseg></trk>
        """

    private func document(_ body: String) -> Data {
        Data((GPX.header + body + "</gpx>").utf8)
    }

    func testSplitTypedTracksAndKeepTheCyclingGaps() throws {
        let second = """
            <trk><name>Walk home</name><extensions><type>walking</type></extensions>
            <trkseg><trkpt lat="52" lon="3"/><trkpt lat="52.01" lon="3"/></trkseg></trk>
            """
        let data = document(ride + walk + second)
        let trip = try Trip.fromGPX(data, title:"Saturday")
        XCTAssertEqual(trip.track.segments.count, 2)
        XCTAssertEqual(trip.track.length, 2223.9, accuracy:0.01)
        XCTAssertEqual(trip.stops.count, 3)
        let stop = trip.stops[1]
        XCTAssertEqual(stop.title, "Pond & tower")
        XCTAssertEqual(stop.meters, 555.975, accuracy:0.01)
        XCTAssertEqual(stop.minutes, 10)
        XCTAssertEqual(stop.walk?.points, [Geo(51.005,3), Geo(51.005,3.003), Geo(51.005,3)])
        XCTAssertThrowsError(try GPX.readWalking(data))
    }

    func testStandaloneWalkAndLegacyRouteCompatibility() throws {
        let data = document(walk)
        XCTAssertThrowsError(try Trip.fromGPX(data, title:"Walk")) {
            XCTAssertEqual($0 as? MixedGPXIssue, .walkOnly)
        }
        let path = try GPX.readWalking(data)
        XCTAssertEqual(path.segments, try GPX.read(data).segments)
        let legacy = document("<rte><rtept lat='51' lon='3'/><rtept lat='51.01' lon='3'/></rte>")
        XCTAssertEqual(try Trip.fromGPX(legacy, title:"Ride").track.points, try GPX.read(legacy).points)
        let original = try Data(contentsOf:resource("HetLeen.gpx"))
        let copy = try Trip.fromGPX(original, title:"Guide")
        XCTAssertEqual(copy.track.segments, Track.loop.segments)
        XCTAssertEqual(copy.stops.map(\.meters), Track.loop.stops.map(\.meters))
    }

    func testMixedGPXRequiresRecognizableActivitiesAndChecksWalkStarts() throws {
        let unknown = ride.replacingOccurrences(of:"Cycling", with:"Driving")
        XCTAssertThrowsError(try Trip.fromGPX(document(unknown + walk), title:"Mixed")) {
            XCTAssertEqual($0 as? MixedGPXIssue, .ambiguousActivity)
        }
        let far = walk.replacingOccurrences(of:"51.005", with:"52.005")
        XCTAssertThrowsError(try Trip.fromGPX(document(ride + far), title:"Distant")) {
            XCTAssertEqual($0 as? MixedGPXIssue, .distant)
        }
        let cdata = walk.replacingOccurrences(of:"HIKING", with:"<![CDATA[on foot]]>")
        let untyped = ride.replacingOccurrences(of:"<type>Cycling</type>", with:"")
        let trip = try Trip.fromGPX(document(cdata + untyped), title:"Mixed")
        XCTAssertNotNil(trip.stops[1].walk)
        XCTAssertEqual(trip.track.segments.count, 1)
    }

    func testWalkProposalUsesNearestStopAndCannotOverwriteAnotherTrack() throws {
        let track = try GPX.read(document(ride))
        let saved = TripStop(title:"Picnic", note:"Take tea", meters:560, minutes:30, freeWalk:true)
        var trip = try Trip(title:"Saturday", track:track, stops:[saved])
        let path = try GPX.readWalking(document(walk))
        let proposal = try trip.proposedWalk(path, name:"Another name")
        XCTAssertNil(trip.stops[1].walk)
        XCTAssertEqual(proposal.id, saved.id)
        XCTAssertEqual(proposal.title, saved.title)
        XCTAssertEqual(proposal.note, saved.note)
        XCTAssertEqual(proposal.minutes, saved.minutes)
        XCTAssertNotEqual(proposal.freeWalk, true)
        try trip.update(proposal)
        XCTAssertThrowsError(try trip.proposedWalk(path, name:"Second walk")) {
            XCTAssertEqual($0 as? MixedGPXIssue, .occupied)
        }
        XCTAssertThrowsError(try Trip.fromGPX(document(walk + ride + walk), title:"Duplicate")) {
            XCTAssertEqual($0 as? MixedGPXIssue, .occupied)
        }
    }

    func testWalkStartNearAGapStaysOnTheCorrectBank() throws {
        let end = Geo(51.01,3)
        let track = try Track(segments:[[Geo(51,3), end], [Geo(51.03,3), Geo(51.04,3)]])
        let trip = try Trip(title:"Gap", track:track)
        let gap = try Track(points:[Geo(51.02,3), Geo(51.0201,3)])
        XCTAssertThrowsError(try trip.proposedWalk(gap, name:"Wrong location")) {
            XCTAssertEqual($0 as? MixedGPXIssue, .distant)
        }
        let valid = try Track(points:[end, Geo(51.0104,3)])
        let stop = try trip.proposedWalk(valid, name:"Near bank")
        XCTAssertLessThan(track.at(stop.meters).meters(to:end), 0.01)
    }

    func testMixedGPXRoundTripAtLoopSeamAndRepeatedCoordinates() throws {
        let origin = Geo(51,3), turn = Geo(51.01,3)
        let track = try Track(points:[origin, turn, origin])
        let outbound = try Track(segments:[[origin,Geo(51,3.001)], [Geo(51,3.002),origin]])
        let inbound = try Track(points:[track.at(1400), Geo(51.006,3.001)])
        let stops = [
            TripStop(title:"Start & ride", meters:0, walk:outbound),
            TripStop(title:"Return <coffee>", meters:1400, walk:inbound),
            TripStop(title:"98", meters:track.length, walk:outbound)
        ]
        let original = try Trip(title:"Ride & walk", track:track, stops:stops)
        let copy = try Trip.fromGPX(original.mixedGPX(), title:original.title)
        XCTAssertEqual(copy.track.segments, original.track.segments)
        XCTAssertEqual(copy.stops.map(\.title), stops.map(\.title))
        XCTAssertEqual(copy.stops.map(\.meters), stops.map(\.meters))
        XCTAssertEqual(copy.stops.map { $0.walk?.segments }, stops.map { $0.walk?.segments })
    }
}
