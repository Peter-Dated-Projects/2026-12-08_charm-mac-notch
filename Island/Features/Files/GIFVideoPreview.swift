import AVFoundation
import CoreImage

/// A square, silent preview at tile resolution. The accompanying GIF remains the only shareable file.
enum GIFVideoPreview {
    /// About one Retina GIF cell, with room for the hover zoom. This is a pixel count, not a layout size.
    static let pixels = 160

    static func make(from url: URL, at output: URL) async {
        guard let frames = GIFFrames(url),
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              let writer = try? AVAssetWriter(outputURL: output, fileType: .mp4) else { return }
        defer {
            if writer.status == .writing { writer.cancelWriting() }
            if writer.status != .completed { try? FileManager.default.removeItem(at: output) }
        }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: pixels,
            AVVideoHeightKey: pixels,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 160_000],
        ])
        let buffers = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: pixels,
            kCVPixelBufferHeightKey as String: pixels,
        ])
        guard writer.canAdd(input) else { return }
        writer.add(input)
        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: .zero)
        guard let pool = buffers.pixelBufferPool else { return }
        let context = GIFFrames.makeContext()
        let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        var elapsed: Int64 = 0

        for frame in frames.plan(interval: 7) {
            // The encoder owns the buffers after append. A short bounded wait allows it to release them without
            // blocking a thread or letting an encoder failure hang the shelf import.
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(1)
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, clock.now < deadline else { return }
                guard (try? await Task.sleep(for: .milliseconds(5))) != nil else { return }
            }
            let appended = autoreleasepool {
                var buffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer,
                      let image = frames.image(at: frame.index) else { return false }
                let extent = image.extent
                let scale = bounds.width / min(extent.width, extent.height)
                let centered = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                    .transformed(by: CGAffineTransform(translationX: bounds.midX - extent.midX * scale, y: bounds.midY - extent.midY * scale))
                context.render(centered, to: buffer, bounds: bounds, colorSpace: GIFFrames.colorSpace)
                // H.264 has no alpha. A transparent tile should use its GIF, not an opaque video with a matte.
                guard isOpaque(buffer) else { return false }
                return buffers.append(buffer, withPresentationTime: CMTime(value: elapsed, timescale: 100))
            }
            guard appended else { return }
            elapsed += Int64(frame.delay)
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: elapsed, timescale: 100))
        await writer.finishWriting()
        // A cache that costs more than the original GIF itself is of little use. Keep the real GIF either way.
        if let size = try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize, size >= bytes {
            try? FileManager.default.removeItem(at: output)
        }
    }

    private static func isOpaque(_ buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return false }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            let row = base + y * stride
            for x in 0..<CVPixelBufferGetWidth(buffer) where row[x * 4 + 3] != 255 { return false }
        }
        return true
    }
}
