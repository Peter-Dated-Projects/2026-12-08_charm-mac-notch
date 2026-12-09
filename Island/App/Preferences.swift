import Foundation

/// Simple settings in UserDefaults. The store is injected so tests and demo mode never see or change real settings.
@MainActor
final class Preferences {
    enum Key {
        static let captureMode = "clipboard.captureMode"
        static let lastTab = "island.lastTab"
        static let topInset = "island.topInset"
    }

    static let defaultTopInset = 6.0
    static let topInsetRange = 0.0...24.0

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Key.topInset: Self.defaultTopInset])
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

    /// Gap below the menu bar for a floating capsule, in points.
    var topInset: Double {
        get { min(max(defaults.double(forKey: Key.topInset), Self.topInsetRange.lowerBound), Self.topInsetRange.upperBound) }
        set { defaults.set(newValue, forKey: Key.topInset) }
    }
}
