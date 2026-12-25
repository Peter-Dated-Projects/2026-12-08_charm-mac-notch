import SwiftUI

/// The island's one visual system. Views take colours, type, radii and motion from here and nowhere else.
///
/// Spacing uses a 4 pt scale: 4, 8, 12, 16. Two vertical lines organise every screen: surfaces (fields, rows,
/// buttons) start `contentInset` from the island's edge, and the text and glyphs inside them start 10 pt further in.
enum DesignTokens {
    // MARK: Colour — the header is always black with white ink (`Chrome`). Below it the user's theme decides.

    /// The header's colours, and those of anything else drawn on the island's own black, such as the stroke
    /// round its edge. They never change, so the island always reads as part of the notch.
    enum Chrome {
        static let background = Color.black
        /// Hovered header buttons.
        static let surface = Color.white.opacity(0.07)
        /// The selected header button.
        static let surfaceStrong = Color.white.opacity(0.14)
        static let hairline = Color.white.opacity(0.09)
        // Contrast on black: 0.66 is about 8:1 and 0.52 about 5.6:1, both above WCAG AA for small text.
        static let textPrimary = Color.white.opacity(0.96)
        static let textSecondary = Color.white.opacity(0.66)
        static let textTertiary = Color.white.opacity(0.52)
        /// Decorative glyphs only: about 3.4:1, enough for an icon and too low for text.
        static let glyph = Color.white.opacity(0.38)
        /// A running timer: its ring, countdown and the stroke round the island. Nothing else is orange.
        static let timer = Color(red: 1.0, green: 0.624, blue: 0.039)
        /// A voice note being recorded: the header's mic and the elapsed time. Nothing else is this red.
        static let recording = Color(red: 1.0, green: 0.27, blue: 0.23)
    }

    /// The theme on show below the header. `ThemeStore` puts it here; the colours below read it, so a view that
    /// uses them follows a change of theme without being told. On Midnight, dark, they are `Chrome`'s exactly.
    static let theme = ThemeBox()
    private static var palette: ThemePalette { theme.palette }

    /// The panel's own colour: what is written on a control filled with `ink`.
    static var background: Color { palette.background }
    /// Text at full strength, for controls filled with the text's colour.
    static var ink: Color { palette.ink }
    /// Fields and hovered rows.
    static var surface: Color { palette.surface }
    /// Selected, pressed and filled controls.
    static var surfaceStrong: Color { palette.surfaceStrong }
    static var hairline: Color { palette.hairline }
    /// Laid over a picture so a mark or a button on it stays readable.
    static let scrim = Color.black.opacity(0.6)
    /// Text on a `ThemeVariant.tile`, which is dark in every theme.
    static let tileInk = Color.white

    // Each strength is raised, theme by theme, until it reads on every colour the theme puts behind it:
    // 4.5:1 for the three text strengths, 3:1 for `glyph`, which is for icons only.
    static var textPrimary: Color { palette.textPrimary }
    static var textSecondary: Color { palette.textSecondary }
    static var textTertiary: Color { palette.textTertiary }
    static var glyph: Color { palette.glyph }

    /// The theme's one strong colour: Spotify's green on Midnight. Used for "on" and "playing", and the main action.
    static var accent: Color { palette.accent }
    /// What is written on a control filled with `accent`.
    static var onAccent: Color { palette.onAccent }
    static var warning: Color { palette.warning }
    static var danger: Color { palette.danger }
    /// A running timer's digits and marks in its own panel.
    static var timer: Color { palette.timer }
    /// A voice note being recorded, in its own panel.
    static var recording: Color { palette.recording }

    // The header's bars, which follow Spotify's sound. Each bar stacks these four, and nothing else uses them.
    /// How high the bar has been lately, dim above it.
    static let spectrumPeak = Color(red: 0.122, green: 0.322, blue: 0.212)
    /// The part of a bar that has been sounding for a while.
    static let spectrumHeld = Color(red: 0.090, green: 0.722, blue: 0.400)
    /// A thin line on top of that part.
    static let spectrumLine = Color(red: 0.875, green: 1.0, blue: 0.914)
    /// The part of a bar that is new.
    static let spectrumFresh = Color(red: 0.651, green: 1.0, blue: 0.361)

