import AppKit
import Carbon.HIToolbox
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
    private func render(
        _ name: String, arguments: [String], expand tab: IslandTab? = nil, pane: Int = 0,
        setUp: (AppEnvironment) async throws -> Void = { _ in }
    ) async throws {
        let environment = try TestSupport.environment(["--ui-testing"] + arguments, for: self)
        await environment.prepare()
        try await setUp(environment)
        await environment.spotify.refresh()
        environment.state.panes[.files] = pane
        if let tab { environment.state.open(tab) }

        // The island's body as shown, plus the margin its shadow and notch flare are drawn in.
        let body = environment.state.currentBody
        let margin = DesignTokens.shadowPadding
        let size = CGSize(width: body.width + 2 * margin, height: body.height + margin)
        let content = IslandRootView(state: environment.state, files: environment.files, gifs: environment.gifs, spotify: environment.spotify, timer: environment.timer, voice: environment.voice, showsVoiceGlow: false)
            .frame(width: size.width, height: size.height)
            // A mid-grey backdrop shows the island's outline, which a black one would hide.
            .background(Color(white: 0.55))

        try await capture(name, view: content, size: size)
    }

    private func capture(_ name: String, view: some View, size: CGSize) async throws {
        let hostingView = NSHostingView(rootView: view)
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

    func testFilesTab() async throws {
        try await render("files-notchless", arguments: demo(.notchless), expand: .files)
    }

    func testFilesTabBesideNotch() async throws {
        try await render("files-notched", arguments: demo(.notched), expand: .files)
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

    func testGIFsPane() async throws {
        try await render("gifs-notchless", arguments: demo(.notchless), expand: .files, pane: 1)
    }

    func testGIFsPaneBesideNotch() async throws {
        try await render("gifs-notched", arguments: demo(.notched), expand: .files, pane: 1)
    }

    func testGIFsPaneRefusingAFile() async throws {
        try await render("gifs-refused", arguments: demo(.notchless), expand: .files, pane: 1) { environment in
            let folder = TestSupport.temporaryDirectory(for: self)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("quarterly-report.pdf")
            try Data("x".utf8).write(to: file)
            await environment.gifs.add([file])
        }
    }

    func testGIFsEmpty() async throws {
        try await render("gifs-empty", arguments: ["--simulate-display=notchless"], expand: .files, pane: 1)
    }

    func testFilesEmpty() async throws {
        try await render("files-empty", arguments: ["--simulate-display=notchless"], expand: .files)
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

    // MARK: Voice

    func testVoiceShortcutSettings() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        let view = SettingsView(environment: environment)
        let size = NSHostingView(rootView: view).fittingSize
        try await capture("voice-shortcut-settings", view: view, size: size)
    }

    func testVoiceFnPermissionSettings() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.voiceShortcuts.setShortcut(.fnAlone)
        environment.voiceShortcuts.setEnabled(true)
        let view = SettingsView(environment: environment)
        let size = NSHostingView(rootView: view).fittingSize
        try await capture("voice-fn-permission-settings", view: view, size: size)
    }

    func testVoiceNotes() async throws {
        try await render("voice-notes", arguments: demo(.notchless), expand: .voice)
    }

    func testVoiceNotesBesideNotch() async throws {
        try await render("voice-notes-notched", arguments: demo(.notched), expand: .voice)
    }

    func testVoiceEmpty() async throws {
        try await render("voice-empty", arguments: demo(.notchless, "--demo-voice=empty"), expand: .voice) {
            $0.voice.autoCopiesNotes = false
        }
    }

    func testVoiceNeedsModel() async throws {
        try await render("voice-needs-model", arguments: demo(.notchless, "--demo-voice=needs-model"), expand: .voice)
    }

    func testVoiceRecording() async throws {
        try await render("voice-recording", arguments: demo(.notchless, "--demo-voice=recording"), expand: .voice)
    }

    func testVoiceTranscribing() async throws {
        try await render("voice-transcribing", arguments: demo(.notchless, "--demo-voice=transcribing"), expand: .voice)
    }

    func testCollapsedVoiceRecordingBesideNotch() async throws {
        try await render("collapsed-voice-notched", arguments: demo(.notched, "--demo-voice=recording"))
    }
}
