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
        // A Spotify page or Weather pane set up above may need another height; the composition root follows it the same way.
        environment.panelController.reposition()
        environment.state.panes[.files] = pane
        if let tab { environment.state.open(tab) }

        // The island's body as shown, plus the margin its shadow and notch flare are drawn in.
        let body = environment.state.currentBody
        let margin = DesignTokens.shadowPadding
        let size = CGSize(width: body.width + 2 * margin, height: body.height + margin)
        let content = IslandRootView(state: environment.state, stores: environment.stores, isLive: false)
            .frame(width: size.width, height: size.height)
            // A mid-grey backdrop shows the island's outline, which a black one would hide.
            .background(Color(white: 0.55))

        try await capture(name, view: content, size: size)
    }

    private func capture(_ name: String, view: some View, size: CGSize, appearance: NSAppearance.Name? = nil) async throws {
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: hostingView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        // The settings window follows macOS light and dark; a render says which, so it doesn't depend on this Mac's.
        if let appearance { window.appearance = NSAppearance(named: appearance) }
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

    /// What a real launch shows until the bars are switched on in Settings: Spotify playing, the bars holding still.
    /// The demo renders above have them switched on, following the fake track.
    func testCollapsedSpotifyBarsAtRest() async throws {
        try await render("collapsed-bars-at-rest", arguments: ["--simulate-display=notched", "--demo-spotify=playing"])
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

    func testGIFsMakingAGIFFromAVideo() async throws {
        try await renderVideoSetup("gifs-video", seconds: 3, noisy: false)
    }

    func testGIFsMakingAGIFFromALongVideo() async throws {
        try await renderVideoSetup("gifs-video-shortened", seconds: 12, noisy: true)
    }

    private func renderVideoSetup(_ name: String, seconds: Double, noisy: Bool) async throws {
        try await render(name, arguments: demo(.notchless), expand: .files, pane: 1) { environment in
            let folder = TestSupport.temporaryDirectory(for: self)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let video = folder.appendingPathComponent("Beach sunset, Sam's phone.mov")
            try await TestSupport.writeVideo(to: video, seconds: seconds, noisy: noisy)
            await environment.gifs.add([video])
            let draft = try XCTUnwrap(environment.gifs.videoDraft)
            await TestSupport.waitUntil(timeout: 60) { draft.state != .working }
        }
    }

    func testGIFsEmpty() async throws {
        try await render("gifs-empty", arguments: ["--simulate-display=notchless"], expand: .files, pane: 1)
    }

    func testFilesEmpty() async throws {
        try await render("files-empty", arguments: ["--simulate-display=notchless"], expand: .files)
    }

    // MARK: Spotify's pages, with an account connected

    /// Shows a Spotify page as a swipe to it would, with its list loaded.
    private func spotifyPage(_ page: SpotifyLibraryStore.Page, _ environment: AppEnvironment) async {
        environment.spotifyLibrary.show(page)
        await environment.spotifyLibrary.load(page)
    }

    func testSpotifyPlaylistPage() async throws {
        try await render("spotify-playlist", arguments: demo(.notchless), expand: .spotify) { await self.spotifyPage(.playlist, $0) }
    }

    func testSpotifyPlaylistPageBesideNotch() async throws {
        try await render("spotify-playlist-notched", arguments: demo(.notched), expand: .spotify) { await self.spotifyPage(.playlist, $0) }
    }

    func testSpotifyPlaylistPicker() async throws {
        try await render("spotify-picker", arguments: demo(.notchless), expand: .spotify) { environment in
            await self.spotifyPage(.playlist, environment)
            environment.spotifyLibrary.openPicker()
            await environment.spotifyLibrary.loadMorePlaylists()
        }
    }

    func testSpotifySpotifysOwnPlaylist() async throws {
        try await render("spotify-playlist-spotifys", arguments: demo(.notchless, "--demo-spotify-library=spotifys"), expand: .spotify) {
            await self.spotifyPage(.playlist, $0)
        }
    }

    func testSpotifyQueuePage() async throws {
        try await render("spotify-queue", arguments: demo(.notchless), expand: .spotify) { await self.spotifyPage(.queue, $0) }
    }

    func testSpotifyQueueEmpty() async throws {
        try await render("spotify-queue-empty", arguments: demo(.notchless, "--demo-spotify-library=empty"), expand: .spotify) {
            await self.spotifyPage(.queue, $0)
        }
    }

    func testSpotifyLimitReached() async throws {
        try await render("spotify-limited", arguments: demo(.notchless, "--demo-spotify-library=limited"), expand: .spotify) { environment in
            await self.spotifyPage(.queue, environment)
            await environment.spotifyLibrary.load(.queue)
        }
    }

    func testSpotifyAddedToQueue() async throws {
        try await render("spotify-added", arguments: demo(.notchless), expand: .spotify) { environment in
            await self.spotifyPage(.queue, environment)
            await environment.spotifyLibrary.addToQueue(FakeSpotifyWebAPI.song(9))
        }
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
        try await renderSettings("voice-shortcut-settings", environment, page: .app(.voice), height: 700)
    }

    func testVoiceFnPermissionSettings() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.voiceShortcuts.setShortcut(.fnAlone)
        environment.voiceShortcuts.setEnabled(true)
        try await renderSettings("voice-fn-permission-settings", environment, page: .app(.voice), height: 820)
    }

    // MARK: Weather

    func testWeatherToday() async throws {
        try await render("weather-today", arguments: demo(.notchless), expand: .weather)
    }

    func testWeatherWeekBesideNotch() async throws {
        try await render("weather-week-notched", arguments: demo(.notched), expand: .weather) { $0.weather.pane = 1 }
    }

    func testWeatherWithNoCity() async throws {
        try await render("weather-no-city", arguments: demo(.notchless, "--demo-weather=no-place"), expand: .weather)
    }

    func testWeatherNotSetUp() async throws {
        try await render("weather-not-set-up", arguments: demo(.notchless, "--demo-weather=not-set-up"), expand: .weather) {
            // Without a contact Weather starts off; the render is of what it says if switched on anyway.
            TestSupport.show(.weather, in: $0)
        }
    }

    func testWeatherWindy() async throws {
        try await render("weather-windy", arguments: demo(.notchless, "--demo-weather=windy"), expand: .weather)
    }

    /// Every sky's backdrop on its own, held on one frame, as the island's black shows it.
    func testWeatherSkies() async throws {
        let scenes = WeatherScene.Sky.allCases.map { WeatherScene(sky: $0) } + [WeatherScene(sky: .partlySun, windy: true)]
        let size = DesignTokens.weatherBackdropSize, columns = 4
        let rows = (scenes.count + columns - 1) / columns
        let grid = VStack(spacing: 6) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(Array(scenes.enumerated().dropFirst(row * columns).prefix(columns)), id: \.offset) { _, scene in
                        WeatherBackdrop(scene: scene, isAnimating: false).background(Color.black)
                    }
                }
            }
        }
        .padding(6)
        .frame(width: CGFloat(columns) * (size.width + 6) + 6, height: CGFloat(rows) * (size.height + 6) + 6, alignment: .topLeading)
        .background(Color(white: 0.55))
        try await capture("weather-skies", view: grid, size: CGSize(width: CGFloat(columns) * (size.width + 6) + 6, height: CGFloat(rows) * (size.height + 6) + 6))
    }

    func testWeatherFailed() async throws {
        try await render("weather-failed", arguments: demo(.notchless, "--demo-weather=failed"), expand: .weather)
    }

    /// Closed, with Weather the outermost app on the left: its icon and the temperature.
    func testCollapsedWeatherBesideNotch() async throws {
        try await render("collapsed-weather-notched", arguments: demo(.notched)) { environment in
            environment.apps.move(.weather, to: 0)
        }
    }

    func testSettingsWeather() async throws {
        let environment = try TestSupport.environment(["--demo-data"], for: self)
        await environment.prepare()
        try await renderSettings("settings-weather", environment, page: .app(.weather))
    }

    func testSettingsWeatherBeforeAContact() async throws {
        let environment = try TestSupport.environment(["--demo-data", "--demo-weather=not-set-up"], for: self)
        await environment.prepare()
        try await renderSettings("settings-weather-contact", environment, page: .app(.weather))
    }

    // MARK: Calendar

    func testCalendar() async throws {
        try await render("calendar", arguments: demo(.notchless), expand: .calendar) { TestSupport.show(.calendar, in: $0) }
    }

    func testCalendarThreeDaysWithDetailsBesideNotch() async throws {
        try await render("calendar-themed-notched", arguments: demo(.notched), expand: .calendar) { environment in
            TestSupport.show(.calendar, in: environment)
            environment.calendar.daysShown = 3
            environment.theme.select(TestSupport.theme("starlight"))
            environment.theme.setMode(.light)
        }
    }

    func testCalendarNotAllowedYet() async throws {
        try await render("calendar-no-access", arguments: demo(.notchless, "--demo-calendar=not-asked"), expand: .calendar) { TestSupport.show(.calendar, in: $0) }
    }

    func testCalendarRefused() async throws {
        try await render("calendar-denied", arguments: demo(.notchless, "--demo-calendar=denied"), expand: .calendar) { TestSupport.show(.calendar, in: $0) }
    }

    func testCalendarWithNothingOn() async throws {
        try await render("calendar-empty", arguments: demo(.notchless), expand: .calendar) { environment in
            TestSupport.show(.calendar, in: environment)
            for calendar in environment.calendar.calendars { environment.calendar.setShown(calendar, false) }
        }
    }

    func testSettingsCalendar() async throws {
        let environment = try TestSupport.environment(["--demo-data"], for: self)
        await environment.prepare()
        try await renderSettings("settings-calendar", environment, page: .app(.calendar), height: 620)
    }

    func testSettingsCalendarBeforeAllowing() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        try await renderSettings("settings-calendar-not-allowed", environment, page: .app(.calendar))
    }

    // MARK: Chat

    func testChat() async throws {
        try await render("chat", arguments: demo(.notchless), expand: .chat) { TestSupport.show(.chat, in: $0) }
    }

    func testChatThemedWithAProblem() async throws {
        try await render("chat-themed-notched", arguments: demo(.notched), expand: .chat) { environment in
            TestSupport.show(.chat, in: environment)
            environment.theme.select(TestSupport.theme("cobalt"))
            (environment.chatProvider as? FakeChat)?.failure = .rateLimited
            environment.chat.draft = "And after that?"
            environment.chat.send()
            await TestSupport.waitUntil { !environment.chat.isReplying }
            environment.chat.draft = "Try that again"
        }
    }

    func testChatEmpty() async throws {
        try await render("chat-empty", arguments: demo(.notchless, "--demo-chat=empty"), expand: .chat) { TestSupport.show(.chat, in: $0) }
    }

    func testChatWithNoKey() async throws {
        try await render("chat-no-key", arguments: demo(.notchless, "--demo-chat=no-key"), expand: .chat) { TestSupport.show(.chat, in: $0) }
    }

    func testSettingsChat() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        try await renderSettings("settings-chat", environment, page: .app(.chat))
    }

    // MARK: Themes

    /// A demo state beside a notch, under a theme.
    private func renderThemed(_ name: String, theme: String, mode: ThemeStore.Mode, expand tab: IslandTab, _ extra: String...) async throws {
        try await render(name, arguments: demo(.notched) + extra, expand: tab) { environment in
            environment.theme.select(TestSupport.theme(theme))
            environment.theme.setMode(mode)
        }
    }

    func testThemedVoice() async throws {
        try await renderThemed("theme-lagoon-light-voice", theme: "lagoon", mode: .light, expand: .voice)
    }

    func testThemedFiles() async throws {
        try await renderThemed("theme-watercolor-light-files", theme: "watercolor", mode: .light, expand: .files)
    }

    func testThemedSpotify() async throws {
        try await renderThemed("theme-sunset-dark-spotify", theme: "sunset", mode: .dark, expand: .spotify)
    }

    func testThemedTimer() async throws {
        try await renderThemed("theme-cobalt-dark-timer", theme: "cobalt", mode: .dark, expand: .timer)
    }

    /// Temperatures in colour on a light theme, where the scale is darkened until it reads.
    func testWeatherOnALightTheme() async throws {
        try await render("theme-watercolor-light-weather", arguments: demo(.notched), expand: .weather) { environment in
            environment.theme.select(TestSupport.theme("watercolor"))
            environment.theme.setMode(.light)
            environment.weather.pane = 1
        }
    }

    func testThemedTimerRunning() async throws {
        try await renderThemed("theme-starlight-light-timer", theme: "starlight", mode: .light, expand: .timer, "--demo-timer=running")
    }

    func testMidnightInLightMode() async throws {
        try await renderThemed("theme-midnight-light-voice", theme: "midnight", mode: .light, expand: .voice)
    }

    /// Every theme at once, each as a small island with text at its three strengths, to be looked at.
    private func renderThemeSheet(_ name: String, dark: Bool) async throws {
        let tile = CGSize(width: 300, height: 170)
        let columns = 3
        let rows = (IslandTheme.all.count + columns - 1) / columns
        let sheet = VStack(spacing: 10) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 10) {
                    ForEach(IslandTheme.all.dropFirst(row * columns).prefix(columns)) { theme in
                        ThemeTile(theme: theme, variant: theme.variant(dark: dark)).frame(width: tile.width, height: tile.height)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(10)
        .background(Color(white: 0.55))
        let size = CGSize(width: CGFloat(columns) * (tile.width + 10) + 10, height: CGFloat(rows) * (tile.height + 10) + 10)
        try await capture(name, view: sheet.frame(width: size.width, height: size.height), size: size)
    }

    private struct ThemeTile: View {
        let theme: IslandTheme
        let variant: ThemeVariant

        var body: some View {
            let palette = ThemePalette(variant)
            VStack(alignment: .leading, spacing: 3) {
                Text(theme.name).font(.islandTitle).foregroundStyle(palette.textPrimary)
                Text("Secondary text, at its strength").font(.islandBody).foregroundStyle(palette.textSecondary)
                Text("Tertiary text, the faintest").font(.islandCaption).foregroundStyle(palette.textTertiary)
                HStack(spacing: 6) {
                    Text("Accent").font(.islandLabel).foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(palette.accent))
                    Text("Button").font(.islandLabel).foregroundStyle(palette.textPrimary)
                        .padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(palette.surface))
                    Text("Warn").font(.islandLabel).foregroundStyle(palette.warning)
                    Text("Danger").font(.islandLabel).foregroundStyle(palette.danger)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, DesignTokens.contentInset + 10)
            .padding(.top, 24 + DesignTokens.meltHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                ThemeBackdrop(variant: variant, isAnimating: false).padding(.top, 24)
            }
            .background(Color.black)
            .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 24, bottomTrailingRadius: 24, style: .continuous))
        }
    }

    func testEveryThemeInDark() async throws {
        try await renderThemeSheet("themes-dark", dark: true)
    }

    func testEveryThemeInLight() async throws {
        try await renderThemeSheet("themes-light", dark: false)
    }

    func testSettingsAppearance() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.theme.select(TestSupport.theme("tide"))
        try await renderSettings("settings-appearance", environment, page: .appearance, height: 620)
    }

    // MARK: Settings window

    /// The settings window's content on `page`, as tall as it takes to show the whole page.
    private func renderSettings(_ name: String, _ environment: AppEnvironment, page: SettingsPage, height: CGFloat? = nil, dark: Bool = false) async throws {
        let navigation = SettingsNavigation()
        navigation.page = page
        let size = CGSize(width: DesignTokens.Settings.windowSize.width, height: height ?? DesignTokens.Settings.windowSize.height)
        let view = SettingsView(environment: environment, navigation: navigation)
            .frame(width: size.width, height: size.height)
        try await capture(name, view: view, size: size, appearance: dark ? .darkAqua : .aqua)
    }

    func testSettingsApps() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.apps.setOn(.timer, false)
        try await renderSettings("settings-apps", environment, page: .apps)
    }

    func testSettingsAppsInDarkMode() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        try await renderSettings("settings-apps-dark", environment, page: .apps, dark: true)
    }

    func testSettingsGeneral() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        try await renderSettings("settings-general", environment, page: .general)
    }

    func testSettingsSpotify() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.spotify.spectrum?.isEnabled = true
        try await renderSettings("settings-spotify", environment, page: .app(.spotify), height: 680)
    }

    func testSettingsSpotifyConnected() async throws {
        let environment = try TestSupport.environment(["--demo-data"], for: self)
        await environment.prepare()
        try await renderSettings("settings-spotify-connected", environment, page: .app(.spotify))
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

    func testVoiceRecordingHandsFree() async throws {
        try await render("voice-hands-free", arguments: demo(.notchless), expand: .voice) { environment in
            await environment.voice.seedRecording(since: .now.addingTimeInterval(-12), liveText: DemoData.liveText, handsFree: true)
        }
    }

    func testVoiceTranscribing() async throws {
        try await render("voice-starting", arguments: demo(.notchless), expand: .voice) { environment in
            (environment.recorder as? FakeAudioRecorder)?.beforeStart = { try? await Task.sleep(for: .seconds(60)) }
            Task { await environment.voice.record() }
            await TestSupport.waitUntil { environment.voice.phase == .starting }
        }
        try await render("voice-transcribing", arguments: demo(.notchless, "--demo-voice=transcribing"), expand: .voice)
    }

    func testCollapsedVoiceRecordingBesideNotch() async throws {
        try await render("collapsed-voice-notched", arguments: demo(.notched, "--demo-voice=recording"))
    }
}
