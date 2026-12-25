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
        static let voiceHandsFree = "voice.handsFree"
        static let spotifySpectrum = "spotify.spectrum"
        static let moduleOrder = "apps.order"
        static let enabledModules = "apps.enabled"
        static let themeID = "theme.id"
        static let themeMode = "theme.mode"
        static let weatherPlace = "weather.place"
        static let weatherUnit = "weather.unit"
        static let weatherContact = "weather.contact"
        static let calendarDays = "calendar.days"
        static let calendarHidden = "calendar.hidden"
        static let chatModel = "chat.model"
        static let spotifyClientID = "spotify.clientID"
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
            Key.voiceAutoCopy: true, Key.voiceOpensDuringTranscription: true, Key.voiceHandsFree: true,
            Key.calendarDays: 2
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

    /// Whether tapping the push-to-talk shortcut twice records hands-free. On until switched off.
    var voiceHandsFree: Bool {
        get { defaults.bool(forKey: Key.voiceHandsFree) }
        set { defaults.set(newValue, forKey: Key.voiceHandsFree) }
    }

    /// Whether the header's bars follow Spotify's sound. Off until the user turns it on in Settings.
    var spotifySpectrum: Bool {
        get { defaults.bool(forKey: Key.spotifySpectrum) }
        set { defaults.set(newValue, forKey: Key.spotifySpectrum) }
    }

    /// Every app in the dock's order, on or off. Nil until the user changes it, so a new install follows the defaults.
    var moduleOrder: [IslandTab]? {
        get { defaults.stringArray(forKey: Key.moduleOrder)?.compactMap(IslandTab.init(rawValue:)) }
        set { defaults.set(newValue?.map(\.rawValue), forKey: Key.moduleOrder) }
    }

    /// The apps that are switched on. Nil until the user changes it.
    var enabledModules: [IslandTab]? {
        get { defaults.stringArray(forKey: Key.enabledModules)?.compactMap(IslandTab.init(rawValue:)) }
        set { defaults.set(newValue?.map(\.rawValue), forKey: Key.enabledModules) }
    }

    /// The island's theme, by `IslandTheme.id`. Nil until one is picked.
    var themeID: String? {
        get { defaults.string(forKey: Key.themeID) }
        set { defaults.set(newValue, forKey: Key.themeID) }
    }

    /// Light, dark or following macOS, by `ThemeStore.Mode`'s raw value. Nil until one is picked.
    var themeMode: String? {
        get { defaults.string(forKey: Key.themeMode) }
        set { defaults.set(newValue, forKey: Key.themeMode) }
    }

    /// The model Chat talks to, by `ChatModel.id`. Nil is the first in the list.
    /// The Client ID of the user's own Spotify developer app. Not a secret: PKCE needs none.
    var spotifyClientID: String? {
        get { defaults.string(forKey: Key.spotifyClientID) }
        set { defaults.set(newValue, forKey: Key.spotifyClientID) }
    }

    var chatModel: String? {
        get { defaults.string(forKey: Key.chatModel) }
        set { defaults.set(newValue, forKey: Key.chatModel) }
    }

    /// How many days Calendar lists, today included.
    var calendarDays: Int {
        get { defaults.integer(forKey: Key.calendarDays) }
        set { defaults.set(newValue, forKey: Key.calendarDays) }
    }

    /// Identifiers of the calendars switched off in Settings → Calendar.
    var calendarHidden: [String] {
        get { defaults.stringArray(forKey: Key.calendarHidden) ?? [] }
        set { defaults.set(newValue, forKey: Key.calendarHidden) }
    }

    /// Where Weather shows the forecast for. Nil until a city is picked in Settings.
    var weatherPlace: WeatherPlace? {
        get { defaults.data(forKey: Key.weatherPlace).flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.weatherPlace) }
    }

    /// The email or web address the user gave MET Norway, having accepted its terms. Nil until then.
    var weatherContact: String? {
        get { defaults.string(forKey: Key.weatherContact) }
        set { defaults.set(newValue, forKey: Key.weatherContact) }
    }

    /// `TemperatureUnit`'s raw value. Nil follows the Mac's region.
    var weatherUnit: String? {
        get { defaults.string(forKey: Key.weatherUnit) }
        set { defaults.set(newValue, forKey: Key.weatherUnit) }
    }

    /// Gap below the menu bar for a floating capsule, in points.
    var topInset: Double {
        get { min(max(defaults.double(forKey: Key.topInset), Self.topInsetRange.lowerBound), Self.topInsetRange.upperBound) }
        set { defaults.set(newValue, forKey: Key.topInset) }
    }
}
