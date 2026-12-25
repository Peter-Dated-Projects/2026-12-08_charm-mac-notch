import AVFoundation
import CoreImage
import ImageIO
import Observation
import UniformTypeIdentifiers

/// How big a GIF made from a video may be. A few hundred KB, as the shelf's Balanced GIFs are; the GIF's size is
/// what's fitted to it.
enum VideoGIFQuality: String, CaseIterable, Identifiable {
    case low, medium, high

    var id: Self { self }
    var title: String { rawValue.capitalized }

    var budget: Int {
        switch self {
        case .low: 250_000
        case .medium: 500_000
        case .high: 1_000_000
        }
    }

    /// More colors band less but cost bytes, so the smaller budgets use fewer.
    var colors: Int {
        switch self {
        case .low: 32
        case .medium: 48
        case .high: 64
        }
    }

    /// "Under 500 KB".
    var limit: String { "Under " + ByteCountFormatter.string(fromByteCount: Int64(budget), countStyle: .file) }
}

/// A GIF made from a video, waiting to be kept.
struct VideoGIF: Equatable {
    let url: URL
    let width: Int
    let height: Int
    let fps: Int
    /// How long the GIF plays, and how long the whole video is.
    let seconds: Double
    let videoSeconds: Double
    let bytes: Int

    /// True when the GIF is only the start of the video: past `VideoGIFEncoder.longestClip`, or shortened to fit.
    var isShortened: Bool { seconds < videoSeconds - 0.25 }
}

/// Frames read from the start of a video at one frame rate.
struct VideoFrames {
    let images: [CGImage]
    let fps: Int
    let videoSeconds: Double
}

/// Makes a GIF from a video that fits a size: frames are read once per frame rate; a few of them, encoded, say what
/// one pixel costs; the GIF gets the largest size expected to fit, and is made again smaller if it doesn't.
///
/// Every GIF frame is stored whole (ImageIO restores the background under transparent pixels, so unchanged areas
/// can't be skipped), which makes size close to pixels × frames. A lower frame rate leaves more pixels per frame.
enum VideoGIFEncoder {
    static let frameRates = [8, 12, 20]
    static let defaultFrameRate = 12
    /// The most of a video that's read, from its start.
    static let longestClip: Double = 10
    /// The GIF's long side in pixels. The shelf's GIFs are mostly 480 wide. Below the smallest, the GIF keeps that
    /// size and uses fewer seconds of the video instead, never under one.
    static let largestSide = 480
    static let smallestSide = 200

    enum Failure: LocalizedError {
        case unreadable
        case unwritable

        var errorDescription: String? {
            switch self {
            case .unreadable: "Couldn't read this video."
            case .unwritable: "Couldn't make a GIF from this video."
            }
        }
    }

