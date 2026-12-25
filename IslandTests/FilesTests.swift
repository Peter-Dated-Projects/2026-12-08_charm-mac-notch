import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Island

@MainActor
final class FilesTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)
    private var outside: URL!

    override func setUp() async throws {
        outside = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    private func makeStore() -> FilesStore {
        FilesStore(directory: TestSupport.temporaryDirectory(for: self).appendingPathComponent("Files"), now: { [unowned self] in self.clock })
    }

    @discardableResult
    private func file(_ name: String, _ contents: String = "hello") throws -> URL {
        let url = outside.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func testAddingKeepsACopyUnderItsOwnName() async throws {
        let store = makeStore()
        let original = try file("report.pdf", "twelve bytes")
        await store.add([original])

        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(item.name, "report.pdf")
        XCTAssertEqual(item.size, 12)
        XCTAssertEqual(item.addedAt, clock)
        XCTAssertFalse(item.isLinked, "same disk: a copy, which APFS makes as a clone")
        XCTAssertNotEqual(item.url, original)
        XCTAssertTrue(item.url.standardizedFileURL.path.hasPrefix(store.directory.standardizedFileURL.path))

        try FileManager.default.removeItem(at: original)
        XCTAssertEqual(try String(contentsOf: item.url, encoding: .utf8), "twelve bytes", "the kept copy outlives the original")
    }

    func testNewestFirstAndSameNamesDontCollide() async throws {
        let store = makeStore()
        await store.add([try file("a.txt"), try file("b.txt")])
        clock += 60
        let second = outside.appendingPathComponent("later")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try Data("again".utf8).write(to: second.appendingPathComponent("a.txt"))
        await store.add([second.appendingPathComponent("a.txt")])

        XCTAssertEqual(store.items.map(\.name), ["a.txt", "a.txt", "b.txt"], "newest first; a batch keeps its order")
        XCTAssertEqual(Set(store.items.map(\.id)).count, 3)
        XCTAssertEqual(store.items.first?.addedAt, clock)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(store.items.first).url, encoding: .utf8), "again")
    }

    func testFoldersAreKeptWholeAndHaveNoSize() async throws {
        let store = makeStore()
        let folder = outside.appendingPathComponent("assets")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("logo.svg"))
        await store.add([folder])

        let item = try XCTUnwrap(store.items.first)
        XCTAssertNil(item.size)
        XCTAssertTrue(FileManager.default.fileExists(atPath: item.url.appendingPathComponent("logo.svg").path))
    }

    func testWebLinksAndFilesAlreadyKeptAreIgnored() async throws {
        let store = makeStore()
        await store.add([try file("a.txt")])
        let kept = try XCTUnwrap(store.items.first)

        await store.add([URL(string: "https://example.com/a.txt")!, kept.url])
        XCTAssertEqual(store.items.count, 1, "dragging a kept file back onto the island doesn't keep it twice")
        XCTAssertFalse(store.isAdding)
    }

    func testAFileThatCantBeCopiedIsReportedAndTheRestAreKept() async throws {
        let store = makeStore()
        await store.add([outside.appendingPathComponent("gone.txt"), try file("here.txt")])

        XCTAssertEqual(store.items.map(\.name), ["here.txt"])
        XCTAssertEqual(store.errorMessage, "Couldn't add gone.txt.")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.directory.path)
        XCTAssertEqual(leftovers.count, 1, "a failed copy leaves no empty folder behind")
    }

    func testRemoveAndClearDeleteOnlyTheKeptCopies() async throws {
        let store = makeStore()
        let original = try file("a.txt")
        await store.add([original, try file("b.txt"), try file("c.txt")])

        store.remove(try XCTUnwrap(store.items.first { $0.name == "b.txt" }))
        XCTAssertEqual(Set(store.items.map(\.name)), ["a.txt", "c.txt"])

        store.clearAll()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "the original is never touched")
        XCTAssertNil(store.errorMessage)
    }

    func testADropIsReadFromItsItemProviders() async throws {
        let store = makeStore()
        store.receive([NSItemProvider(object: try file("dropped.png") as NSURL), NSItemProvider(object: "just text" as NSString)])
        await TestSupport.waitUntil { !store.items.isEmpty }
        XCTAssertEqual(store.items.map(\.name), ["dropped.png"])
        XCTAssertFalse(store.isAdding)
    }

    func testAReloadPicksUpWhatIsOnDisk() async throws {
        let store = makeStore()
        await store.add([try file("a.txt")])
        let reopened = FilesStore(directory: store.directory)
        reopened.reload()
        XCTAssertEqual(reopened.items, store.items, "kept files survive a restart")
    }
}