    /// A temperature's colour: −10 °C and below blue, 3 pale blue, 14 yellow, 30 and above orange, whatever unit is
    /// shown. Each is raised, theme by theme, until it reads as text.
    static func weatherTemperature(_ celsius: Double) -> Color { palette.weather(celsius).color }
    /// The same scale as drawn, for the week's bars: they carry no words, so a light theme keeps their colours.
    static func weatherBar(_ celsius: Double) -> Color { palette.weather(celsius, asText: false).color }

    /// What the weather backdrop draws with. It is laid over the panel and faded out, so these never carry text.
    enum WeatherSky {
        static let snow = Color(red: 0.88, green: 0.94, blue: 1.0)
        static let rain = Color(red: 0.59, green: 0.76, blue: 1.0)
        static let sun = Color(red: 1.0, green: 0.78, blue: 0.35)
        static let sunRay = Color(red: 1.0, green: 0.84, blue: 0.47)
        static let star = Color(red: 0.92, green: 0.92, blue: 1.0)
        static let moon = Color(red: 0.78, green: 0.75, blue: 1.0)
        static let cloud = Color(red: 0.84, green: 0.87, blue: 0.92)
        static let fog = Color(red: 0.78, green: 0.82, blue: 0.85)
        static let gust = Color(red: 0.78, green: 0.96, blue: 0.94)
        static let flash = Color(red: 0.86, green: 0.88, blue: 1.0)
        /// The glow behind everything, by sky: icy for snow, amber for sun, deep blue for rain, violet at night.
        static let glowSnow = Color(red: 0.59, green: 0.78, blue: 1.0)
        static let glowSun = Color(red: 1.0, green: 0.71, blue: 0.24)
        static let glowPartlySun = Color(red: 1.0, green: 0.78, blue: 0.47)
        static let glowRain = Color(red: 0.24, green: 0.47, blue: 1.0)
        static let glowCloud = Color(red: 0.67, green: 0.71, blue: 0.78)
        static let glowNight = Color(red: 0.47, green: 0.43, blue: 1.0)
        static let glowWind = Color(red: 0.47, green: 0.86, blue: 0.82)
    }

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
    /// The header's bars: 2.5 pt wide and 4 pt apart, which lands every edge on a pixel at 1x and 2x.
    static let spectrumBars = 5
    static let spectrumSize = CGSize(width: 20, height: 16)
    /// The row under a module with more than one pane: a pill naming the pane on show, a dot for each other one.
    static let paneDotsHeight: CGFloat = 26
    /// Spotify's lists (the playlist, the queue, the history). Each page is exactly as tall as what it holds,
    /// worked out from these, so there is never an empty band under the last row.
    enum SpotifyList {
        static let row: CGFloat = 38
        static let artwork: CGFloat = 30
        static let compactArtwork: CGFloat = 26
        /// The track numbers' column.
        static let number: CGFloat = 20
        /// Rows on show before a list scrolls.
        static let visibleRows = 5
        static let pickerRows = 4
        static let header: CGFloat = 34
        static let section: CGFloat = 24
        static let filter: CGFloat = 30
        static let banner: CGFloat = 30
        static let message: CGFloat = 44
        static let topPadding: CGFloat = 4
        static let bottomPadding: CGFloat = 4
        /// The player when it shares the island with the other pages: today's 150 pt, less the margin the dots replace.
        static let player: CGFloat = 140
        /// The player on its own, as before an account is connected.
        static let playerAlone: CGFloat = 150
    }
    /// The GIF grid: square cells, this many to a row, this far apart.
    static let gifColumns = 5
    static let gifSpacing: CGFloat = 6
    /// Making a GIF from a video: the preview's box, and a quality row's height.
    static let videoGIFPreview = CGSize(width: 200, height: 124)
    static let videoGIFRow: CGFloat = 26
    /// A picture grows this much inside its frame while the pointer is on it.
    static let hoverZoom: CGFloat = 1.03
    /// Status glyphs: a notice's mark and a badge on an icon, and the mark that confirms a copy.
    static let noticeGlyph: CGFloat = 10
    static let badgeGlyph: CGFloat = 8
    static let confirmGlyph: CGFloat = 16
    /// File icons in a row.
    static let fileIcon: CGFloat = 18
    /// Chat's bubbles: their corners, and the widest one gets before its text wraps.
    static let bubbleRadius: CGFloat = 14
    static let bubbleWidth: CGFloat = 300
    /// Calendar's date tile, and the corners of any tile that size.
    static let calendarTileWidth: CGFloat = 124
    static let tileRadius: CGFloat = 16
    /// Weather: the sky's symbol beside the temperature, the smaller ones for each hour, and the height of the
    /// summary they sit in.
    static let weatherGlyph: CGFloat = 38
    static let weatherHourGlyph: CGFloat = 15
    static let weatherSummaryHeight: CGFloat = 78
    /// Weather's content: the week (and any message) at full height, the next hours' row less.
    static let weatherHeight: CGFloat = 232
    static let weatherHoursHeight: CGFloat = 84
    /// The weather backdrop's corner: how much of the top right it covers, and how far down it melts in from the header.
    static let weatherBackdropSize = CGSize(width: 300, height: 170)
    static let weatherBackdropMelt: CGFloat = 22
    /// The voice glow's lit squares, in points. Small enough to read as fine grain, big enough to read as pixels.
    static let voicePixel: CGFloat = 2
    /// Transparent margin around the island so its shadow is not clipped by the window.
    static let shadowPadding: CGFloat = 28
    /// Below the header, how far the black reaches before a theme has taken over. Content starts below it.
    static let meltHeight: CGFloat = 30

