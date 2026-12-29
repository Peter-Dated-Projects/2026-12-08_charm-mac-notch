import AppKit
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// The composition root: the one place that decides which implementation sits behind each service protocol,
/// and the only place that connects the window layer to the feature modules.
@MainActor
final class AppEnvironment {
    let configuration: LaunchConfiguration
    let preferences: Preferences

    // The chosen service implementations, exposed so tests can assert which ones a configuration selects.
    let displayProvider: DisplayLayoutProviding
    let spotifyController: SpotifyControlling
    let spotifyAudio: SpotifyAudioTapping
    let recorder: AudioRecording
    let transcriber: SpeechTranscribing
    let voiceClipboard: VoiceClipboardWriting
    let shortcutRegistrar: GlobalShortcutRegistering
    let weatherProvider: WeatherProviding
    let placeSearch: PlaceSearching
    let calendarProvider: CalendarProviding
    let chatProvider: ChatProviding
    let chatSecret: SecretStoring
    let spotifyWeb: SpotifyWebAPI

    let state: IslandState
    let files: FilesStore
    let gifs: FilesStore
    let spotify: SpotifyStore
    let spotifyLibrary: SpotifyLibraryStore
    let timer: TimerStore
    let voice: VoiceNotesStore
    let voiceShortcuts: VoiceShortcutSettings
    let weather: WeatherStore
    let calendar: CalendarStore
    let chat: ChatStore
    /// Which apps are in the notch, and in what order.
    let apps: ModuleSettings
    let theme: ThemeStore
    let stores: IslandStores
    private var isStarted = false
    private var appearanceObservation: NSKeyValueObservation?
    /// Nil for demo and test launches, and for builds without an update repository and key in Info.plist.
    let updater: AppUpdater?
    private var offeredVersion: SemanticVersion?
    let panelController: IslandPanelController
    let settingsWindow: SettingsWindowController
    let statusItem: StatusItemController