@MainActor
final class FilesLinkingTests: XCTestCase {
    func testFilesOnTheSameDiskAreCopiedAndFilesOnAnotherAreLinked() async throws {
        let outside = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let original = outside.appendingPathComponent("huge.mov")
        try Data("pretend this is 10 GB".utf8).write(to: original)
        XCTAssertTrue(FilesStore.onSameVolume(original, outside), "a temporary folder and its file share a disk")

        let directory = TestSupport.temporaryDirectory(for: self)
        let store = FilesStore(directory: directory, onSameVolume: { _, _ in false })
        await store.add([original])

        let item = try XCTUnwrap(store.items.first)
        XCTAssertTrue(item.isLinked)
        XCTAssertEqual(item.url.standardizedFileURL, original.standardizedFileURL, "opening or dragging it uses the original")
        XCTAssertEqual(item.size, 21)
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent(item.id).path)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: directory.appendingPathComponent(item.id).appendingPathComponent(kept[0]).path), original.path)

        store.remove(item)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "removing a link never deletes the original")
    }

    func testALinkWhoseDiskIsGoneStillLists() async throws {
        let outside = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let original = outside.appendingPathComponent("on-the-drive.zip")
        try Data("x".utf8).write(to: original)
        let store = FilesStore(directory: TestSupport.temporaryDirectory(for: self), onSameVolume: { _, _ in false })
        await store.add([original])

        try FileManager.default.removeItem(at: original)
        store.reload()
        let item = try XCTUnwrap(store.items.first, "it stays listed so it comes back when the disk does")
        XCTAssertTrue(item.isLinked)
        XCTAssertEqual(item.name, "on-the-drive.zip")
        XCTAssertNil(item.size)
    }
}

@MainActor
final class GIFStoreTests: XCTestCase {
    private func makeStore() -> FilesStore {
        FilesStore(directory: TestSupport.temporaryDirectory(for: self).appendingPathComponent("GIFs"), accepts: [.gif])
    }

    private func outside(_ name: String, gif: Bool) throws -> URL {
        let folder = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        if gif { try DemoData.writeGIF(DemoData.gifs[1], to: url, frames: 2) } else { try Data("x".utf8).write(to: url) }
        return url
    }

    func testOnlyGIFsAreKept() async throws {
        let store = makeStore()
        await store.add([try outside("ok.gif", gif: true), try outside("photo.png", gif: false)])
        XCTAssertEqual(store.items.map(\.name), ["ok.gif"])
        XCTAssertEqual(store.errorMessage, "Skipped photo.png: only GIFs and videos go here.")
    }