    // MARK: Settings window

    /// The settings window's own sizes and colours. It follows macOS light and dark, and never the island's look.
    enum Settings {
        static let windowSize = CGSize(width: 760, height: 540)
        static let minimumSize = CGSize(width: 680, height: 440)
        static let sidebarWidth: CGFloat = 196
        /// The sidebar's first row starts below the window's close, minimise and zoom buttons.
        static let sidebarTop: CGFloat = 46
        static let pagePadding: CGFloat = 24
        static let cardRadius: CGFloat = 12
        static let cardInset: CGFloat = 14
        static let rowInset: CGFloat = 9
        static let itemRadius: CGFloat = 7
        /// An app's icon on a rounded tile, in a row.
        static let iconTile: CGFloat = 30
        /// The dock preview: as tall as it needs to be to read as the notch.
        static let dockHeight: CGFloat = 48
        static let dockSlot = CGSize(width: 40, height: 34)
        /// A theme's preview: the notch alone, black at the top turning into the theme.
        static let themeChip = CGSize(width: 104, height: 54)
        /// How much of a preview's top is the header's black, and how far below it the black reaches.
        static let themeChipHeader: CGFloat = 9
        static let themeChipMelt: CGFloat = 18

        static let background = dynamic(light: Color(white: 0.965), dark: Color(white: 0.118))
        static let sidebar = dynamic(light: Color(white: 0.915), dark: Color(white: 0.155))
        static let card = dynamic(light: .white, dark: Color(white: 1, opacity: 0.045))
        static let line = dynamic(light: Color(white: 0, opacity: 0.12), dark: Color(white: 1, opacity: 0.1))
        /// Hovered rows and the tile behind an icon.
        static let field = dynamic(light: Color(white: 0, opacity: 0.07), dark: Color(white: 1, opacity: 0.1))
        /// The sidebar's selected page.
        static let selection = Color.accentColor.opacity(0.28)

        private static func dynamic(light: Color, dark: Color) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                NSColor(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
            })
        }
    }

    // MARK: Motion

    /// Opening: quick, with a little life at the end.
    static let open = Animation.spring(response: 0.2, dampingFraction: 0.82)
    /// Closing and changing tab: quicker, and it settles without bouncing.
    static let close = Animation.spring(response: 0.15, dampingFraction: 1)
    /// Hover fills and presses.
    static let quick = Animation.easeOut(duration: 0.12)
    /// A band of light crossing something that has just arrived, once.
    static let sweep = Animation.easeInOut(duration: 0.9).delay(0.15)
}

/// The type scale. Seven steps; nothing in the island sets a size outside it.
extension Font {
    /// The timer's countdown. Its digits are monospaced, so the line holds still as it counts.
    static let islandDisplay = Font.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit()
    /// The date on Calendar's tile.
    static let islandHeadline = Font.system(size: 24, weight: .bold)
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
