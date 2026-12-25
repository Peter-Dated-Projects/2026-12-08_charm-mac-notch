import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Fixed content for `--demo-data`, so UI tests and screenshots always see the same files and GIFs.
enum DemoData {
    struct File {
        let name: String
        /// Bytes of filler, or nil for a folder.
        let size: Int?
        /// How long before launch it was "added".
        let age: TimeInterval
    }

    /// Newest first: a mix of documents, an image, a folder and a long name.
    static let files: [File] = [
        File(name: "Screenshot 2026-12-09 at 10.42.13.png", size: 412_000, age: 2 * 60),
        File(name: "Invoice-2026-11.pdf", size: 86_000, age: 47 * 60),
        File(name: "brand-assets", size: nil, age: 3 * 3600),
        File(name: "Quarterly planning notes — final, really final this time.md", size: 6_200, age: 26 * 3600),
        File(name: "demo-recording.mov", size: 2_400_000, age: 3 * 86_400),
    ]

    /// Words heard so far in a demo recording.
    static let liveText = "Okay, three things for tomorrow. Send the contract back to Priya, book the venue for the offsite, and"

    /// A short exchange for the demo's Chat.
    static let conversation = [
        ChatMessage(role: .user, text: "What's on my list for tomorrow?"),
        ChatMessage(role: .assistant, text: FakeChat.answer),
        ChatMessage(role: .user, text: "Which one first?"),
        ChatMessage(role: .assistant, text: "The contract: Priya is waiting on it, and it takes five minutes."),
    ]

    /// Newest first: a short note, a long one that wraps, and an older one.
    static func voiceNotes(now: Date) -> [VoiceNote] {
        [
            ("Pick up oat milk on the way home, and move Thursday's call to the afternoon.", 4 * 60),
            ("Idea for the landing page: lead with the drop-a-file demo, then the timer, then Spotify. Keep the hero under ten words and show the notch, not a mock-up.", 52 * 60),
            ("Ask Sam whether the release notes go out before or after the beta.", 26 * 3600),
        ].map { VoiceNote(id: UUID(), date: now.addingTimeInterval(-TimeInterval($0.1)), text: $0.0) }
    }

    /// Writes the demo files somewhere temporary, then adds them to `store` with their ages.
    @MainActor
    static func seedFiles(into store: FilesStore, now: Date) async throws {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("CharmNotchDemo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        // Oldest first, each with its own clock, so they sort as listed.
        for file in files.reversed() {
            let url = staging.appendingPathComponent(file.name)
            if let size = file.size {
                // Sparse: it reports its full size but takes no space, since tests make many of these.
                FileManager.default.createFile(atPath: url.path, contents: nil)
                let handle = try FileHandle(forWritingTo: url)
                try handle.truncate(atOffset: UInt64(size))
                try handle.close()
            } else {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            let seeded = FilesStore(directory: store.directory, now: { now.addingTimeInterval(-file.age) })
            await seeded.add([url])
        }
        store.reload()
    }

    // MARK: GIFs

    struct GIF {
        let name: String
        let width: Int
        let height: Int
        /// Background, then the ball that moves across it.
        let colors: (CGColor, CGColor)
    }

    /// Wide, square and tall, so the grid's cropping shows.
    static let gifs: [GIF] = [
        GIF(name: "wave.gif", width: 160, height: 90, colors: (rgb(0x10263F), rgb(0xF2E6C9))),
        GIF(name: "bounce.gif", width: 100, height: 100, colors: (rgb(0xD9552B), rgb(0xF7D9A8))),
        GIF(name: "rain.gif", width: 90, height: 160, colors: (rgb(0x1E3B33), rgb(0xE9B44C))),
        GIF(name: "spinner.gif", width: 100, height: 100, colors: (rgb(0x2B2D42), rgb(0x8D99AE))),
        GIF(name: "sunset-loop.gif", width: 160, height: 100, colors: (rgb(0x6A0572), rgb(0xFFB703))),
        GIF(name: "confetti.gif", width: 120, height: 120, colors: (rgb(0x023047), rgb(0x8ECAE6))),
        GIF(name: "thumbs-up.gif", width: 100, height: 140, colors: (rgb(0x3A0CA3), rgb(0xF72585))),
    ]

    /// Draws the demo GIFs somewhere temporary, then adds them to `store`, newest first as listed.
    @MainActor
    static func seedGIFs(into store: FilesStore, now: Date) async throws {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("CharmNotchDemo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        for (index, gif) in gifs.enumerated().reversed() {
            let url = staging.appendingPathComponent(gif.name)
            try writeGIF(gif, to: url)
            let seeded = FilesStore(directory: store.directory, accepts: store.accepts, now: { now.addingTimeInterval(-Double(index) * 600) })
            await seeded.add([url])
        }
        store.reload()
    }

    /// A looping GIF of a ball crossing the frame, eight frames.
    static func writeGIF(_ gif: GIF, to url: URL, frames: Int = 8) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProperties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary
        let radius = CGFloat(min(gif.width, gif.height)) / 5
        for frame in 0..<frames {
            guard let context = CGContext(
                data: nil, width: gif.width, height: gif.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw CocoaError(.fileWriteUnknown) }
            context.setFillColor(gif.colors.0)
            context.fill(CGRect(x: 0, y: 0, width: gif.width, height: gif.height))
            let progress = CGFloat(frame) / CGFloat(frames)
            let x = radius + progress * (CGFloat(gif.width) - 2 * radius)
            let y = CGFloat(gif.height) / 2 + sin(progress * 2 * .pi) * CGFloat(gif.height) / 5
            context.setFillColor(gif.colors.1)
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
            guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, image, frameProperties)
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func rgb(_ hex: UInt32) -> CGColor {
        CGColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
