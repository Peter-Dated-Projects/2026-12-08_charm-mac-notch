import Foundation

/// Simple settings in UserDefaults. The store is injected so tests and demo mode never see or change real settings.
@MainActor
final class Preferences {
    enum Key {
        static let lastTab = "island.lastTab"
        static let topInset = "island.topInset"
        static let showsMenuBarIcon = "app.showsMenuBarIcon"
        static let timerLength = "timer.length"
        static let voiceAutoCopy = "voice.autoCopy"
        static let voiceAutoPaste = "voice.autoPaste"
        static let voiceInputDevice = "voice.inputDevice"
        static let voiceOpensDuringTranscription = "voice.opensDuringTranscription"
        static let voiceShortcutEnabled = "voice.shortcutEnabled"
        static let voiceShortcut = "voice.shortcut"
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
        defaults.register(defaults: [
            Key.topInset: Self.defaultTopInset, Key.showsMenuBarIcon: true, Key.timerLength: 300.0,
            Key.voiceAutoCopy: true, Key.voiceOpensDuringTranscription: true
        ])
    }

    var lastTab: IslandTab {
        get { defaults.string(forKey: Key.lastTab).flatMap(IslandTab.init(rawValue:)) ?? .files }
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

    var voiceAutoCopy: Bool {
        get { defaults.bool(forKey: Key.voiceAutoCopy) }
        set { defaults.set(newValue, forKey: Key.voiceAutoCopy) }
    }

    var voiceAutoPaste: Bool {
        get { defaults.bool(forKey: Key.voiceAutoPaste) }
        set { defaults.set(newValue, forKey: Key.voiceAutoPaste) }
    }

    /// The chosen microphone's Core Audio UID; nil follows the system default.
    var voiceInputDevice: String? {
        get { defaults.string(forKey: Key.voiceInputDevice) }
        set { defaults.set(newValue, forKey: Key.voiceInputDevice) }
    }

    var voiceOpensDuringTranscription: Bool {
        get { defaults.bool(forKey: Key.voiceOpensDuringTranscription) }
        set { defaults.set(newValue, forKey: Key.voiceOpensDuringTranscription) }
    }

    var voiceShortcutEnabled: Bool {
        get { defaults.bool(forKey: Key.voiceShortcutEnabled) }
        set { defaults.set(newValue, forKey: Key.voiceShortcutEnabled) }
    }

    var voiceShortcut: GlobalShortcut {
        get {
            guard let data = defaults.data(forKey: Key.voiceShortcut),
                  let shortcut = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
                  shortcut.isSupported else { return .voiceDefault }
            return shortcut
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.voiceShortcut) }
    }

    /// Gap below the menu bar for a floating capsule, in points.
    var topInset: Double {
        get { min(max(defaults.double(forKey: Key.topInset), Self.topInsetRange.lowerBound), Self.topInsetRange.upperBound) }
        set { defaults.set(newValue, forKey: Key.topInset) }
    }
}
