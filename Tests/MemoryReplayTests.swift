import SwiftData
import XCTest
import AVFoundation
import UIKit
import UniformTypeIdentifiers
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

    #if DEBUG && targetEnvironment(simulator)
    func testMapCardRequiresOnePackCoveringBothActivities() throws {
        let packs = MapPack.all()
        let loop = Track.loop.gpx(title:"Het Leen")
        let ride = try MemoryReplay(ride:loop,walking:nil)
        XCTAssertNil(RideCardMap.Viewport(ride,packs:[]))
        XCTAssertEqual(RideCardMap.Viewport(ride,packs:packs)?.pack.name,"Eeklo")
        let other = try Track(points:[Geo(51.04,3.72),Geo(51.05,3.72)])
        let mixed = try MemoryReplay(ride:loop,walking:other.gpx(title:"Walk",walking:true))
        XCTAssertNotNil(mixed.walk)
        XCTAssertNil(RideCardMap.Viewport(mixed,packs:packs))
    }

    @MainActor func testMapCardProjectsShortWalkAndWideRide() async throws {
        let walk = try Track(points:[Geo(51.054,3.722),Geo(51.0541,3.722)])
        let onFoot = try MemoryReplay(ride:Data(),walking:walk.gpx(title:"Walk",walking:true))
        let gent = try await RideCardMap.render(onFoot)
        XCTAssertTrue(gent.bike.isEmpty)
        XCTAssertEqual(gent.walk.count,2)
        XCTAssertEqual(gent.walk[0].x,180,accuracy:1)
        XCTAssertGreaterThan(gent.walk[0].y,gent.walk[1].y)
        let track = try Track(points:[Geo(51.026,4.43),Geo(51.026,4.51)])
        let ride = try MemoryReplay(ride:track.gpx(title:"Ride"),walking:nil)
        let mechelen = try await RideCardMap.render(ride)
        XCTAssertTrue(mechelen.walk.isEmpty)
        XCTAssertEqual(mechelen.bike.count,2)
        XCTAssertEqual(mechelen.bike[0].x,28,accuracy:1)
        XCTAssertEqual(mechelen.bike[1].x,332,accuracy:1)
        XCTAssertEqual(mechelen.bike[0].y,mechelen.bike[1].y,accuracy:0.1)
    }

    @MainActor func testMapCardCancelsAndRejectsUncoveredLocations() async throws {
        let track = try Track(points:[Geo(48.85,2.35),Geo(48.86,2.36)])
        let replay = try MemoryReplay(ride:track.gpx(title:"Ride"),walking:nil)
        do {
            _ = try await RideCardMap.render(replay)
            XCTFail("Expected a coverage notice")
        } catch RideCardMap.Failure.outsideCoverage {}
        let example = MemorySource.example()
        let local = try MemoryReplay(ride:example.bike,walking:example.walk)
        let task = Task { try await RideCardMap.render(local) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled map should never be offered for sharing")
        } catch is CancellationError {}
    }

    @MainActor func testExportExampleMapCard() async throws {
        var source = MemorySource.example()
        source.elapsed = source.moving + 3300
        let replay = try MemoryReplay(ride:source.bike,walking:source.walk)
        let map = try await RideCardMap.render(replay)
        XCTAssertEqual(map.bike.count,replay.bike?.points.count)
        XCTAssertEqual(map.walk.count,replay.walk?.points.count)
        XCTAssertFalse(map.walk.isEmpty)
        XCTAssertEqual(map.stops.count,replay.stops.count)
        let area = CGRect(x:22,y:88,width:316,height:247)
        XCTAssertTrue((map.bike + map.walk).allSatisfy(area.contains))
        let card = try XCTUnwrap(RideCardArtwork(source:source,drawing:MemoryDrawing(replay),map:map))
        let image = try XCTUnwrap(card.still())
        XCTAssertEqual(image.width,1080)
        XCTAssertEqual(image.height,1350)
        let png = try XCTUnwrap(UIImage(cgImage:image).pngData())
        let still = XCTAttachment(data:png,uniformTypeIdentifier:UTType.png.identifier)
        still.name = "MapCard"
        still.lifetime = .keepAlways
        add(still)
        let clip = try CardMedia(type:.mpeg4Movie)
        defer { withExtendedLifetime(clip) {} }
        try await card.export(to:clip.url)
        let asset = AVURLAsset(url:clip.url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds,7,accuracy:0.002)
        let movie = XCTAttachment(data:try Data(contentsOf:clip.url),uniformTypeIdentifier:UTType.mpeg4Movie.identifier)
        movie.name = "MapMotion"
        movie.lifetime = .keepAlways
        add(movie)
    }

    @MainActor func testExportExampleRideCard() async throws {
        var source = MemorySource.example()
        source.elapsed = source.moving + 3300
        let replay = try MemoryReplay(ride:source.bike,walking:source.walk)
        let card = try XCTUnwrap(RideCardArtwork(source:source,drawing:MemoryDrawing(replay)))
        let image = try XCTUnwrap(card.still())
        XCTAssertEqual(image.width,1080)
        XCTAssertEqual(image.height,1350)
        let png = try XCTUnwrap(UIImage(cgImage:image).pngData())
        var file: CardMedia? = try CardMedia.still(UIImage(cgImage:image))
        let imageURL = try XCTUnwrap(file?.url)
        XCTAssertEqual(imageURL.lastPathComponent,"Het-Leen.png")
        XCTAssertEqual(try Data(contentsOf:imageURL),png)
        file = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath:imageURL.path))
        let clipboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName:clipboard.name) }
        XCTAssertTrue(CardClipboard.copy(UIImage(cgImage:image),to:clipboard))
        XCTAssertEqual(clipboard.numberOfItems,1)
        XCTAssertEqual(clipboard.data(forPasteboardType:UTType.png.identifier),png)
        XCTAssertNil(clipboard.string)
        XCTAssertNil(clipboard.url)
        let still = XCTAttachment(data:png,uniformTypeIdentifier:UTType.png.identifier)
        still.name = "RideCard"
        still.lifetime = .keepAlways
        add(still)
        let clip = try CardMedia(type:.mpeg4Movie)
        defer { withExtendedLifetime(clip) {} }
        let url = clip.url
        XCTAssertEqual(url.lastPathComponent,"Het-Leen.mp4")
        try await card.export(to:url)
        let asset = AVURLAsset(url:url)
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds,7,accuracy:0.002)
        let movie = XCTAttachment(data:try Data(contentsOf:url),uniformTypeIdentifier:UTType.mpeg4Movie.identifier)
        movie.name = "RideMotion"
        movie.lifetime = .keepAlways
        add(movie)
    }
    #endif

    func testCardMovieDecodesAllFramesUprightAtThirtyFPS() async throws {
        let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at:url) }
        let frames = 12, fps = 30
        try await RideCardMovie.export(to:url, width:864, height:1080, frames:frames, fps:fps) { context, progress in
            // Green top half, bottom fading from black to white.
            context.setFillColor(red:0, green:1, blue:0, alpha:1)
            context.fill(CGRect(x:0, y:540, width:864, height:540))
            context.setFillColor(gray:progress, alpha:1)
            context.fill(CGRect(x:0, y:0, width:864, height:540))
        }
        let asset = AVURLAsset(url:url)
        let tracks = try await asset.load(.tracks)
        XCTAssertEqual(tracks.map(\.mediaType), [.video])
        let track = try XCTUnwrap(tracks.first)
        let formats = try await track.load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(formats.first)), kCMVideoCodecType_H264)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width:864, height:1080))
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration.seconds, Double(frames) / Double(fps), accuracy:0.002)

        let reader = try AVAssetReader(asset:asset)
        let output = AVAssetReaderTrackOutput(track:track, outputSettings:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            XCTAssertEqual(sample.presentationTimeStamp.seconds, Double(count) / Double(fps), accuracy:0.002)
            let buffer = try XCTUnwrap(sample.imageBuffer)
            guard CVPixelBufferLockBaseAddress(buffer,.readOnly) == kCVReturnSuccess else {
                return XCTFail("Failed to read decoded frame")
            }
            defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to:UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let top = 270*stride + 432*4, bottom = 810*stride + 432*4
            XCTAssertGreaterThan(bytes[top+1], 225)
            XCTAssertLessThan(bytes[top+2], 30)
            XCTAssertEqual(Double(bytes[bottom+2]), 255 * Double(count) / Double(frames-1), accuracy:12)
            count += 1
        }
        XCTAssertEqual(reader.status,.completed)
        XCTAssertEqual(count,frames)
    }

    func testCancellingCardMovieRemovesPartialFiles() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:folder) }
        let task = Task.detached {
            try await RideCardMovie.export(to:folder.appendingPathComponent("Ride.mp4"),
                                           width:320, height:400, frames:15, fps:30) { context, progress in
                context.fill(CGRect(x:0,y:0,width:320,height:400))
                if progress > 0.2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            try await task.value
            XCTFail("Cancelled movie was published")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:folder.path),[])
    }
}
