import SwiftUI

/// The island's one visual system. Views take colours, type, radii and motion from here and nowhere else.
///
/// Spacing uses a 4 pt scale: 4, 8, 12, 16. Two vertical lines organise every screen: surfaces (fields, rows,
/// buttons) start `contentInset` from the island's edge, and the text and glyphs inside them start 10 pt further in.
enum DesignTokens {
    // MARK: Colour — one black ground, white ink at four strengths, one accent.

    static let background = Color.black
    /// Fields and hovered rows.
    static let surface = Color.white.opacity(0.07)
    /// Selected, pressed and filled controls.
    static let surfaceStrong = Color.white.opacity(0.14)
    static let hairline = Color.white.opacity(0.09)
    /// Laid over a picture so a mark or a button on it stays readable.
    static let scrim = Color.black.opacity(0.6)

    // Contrast on black: 0.66 is about 8:1 and 0.52 about 5.6:1, both above WCAG AA for small text.
    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color.white.opacity(0.66)
    static let textTertiary = Color.white.opacity(0.52)
    /// Decorative glyphs only: about 3.4:1, enough for an icon and too low for text.
    static let glyph = Color.white.opacity(0.38)

    /// Spotify's green. Used for "on" and "playing", and nothing else.
    static let accent = Color(red: 0.118, green: 0.843, blue: 0.376)
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.25)
    static let danger = Color(red: 1.0, green: 0.45, blue: 0.42)
    /// A running timer: its ring, countdown and progress stroke. Nothing else is orange.
    static let timer = Color(red: 1.0, green: 0.624, blue: 0.039)
    /// A voice note being recorded: the header's mic and the elapsed time. Nothing else is this red.
    static let recording = Color(red: 1.0, green: 0.27, blue: 0.23)

    // MARK: Geometry

    /// Distance from the island's edge to its surfaces, shared by the header and both tabs.
    static let contentInset: CGFloat = 14
    static let rowRadius: CGFloat = 8
    static let fieldRadius: CGFloat = 10
    static let floatingCollapsedRadius: CGFloat = 22
    static let notchCollapsedRadius: CGFloat = 10
    static let expandedRadius: CGFloat = 24
    /// How far the notch-style shape flares outward where it meets the top edge of the screen.
    static let notchFlare: CGFloat = 8
    /// The header's module buttons: each slot is this wide, and the first starts this far in from the island's edge.
    static let headerSlotWidth: CGFloat = 32
    static let headerSlotInset: CGFloat = 12
    /// The row under a module with more than one pane: a pill naming the pane on show, a dot for each other one.
    static let paneDotsHeight: CGFloat = 26
    /// The GIF grid: square cells, this many to a row, this far apart.
    static let gifColumns = 5
    static let gifSpacing: CGFloat = 6
    /// A picture grows this much inside its frame while the pointer is on it.
    static let hoverZoom: CGFloat = 1.03
    /// Status glyphs: a notice's mark and a badge on an icon, and the mark that confirms a copy.
    static let noticeGlyph: CGFloat = 10
    static let badgeGlyph: CGFloat = 8
    static let confirmGlyph: CGFloat = 16
    /// File icons in a row.
    static let fileIcon: CGFloat = 18
    /// The voice glow's lit squares, in points. Small enough to read as fine grain, big enough to read as pixels.
    static let voicePixel: CGFloat = 2
    /// Transparent margin around the island so its shadow is not clipped by the window.
    static let shadowPadding: CGFloat = 28

    // MARK: Motion

    /// Opening: quick, with a little life at the end.
    static let open = Animation.spring(response: 0.2, dampingFraction: 0.82)
    /// Closing and changing tab: quicker, and it settles without bouncing.
    static let close = Animation.spring(response: 0.15, dampingFraction: 1)
    /// Hover fills and presses.
    static let quick = Animation.easeOut(duration: 0.12)
}

/// The type scale. Six steps; nothing in the island sets a size outside it.
extension Font {
    /// The timer's countdown. Its digits are monospaced, so the line holds still as it counts.
    static let islandDisplay = Font.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit()
    /// Track titles and state headlines.
    static let islandTitle = Font.system(size: 15, weight: .semibold)
    /// File names, artist names.
    static let islandBody = Font.system(size: 13)
    /// Tabs, buttons and status lines.
    static let islandLabel = Font.system(size: 12, weight: .medium)
    /// Explanations under a headline.
    static let islandFootnote = Font.system(size: 12)
    /// Times, album names and other secondary detail.
    static let islandCaption = Font.system(size: 11)
}
