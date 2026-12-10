import Foundation

/// Which clipboard state demo and UI-test launches start in. Set with `--demo-clipboard=<value>`.
enum DemoClipboardScenario: String, CaseIterable {
    /// Capture on, with the fixed demo history.
    case populated
    /// Capture on, nothing copied yet.
    case empty
    /// Capture never turned on: the first-run explanation.
    case onboarding
    case paused
    /// The system paste alert was declined.
    case needsPermission = "needs-permission"
    /// Island is set to Always Deny.
    case denied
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

/// Launch-time switches, parsed once. Everything downstream receives this value rather than reading the process.
///
/// - `--ui-testing`: fake services, in-memory storage, throwaway preferences. Starts empty.
/// - `--demo-data`: the same isolation, seeded with deterministic demo content.
/// - `--simulate-display=notchless|notched|external`: lay out for a fixed display shape.
struct LaunchConfiguration: Equatable {
    var isUITesting = false
    var useDemoData = false
    var simulatedDisplay: DisplayProfile?
    var demoClipboard: DemoClipboardScenario = .onboarding
    var demoSpotify: DemoSpotifyScenario = .notRunning
    var demoTimer: DemoTimerScenario = .idle
    /// True inside the unit-test host. The app then builds nothing, so tests construct what they need.
    var isRunningUnitTests = false

    /// Either flag swaps every platform adapter for a fake, so neither mode can read the real clipboard
    /// or control the real Spotify.
    var usesFakeServices: Bool { isUITesting || useDemoData }

    init(arguments: [String] = [], environment: [String: String] = [:]) {
        isUITesting = arguments.contains("--ui-testing")
        useDemoData = arguments.contains("--demo-data")
        simulatedDisplay = Self.value(of: "--simulate-display", in: arguments).flatMap(DisplayProfile.init(rawValue:))
        demoClipboard = Self.value(of: "--demo-clipboard", in: arguments).flatMap(DemoClipboardScenario.init(rawValue:))
            ?? (useDemoData ? .populated : .onboarding)
        demoSpotify = Self.value(of: "--demo-spotify", in: arguments).flatMap(DemoSpotifyScenario.init(rawValue:))
            ?? (useDemoData ? .playing : .notRunning)
        demoTimer = Self.value(of: "--demo-timer", in: arguments).flatMap(DemoTimerScenario.init(rawValue:)) ?? .idle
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
