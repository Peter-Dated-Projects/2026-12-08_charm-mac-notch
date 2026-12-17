import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Island

/// Drag and drop through the real island view, headless: the view sits in a window that is never shown, and the
/// drags are handed straight to it, so no pointer moves, no other app is involved, and files land in a throwaway
/// folder. This is how drops are checked; never with real pointer events against a running copy of the app.
@MainActor
final class HeadlessDropTests: XCTestCase {
    private var environment: AppEnvironment!
    private var hostingView: NSHostingView<AnyView>!
    private var window: NSWindow!
    private var pasteboard: NSPasteboard!
    private var outside: URL!

    override func setUp() async throws {
        environment = try TestSupport.environment(["--ui-testing", "--simulate-display=notchless"], for: self)
        await environment.prepare()
        // Sized like the real panel: big enough for the tallest island, with the island at the top and the rest
        // transparent.
        let tallest = environment.state.placement.expanded
        let size = CGSize(width: tallest.width + 2 * DesignTokens.shadowPadding, height: tallest.height + DesignTokens.shadowPadding)
        let root = IslandRootView(state: environment.state, files: environment.files, gifs: environment.gifs, spotify: environment.spotify, timer: environment.timer, voice: environment.voice)
            .frame(width: size.width, height: size.height)
        hostingView = NSHostingView(rootView: AnyView(root))
        hostingView.frame = CGRect(origin: .zero, size: size)
        window = NSWindow(contentRect: hostingView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        // A private, named pasteboard for the drag, never the general one.
        pasteboard = NSPasteboard(name: NSPasteboard.Name("island.tests.\(UUID().uuidString)"))
        addTeardownBlock { [pasteboard] in pasteboard?.releaseGlobally() }
        outside = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    // MARK: Points, in the window's coordinates (origin bottom left)

    /// The middle of the closed island.
    private var onClosedIsland: NSPoint {
        NSPoint(x: hostingView.bounds.midX, y: hostingView.bounds.maxY - environment.state.placement.collapsed.height / 2)
    }

    /// Inside the open island's body, below the header.
    private var onOpenIsland: NSPoint {
        NSPoint(x: hostingView.bounds.midX, y: hostingView.bounds.maxY - 120)
    }

    /// Low in the window, beside the closed island: transparent, where drags belong to the app underneath.
    private var onTransparentArea: NSPoint {
        NSPoint(x: hostingView.bounds.minX + 10, y: hostingView.bounds.minY + 10)
    }

    private func drag(_ urls: [URL], at point: NSPoint) -> HeadlessDrag {
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
        return HeadlessDrag(pasteboard: pasteboard, location: point, window: window)
    }

    /// Where AppKit would deliver a drag at `point`: the frontmost view under it that registered for one of the
    /// dragged types. Nil means the window has no taker there, so the drag goes to the app underneath.
    private func destination(at point: NSPoint, for info: HeadlessDrag) -> NSView? {
        // Matched as AppKit does, by conformance: a view registered for public.item takes a file URL.
        let dragged = (info.draggingPasteboard.types ?? []).compactMap { UTType($0.rawValue) }
        func takes(_ view: NSView) -> Bool {
            view.registeredDraggedTypes.compactMap { UTType($0.rawValue) }.contains { registered in
                dragged.contains { $0.conforms(to: registered) }
            }
        }
        func search(_ view: NSView) -> NSView? {
            guard view.bounds.contains(view.convert(point, from: nil)) else { return nil }
            for subview in view.subviews.reversed() {
                if let found = search(subview) { return found }
            }
            return takes(view) ? view : nil
        }
        return search(hostingView)
    }

    private func settle() async {
        hostingView.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(150))
        hostingView.layoutSubtreeIfNeeded()
    }

    private func file(_ name: String) throws -> URL {
        let url = outside.appendingPathComponent(name)
        try Data("dropped".utf8).write(to: url)
        return url
    }

    private func gif(_ name: String) throws -> URL {
        let url = outside.appendingPathComponent(name)
        try DemoData.writeGIF(DemoData.gifs[0], to: url, frames: 2)
        return url
    }

    /// Enters at `point`, then drops there, as a drag that ends where it arrived.
    private func drop(_ info: HeadlessDrag, at point: NSPoint) async throws {
        info.location = point
        let target = try XCTUnwrap(destination(at: point, for: info), "something takes drops there")
        XCTAssertNotEqual(target.draggingEntered(info), [])
        await settle()
        let current = try XCTUnwrap(destination(at: point, for: info))
        XCTAssertNotEqual(current.draggingUpdated(info), [])
        XCTAssertTrue(current.prepareForDragOperation(info))
        XCTAssertTrue(current.performDragOperation(info))
        current.concludeDragOperation(info)
    }

    /// The middle of pane `index`'s pill or dot. Each one is its own drop target, so they're found as AppKit would
    /// find them: the registered views along the bottom row of the open island, left to right.
    private func paneDot(_ index: Int) throws -> NSPoint {
        let rowTop = hostingView.bounds.maxY - environment.state.currentBody.height + DesignTokens.paneDotsHeight
        func targets(in view: NSView) -> [NSRect] {
            let own = view.registeredDraggedTypes.isEmpty ? [] : [view.convert(view.bounds, to: nil)]
            return own + view.subviews.flatMap(targets(in:))
        }
        let dots = targets(in: hostingView).filter { $0.midY < rowTop }.sorted { $0.minX < $1.minX }
        let dot = try XCTUnwrap(dots.indices.contains(index) ? dots[index] : nil, "no pane dot \(index) among \(dots)")
        return NSPoint(x: dot.midX, y: dot.midY)
    }

    // MARK: Tests

    func testDraggingAFileOverTheClosedIslandPeeksAtFilesAndDroppingKeepsIt() async throws {
        let url = try file("dropped.txt")
        let info = drag([url], at: onClosedIsland)

        let closed = try XCTUnwrap(destination(at: onClosedIsland, for: info), "the closed island takes drops")
        XCTAssertNotEqual(closed.draggingEntered(info), [], "the closed island accepts a file")
        await settle()
        XCTAssertTrue(environment.state.isExpanded, "a file over the island opens it")
        XCTAssertEqual(environment.state.selectedTab, .files)
        XCTAssertFalse(environment.state.isPinned, "a drag never takes keyboard focus")

        info.location = onOpenIsland
        let open = try XCTUnwrap(destination(at: onOpenIsland, for: info), "the open island takes drops over its whole body")
        XCTAssertNotEqual(open.draggingUpdated(info), [])
        XCTAssertTrue(open.prepareForDragOperation(info))
        XCTAssertTrue(open.performDragOperation(info))
        open.concludeDragOperation(info)

        await TestSupport.waitUntil { !environment.files.items.isEmpty }
        XCTAssertEqual(environment.files.items.map(\.name), ["dropped.txt"])
        XCTAssertTrue(environment.files.directory.path.hasPrefix(FileManager.default.temporaryDirectory.path), "the throwaway folder, never the real one")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "the original stays where it was")
    }

