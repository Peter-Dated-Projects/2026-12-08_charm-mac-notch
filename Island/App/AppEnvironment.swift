import AppKit
import SwiftData
import SwiftUI

/// The composition root: the one place that decides which implementation sits behind each service protocol,
/// and the only place that connects the window layer to the feature modules.
@MainActor
final class AppEnvironment {
    let configuration: LaunchConfiguration
    let preferences: Preferences
    let modelContainer: ModelContainer

    // The chosen service implementations, exposed so tests can assert which ones a configuration selects.
    let displayProvider: DisplayLayoutProviding
    let pasteboard: PasteboardAccessing
    let clipboardRepository: ClipboardRepository
    let clipboardMonitor: ClipboardMonitoring
    let spotifyController: SpotifyControlling

    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
    let timer: TimerStore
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
        if usesFakes {
            preferences.captureMode = Self.captureMode(for: configuration.demoClipboard)
        }
        let preferences = self.preferences

        // Display geometry
        if let profile = configuration.simulatedDisplay {
            displayProvider = SimulatedDisplayLayoutProvider(profile: profile, anchor: { NSScreen.screens.first?.frame })
        } else {
            displayProvider = ScreenDisplayLayoutProvider()
        }

        // Clipboard
        modelContainer = try PersistenceContainer.make(inMemory: usesFakes)
        clipboardRepository = SwiftDataClipboardRepository(modelContainer: modelContainer)
        if usesFakes {
            let fake = FakePasteboard()
            switch configuration.demoClipboard {
            case .needsPermission:
                fake.accessBehavior = .ask
                fake.declinesReads = true
            case .denied:
                fake.accessBehavior = .alwaysDeny
            default:
                break
            }
            pasteboard = fake
        } else {
            pasteboard = SystemPasteboard()
        }
        clipboardMonitor = PollingClipboardMonitor(pasteboard: pasteboard)
        clipboard = ClipboardStore(repository: clipboardRepository, monitor: clipboardMonitor, pasteboard: pasteboard, preferences: preferences)

        // Spotify
        spotifyController = usesFakes ? FakeSpotifyController(scenario: configuration.demoSpotify) : AppleScriptSpotifyController()
        spotify = SpotifyStore(controller: spotifyController)

        // Timer
        timer = TimerStore(preferences: preferences)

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
            rootView: AnyView(IslandRootView(state: state, clipboard: clipboard, spotify: spotify, timer: timer, openSettings: settingsWindow.show))
        )

        state.expansionDidChange = { [panelController, spotify] expanded in
            panelController.expansionChanged(expanded)
            spotify.setExpanded(expanded)
        }
        state.pinnedDidChange = { [panelController] in panelController.pinnedChanged($0) }
        state.selectedTabDidChange = { preferences.lastTab = $0 }
        state.liveModule = { [timer] in timer.isActive ? .timer : nil }
        // A finished timer opens the island on itself, without taking keyboard focus, and rings once.
        timer.onFinish = { [state, isUITesting = configuration.isUITesting] in
            state.present(.timer)
            if !isUITesting { NSSound(named: "Glass")?.play() }
        }
        statusItem = StatusItemController(
            preferences: preferences,
            showIsland: { [panelController] in panelController.show() },
            hideIsland: { [panelController] in panelController.hide() },
            openSettings: settingsWindow.show
        )
        settingsWindow.content = { [unowned self] in AnyView(SettingsView(environment: self)) }
    }

    /// Loads stored and demo data. Separate from `start()` so tests can await a fully prepared environment.
    func prepare() async {
        if configuration.usesFakeServices, Self.seedsHistory(configuration.demoClipboard) {
            try? await DemoData.seedClipboard(into: clipboardRepository, now: .now)
        }
        await clipboard.start()
        if configuration.usesFakeServices { Self.seedTimer(timer, configuration.demoTimer) }
        if configuration.demoClipboard == .needsPermission, let fake = pasteboard as? FakePasteboard {
            // Something is copied and the alert is declined, which is how this state is reached for real.
            fake.simulateCopy("copied while the paste alert was declined")
        }
    }

    /// Shows the island and starts background work. Called once, after launch.
    func start() {
        statusItem.update()
        panelController.show()
        spotify.startPolling()
        Task { await prepare() }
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

    private static func captureMode(for scenario: DemoClipboardScenario) -> CaptureMode {
        switch scenario {
        case .onboarding: .off
        case .paused: .paused
        case .populated, .empty, .needsPermission, .denied: .on
        }
    }

    private static func seedsHistory(_ scenario: DemoClipboardScenario) -> Bool {
        switch scenario {
        case .populated, .paused, .needsPermission, .denied: true
        case .empty, .onboarding: false
        }
    }
}
