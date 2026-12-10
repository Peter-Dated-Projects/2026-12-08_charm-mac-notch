import Foundation

/// Simple settings in UserDefaults. The store is injected so tests and demo mode never see or change real settings.
@MainActor
final class Preferences {
    enum Key {
        static let captureMode = "clipboard.captureMode"
        static let lastTab = "island.lastTab"
        static let topInset = "island.topInset"
        static let showsMenuBarIcon = "app.showsMenuBarIcon"
        static let timerLength = "timer.length"
    }

    /// Demo and test launches get a throwaway store, so they never see or change the user's real settings.
    static let demoSuiteName = "app.charm.Island.demo"

    static func defaults(for configuration: LaunchConfiguration) -> UserDefaults {
        configuration.usesFakeServices ? (UserDefaults(suiteName: demoSuiteName) ?? .standard) : .standard
    }

    static let defaultTopInset = 6.0
    static let topInsetRange = 0.0...24.0

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.topInset: Self.defaultTopInset, Key.showsMenuBarIcon: true, Key.timerLength: 300.0])
    }

    /// Capture is opt-in, so an unset value means off.
    var captureMode: CaptureMode {
        get { defaults.string(forKey: Key.captureMode).flatMap(CaptureMode.init(rawValue:)) ?? .off }
        set { defaults.set(newValue.rawValue, forKey: Key.captureMode) }
    }

    var lastTab: IslandTab {
        get { defaults.string(forKey: Key.lastTab).flatMap(IslandTab.init(rawValue:)) ?? .clipboard }
        set { defaults.set(newValue.rawValue, forKey: Key.lastTab) }
    }

    var showsMenuBarIcon: Bool {
        get { defaults.bool(forKey: Key.showsMenuBarIcon) }
        set { defaults.set(newValue, forKey: Key.showsMenuBarIcon) }
    }

    /// The duration the timer was last set to, in seconds, so it opens ready to run again.
    var timerLength: TimeInterval {
        get { defaults.double(forKey: Key.timerLength) }
        set { defaults.set(newValue, forKey: Key.timerLength) }
    }

    /// Gap below the menu bar for a floating capsule, in points.
    var topInset: Double {
        get { min(max(defaults.double(forKey: Key.topInset), Self.topInsetRange.lowerBound), Self.topInsetRange.upperBound) }
        set { defaults.set(newValue, forKey: Key.topInset) }
    }
}
