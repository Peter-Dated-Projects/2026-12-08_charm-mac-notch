import AppKit
import SwiftUI
import XCTest
@testable import Island

/// Renders the real island views off screen, one image per state and display profile.
///
/// This complements the UI tests' screenshots: it needs no UI Automation permission and puts nothing on screen,
/// so it runs anywhere the unit tests do. Images are attached to the test results and, when
/// `ISLAND_SNAPSHOT_DIR` is set (see `./frieren.sh screenshots`), also written there as PNGs.
@MainActor
final class SnapshotTests: XCTestCase {
    private func render(_ name: String, arguments: [String], expand tab: IslandTab? = nil) async throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing"] + arguments))
        await environment.prepare()
        await environment.spotify.refresh()
        // The needs-permission scenario is reached by a poll, which the snapshot must not wait on a timer for.
        await (environment.clipboardMonitor as? PollingClipboardMonitor)?.poll()
        if let tab { environment.state.open(tab) }

        // The island's body as shown, plus the margin its shadow and notch flare are drawn in.
        let body = environment.state.currentBody
        let margin = DesignTokens.shadowPadding
        let size = CGSize(width: body.width + 2 * margin, height: body.height + margin)
        let content = IslandRootView(state: environment.state, clipboard: environment.clipboard, spotify: environment.spotify, timer: environment.timer)
            .frame(width: size.width, height: size.height)
            // A mid-grey backdrop shows the island's outline, which a black one would hide.
            .background(Color(white: 0.55))

        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hostingView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        // Let SwiftUI settle its first layout and any `.task` work before capturing.
        try await Task.sleep(for: .milliseconds(150))
        hostingView.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds))
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        XCTAssertGreaterThan(png.count, 500, "\(name) rendered an empty image")

        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        if let directory = ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT_DIR"], !directory.isEmpty {
            let folder = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try png.write(to: folder.appendingPathComponent("\(name).png"))
        }
    }

    private func demo(_ profile: DisplayProfile, _ extra: String...) -> [String] {
        ["--demo-data", "--simulate-display=\(profile.rawValue)"] + extra
    }

    // MARK: Collapsed, every display profile

    func testCollapsedNotchless() async throws {
        try await render("collapsed-notchless", arguments: demo(.notchless))
    }

    func testCollapsedNotched() async throws {
        try await render("collapsed-notched", arguments: demo(.notched))
    }

    func testCollapsedExternal() async throws {
        try await render("collapsed-external", arguments: demo(.external))
    }

    func testCollapsedNeutralSpotify() async throws {
        try await render("collapsed-neutral", arguments: ["--simulate-display=notchless"])
    }

    // MARK: Tabs

    func testClipboardTab() async throws {
        try await render("clipboard-notchless", arguments: demo(.notchless), expand: .clipboard)
    }

    func testClipboardTabBesideNotch() async throws {
        try await render("clipboard-notched", arguments: demo(.notched), expand: .clipboard)
    }

    func testSpotifyTab() async throws {
        try await render("spotify-notchless", arguments: demo(.notchless), expand: .spotify)
    }

    func testSpotifyTabBesideNotch() async throws {
        try await render("spotify-notched", arguments: demo(.notched), expand: .spotify)
    }

    func testSpotifyPaused() async throws {
        try await render("spotify-paused", arguments: demo(.notchless, "--demo-spotify=paused"), expand: .spotify)
    }

    // MARK: Empty and error states

    func testClipboardOnboarding() async throws {
        try await render("clipboard-onboarding", arguments: ["--simulate-display=notchless"], expand: .clipboard)
    }

    func testClipboardEmpty() async throws {
        try await render("clipboard-empty", arguments: demo(.notchless, "--demo-clipboard=empty"), expand: .clipboard)
    }

    func testClipboardPaused() async throws {
        try await render("clipboard-paused", arguments: demo(.notchless, "--demo-clipboard=paused"), expand: .clipboard)
    }

    func testClipboardNeedsPermission() async throws {
        try await render("clipboard-needs-permission", arguments: demo(.notchless, "--demo-clipboard=needs-permission"), expand: .clipboard)
    }

    func testClipboardDenied() async throws {
        try await render("clipboard-denied", arguments: demo(.notchless, "--demo-clipboard=denied"), expand: .clipboard)
    }

    func testSpotifyNotRunning() async throws {
        try await render("spotify-not-running", arguments: ["--simulate-display=notchless"], expand: .spotify)
    }

    func testSpotifyNotInstalled() async throws {
        try await render("spotify-not-installed", arguments: demo(.notchless, "--demo-spotify=not-installed"), expand: .spotify)
    }

    func testSpotifyPermissionDenied() async throws {
        try await render("spotify-denied", arguments: demo(.notchless, "--demo-spotify=denied"), expand: .spotify)
    }

    func testSpotifyStopped() async throws {
        try await render("spotify-stopped", arguments: demo(.notchless, "--demo-spotify=stopped"), expand: .spotify)
    }

    func testSpotifyError() async throws {
        try await render("spotify-error", arguments: demo(.notchless, "--demo-spotify=error"), expand: .spotify)
    }

    // MARK: Timer

    func testTimerIdle() async throws {
        try await render("timer-idle", arguments: demo(.notchless), expand: .timer)
    }

    func testTimerRunning() async throws {
        try await render("timer-running-notchless", arguments: demo(.notchless, "--demo-timer=running"), expand: .timer)
    }

    func testTimerRunningBesideNotch() async throws {
        try await render("timer-running-notched", arguments: demo(.notched, "--demo-timer=running"), expand: .timer)
    }

    func testTimerPaused() async throws {
        try await render("timer-paused", arguments: demo(.notchless, "--demo-timer=paused"), expand: .timer)
    }

    func testTimerFinished() async throws {
        try await render("timer-finished", arguments: demo(.notchless, "--demo-timer=finished"), expand: .timer)
    }

    func testCollapsedTimer() async throws {
        try await render("collapsed-timer-notchless", arguments: demo(.notchless, "--demo-timer=running"))
    }

    func testCollapsedTimerBesideNotch() async throws {
        try await render("collapsed-timer-notched", arguments: demo(.notched, "--demo-timer=running"))
    }
}
