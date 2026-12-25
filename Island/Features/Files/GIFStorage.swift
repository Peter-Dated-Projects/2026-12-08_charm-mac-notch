import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// The shelf keeps one shareable GIF, never the imported original plus a second GIF. The optional movie is a
/// small, disposable preview; it is not used for Copy, drag, or Show in Finder.
enum GIFStorage {
    static let previewName = ".preview.mp4"
    static let importMarker = ".balanced-v1"
    private static let balancedThreshold = 500_000

    /// `balances: false` keeps the GIF as it is, for one already made to a size.
    @discardableResult
    static func keep(_ source: URL, at destination: URL, balances: Bool = true) async throws -> Bool {
        let source = source.resolvingSymlinksInPath()
        let bytes = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let candidate = destination.deletingLastPathComponent().appendingPathComponent(".balanced-\(UUID().uuidString).gif")
        let compressed: Bool
        if balances, bytes >= balancedThreshold, let frames = GIFFrames(source), writeBalanced(frames, to: candidate),
           let smaller = try? candidate.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           smaller <= bytes * 9 / 10, let result = GIFFrames(candidate), frames.samePlayback(as: result) {
            try FileManager.default.moveItem(at: candidate, to: destination)
            compressed = true
        } else {
            try? FileManager.default.removeItem(at: candidate)
            try FileManager.default.copyItem(at: source, to: destination)
            compressed = false
        }

        let folder = destination.deletingLastPathComponent()
        await GIFVideoPreview.make(from: destination, at: folder.appendingPathComponent(previewName))
        // Transparent and already-small imports may have no preview. Still mark them as processed so a
        // migration never runs the lossy encoder on them again.
        try Data().write(to: folder.appendingPathComponent(importMarker))
        return compressed
    }

    static func isGIF(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetType(source) as String? == UTType.gif.identifier && CGImageSourceGetCount(source) > 0
    }

    /// Balanced: a shared 32-color palette, light smoothing, and about 8 fps for rapid clips. Pixel dimensions,
    /// loop count, and total playback time don't change. ImageIO writes ordinary, shareable GIF data.
    private static func writeBalanced(_ frames: GIFFrames, to url: URL) -> Bool {
        let context = GIFFrames.makeContext()
        guard let palette = GIFPalette.make(from: frames, context: context) else { return false }
        let plan = frames.plan(interval: 12)
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, plan.count, nil) else { return false }
        if let loops = frames.loops {
            CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loops]] as CFDictionary)
        }
        for frame in plan {
            let written = autoreleasepool {
                guard let input = frames.image(at: frame.index) else { return false }
                let smooth = input.clampedToExtent().applyingGaussianBlur(sigma: 0.6).cropped(to: input.extent)
                let colors = smooth.applyingFilter("CIPalettize", parameters: ["inputPaletteImage": palette])
                // Use the original binary alpha, not an alpha edge softened by the color smoothing.
                let masked = colors.applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: input,
                ])
                guard let image = context.createCGImage(masked, from: input.extent) else { return false }
                CGImageDestinationAddImage(output, image, [
                    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: Double(frame.delay) / 100],
                ] as CFDictionary)
                return true
            }
            guard written else { return false }
        }
        return CGImageDestinationFinalize(output)
    }
}

/// ImageIO decodes delta frames onto the GIF's full canvas. Keep delays in GIF's integer hundredths of a second
/// so merging frames doesn't drift. Work limits let enormous animations stay as-is (and skip the video cache).
struct GIFFrames {
    struct Frame {
        let index: Int
        var delay: Int
    }

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
    private let source: CGImageSource
    private let delays: [Int]
    private let size: CGSize
    let loops: Int?
    var count: Int { delays.count }

    init?(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, Self.noCache),
              CGImageSourceGetType(source) as String? == UTType.gif.identifier else { return nil }
        let count = CGImageSourceGetCount(source)
        guard (2...360).contains(count),
              let metadata = CGImageSourceCopyProperties(source, nil) as? [String: Any],
              let gif = metadata[kCGImagePropertyGIFDictionary as String] as? [String: Any],
              let width = gif[kCGImagePropertyGIFCanvasPixelWidth as String] as? Int,
              let height = gif[kCGImagePropertyGIFCanvasPixelHeight as String] as? Int,
              (1...4096).contains(width), (1...4096).contains(height), width * height * count <= 60_000_000
        else { return nil }
        self.source = source
        size = CGSize(width: width, height: height)
        loops = gif[kCGImagePropertyGIFLoopCount as String] as? Int
        let all = gif[kCGImagePropertyGIFFrameInfoArray as String] as? [[String: Any]]
        delays = (0..<count).map { index in
            let info: [String: Any]?
            if let all, all.count == count {
                info = all[index]
            } else {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any]
                info = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            }
            let rawDelay = (info?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double)
                ?? (info?[kCGImagePropertyGIFDelayTime as String] as? Double) ?? 0.1
            // Browsers play zero and 10 ms GIF delays at 100 ms. Preserve their effective timing, not a zero hold.
            return rawDelay >= 0.02 && rawDelay <= 655.35 ? Int((rawDelay * 100).rounded()) : 10
        }
    }

    func samePlayback(as other: GIFFrames) -> Bool {
        size == other.size && loops == other.loops && delays.reduce(0, +) == other.delays.reduce(0, +)
    }

    func image(at index: Int) -> CIImage? {
        CGImageSourceCreateImageAtIndex(source, index, Self.noCache).map { CIImage(cgImage: $0) }
    }

    func plan(interval: Int) -> [Frame] {
        var frames: [Frame] = []
        var elapsed = 0
        var next = 0
        for (index, delay) in delays.enumerated() {
            // Fast runs are sampled on an absolute clock, rather than rounding each frame up individually.
            // A deliberate long hold keeps its own frame and resets the clock for the following run.
            if elapsed >= next || delay >= interval || frames.count == 1 && index == count - 1 {
                frames.append(Frame(index: index, delay: delay))
                next = delay >= interval ? elapsed + delay : next + interval
            } else {
                frames[frames.count - 1].delay += delay
            }
            elapsed += delay
        }
        return frames
    }

    static func makeContext() -> CIContext {
        CIContext(options: [.workingColorSpace: colorSpace, .cacheIntermediates: false])
    }
}