    func testAGIFDroppedOnTheGIFsPaneIsKeptThere() async throws {
        environment.state.panes[.files] = 1
        environment.state.open(.files)
        await settle()

        try await drop(drag([try gif("party.gif")], at: onOpenIsland), at: onOpenIsland)
        await TestSupport.waitUntil { !environment.gifs.items.isEmpty }
        XCTAssertEqual(environment.gifs.items.map(\.name), ["party.gif"])
        XCTAssertTrue(environment.files.items.isEmpty, "the pane on show decides where a drop goes")
    }

    func testTheGIFsPaneTurnsAwayOtherFiles() async throws {
        environment.state.panes[.files] = 1
        environment.state.open(.files)
        await settle()

        try await drop(drag([try file("notes.txt")], at: onOpenIsland), at: onOpenIsland)
        await TestSupport.waitUntil { environment.gifs.errorMessage != nil }
        XCTAssertTrue(environment.gifs.items.isEmpty)
        XCTAssertEqual(environment.gifs.errorMessage, "Skipped notes.txt: only GIFs go here.")
    }

    func testDraggingOverAPaneDotSwitchesToThatPane() async throws {
        environment.state.open(.files)
        await settle()
        XCTAssertEqual(environment.state.panes[.files] ?? 0, 0)

        let point = try paneDot(1)
        let info = drag([try gif("aimed.gif")], at: point)
        let dot = try XCTUnwrap(destination(at: point, for: info), "the GIFs dot takes drags")
        XCTAssertNotEqual(dot.draggingEntered(info), [])
        await settle()
        XCTAssertEqual(environment.state.panes[.files], 1, "hovering a dragged GIF over the dot shows the GIFs pane")

        XCTAssertTrue(dot.performDragOperation(info))
        await TestSupport.waitUntil { !environment.gifs.items.isEmpty }
        XCTAssertEqual(environment.gifs.items.map(\.name), ["aimed.gif"], "and dropping on the dot keeps it there")
    }

    func testTheTransparentAreaDoesNotTakeDrops() async throws {
        let info = drag([try file("passing-through.txt")], at: onTransparentArea)

        XCTAssertNil(destination(at: onTransparentArea, for: info), "drags there belong to the app underneath")
        XCTAssertFalse(environment.state.isExpanded)
    }

    func testAWebLinkIsNotAFile() async throws {
        pasteboard.clearContents()
        pasteboard.writeObjects([URL(string: "https://example.com/page")! as NSURL])
        let info = HeadlessDrag(pasteboard: pasteboard, location: onClosedIsland, window: window)
        let closed = try XCTUnwrap(destination(at: onClosedIsland, for: info))

        XCTAssertEqual(closed.draggingEntered(info), [], "only files are taken")
        await settle()
        XCTAssertFalse(environment.state.isExpanded)
    }
}

/// A drag handed straight to a view. Only what SwiftUI's drop handling reads is real; the rest is inert.
private final class HeadlessDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    var location: NSPoint
    weak var window: NSWindow?

    init(pasteboard: NSPasteboard, location: NSPoint, window: NSWindow) {
        draggingPasteboard = pasteboard
        self.location = location
        self.window = window
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    /// What the destination last answered. AppKit's own drag info answers this undocumented message, and SwiftUI's
    /// drop handling sends it; only the test double needs it.
    private var lastOperation: NSDragOperation = []
    @objc func _lastDragDestinationOperation() -> UInt { lastOperation.rawValue }
    @objc func _setLastDragDestinationOperation(_ operation: UInt) { lastOperation = NSDragOperation(rawValue: operation) }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}

    /// One dragging item per pasteboard item, as a real drag of those items would have.
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {
        var stop: ObjCBool = false
        for (index, item) in (draggingPasteboard.pasteboardItems ?? []).enumerated() {
            block(NSDraggingItem(pasteboardWriter: item), index, &stop)
            if stop.boolValue { break }
        }
    }
}