    func testSmallWebGIFsWithTheSameNameKeepTheirOwnData() async throws {
        let store = makeStore()
        let first = try outside("source.gif", gif: true)
        let second = first.deletingLastPathComponent().appendingPathComponent("second.gif")
        try DemoData.writeGIF(DemoData.gifs[0], to: second, frames: 3)
        let originals = try [first, second].map { try Data(contentsOf: $0) }
        let providers = originals.map { data in
            let provider = NSItemProvider()
            provider.suggestedName = "dancing cat"
            provider.registerDataRepresentation(forTypeIdentifier: UTType.gif.identifier, visibility: .all) { completion in
                completion(data, nil)
                return nil
            }
            return provider
        }
        store.receive(providers)
        await TestSupport.waitUntil(timeout: 5) { !store.isAdding }

        XCTAssertEqual(store.items.map(\.name), ["dancing cat.gif", "dancing cat.gif"])
        XCTAssertEqual(try store.items.map { try Data(contentsOf: $0.url) }, originals, "already small GIFs keep their original bytes")
        XCTAssertTrue(store.items.allSatisfy { !$0.isLinked })
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: store.directory.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers, ["GIFs"], "the staging folder is cleaned up")
    }

    func testBalancedImportKeepsOneShareableGIFAndOneVideoPreview() async throws {
        let directory = TestSupport.temporaryDirectory(for: self).appendingPathComponent("GIFs")
        let store = FilesStore(directory: directory, accepts: [.gif], onSameVolume: { _, _ in false })
        let original = try writeLargeGIF(transparent: false)
        let bytes = try Data(contentsOf: original)
        XCTAssertGreaterThan(bytes.count, 500_000, "the fixture must exercise the encoder")
        await store.add([original])

        let kept = try XCTUnwrap(store.items.first)
        let preview = try XCTUnwrap(kept.previewURL)
        let folder = store.directory.appendingPathComponent(kept.id, isDirectory: true)
        XCTAssertEqual(kept.url.resolvingSymlinksInPath().path, folder.appendingPathComponent(original.lastPathComponent).resolvingSymlinksInPath().path)
        XCTAssertFalse(kept.isLinked, "GIFs from another volume are still kept locally")
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        let compressed = try Data(contentsOf: kept.url)
        XCTAssertLessThan(compressed.count, bytes.count * 9 / 10)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), [original.lastPathComponent, ".preview.mp4", GIFStorage.importMarker])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), [kept.id])

        let input = try gifMetadata(original)
        let output = try gifMetadata(kept.url)
        XCTAssertEqual(output.size, input.size)
        XCTAssertEqual(input.duration, 0.56, accuracy: 0.001)
        XCTAssertEqual(output.duration, input.duration, accuracy: 0.001)
        XCTAssertEqual(input.loops, 3)
        XCTAssertEqual(output.loops, input.loops)
        XCTAssertGreaterThan(output.frames, 1)
        XCTAssertLessThan(output.frames, input.frames)

        let movie = AVURLAsset(url: preview)
        let tracks = try await movie.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        let formats = try await track.load(.formatDescriptions)
        let duration = try await movie.load(.duration)
        let audio = try await movie.loadTracks(withMediaType: .audio)
        XCTAssertEqual(size, CGSize(width: 160, height: 160))
        XCTAssertEqual(formats.first.map(CMFormatDescriptionGetMediaSubType), kCMVideoCodecType_H264)
        XCTAssertEqual(duration.seconds, input.duration, accuracy: 0.025)
        XCTAssertTrue(audio.isEmpty)
        XCTAssertLessThan(try Data(contentsOf: preview).count, compressed.count)

        store.reload()
        XCTAssertEqual(store.items, [kept], "the preview is found separately when reopened")
        try assertCopiesGIF(kept.url)
    }

    func testBalancedGIFRetainsTransparencyWithoutAVideoPreview() async throws {
        let store = makeStore()
        let original = try writeLargeGIF(transparent: true, loops: nil)
        let bytes = try Data(contentsOf: original)
        XCTAssertGreaterThan(bytes.count, 500_000)
        await store.add([original])

        let kept = try XCTUnwrap(store.items.first)
        let compressed = try Data(contentsOf: kept.url)
        XCTAssertLessThan(compressed.count, bytes.count * 9 / 10, "exercise transparency in the compressed GIF, not just the copy fallback")
        XCTAssertNil(kept.previewURL)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: kept.url.deletingLastPathComponent().path)), [kept.name, GIFStorage.importMarker])
        let output = try gifMetadata(kept.url)
        XCTAssertEqual(output.loops, try gifMetadata(original).loops)
        // ImageIO reports a default loop count of 1 even without an extension. Check the encoded bytes too.
        let extensionHeader = Data([0x21, 0xff, 0x0b]) + Data("NETSCAPE2.0".utf8)
        XCTAssertNil(bytes.range(of: extensionHeader))
        XCTAssertNil(compressed.range(of: extensionHeader), "a one-shot GIF should still play just once when shared")
        let originalAlpha = try alphaRow(original, frame: 0)
        XCTAssertTrue(originalAlpha.contains(0) && originalAlpha.contains(255))
        for frame in 0..<output.frames {
            XCTAssertEqual(try alphaRow(kept.url, frame: frame), originalAlpha)
        }
    }

    private func assertCopiesGIF(_ url: URL) throws {
        // A private pasteboard: tests never touch the real clipboard.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("island.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        GIFClipboard.write(url, to: pasteboard)
        let item = try XCTUnwrap(pasteboard.pasteboardItems?.first)
        XCTAssertEqual(item.string(forType: .fileURL), url.absoluteString, "chat apps attach the file itself")
        XCTAssertEqual(item.data(forType: NSPasteboard.PasteboardType(UTType.gif.identifier)), try Data(contentsOf: url), "image-pasting apps get the GIF data")
        XCTAssertEqual(pasteboard.pasteboardItems?.count, 1)
    }

    func testARefusalCanBeDismissedAndADropThatWorksClearsIt() async throws {
        let store = makeStore()
        await store.add([try outside("photo.png", gif: false)])
        XCTAssertNotNil(store.errorMessage)
        store.dismissError()
        XCTAssertNil(store.errorMessage)

        await store.add([try outside("photo2.png", gif: false)])
        await store.add([try outside("fine.gif", gif: true)])
        XCTAssertNil(store.errorMessage, "a drop that works replaces an old refusal")
    }

    func testReloadIgnoresStagingAndDoesNotRewriteExistingGIFs() async throws {
        let store = makeStore()
        let existing = store.directory.appendingPathComponent("1800000000000-legacy", isDirectory: true)
        let staging = store.directory.appendingPathComponent(".import-1800000000001-pending", isDirectory: true)
        let original = try writeLargeGIF(transparent: false)
        for folder in [existing, staging] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: original, to: folder.appendingPathComponent(original.lastPathComponent))
        }
        let bytes = try Data(contentsOf: original)
        store.reload()
        XCTAssertEqual(store.items.map(\.id), [existing.lastPathComponent])
        let item = try XCTUnwrap(store.items.first)
        XCTAssertNil(item.previewURL)
        XCTAssertEqual(try Data(contentsOf: item.url), bytes)
    }

    func testMigrationBacksUpLegacyGIFsAndKeepsTheirShelfIDs() async throws {
        let store = makeStore()
        let files = FileManager.default
        let legacy = store.directory.appendingPathComponent("1800000000000-legacy", isDirectory: true)
        let linked = store.directory.appendingPathComponent("1800000001000-linked", isDirectory: true)
        let offline = store.directory.appendingPathComponent("1800000002000-offline", isDirectory: true)
        let original = try writeLargeGIF(transparent: false)
        let external = try outside("external.gif", gif: true)
        let missing = external.deletingLastPathComponent().appendingPathComponent("offline.gif")
        for folder in [legacy, linked, offline] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let shelfCopy = legacy.appendingPathComponent(original.lastPathComponent)
        try files.copyItem(at: original, to: shelfCopy)
        try files.createSymbolicLink(at: linked.appendingPathComponent(external.lastPathComponent), withDestinationURL: external)
        try files.createSymbolicLink(at: offline.appendingPathComponent(missing.lastPathComponent), withDestinationURL: missing)
        let originalBytes = try Data(contentsOf: original)
        let externalBytes = try Data(contentsOf: external)

        let first = try await GIFShelfMigration.run(directory: store.directory)
        XCTAssertEqual(first.migrated, 2)
        XCTAssertEqual(first.compressed, 1)
        XCTAssertGreaterThanOrEqual(first.previews, 1)
        XCTAssertEqual(first.skipped, 1)
        XCTAssertEqual(first.failed, 0)
        let backedUpGIF = first.backup.appendingPathComponent(legacy.lastPathComponent).appendingPathComponent(original.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: backedUpGIF), originalBytes)
        let backedUpLink = first.backup.appendingPathComponent(linked.lastPathComponent).appendingPathComponent(external.lastPathComponent)
        XCTAssertEqual(try files.destinationOfSymbolicLink(atPath: backedUpLink.path), external.path)
        XCTAssertEqual(try Data(contentsOf: external), externalBytes)

        store.reload()
        XCTAssertEqual(store.items.map(\.id), [offline, linked, legacy].map(\.lastPathComponent))
        XCTAssertEqual(store.items.map(\.isLinked), [true, false, false])
        let compressed = try Data(contentsOf: shelfCopy)
        XCTAssertLessThan(compressed.count, originalBytes.count * 9 / 10)
        let second = try await GIFShelfMigration.run(directory: store.directory)
        XCTAssertEqual(second.migrated, 0, "don't encode an already processed GIF again")
        XCTAssertEqual(second.skipped, 3)
        XCTAssertEqual(try Data(contentsOf: shelfCopy), compressed)
        XCTAssertEqual(Set(try files.contentsOfDirectory(atPath: store.directory.path)), Set([legacy, linked, offline].map(\.lastPathComponent)))
    }

    func testPlaybackFollowsTheViewportInAnOffscreenWindow() async throws {
        let store = makeStore()
        await store.add([try writeLargeGIF(transparent: false)])
        let sample = try XCTUnwrap(store.items.first)
        let preview = try XCTUnwrap(sample.previewURL)
        let files = FileManager.default
        for index in 0..<49 {
            let id = "\(1_800_000_000_000 + index)-test"
            let folder = store.directory.appendingPathComponent(id, isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: false)
            try files.copyItem(at: sample.url, to: folder.appendingPathComponent(sample.name))
            try files.copyItem(at: preview, to: folder.appendingPathComponent(GIFStorage.previewName))
        }
        store.reload()
        let top = try XCTUnwrap(store.items.first?.id)
        let bottom = try XCTUnwrap(store.items.last?.id)
        var scroller: ScrollViewProxy?
        let host = NSHostingView(rootView: ScrollViewReader { proxy in
            GIFsPane(store: store)
                .onAppear { scroller = proxy }
                .frame(width: 420, height: 240)
        })
        host.frame = CGRect(x: 0, y: 0, width: 420, height: 240)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        await TestSupport.waitUntil { scroller != nil }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertTrue(activePreviews(in: host).isEmpty)
            return
        }

        await TestSupport.waitUntil(timeout: 5) { self.activePreviews(in: host).contains(top) }
        let initial = activePreviews(in: host)
        XCTAssertTrue(initial.contains(top))
        XCTAssertGreaterThan(initial.count, 1, "plays more than one visible GIF without hovering")
        XCTAssertFalse(initial.contains(bottom))

        try XCTUnwrap(scroller).scrollTo(bottom, anchor: .bottom)
        await TestSupport.waitUntil(timeout: 5) {
            let visible = self.activePreviews(in: host)
            return visible.contains(bottom) && initial.isDisjoint(with: visible)
        }
        let scrolled = activePreviews(in: host)
        XCTAssertTrue(scrolled.contains(bottom), "starts newly visible tiles as the shelf scrolls")
        XCTAssertTrue(initial.isDisjoint(with: scrolled), "old previews still playing: \(initial.intersection(scrolled))")
        XCTAssertGreaterThan(scrolled.count, 1)
        withExtendedLifetime(window) {}
    }

    private func activePreviews(in view: NSView) -> Set<String> {
        let ids = view.layer?.sublayers?.compactMap { layer -> String? in
            let asset = (layer as? AVPlayerLayer)?.player?.currentItem?.asset as? AVURLAsset
            return asset?.url.deletingLastPathComponent().lastPathComponent
        } ?? []
        return view.subviews.reduce(into: Set(ids)) { $0.formUnion(activePreviews(in: $1)) }
    }

    private func writeLargeGIF(transparent: Bool, loops: Int? = 3) throws -> URL {
        let folder = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("animation.gif")
        let width = 480, height = 360, frameCount = 8
        let alpha = transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let space = CGColorSpaceCreateDeviceRGB()
        let encoder = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frameCount, nil))
        if let loops {
            CGImageDestinationSetProperties(encoder, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: loops]] as CFDictionary)
        }
        var seed: UInt32 = 1
        for frame in 0..<frameCount {
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width where !transparent || x >= width / 3 {
                    seed = 1_664_525 &* seed &+ 1_013_904_223
                    let noise = Int(seed >> 24) / 3
                    let offset = (y * width + x) * 4
                    pixels[offset] = UInt8((x / 3 + noise + frame * 8) % 256)
                    pixels[offset + 1] = UInt8(y / 3 + noise)
                    pixels[offset + 2] = UInt8((x + y) / 5 + noise)
                    pixels[offset + 3] = 255
                }
            }
            let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
            let image = try XCTUnwrap(CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
            CGImageDestinationAddImage(encoder, image, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 0.07],
            ] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(encoder))
        return url
    }

    private func gifMetadata(_ url: URL) throws -> (size: CGSize, loops: Int?, duration: Double, frames: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.gif.identifier)
        let props = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let gif = try XCTUnwrap(props?[kCGImagePropertyGIFDictionary] as? [CFString: Any])
        let width = try XCTUnwrap(gif[kCGImagePropertyGIFCanvasPixelWidth] as? Int)
        let height = try XCTUnwrap(gif[kCGImagePropertyGIFCanvasPixelHeight] as? Int)
        let count = CGImageSourceGetCount(source)
        var duration = 0.0
        for index in 0..<count {
            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let frame = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            duration += try XCTUnwrap(frame?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
        }
        return (CGSize(width: width, height: height), gif[kCGImagePropertyGIFLoopCount] as? Int, duration, count)
    }

    private func alphaRow(_ url: URL, frame: Int) throws -> [UInt8] {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, frame, nil))
        var row = [UInt8](repeating: 0, count: image.width * 4)
        try row.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(
                data: bytes.baseAddress, width: image.width, height: 1, bitsPerComponent: 8, bytesPerRow: bytes.count,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: -(image.height / 2), width: image.width, height: image.height))
        }
        return stride(from: 3, to: row.count, by: 4).map { row[$0] }
    }

    func testDemoGIFsAnimate() throws {
        let url = try outside("demo.gif", gif: true)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.gif.identifier)
    }
}
