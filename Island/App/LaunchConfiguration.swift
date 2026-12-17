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
    var demoTimer: DemoTimerScenario = .idle
    var demoVoice: DemoVoiceScenario = .empty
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
        demoTimer = Self.value(of: "--demo-timer", in: arguments).flatMap(DemoTimerScenario.init(rawValue:)) ?? .idle
        demoVoice = Self.value(of: "--demo-voice", in: arguments).flatMap(DemoVoiceScenario.init(rawValue:))
            ?? (useDemoData ? .notes : .empty)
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
