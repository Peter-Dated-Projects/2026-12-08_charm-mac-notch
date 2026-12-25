import Observation
import SwiftUI

/// The island's theme: which one, and whether its light or dark version is on show. Settings → Appearance.
///
/// Every change puts the theme's colours where `DesignTokens` reads them, so the island follows at once.
@MainActor
@Observable
final class ThemeStore {
    enum Mode: String, CaseIterable, Identifiable {
        /// Follows macOS: light by day if the Mac does.
        case system
        case light
        case dark

        var id: Self { self }

        var title: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }
    }

    private(set) var theme: IslandTheme
    private(set) var mode: Mode
    /// Whether macOS is in Dark Mode, which `system` follows. The composition root keeps it current.
    var systemIsDark: Bool {
        didSet { if systemIsDark != oldValue { apply() } }
    }
    /// Called after every change that alters what is drawn, so the island can make room for it.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private let preferences: Preferences

    init(preferences: Preferences, systemIsDark: Bool = true) {
        self.preferences = preferences
        self.systemIsDark = systemIsDark
        theme = IslandTheme.named(preferences.themeID)
        // Dark until chosen otherwise: the island was black before it had themes.
        mode = preferences.themeMode.flatMap(Mode.init(rawValue:)) ?? .dark
        apply()
    }

    var isDark: Bool { mode == .dark || (mode == .system && systemIsDark) }

    /// The version on show.
    var variant: ThemeVariant { theme.variant(dark: isDark) }

    /// Room above the content for the header's black to melt into the theme. A black panel needs none.
    var meltHeight: CGFloat { variant.isPlainBlack ? 0 : DesignTokens.meltHeight }

    func select(_ theme: IslandTheme) {
        guard theme.id != self.theme.id else { return }
        self.theme = theme
        preferences.themeID = theme.id
        apply()
    }

    func setMode(_ mode: Mode) {
        guard mode != self.mode else { return }
        self.mode = mode
        preferences.themeMode = mode.rawValue
        apply()
    }

    private func apply() {
        DesignTokens.theme.palette = ThemePalette(variant)
        onChange()
    }
}
