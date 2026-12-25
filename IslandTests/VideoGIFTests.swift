import ImageIO
import XCTest
@testable import Island

/// Videos dropped on the GIFs shelf: nothing is kept until Add GIF, and what's kept fits the size chosen.
@MainActor
final class VideoGIFTests: XCTestCase {
    private func shelf() -> FilesStore {
        FilesStore(directory: TestSupport.temporaryDirectory(for: self).appendingPathComponent("GIFs", isDirectory: true), accepts: [.gif])
    }

    private func video(_ name: String = "sunset clip.mp4", seconds: Double = 3, noisy: Bool = false) async throws -> URL {
        let folder = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try await TestSupport.writeVideo(to: url, seconds: seconds, noisy: noisy)
        return url
    }

    private func made(_ draft: VideoGIFDraft, file: StaticString = #filePath, line: UInt = #line) async throws -> VideoGIF {
        await TestSupport.waitUntil(timeout: 60) { draft.state != .working }
        guard case .ready(let gif) = draft.state else {
            XCTFail("no GIF: \(draft.state)", file: file, line: line)
            throw CocoaError(.fileReadUnknown)
        }
        return gif
    }

    /// Each frame's delay in hundredths, as a GIF reader sees them.
    private func delays(_ url: URL) throws -> [Int] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        return (0..<CGImageSourceGetCount(source)).map { index in
            let gif = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any])?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            return Int((((gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double) ?? 0) * 100).rounded())
        }
    }

    func testThePlanShrinksTheGIFToFitThenShortensIt() {
        func plan(_ budget: Int, largest: Int = 480) -> VideoGIFEncoder.Plan {
            VideoGIFEncoder.plan(budget: budget, bytesPerPixel: 0.25, aspect: 9.0 / 16, frames: 48, fps: 12, largest: largest)
        }
        XCTAssertEqual(plan(10_000_000), .init(side: 480, frames: 48), "never larger than 480")
        XCTAssertEqual(plan(10_000_000, largest: 160), .init(side: 160, frames: 48), "a small video isn't blown up")
        // 460,000 bytes over 48 frames of 16:9 at a quarter of a byte a pixel: a 261 px long side.
        XCTAssertEqual(plan(500_000), .init(side: 261, frames: 48))
        // Below 200 px it keeps 200 and uses fewer frames...
        XCTAssertEqual(plan(100_000), .init(side: 200, frames: 16))
        // ...but never under a second's worth.
        XCTAssertEqual(plan(10_000), .init(side: 200, frames: 12))
    }

    func testFrameDelaysKeepTheLoopsLength() {
        let twelve = (0..<12).map { Int((VideoGIFEncoder.delay($0, fps: 12) * 100).rounded(.down)) }
        XCTAssertEqual(twelve.reduce(0, +), 100, "\(twelve)")
        XCTAssertEqual(Set(twelve), [8, 9])
        XCTAssertEqual((0..<8).map { Int((VideoGIFEncoder.delay($0, fps: 8) * 100).rounded(.down)) }.reduce(0, +), 100)
    }

    func testADroppedVideoWaitsForItsSettingsThenKeepsAGIFUnderTheSizeChosen() async throws {
        let store = shelf()
        await store.add([try await video()])
        let draft = try XCTUnwrap(store.videoDraft)
        XCTAssertTrue(store.items.isEmpty, "nothing is kept before Add GIF")
        XCTAssertNil(store.errorMessage)

        var widths: [Int] = []
        for quality in VideoGIFQuality.allCases {
            draft.quality = quality
            let gif = try await made(draft)
            XCTAssertLessThanOrEqual(gif.bytes, quality.budget, "\(quality)")
            XCTAssertEqual(gif.fps, 12)
            widths.append(gif.width)
        }
        XCTAssertEqual(widths, widths.sorted(), "a bigger budget is never a smaller GIF")

        let gif = try await made(draft)
        XCTAssertEqual(gif.height * 640, gif.width * 360, accuracy: 640, "the video's shape")
        let delays = try delays(gif.url)
        XCTAssertEqual(delays.count, 36, "three seconds at 12 fps")
        XCTAssertEqual(delays.reduce(0, +), 300, "and it plays for three seconds")

        await store.keepVideoGIF()
        XCTAssertNil(store.videoDraft)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.items.map(\.name), ["sunset clip.gif"])
        XCTAssertEqual(store.items.first?.size, Int64(gif.bytes), "kept as made, not Balanced again")
        XCTAssertNotNil(store.items.first?.previewURL, "with the shelf's tile preview")
        let folders = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertEqual(folders, [store.items[0].id], "the setup's working files are gone")
    }

    func testALowerFrameRateMakesALargerGIFForTheSameSize() async throws {
        let store = shelf()
        await store.add([try await video(noisy: true)])
        let draft = try XCTUnwrap(store.videoDraft)
        draft.quality = .low
        draft.fps = 8
        let slow = try await made(draft)
        draft.fps = 20
        let fast = try await made(draft)
        XCTAssertLessThanOrEqual(slow.bytes, VideoGIFQuality.low.budget)
        XCTAssertLessThanOrEqual(fast.bytes, VideoGIFQuality.low.budget)
        XCTAssertGreaterThan(slow.width, fast.width)
    }

    func testALongVideoUsesItsFirstTenSeconds() async throws {
        let store = shelf()
        await store.add([try await video(seconds: 11.5)])
        let draft = try XCTUnwrap(store.videoDraft)
        draft.fps = 8
        draft.quality = .high
        let gif = try await made(draft)
        XCTAssertEqual(gif.seconds, 10)
        XCTAssertEqual(gif.videoSeconds, 11.5, accuracy: 0.1)
        XCTAssertTrue(gif.isShortened)
        XCTAssertEqual(try delays(gif.url).count, 80)
    }

    func testCancelKeepsNothing() async throws {
        let store = shelf()
        await store.add([try await video()])
        let draft = try XCTUnwrap(store.videoDraft)
        let leftover = store.directory.appendingPathComponent(".video-from-before-a-quit", isDirectory: true)
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        store.reload()
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path), "an old setup's files are cleared")
        XCTAssertTrue(FileManager.default.fileExists(atPath: draft.folder.path), "the open one's are not")
        store.discardVideoGIF()
        XCTAssertNil(store.videoDraft)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: draft.folder.path), "nothing made is left behind")
    }

    func testAVideoThatWontReadSaysSoAndOnlyOneVideoAtATime() async throws {
        let folder = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let broken = folder.appendingPathComponent("broken.mp4")
        try Data("not a video".utf8).write(to: broken)
        let other = folder.appendingPathComponent("other.mov")
        try Data("x".utf8).write(to: other)
        let store = shelf()
        await store.add([broken, other])
        XCTAssertEqual(store.errorMessage, "One video at a time: skipped other.mov.")
        let draft = try XCTUnwrap(store.videoDraft)
        await TestSupport.waitUntil(timeout: 10) { draft.state != .working }
        XCTAssertEqual(draft.state, .failed("Couldn't read this video."))
    }

    func testTheFilesShelfKeepsVideosAsFiles() async throws {
        let store = FilesStore(directory: TestSupport.temporaryDirectory(for: self).appendingPathComponent("Files", isDirectory: true), onSameVolume: { _, _ in true })
        await store.add([try await video()])
        XCTAssertNil(store.videoDraft)
        XCTAssertEqual(store.items.map(\.name), ["sunset clip.mp4"])
    }
}