/// Median-cut palette from a few small samples across the loop. A fixed palette avoids colors flickering as the
/// animation moves, and adapts to the GIF's actual colors rather than posterizing each RGB channel independently.
enum GIFPalette {
    struct ColorBin {
        let red: Int
        let green: Int
        let blue: Int
        let weight: Int
        subscript(_ channel: Int) -> Int { channel == 0 ? red : channel == 1 ? green : blue }
    }

    /// Balanced's 32 colors from four frames. Nil when the GIF already has no more than that.
    static func make(from frames: GIFFrames, context: CIContext) -> CIImage? {
        let samples = min(4, frames.count)
        let images = (0..<samples).compactMap { frames.image(at: $0 * (frames.count - 1) / (samples - 1)) }
        guard images.count == samples else { return nil }
        return make(from: images, colors: 32, context: context, leavesSmallAlone: true)
    }

    /// Up to `colors` colors from opaque pixels of `images`. With `leavesSmallAlone`, nil when they hold no more.
    static func make(from images: [CIImage], colors: Int, context: CIContext, leavesSmallAlone: Bool = false) -> CIImage? {
        var histogram: [Int: Int] = [:]
        for image in images {
            let scale = min(1, 120 / max(image.extent.width, image.extent.height))
            let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let width = max(1, Int(small.extent.width)), height = max(1, Int(small.extent.height))
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            context.render(small, toBitmap: &pixels, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8, colorSpace: GIFFrames.colorSpace)
            for index in stride(from: 0, to: pixels.count, by: 4) where pixels[index + 3] == 255 {
                let key = (Int(pixels[index] >> 3) << 10) | (Int(pixels[index + 1] >> 3) << 5) | Int(pixels[index + 2] >> 3)
                histogram[key, default: 0] += 1
            }
        }
        // A small existing palette is already as compact as this recipe; leave it alone.
        guard !histogram.isEmpty, !leavesSmallAlone || histogram.count > colors else { return nil }
        var boxes = [histogram.keys.sorted().map { key in
            ColorBin(red: ((key >> 10) & 31) * 8 + 4, green: ((key >> 5) & 31) * 8 + 4, blue: (key & 31) * 8 + 4, weight: histogram[key, default: 0])
        }]
        while boxes.count < colors {
            var best: (index: Int, channel: Int, score: Int)?
            for (index, box) in boxes.enumerated() where box.count > 1 {
                let ranges = (0..<3).map { channel -> Int in
                    let values = box.map { $0[channel] }
                    return (values.max() ?? 0) - (values.min() ?? 0)
                }
                let channel = (0..<3).max { ranges[$0] < ranges[$1] } ?? 0
                let score = box.reduce(0) { $0 + $1.weight } * ranges[channel]
                if score > (best?.score ?? 0) { best = (index, channel, score) }
            }
            guard let best else { break }
            let sorted = boxes.remove(at: best.index).sorted { $0[best.channel] < $1[best.channel] }
            let halfway = sorted.reduce(0) { $0 + $1.weight } / 2
            var weight = 0
            let cut = sorted.dropLast().firstIndex { bin in
                weight += bin.weight
                return weight >= halfway
            }.map { $0 + 1 } ?? sorted.count - 1
            boxes.append(Array(sorted[..<cut]))
            boxes.append(Array(sorted[cut...]))
        }
        let colors = boxes.flatMap { box -> [UInt8] in
            let weight = box.reduce(0) { $0 + $1.weight }
            return (0..<3).map { channel in UInt8(box.reduce(0) { $0 + $1[channel] * $1.weight } / weight) } + [255]
        }
        return CIImage(bitmapData: Data(colors), bytesPerRow: colors.count, size: CGSize(width: boxes.count, height: 1), format: .RGBA8, colorSpace: GIFFrames.colorSpace)
    }
}
