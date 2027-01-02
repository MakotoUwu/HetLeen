import XCTest
import SwiftData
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

    func testSharedWalkingStopKeepsItsActivityWhenReopened() throws {
        let trip = try Trip.fromGPX(document(ride + walk),title:"Saturday")
        let stop = trip.stops[1]
        let path = try XCTUnwrap(stop.walk)
        let exported = path.gpx(title:stop.title,walking:true)
        XCTAssertEqual(try GPX.readWalking(exported).segments,path.segments)
        XCTAssertThrowsError(try Trip.fromGPX(exported,title:stop.title)) {
            XCTAssertEqual($0 as? MixedGPXIssue,.walkOnly)
        }
    }

    func testTypedRouteAndTrackKeepBothActivitiesWithoutDuplicatingTheRide() throws {
        let rideRoute = """
            <rte><type>cycling</type><rtept lat="51" lon="3"/><rtept lat="51.01" lon="3"/></rte>
            """
        let walkRoute = """
            <rte><name>Canal walk</name><type>walking</type>
            <rtept lat="51.005" lon="3"/><rtept lat="51.005" lon="3.003"/>
            <rtept lat="51.005" lon="3"/></rte>
            """
        for body in [rideRoute + walk, walkRoute + ride, rideRoute + walkRoute, rideRoute + walkRoute + ride] {
            let data = document(body)
            let trip = try Trip.fromGPX(data,title:"Ride and walk")
            XCTAssertEqual(trip.track.segments,[[Geo(51,3),Geo(51.01,3)]])
            XCTAssertEqual(trip.stops[1].walk?.points,[Geo(51.005,3),Geo(51.005,3.003),Geo(51.005,3)])
            XCTAssertEqual(trip.stops[1].title,body.contains(walkRoute) ? "Canal walk" : "Pond & tower")
            XCTAssertThrowsError(try GPX.readWalking(data))
        }
    }

    func testCyclingOnlyExportRetainsReturnStopsAndNumericLabelsBetweenVertices() throws {
        let a = Geo(51,3), b = Geo(51.01,3)
        let track = try Track(points:[a,b,a])
        let trip = try Trip(title:"Out and back",track:track,stops:[
            TripStop(title:"57",meters:250),
            TripStop(title:"Return stop",meters:track.length - 250)
        ])
        let copy = try Trip.fromGPX(trip.track.gpx(title:trip.title),title:trip.title)
        XCTAssertEqual(copy.stops.map(\.title),trip.stops.map(\.title))
        XCTAssertEqual(copy.stops.map(\.meters),trip.stops.map(\.meters))
        let guide = try GPX.read(Track.loop.gpx(title:"Guide"))
        XCTAssertEqual(guide.stops.map(\.number),Track.loop.stops.map(\.number))
    }

    func testWalkAtSecondBankOfShortGPSGapKeepsItsOwnAnchor() throws {
        let left = Geo(51.01,3), right = Geo(51.0105,3)
        let route = try Track(segments:[[Geo(51,3),left],[right,Geo(51.02,3)]])
        let anchor = route.chain[route.segmentStarts[1]]
        let foot = try Track(points:[right,Geo(51.0105,3.001)])
        let trip = try Trip(title:"Two banks",track:route,stops:[
            TripStop(title:"Picnic",meters:anchor.nextDown),
            TripStop(title:"Path",meters:anchor,walk:foot)
        ])
        let copy = try Trip.fromGPX(trip.mixedGPX(),title:trip.title)
        XCTAssertNil(copy.stops[1].walk)
        XCTAssertEqual(copy.stops[2].walk?.points,foot.points)
        XCTAssertEqual(copy.track.at(copy.stops[2].meters),right)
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

extension MixedGPXTests {
    @MainActor func testReopenSavedDayAndReuseBothLegsAtJunction57() throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let url = folder.appendingPathComponent("history.store")
        let route = Track.loop
        let split = route.stops[12].meters
        let trail = try XCTUnwrap(ParkData.walk)
        let zero = Date(timeIntervalSince1970:1_700_000_000)
        var day = Workout()
        day.started = zero
        day.distance = route.length
        day.samples = route.points.indices.map { i in
            let m = route.chain[i]
            return Sample(point:route.points[i],time:zero.addingTimeInterval(m/4 + (m > split ? 3600 : 0)),
                          elevation:nil,newSegment:i == 0 || (m > split && route.chain[i-1] <= split))
        }
        let arrival = zero.addingTimeInterval(split/4)
        var walk = WalkLog()
        walk.begin(at:nil,time:nil)
        for m in stride(from:0.0,through:trail.length,by:8) {
            _ = walk.record(trail.at(m),at:arrival.addingTimeInterval(30+m/1.3),accuracy:3,speed:1.3)
        }
        walk.end()
        day.walks = walk
        try autoreleasepool {
            let store = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(url:url))
            let context = ModelContext(store)
            context.insert(SavedRide(day,end:zero.addingTimeInterval(3600+route.length/4),title:"Friends"))
            try context.save()
        }
        let reopened = try ModelContainer(for:SavedRide.self,configurations:ModelConfiguration(url:url))
        let context = ModelContext(reopened)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<SavedRide>()).first)
        let source = MemorySource(saved)
        let gpx = try RecordedGPX.mixed(bike:source.bike,walk:XCTUnwrap(source.walk),title:source.title)
        let trip = try Trip.fromGPX(gpx,title:source.title)
        XCTAssertEqual(trip.track.segments,try GPX.read(source.bike).segments)
        let stops = trip.stops.filter { $0.walk != nil }
        XCTAssertEqual(stops.count,1)
        let stop = try XCTUnwrap(stops.first)
        XCTAssertLessThan(trip.track.at(stop.meters).meters(to:route.at(split)),150)
        XCTAssertEqual(try XCTUnwrap(stop.walk).length,walk.total,accuracy:0.01)
        XCTAssertEqual(saved.recording,source.bike)
        XCTAssertEqual(saved.walkGPX,source.walk)
        XCTAssertFalse(context.hasChanges)
    }

    private func fix(_ p: Geo, _ seconds: Int, gap: Bool = false) -> Sample {
        Sample(point:p,time:Date(timeIntervalSince1970:Double(seconds)),elevation:12.5,newSegment:gap)
    }

    func testSavedRideExportKeepsTimesWalkingBreaksAndSeparateStops() throws {
        let a = Geo(51,3), b = Geo(51.01,3), c = Geo(51.02,3), d = Geo(51.03,3)
        let bike = Workout.gpx([fix(a,1),fix(b,40),fix(b,120,gap:true),fix(c,160),
                                fix(c,220,gap:true),fix(d,240)],title:"Ride")
        let p = Geo(51.01,3.001), q = Geo(51.01,3.002), r = Geo(51.02,3.002)
        let walking = Workout.gpx([fix(b,40),fix(p,55),fix(q,100,gap:true),fix(b,118),
                                   fix(c,161,gap:true),fix(r,180),fix(c,210)],title:"Walks",walking:true)
        let mixed = try RecordedGPX.mixed(bike:bike,walk:walking,title:"Rides & <walks>")
        let xml = String(decoding:mixed,as:UTF8.self)
        XCTAssertTrue(xml.contains("<name>Rides &amp; &lt;walks&gt;</name><type>cycling</type>"))
        XCTAssertTrue(xml.contains("<ele>12.5</ele><time>1970-01-01T00:01:40Z</time>"))
        XCTAssertEqual(xml.components(separatedBy:"<time>").count-1,13)
        XCTAssertEqual(xml.components(separatedBy:"<type>walking</type>").count-1,2)
        let trip = try Trip.fromGPX(mixed,title:"Saved")
        XCTAssertEqual(trip.track.segments,[[a,b],[b,c],[c,d]])
        let walks = trip.stops.compactMap(\.walk)
        XCTAssertEqual(walks.map(\.segments),[[[b,p],[q,b]],[[c,r,c]]])
        XCTAssertEqual(trip.stops.map { trip.track.at($0.meters) },[a,b,c,d])
        XCTAssertEqual(try GPX.readTrip(bike).walks.count,0)
    }

    func testBriefParkBeforeLongerWalkStillReopensAsOneTrip() throws {
        let a = Geo(51,3), b = Geo(51.01,3), c = Geo(51.02,3), d = Geo(51.03,3)
        let bike = Workout.gpx([fix(a,1),fix(b,40),fix(b,60,gap:true),fix(c,120),
                                fix(c,240,gap:true),fix(d,300)],title:"Ride")
        let pond = Geo(51.02,3.001)
        let walking = Workout.gpx([fix(b,40),fix(c,121,gap:true),fix(pond,160),fix(c,220)],
                                  title:"Walks",walking:true)
        let data = try RecordedGPX.mixed(bike:bike,walk:walking,title:"Day")
        let trip = try Trip.fromGPX(data,title:"Day")
        XCTAssertEqual(trip.stops.count,4)
        XCTAssertEqual(trip.stops[1].freeWalk,true)
        XCTAssertNil(trip.stops[1].walk)
        XCTAssertEqual(trip.stops[2].walk?.points,[c,pond,c])
        XCTAssertEqual(trip.track.segments,[[a,b],[b,c],[c,d]])
    }

    func testRecordedWalkAttachesToCorrectPassOnClosedLoop() throws {
        let a = Geo(51,3), b = Geo(51.01,3)
        let bike = Workout.gpx([fix(a,1),fix(b,100),fix(a,200)],title:"Loop")
        let walk = Workout.gpx([fix(a,210),fix(Geo(51,3.002),220)],title:"Finish",walking:true)
        let trip = try Trip.fromGPX(RecordedGPX.mixed(bike:bike,walk:walk,title:"Home"),title:"Home")
        XCTAssertNil(trip.stops.first?.walk)
        XCTAssertNotNil(trip.stops.last?.walk)
        XCTAssertEqual(trip.stops.count,2)
    }

    func testMixedRecordingRejectsCorruptWalkWithoutChangingOriginal() throws {
        let bike = Workout.gpx([fix(Geo(51,3),1),fix(Geo(51.01,3),2)],title:"Bike")
        XCTAssertThrowsError(try RecordedGPX.mixed(bike:bike,walk:Data(),title:"Bike"))
        XCTAssertEqual(try Trip.fromGPX(bike,title:"Bike").track.points.count,2)
    }
}
