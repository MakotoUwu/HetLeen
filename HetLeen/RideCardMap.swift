import MapKit
@preconcurrency import MapLibre

/// Match the whole recording, including all detours, against one installed pack.
/// Render at 1.5× the card's logical size for finer road detail and legible labels.
struct RideCardMap {
    enum Failure: Error { case outsideCoverage, rendering }

    struct Viewport {
        static let size = CGSize(width:540,height:675)
        let pack: MapPack
        let center: CLLocationCoordinate2D
        let zoom: Double

        init?(_ replay: MemoryReplay, packs: [MapPack]) {
            var sw = replay.origin, ne = replay.origin
            for track in [replay.bike,replay.walk].compactMap({ $0 }) {
                for p in track.points {
                    sw.lat = min(sw.lat,p.lat)
                    sw.lon = min(sw.lon,p.lon)
                    ne.lat = max(ne.lat,p.lat)
                    ne.lon = max(ne.lon,p.lon)
                }
            }
            guard sw.lat > -85, ne.lat < 85,
                  let region = packs.first(where:{ $0.contains(sw) && $0.contains(ne) }) else { return nil }
            pack = region
            let a = MKMapPoint(sw.cl), b = MKMapPoint(ne.cl)
            // Fit both activities between the title and the statistics.
            let scale = min(456/max(1,b.x-a.x), 318/max(1,a.y-b.y))
            let world = MKMapSize.world.width
            zoom = min(18,log2(scale * world / 512))
            guard zoom >= 9 else { return nil }
            let pointsPerPixel = world / (512 * pow(2,zoom))
            center = MKMapPoint(x:(a.x+b.x)/2, y:(a.y+b.y)/2 + 28.5*pointsPerPixel).coordinate
        }
    }

    let image: CGImage
    let bike: [CGPoint]
    let walk: [CGPoint]
    let stops: [CGPoint]

    @MainActor static func render(_ replay: MemoryReplay) async throws -> Self {
        try Task.checkCancellation()
        guard let view = Viewport(replay,packs:MapPack.all()) else { throw Failure.outsideCoverage }
        let style = VectorStyle(theme:.night,networks:false,surfaces:false,trails:false,
                                amenities:false,version:0,highways:false,rideCard:true)
        let url = try style.write(packs:[view.pack])
        defer { try? FileManager.default.removeItem(at:url) }
        let camera = MLNMapCamera(lookingAtCenter:view.center,altitude:100,pitch:0,heading:0)
        let options = MLNMapSnapshotOptions(styleURL:url,camera:camera,size:Viewport.size)
        options.scale = 2
        options.zoomLevel = view.zoom
        options.showsLogo = false
        options.showsAttribution = false // Composited above the footer by MemoryPrint.
        let request = SnapshotRequest(options:options)
        return try await request.load(replay)
    }

    private static func project(_ replay:MemoryReplay, onto snapshot:MLNMapSnapshot) throws -> Self {
        guard let image = snapshot.image.cgImage, hasMapDetail(image) else { throw Failure.rendering }
        // Project with the exact camera used by MapLibre. No map object or
        // location service is needed while the video encoder is running.
        func project(_ point:Geo) throws -> CGPoint {
            let p = snapshot.point(for:point.cl)
            let card = CGPoint(x:p.x*360/Viewport.size.width,y:p.y*450/Viewport.size.height)
            guard card.x.isFinite,card.y.isFinite else { throw Failure.rendering }
            return card
        }
        let bike = try replay.bike?.points.map(project) ?? []
        let walk = try replay.walk?.points.map(project) ?? []
        let frame = CGRect(x:20,y:90,width:320,height:230)
        guard bike.allSatisfy(frame.contains),walk.allSatisfy(frame.contains) else { throw Failure.rendering }
        return Self(image:image,bike:bike,walk:walk,stops:try replay.stops.map { try project($0.point) })
    }

    // An imported pack can cover the bounding box but lack the expected
    // layers or zoom. Don't offer an empty background as a finished map.
    private static func hasMapDetail(_ image:CGImage) -> Bool {
        let size = 64
        var pixels = [UInt32](repeating:0,count:size*size)
        return pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data:buffer.baseAddress,width:size,height:size,
                bitsPerComponent:8,bytesPerRow:size*4,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image,in:CGRect(x:0,y:0,width:size,height:size))
            let samples = buffer.bindMemory(to:UInt32.self)
            return samples.contains { $0 != samples[0] }
        }
    }

    // A cancelled MLNMapSnapshotter can omit its completion callback. Resume
    // exactly once even if the user changes the style or dismisses the sheet.
    @MainActor private final class SnapshotRequest {
        private let snapshotter: MLNMapSnapshotter
        private var continuation: CheckedContinuation<RideCardMap,Error>?

        init(options:MLNMapSnapshotOptions) { snapshotter = MLNMapSnapshotter(options:options) }

        func load(_ replay:MemoryReplay) async throws -> RideCardMap {
            let timeout = Task { @MainActor [weak self] in
                try await Task.sleep(for:.seconds(12))
                self?.cancel(Failure.rendering)
            }
            defer { timeout.cancel() }
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { pending in
                    continuation = pending
                    snapshotter.start { [weak self] snapshot,error in
                        // Keep the MapLibre snapshot on the completion queue.
                        let result = Result<RideCardMap,Error> {
                            guard let snapshot else { throw error ?? Failure.rendering }
                            return try RideCardMap.project(replay,onto:snapshot)
                        }
                        MainActor.assumeIsolated {
                            guard let self, let callback = self.continuation else { return }
                            self.continuation = nil
                            callback.resume(with:result)
                        }
                    }
                }
            } onCancel: {
                Task { @MainActor in self.cancel(CancellationError()) }
            }
        }

        private func cancel(_ error:Error) {
            guard let pending = continuation else { return }
            continuation = nil
            snapshotter.cancel()
            pending.resume(throwing:error)
        }
    }
}