    init(configuration: LaunchConfiguration) throws {
        self.configuration = configuration
        let usesFakes = configuration.usesFakeServices

        // Preferences
        let defaults = Preferences.defaults(for: configuration)
        if usesFakes {
            defaults.removePersistentDomain(forName: Preferences.demoSuiteName)
        }
        preferences = Preferences(defaults: defaults)
        let preferences = self.preferences

        // Display geometry
        if let profile = configuration.simulatedDisplay {
            displayProvider = SimulatedDisplayLayoutProvider(profile: profile, anchor: { NSScreen.screens.first?.frame })
        } else {
            displayProvider = ScreenDisplayLayoutProvider()
        }

        // Files and GIFs. Demo and test launches get a fresh throwaway folder, so they never see the user's files.
        // shortcut: a demo or UI-test launch leaves its folder for macOS to clear from the temp directory; unit
        // tests delete theirs (TestSupport.environment). Clean up on quit if demo launches become frequent.
        let throwaway = usesFakes
            ? FileManager.default.temporaryDirectory.appendingPathComponent("CharmNotchShelf-\(UUID().uuidString)", isDirectory: true)
            : nil
        files = FilesStore(directory: try throwaway?.appendingPathComponent("Files") ?? FilesStore.defaultDirectory())
        gifs = FilesStore(directory: try throwaway?.appendingPathComponent("GIFs") ?? FilesStore.defaultDirectory("GIFs"), accepts: [.gif])

        // Spotify. The fake tap hears a made-up track and opens nothing.
        spotifyController = usesFakes ? FakeSpotifyController(scenario: configuration.demoSpotify) : AppleScriptSpotifyController()
        spotifyAudio = usesFakes ? FakeSpotifyAudioTap() : ProcessTapSpotifyAudio()
        spotify = SpotifyStore(controller: spotifyController, spectrum: SpotifySpectrum(tap: spotifyAudio, preferences: preferences))
        // Spotify's Web API, with the user's own developer app and sign-in, for the playlist, queue and history pages.
        // The fake is a made-up account that sends nothing anywhere.
        spotifyWeb = usesFakes ? FakeSpotifyWebAPI(scenario: configuration.demoSpotifyLibrary) : SpotifyWebClient(auth: SpotifyAuth(
            refreshToken: KeychainSecret(service: "app.charm.Island.spotify", account: "refresh-token"),
            clientID: { [preferences] in await MainActor.run { preferences.spotifyClientID } },
            // The sign-in sheet hangs off the Settings window, where Connect is.
            presenter: WebAuthenticationSignIn { NSApp.windows.first { $0.identifier?.rawValue == SettingsWindowController.identifier } }
        ))
        spotifyLibrary = SpotifyLibraryStore(api: spotifyWeb, player: spotify, preferences: preferences)
        spotify.onTrackChange = { [spotifyLibrary] in spotifyLibrary.trackChanged() }

        // Timer
        timer = TimerStore(preferences: preferences)

        // Voice notes. Fakes never open the microphone, download the model, or touch the system clipboard.
        recorder = usesFakes ? FakeAudioRecorder() : MicrophoneRecorder()
        transcriber = usesFakes
            ? FakeTranscriber(installed: configuration.demoVoice != .needsModel)
            : CohereTranscriber(directory: try CohereTranscriber.defaultDirectory())
        voiceClipboard = usesFakes ? FakeVoiceClipboard() : PasteboardVoiceClipboard(pasteboard: .general)
        voice = VoiceNotesStore(
            directory: try throwaway?.appendingPathComponent("VoiceNotes") ?? FilesStore.defaultDirectory("VoiceNotes"),
            recorder: recorder,
            transcriber: transcriber,
            preferences: preferences,
            clipboard: voiceClipboard
        )

        shortcutRegistrar = usesFakes ? FakeGlobalShortcut() : SystemGlobalShortcut()
        voiceShortcuts = VoiceShortcutSettings(preferences: preferences, registrar: shortcutRegistrar)

        // Updates
        updater = usesFakes ? nil : Self.makeUpdater(info: Bundle.main)

        // Weather. The fake's forecast is made up and its clock stands still; the live feed sends nothing until
        // the user gives a contact in Settings → Weather, accepting MET Norway's terms.
        if usesFakes {
            let scenario = configuration.demoWeather
            // Demo preferences are throwaway; a made-up contact stands in for the user's.
            if scenario != .notSetUp, preferences.weatherContact == nil { preferences.weatherContact = "demo.example.com" }
            weatherProvider = FakeWeather(failure: scenario == .failed ? .badResponse(503) : nil,
                                          windSpeed: scenario == .windy ? 9 : 3)
            placeSearch = FakePlaceSearch()
            weather = WeatherStore(provider: weatherProvider, preferences: preferences, now: { FakeWeather.now })
        } else {
            let info = Bundle.main.infoDictionary ?? [:]
            weatherProvider = MetNorwayWeather(
                version: info["CFBundleShortVersionString"] as? String ?? "0",
                directory: try MetNorwayWeather.defaultDirectory()
            )
            placeSearch = GeocoderPlaceSearch()
            weather = WeatherStore(provider: weatherProvider, preferences: preferences)
        }

        // Calendar. The fake's events are made up, around the same moment as the made-up weather. Neither asks
        // macOS for anything here: access is asked for only from Settings → Calendar.
        if usesFakes {
            let access: CalendarAccess = switch configuration.demoCalendar {
            case .events: .allowed
            case .notAsked: .notAsked
            case .denied: .denied
            }
            calendarProvider = FakeCalendar(access: access)
            calendar = CalendarStore(provider: calendarProvider, preferences: preferences, now: { FakeCalendar.now })
        } else {
            calendarProvider = EventKitCalendar()
            calendar = CalendarStore(provider: calendarProvider, preferences: preferences)
        }

        // Chat. The fake answers with one fixed sentence and its key is made up; neither touches the Keychain or
        // the network.
        chatProvider = usesFakes ? FakeChat() : AnthropicChat()
        chatSecret = usesFakes ? FakeSecret(configuration.demoChat == .noKey ? nil : "demo-key") : KeychainSecret()
        chat = ChatStore(provider: chatProvider, secret: chatSecret, preferences: preferences)

        // An app that can't work until it is set up starts switched off.
        var startsOff: Set<IslandTab> = []
        if !chat.hasKey { startsOff.insert(.chat) }
        if !weather.isConfigured { startsOff.insert(.weather) }
        if calendarProvider.access != .allowed { startsOff.insert(.calendar) }
        apps = ModuleSettings(preferences: preferences, startsOff: startsOff)
        calendar.isOn = { [apps] in apps.isOn(.calendar) }
        // Demo and test launches are always in Dark Mode, so they look the same on every Mac.
        theme = ThemeStore(preferences: preferences, systemIsDark: usesFakes || Self.systemIsDark())
        let theme = self.theme
        stores = IslandStores(files: files, gifs: gifs, spotify: spotify, spotifyLibrary: spotifyLibrary, timer: timer, voice: voice, weather: weather, calendar: calendar, chat: chat, theme: theme)

        // Window
        let metrics = { [spotifyLibrary, weather] in
            var metrics = IslandMetrics(topInset: preferences.topInset, bodyTopInset: theme.meltHeight)
            // Spotify's pages and Weather's panes are each only as tall as what they hold.
            metrics.contentHeights[.spotify] = spotifyLibrary.contentHeight
            metrics.contentHeights[.weather] = weather.contentHeight
            return metrics
        }
        let geometry = displayProvider.currentGeometry() ?? DisplayProfile.notchless.geometry
        state = IslandState(selectedTab: preferences.lastTab, placement: .compute(for: geometry, metrics: metrics()))
        let settingsWindow = SettingsWindowController()
        self.settingsWindow = settingsWindow
        panelController = IslandPanelController(
            state: state,
            displayProvider: displayProvider,
            metrics: metrics,
            rootView: AnyView(IslandRootView(state: state, stores: stores, openSettings: { settingsWindow.show($0) }))
        )
        // Unit tests build environments inside the app; nothing they do may appear on the user's screen.
        panelController.staysOffScreen = configuration.isRunningUnitTests

        state.expansionDidChange = { [panelController, spotify, weather, calendar, apps] expanded in
            panelController.expansionChanged(expanded)
            spotify.setExpanded(expanded)
            // Opening the island is a good moment to notice the forecast has run out, after a night asleep, say.
            if expanded, apps.isOn(.weather) { Task { await weather.refreshIfNeeded() } }
            // And that the day has turned, or an event has ended.
            if expanded, apps.isOn(.calendar) { calendar.reload() }
        }
        state.pinnedDidChange = { [panelController] in panelController.pinnedChanged($0) }
        state.selectedTabDidChange = { preferences.lastTab = $0 }
        state.liveModule = { [timer, voice] in voice.isRecording ? .voice : timer.isActive ? .timer : nil }
        // Keep Voice visible during recording and the final pass. Explicit dismissal still works.
        state.holdsOpen = { [weak state, voice, preferences] in
            voice.isRecording || voice.phase == .starting || (state?.selectedTab == .voice && preferences.voiceOpensDuringTranscription && voice.phase == .transcribing)
        }
        voice.onTranscriptionBegan = { [preferences, panelController, state, voiceShortcuts] in
            guard preferences.voiceOpensDuringTranscription else { return }
            // A press of the shortcut that may still be one stray tap shows nothing until it is settled.
            guard !voiceShortcuts.isUndecided else { return }
            if !usesFakes, !panelController.isVisible { panelController.show() }
            state.present(.voice)
        }
        // Something needs the user's eyes (no model yet, mic refused, a note still finishing): show Voice without focus.
        let showVoice = { [panelController, state] in
            if !usesFakes, !panelController.isVisible { panelController.show() }
            state.present(.voice)
        }
        voice.onRecordingFailed = showVoice
        // Push-to-talk: record while the shortcut is held, transcribe on release. Focus stays in the user's app.
        voiceShortcuts.onPress = { [voice] in
            // A note still being written: Voice shows it, and the recording starts when it's done.
            if voice.model != .ready || voice.isRecording || voice.phase == .transcribing { showVoice() }
            voice.holdRecord()
        }
        voiceShortcuts.onRelease = { [voice] discard in
            discard ? voice.cancelHeldRecord() : voice.releaseRecord()
        }
        // Hands-free: two quick taps leave it recording until the shortcut is pressed again.
        voiceShortcuts.onLatch = { [voice] in voice.latchHeldRecord() }
        voiceShortcuts.isLatched = { [voice] in voice.isHandsFree }
        // Held for longer than a tap, or tapped twice: now the recording is shown.
        voiceShortcuts.onCommit = { [voice] in
            if voice.isRecording || voice.phase == .starting { voice.onTranscriptionBegan() }
        }
        // A finished timer opens the island on itself, without taking keyboard focus, and rings once.
        timer.onFinish = { [state, isUITesting = configuration.isUITesting] in
            state.present(.timer)
            if !isUITesting { NSSound(named: "Glass")?.play() }
        }
        statusItem = StatusItemController(
            preferences: preferences,
            updater: updater,
            showIsland: { [panelController] in panelController.show() },
            hideIsland: { [panelController] in panelController.hide() },
            openSettings: { settingsWindow.show() }
        )
        settingsWindow.content = { [unowned self] in AnyView(SettingsView(environment: self, navigation: settingsWindow.navigation)) }
        updater?.onReady = { [unowned self] in offer($0) }
        apps.onChange = { [unowned self] in applyModules() }
        applyModules()
        // A theme that isn't black needs room for the header's black to fade into it.
        theme.onChange = { [panelController] in panelController.reposition() }
        followContentHeights()
        if !usesFakes {
            appearanceObservation = NSApp.observe(\.effectiveAppearance) { [theme] _, _ in
                MainActor.assumeIsolated { theme.systemIsDark = Self.systemIsDark() }
            }
        }
    }