    nonisolated static func frames(from video: URL, fps: Int) async throws -> VideoFrames {
        let asset = AVURLAsset(url: video)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 else { throw Failure.unreadable }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: largestSide, height: largestSide)
        let tolerance = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let count = max(2, Int((min(seconds, longestClip) * Double(fps) - 0.001).rounded(.up)))
        let times = (0..<count).map { CMTime(seconds: Double($0) / Double(fps), preferredTimescale: 600) }
        var images: [CGImage] = []
        // One request for every frame lets AVFoundation decode in order rather than seek for each.
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            if let image = try? result.image { images.append(image) }
        }
        try Task.checkCancellation()
        guard images.count >= 2 else { throw Failure.unreadable }
        return VideoFrames(images: images, fps: fps, videoSeconds: seconds)
    }

    struct Plan: Equatable {
        /// The long side, in pixels.
        var side: Int
        var frames: Int
    }

    /// The largest GIF expected to fit `budget`, given what one pixel of one frame costs. `aspect` is the short side
    /// over the long one; `largest` stops a small video being blown up.
    static func plan(budget: Int, bytesPerPixel: Double, aspect: Double, frames: Int, fps: Int, largest: Int) -> Plan {
        // Headroom: smaller frames cost a little more per pixel.
        let target = Double(budget) * 0.92
        let side = (target / (bytesPerPixel * aspect * Double(frames))).squareRoot()
        let smallest = min(smallestSide, largest)
        if side >= Double(smallest) { return Plan(side: min(largest, Int(side)), frames: frames) }
        let fit = Int(target / (bytesPerPixel * aspect * Double(smallest * smallest)))
        return Plan(side: smallest, frames: min(frames, max(fps, fit)))
    }

    /// Writes the largest GIF of `frames` that fits `quality` to `url`.
    nonisolated static func make(_ frames: VideoFrames, quality: VideoGIFQuality, to url: URL) async throws -> VideoGIF {
        let context = GIFFrames.makeContext()
        let images = frames.images.map { CIImage(cgImage: $0) }
        let extent = images[0].extent
        let long = max(extent.width, extent.height)
        let aspect = min(extent.width, extent.height) / long
        let largest = min(largestSide, Int(long))
        let samples = (0..<6).map { images[$0 * (images.count - 1) / 5] }
        guard let palette = GIFPalette.make(from: samples, colors: quality.colors, context: context) else { throw Failure.unreadable }

        let probeSide = min(largest, 320)
        let probe = try write(samples, side: probeSide, palette: palette, fps: frames.fps, context: context, to: url)
        var cost = Double(probe) / (Double(samples.count) * pixels(probeSide, aspect))
        var plan = plan(budget: quality.budget, bytesPerPixel: cost, aspect: aspect, frames: images.count, fps: frames.fps, largest: largest)
        var bytes = 0
        for _ in 0..<3 {
            bytes = try write(Array(images.prefix(plan.frames)), side: plan.side, palette: palette, fps: frames.fps, context: context, to: url)
            guard bytes > quality.budget else { break }
            cost = Double(bytes) / (Double(plan.frames) * pixels(plan.side, aspect))
            plan = self.plan(budget: quality.budget, bytesPerPixel: cost, aspect: aspect, frames: images.count, fps: frames.fps, largest: largest)
        }
        let scale = Double(plan.side) / long
        return VideoGIF(
            url: url, width: Int((extent.width * scale).rounded()), height: Int((extent.height * scale).rounded()), fps: frames.fps,
            seconds: Double(plan.frames) / Double(frames.fps), videoSeconds: frames.videoSeconds, bytes: bytes
        )
    }

    private static func pixels(_ side: Int, _ aspect: Double) -> Double { Double(side * side) * aspect }

    /// Each frame's delay, rounded to GIF's hundredths on a running clock so the loop keeps its length: 12 fps
    /// plays 8, 8, 9 hundredths. The extra ten-thousandth keeps ImageIO from rounding 0.09 down to 0.08.
    static func delay(_ index: Int, fps: Int) -> Double {
        let start = (Double(index) * 100 / Double(fps)).rounded()
        let end = (Double(index + 1) * 100 / Double(fps)).rounded()
        return (end - start) / 100 + 0.0001
    }

    /// The Balanced recipe at a chosen size: light smoothing, one palette for every frame. Returns the bytes written.
    private nonisolated static func write(_ images: [CIImage], side: Int, palette: CIImage, fps: Int, context: CIContext, to url: URL) throws -> Int {
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: url)
        guard let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, images.count, nil) else { throw Failure.unwritable }
        CGImageDestinationSetProperties(output, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (index, input) in images.enumerated() {
            try Task.checkCancellation()
            let added = autoreleasepool {
                let scale = Double(side) / max(input.extent.width, input.extent.height)
                let bounds = CGRect(x: 0, y: 0, width: (input.extent.width * scale).rounded(), height: (input.extent.height * scale).rounded())
                let scaled = input.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
                let smooth = scaled.clampedToExtent().applyingGaussianBlur(sigma: 0.6).cropped(to: bounds)
                let colors = smooth.applyingFilter("CIPalettize", parameters: ["inputPaletteImage": palette])
                guard let image = context.createCGImage(colors, from: bounds) else { return false }
                CGImageDestinationAddImage(output, image, [
                    kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay(index, fps: fps)],
                ] as CFDictionary)
                return true
            }
            guard added else { throw Failure.unwritable }
        }
        guard CGImageDestinationFinalize(output) else { throw Failure.unwritable }
        // Not `resourceValues`: it can hand back the size of the file this replaced.
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }
}

/// A video dropped on the GIFs shelf, made into a GIF with the settings on show. Each change makes it again and
/// stops the one in flight. Everything it writes is in `folder`, hidden inside the shelf's directory.
@MainActor
@Observable
final class VideoGIFDraft {
    enum State: Equatable {
        case working
        case ready(VideoGIF)
        case failed(String)
    }

    let video: URL
    var quality = VideoGIFQuality.medium {
        didSet { if quality != oldValue { make() } }
    }
    var fps = VideoGIFEncoder.defaultFrameRate {
        didSet { if fps != oldValue { make() } }
    }
    private(set) var state = State.working
    /// The video's first frame, shown while the first GIF is made.
    private(set) var poster: CGImage?

    /// The kept GIF's name: the video's, as a GIF.
    var name: String { video.deletingPathExtension().lastPathComponent + ".gif" }

    @ObservationIgnored let folder: URL
    @ObservationIgnored private var frames: VideoFrames?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(video: URL, folder: URL) {
        self.video = video
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        make()
    }

    private func make() {
        task?.cancel()
        if case .ready(let old) = state { try? FileManager.default.removeItem(at: old.url) }
        state = .working
        let (quality, fps, video, cached) = (quality, fps, video, frames)
        let output = folder.appendingPathComponent("\(UUID().uuidString).gif")
        task = Task {
            do {
                let frames = if let cached, cached.fps == fps { cached } else { try await VideoGIFEncoder.frames(from: video, fps: fps) }
                try Task.checkCancellation()
                self.frames = frames
                if poster == nil { poster = frames.images.first }
                let gif = try await VideoGIFEncoder.make(frames, quality: quality, to: output)
                try Task.checkCancellation()
                state = .ready(gif)
            } catch {
                try? FileManager.default.removeItem(at: output)
                // A stopped read can end early and look like a broken video; a newer make owns the state by now.
                guard !Task.isCancelled else { return }
                state = .failed((error as? LocalizedError)?.errorDescription ?? VideoGIFEncoder.Failure.unwritable.errorDescription!)
            }
        }
    }

    /// Stops any GIF in flight and deletes everything made.
    func discard() {
        task?.cancel()
        task = nil
        try? FileManager.default.removeItem(at: folder)
    }
}
