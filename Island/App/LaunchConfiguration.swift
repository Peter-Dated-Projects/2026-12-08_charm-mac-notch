import Foundation

/// Which files demo and UI-test launches start with. Set with `--demo-files=<value>`.
enum DemoFilesScenario: String, CaseIterable {
    /// The fixed demo files.
    case populated
    case empty
}

/// Which Spotify state demo and UI-test launches start in. Set with `--demo-spotify=<value>`.
enum DemoSpotifyScenario: String, CaseIterable {
    case playing
    case paused
    case stopped
    case notRunning = "not-running"
    case notInstalled = "not-installed"
    /// Automation consent refused.
    case denied
    case error
}

/// Which Spotify account state demo and UI-test launches start in. Set with `--demo-spotify-library=<value>`.
enum DemoSpotifyLibraryScenario: String, CaseIterable {
    /// Not connected, as on a new install: today's player only.
    case signedOut = "signed-out"
    /// Connected with a Premium account, playing from a playlist.
    case connected
    /// Connected with a Free account: Add to queue answers that it needs Premium.
    case free
    /// Connected, and nothing is queued.
    case empty
    /// Connected, and the developer account's request quota is used up.
    case limited
    /// Connected, playing one of Spotify's own playlists, whose songs apps can't read.
    case spotifys
}

/// Which timer state demo and UI-test launches start in. Set with `--demo-timer=<value>`.
enum DemoTimerScenario: String, CaseIterable {
    case idle
    /// 13:12 left of 15 minutes.
    case running
    case paused
    /// Reaches zero just after launch, so the island opens on it as it would for real.
    case finished
}

/// Which voice-notes state demo and UI-test launches start in. Set with `--demo-voice=<value>`.
enum DemoVoiceScenario: String, CaseIterable {
    case empty
    case notes
    /// The speech model isn't downloaded yet.
    case needsModel = "needs-model"
    /// 12 seconds into a recording, from the fake microphone, with words already heard.
    case recording
    /// The end of a recording being written out.
    case transcribing
}

/// Which weather state demo and UI-test launches start in. Set with `--demo-weather=<value>`.
enum DemoWeatherScenario: String, CaseIterable {
    /// Toronto, with the made-up forecast.
    case ready
    /// No city chosen yet.
    case noPlace = "no-place"
    /// No contact given for the forecast service yet.
    case notSetUp = "not-set-up"
    /// The forecast couldn't be fetched.
    case failed
    /// Toronto with the made-up forecast, in a gale.
    case windy
}

/// Which calendar state demo and UI-test launches start in. Set with `--demo-calendar=<value>`.
enum DemoCalendarScenario: String, CaseIterable {
    /// Access allowed, with the made-up events.
    case events
    /// macOS hasn't been asked yet, as on a new install.
    case notAsked = "not-asked"
    /// Access refused.
    case denied
}

/// Which chat state demo and UI-test launches start in. Set with `--demo-chat=<value>`.
enum DemoChatScenario: String, CaseIterable {
    /// A key is saved and a short conversation is on show.
    case conversation
    /// A key is saved and nothing has been asked yet.
    case empty
    /// No key yet, as on a new install.
    case noKey = "no-key"
}

/// Launch-time switches, parsed once. Everything downstream receives this value rather than reading the process.
///
/// - `--ui-testing`: fake services, a throwaway Files folder, throwaway preferences. Starts empty.
/// - `--demo-data`: the same isolation, seeded with deterministic demo content.
/// - `--simulate-display=notchless|notched|external`: lay out for a fixed display shape.
struct LaunchConfiguration: Equatable {
    var isUITesting = false
    var useDemoData = false
    var simulatedDisplay: DisplayProfile?
    var demoFiles: DemoFilesScenario = .empty
    var demoSpotify: DemoSpotifyScenario = .notRunning
    var demoSpotifyLibrary: DemoSpotifyLibraryScenario = .signedOut
    var demoTimer: DemoTimerScenario = .idle
    var demoVoice: DemoVoiceScenario = .empty
    var demoWeather: DemoWeatherScenario = .noPlace
    var demoCalendar: DemoCalendarScenario = .notAsked
    var demoChat: DemoChatScenario = .noKey
    /// True inside the unit-test host. The app then builds nothing, so tests construct what they need.
    var isRunningUnitTests = false

    /// Either flag swaps every platform adapter for a fake and keeps files in a throwaway folder, so neither mode
    /// can touch the user's kept files or control the real Spotify.
    var usesFakeServices: Bool { isUITesting || useDemoData }

    init(arguments: [String] = [], environment: [String: String] = [:]) {
        isUITesting = arguments.contains("--ui-testing")
        useDemoData = arguments.contains("--demo-data")
        simulatedDisplay = Self.value(of: "--simulate-display", in: arguments).flatMap(DisplayProfile.init(rawValue:))
        demoFiles = Self.value(of: "--demo-files", in: arguments).flatMap(DemoFilesScenario.init(rawValue:))
            ?? (useDemoData ? .populated : .empty)
        demoSpotify = Self.value(of: "--demo-spotify", in: arguments).flatMap(DemoSpotifyScenario.init(rawValue:))
            ?? (useDemoData ? .playing : .notRunning)
        demoSpotifyLibrary = Self.value(of: "--demo-spotify-library", in: arguments).flatMap(DemoSpotifyLibraryScenario.init(rawValue:))
            ?? (useDemoData ? .connected : .signedOut)
        demoTimer = Self.value(of: "--demo-timer", in: arguments).flatMap(DemoTimerScenario.init(rawValue:)) ?? .idle
        demoVoice = Self.value(of: "--demo-voice", in: arguments).flatMap(DemoVoiceScenario.init(rawValue:))
            ?? (useDemoData ? .notes : .empty)
        demoWeather = Self.value(of: "--demo-weather", in: arguments).flatMap(DemoWeatherScenario.init(rawValue:))
            ?? (useDemoData ? .ready : .noPlace)
        demoCalendar = Self.value(of: "--demo-calendar", in: arguments).flatMap(DemoCalendarScenario.init(rawValue:))
            ?? (useDemoData ? .events : .notAsked)
        demoChat = Self.value(of: "--demo-chat", in: arguments).flatMap(DemoChatScenario.init(rawValue:))
            ?? (useDemoData ? .conversation : .noKey)
        isRunningUnitTests = environment["XCTestConfigurationFilePath"] != nil
    }

    static var current: LaunchConfiguration {
        LaunchConfiguration(arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment)
    }

    private static func value(of flag: String, in arguments: [String]) -> String? {
        let prefix = flag + "="
        return arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }
}
