import AVFoundation
import CoreGraphics

/// A single silent video track made entirely from card artwork. Render straight
/// into the encoder's buffer pool so memory usage is independent of duration.
enum RideCardMovie {
    private enum Failure: Error { case invalidSettings, encoder, pixelBuffer, stalled }

    static func export(to url: URL, width: Int, height: Int, frames: Int, fps: Int,
                       draw: @escaping @Sendable (CGContext, Double) -> Void) async throws {
        try Task.checkCancellation()
        guard url.isFileURL, (2...4096).contains(width), (2...4096).contains(height),
              width.isMultiple(of:2), height.isMultiple(of:2), frames >= 2,
              (1...120).contains(fps) else { throw Failure.invalidSettings }
        // Publish only a finished MP4. A cancelled retry must never delete a
        // file that the share sheet or another export is still using.
        // AVAssetWriter can create sidecars before cancellation completes.
        // Isolate this transaction and remove its entire work directory.
        let folder = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let staging = folder.appendingPathComponent("card.mp4")
        let writer = try AVAssetWriter(outputURL:staging, fileType:.mp4)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType:.video, outputSettings:[
            AVVideoCodecKey:AVVideoCodecType.h264, AVVideoWidthKey:width, AVVideoHeightKey:height,
            AVVideoCompressionPropertiesKey:[
                AVVideoAverageBitRateKey:3_000_000, AVVideoExpectedSourceFrameRateKey:fps,
                AVVideoMaxKeyFrameIntervalKey:fps, AVVideoAllowFrameReorderingKey:false
            ]
        ])
        guard writer.canAdd(input) else { throw Failure.encoder }
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input, sourcePixelBufferAttributes:[
            kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String:width, kCVPixelBufferHeightKey as String:height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String:true,
            kCVPixelBufferIOSurfacePropertiesKey as String:[:]
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.encoder }
        writer.startSession(atSourceTime:.zero)
        guard let pool = adaptor.pixelBufferPool else { throw Failure.pixelBuffer }
        let space = CGColorSpace(name:CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        for index in 0..<frames {
            try Task.checkCancellation()
            // Wait for backpressure without blocking a cooperative worker.
            let deadline = ContinuousClock.now.advanced(by:.seconds(15))
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? Failure.encoder }
                guard ContinuousClock.now < deadline else { throw Failure.stalled }
                try await Task.sleep(for:.milliseconds(3))
            }
            try autoreleasepool {
                var pixelBuffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess,
                      let pixelBuffer else { throw Failure.pixelBuffer }
                try paint(pixelBuffer, space:space) { draw($0, Double(index) / Double(frames-1)) }
                try Task.checkCancellation()
                let time = CMTime(value:Int64(index), timescale:Int32(fps))
                guard adaptor.append(pixelBuffer, withPresentationTime:time) else {
                    throw writer.error ?? Failure.encoder
                }
            }
        }
        writer.endSession(atSourceTime:CMTime(value:Int64(frames), timescale:Int32(fps)))
        input.markAsFinished()
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw writer.error ?? Failure.encoder }
        try FileManager.default.moveItem(at:staging, to:url)
    }

    private static func paint(_ buffer: CVPixelBuffer, space: CGColorSpace,
                              draw: (CGContext) -> Void) throws {
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw Failure.pixelBuffer }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmap = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let address = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(data:address, width:CVPixelBufferGetWidth(buffer),
                                      height:CVPixelBufferGetHeight(buffer), bitsPerComponent:8,
                                      bytesPerRow:CVPixelBufferGetBytesPerRow(buffer),
                                      space:space, bitmapInfo:bitmap) else { throw Failure.pixelBuffer }
        draw(context)
    }
}
