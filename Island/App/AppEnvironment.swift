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
    let recorder: AudioRecording
    let transcriber: SpeechTranscribing
    let voiceClipboard: VoiceClipboardWriting
    let shortcutRegistrar: GlobalShortcutRegistering

    let state: IslandState
    let files: FilesStore
    let gifs: FilesStore
    let spotify: SpotifyStore
    let timer: TimerStore
    let voice: VoiceNotesStore
    let voiceShortcuts: VoiceShortcutSettings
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

        // Spotify
        spotifyController = usesFakes ? FakeSpotifyController(scenario: configuration.demoSpotify) : AppleScriptSpotifyController()
        spotify = SpotifyStore(controller: spotifyController)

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

        // Window
        let metrics = { IslandMetrics(topInset: preferences.topInset) }
        let geometry = displayProvider.currentGeometry() ?? DisplayProfile.notchless.geometry
        state = IslandState(selectedTab: preferences.lastTab, placement: .compute(for: geometry, metrics: metrics()))
        let settingsWindow = SettingsWindowController()
        self.settingsWindow = settingsWindow
        panelController = IslandPanelController(
            state: state,
            displayProvider: displayProvider,
            metrics: metrics,
            rootView: AnyView(IslandRootView(state: state, files: files, gifs: gifs, spotify: spotify, timer: timer, voice: voice, openSettings: settingsWindow.show))
        )
        // Unit tests build environments inside the app; nothing they do may appear on the user's screen.
        panelController.staysOffScreen = configuration.isRunningUnitTests

        state.expansionDidChange = { [panelController, spotify] expanded in
            panelController.expansionChanged(expanded)
            spotify.setExpanded(expanded)
        }
        state.pinnedDidChange = { [panelController] in panelController.pinnedChanged($0) }
        state.selectedTabDidChange = { preferences.lastTab = $0 }
        state.liveModule = { [timer, voice] in voice.isRecording ? .voice : timer.isActive ? .timer : nil }
        // Keep Voice visible during recording and the final pass. Explicit dismissal still works.
        state.holdsOpen = { [weak state, voice, preferences] in
            voice.isRecording || (state?.selectedTab == .voice && preferences.voiceOpensDuringTranscription && voice.phase == .transcribing)
        }
        voice.onTranscriptionBegan = { [preferences, panelController, state] in
            guard preferences.voiceOpensDuringTranscription else { return }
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
            guard voice.model == .ready, voice.phase == .idle else { return showVoice() }
            voice.holdRecord()
        }
        voiceShortcuts.onRelease = { [voice] discard in
            discard ? voice.cancelHeldRecord() : voice.releaseRecord()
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
            openSettings: settingsWindow.show
        )
        settingsWindow.content = { [unowned self] in AnyView(SettingsView(environment: self)) }
        updater?.onReady = { [unowned self] in offer($0) }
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
        if configuration.usesFakeServices {
            Self.seedTimer(timer, configuration.demoTimer)
            await Self.seedVoice(voice, configuration.demoVoice)
        }
    }

    /// Shows the island and starts background work. Called once, after launch.
    func start() {
        statusItem.update()
        panelController.show()
        voiceShortcuts.start()
        spotify.startPolling()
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
            panelController.show()
            // Without focus: Charm Notch isn't the active app, so focus taken here goes straight back to the app
            // in front, and losing it closes a pinned island.
            state.present(tab ?? state.liveModule() ?? state.selectedTab)
        case .startTimer(let duration): duration.map { timer.start(duration: $0) } ?? timer.start()
        case .pauseTimer: timer.pause()
        case .resumeTimer: timer.resume()
        case .cancelTimer: timer.cancel()
        case .spotify(let command): Task { await spotify.send(command) }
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