    /// Re-places the island whenever the Spotify page or Weather pane on show needs a different height: another
    /// page, a list or forecast that loaded, an account connected. The window keeps its size; only the shape inside
    /// it changes.
    private func followContentHeights() {
        withObservationTracking {
            _ = spotifyLibrary.contentHeight
            _ = weather.contentHeight
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.panelController.reposition()
                self?.followContentHeights()
            }
        }
    }

    private static func systemIsDark() -> Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Puts the island in step with Settings → Apps. An app that is switched off runs nothing: Spotify isn't asked
    /// anything, the push-to-talk shortcut is let go, and a running timer or recording ends.
    private func applyModules() {
        state.setModules(apps.active)
        if !apps.isOn(.spotify) {
            spotify.stopPolling()
        } else if isStarted, !spotify.isPolling {
            spotify.startPolling()
        }
        voiceShortcuts.setAvailable(apps.isOn(.voice))
        // What was said so far is kept, as it is when the shortcut is switched off mid-recording.
        if !apps.isOn(.voice), voice.isRecording { Task { [voice] in await voice.stop() } }
        if !apps.isOn(.timer) { timer.cancel() }
        if !apps.isOn(.weather) {
            weather.stop()
        } else if isStarted {
            weather.start()
        }
        if apps.isOn(.calendar) { calendar.reload() }
        if !apps.isOn(.chat) { chat.end() }
    }

    private static func makeUpdater(info bundle: Bundle) -> AppUpdater? {
        let info = bundle.infoDictionary ?? [:]
        guard let repository = info["CharmUpdateRepository"] as? String, !repository.isEmpty,
              let encoded = info["CharmUpdatePublicKey"] as? String, let raw = Data(base64Encoded: encoded),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw),
              let identifier = bundle.bundleIdentifier, let directory = try? UpdateInstaller.defaultDirectory(),
              let version = (info["CFBundleShortVersionString"] as? String).flatMap(SemanticVersion.init) else { return nil }
        return AppUpdater(
            feed: GitHubReleaseFeed(repository: repository),
            installer: UpdateInstaller(directory: directory, publicKey: key, bundleIdentifier: identifier),
            currentApp: bundle.bundleURL,
            currentVersion: version,
            relaunch: AppRelauncher.relaunch
        )
    }

    /// Asks once per version. Never in the middle of a recording or a note still being transcribed; the menu and
    /// Settings keep offering it, and the next check asks again.
    private func offer(_ update: StagedUpdate) {
        guard offeredVersion != update.release.version, !voice.isRecording, voice.phase == .idle else { return }
        offeredVersion = update.release.version
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Charm Notch \(update.release.title) is ready to install"
        let notes = update.release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText = (notes.isEmpty ? "" : String(notes.prefix(600)) + "\n\n") + "Charm Notch will quit and reopen."
        alert.addButton(withTitle: "Install and Relaunch")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { updater?.install() }
    }

    /// Loads stored and demo data. Separate from `start()` so tests can await a fully prepared environment.
    func prepare() async {
        if configuration.usesFakeServices, configuration.demoFiles == .populated {
            try? await DemoData.seedFiles(into: files, now: .now)
            try? await DemoData.seedGIFs(into: gifs, now: .now)
        }
        files.reload()
        gifs.reload()
        voice.reload()
        await spotifyLibrary.start()
        if configuration.usesFakeServices, [.ready, .failed, .windy].contains(configuration.demoWeather) {
            weather.setPlace(FakeWeather.place)
            await weather.refreshIfNeeded()
        }
        if configuration.usesFakeServices, configuration.demoChat == .conversation {
            chat.seed(DemoData.conversation)
        }
        if configuration.usesFakeServices {
            // The demo's bars follow the fake track. A test launch starts with them off, as a real one does.
            if configuration.useDemoData { spotify.spectrum?.isEnabled = true }
            Self.seedTimer(timer, configuration.demoTimer)
            await Self.seedVoice(voice, configuration.demoVoice)
        }
    }

    /// Shows the island and starts background work. Called once, after launch.
    func start() {
        statusItem.update()
        panelController.show()
        voiceShortcuts.start()
        isStarted = true
        applyModules()
        #if !DEBUG
        // Builds run from Xcode or ./frieren.sh run check only when asked, so they never replace themselves unprompted.
        updater?.startChecking()
        #endif
        Task { await prepare() }
    }

    /// Carries out a `charmnotch://` URL. Everything here is something the user could also do by hand.
    func handle(_ link: DeepLink) {
        switch link {
        case .show: panelController.show()
        case .hide: panelController.hide()
        case .settings: settingsWindow.show()
        case .open(let tab):
            // An app that is switched off can't be opened from outside either.
            if let tab, !apps.isOn(tab) { return }
            panelController.show()
            // Without focus: Charm Notch isn't the active app, so focus taken here goes straight back to the app
            // in front, and losing it closes a pinned island.
            state.present(tab ?? state.liveModule() ?? state.selectedTab)
        case .startTimer(let duration):
            guard apps.isOn(.timer) else { return }
            duration.map { timer.start(duration: $0) } ?? timer.start()
        case .pauseTimer: timer.pause()
        case .resumeTimer: timer.resume()
        case .cancelTimer: timer.cancel()
        case .spotify(let command):
            guard apps.isOn(.spotify) else { return }
            Task { await spotify.send(command) }
        }
    }

    private static func seedVoice(_ voice: VoiceNotesStore, _ scenario: DemoVoiceScenario) async {
        switch scenario {
        case .empty, .needsModel: break
        case .notes: voice.seed(DemoData.voiceNotes(now: .now), runtime: .loaded(FakeTranscriber.load))
        case .recording:
            voice.seed(DemoData.voiceNotes(now: .now), runtime: .loaded(FakeTranscriber.load))
            await voice.seedRecording(since: .now.addingTimeInterval(-12), liveText: DemoData.liveText)
        case .transcribing:
            voice.seed(DemoData.voiceNotes(now: .now), runtime: .loaded(FakeTranscriber.load))
            voice.seedTranscribing(liveText: DemoData.liveText, progress: 0.6)
        }
    }

    private static func seedTimer(_ timer: TimerStore, _ scenario: DemoTimerScenario) {
        switch scenario {
        case .idle: break
        case .running: timer.start(duration: 15 * 60, remaining: 13 * 60 + 12)
        case .paused:
            timer.start(duration: 15 * 60, remaining: 13 * 60 + 12)
            timer.pause()
        case .finished: timer.start(duration: 15 * 60, remaining: 0)
        }
    }
}
