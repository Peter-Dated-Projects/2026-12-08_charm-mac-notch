import SwiftUI

/// Visual constants shared by the panel controller and the views, so the window and its content agree on geometry.
enum DesignTokens {
    static let background = Color.black
    static let surface = Color.white.opacity(0.08)
    static let surfaceStrong = Color.white.opacity(0.15)
    static let hairline = Color.white.opacity(0.10)

    // Opacities are chosen for contrast on black: 0.66 is about 8:1 and 0.52 about 5:1, both above WCAG AA for small text.
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.66)
    static let textTertiary = Color.white.opacity(0.52)

    static let accent = Color(red: 0.118, green: 0.843, blue: 0.376)
    static let link = Color(red: 0.45, green: 0.72, blue: 1.0)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.25)
    static let danger = Color(red: 1.0, green: 0.45, blue: 0.42)

    static let transitionDuration: TimeInterval = 0.3
    static let transition = Animation.spring(duration: transitionDuration, bounce: 0.1)

    static let floatingCollapsedRadius: CGFloat = 22
    static let expandedRadius: CGFloat = 26
    static let notchCollapsedRadius: CGFloat = 10
    /// How far the notch-style shape flares outward where it meets the top edge of the screen.
    static let notchFlare: CGFloat = 6
    /// Transparent margin around the expanded island so its shadow is not clipped by the window.
    static let shadowPadding: CGFloat = 28
}
