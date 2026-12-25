import SwiftUI

/// A colour as three sRGB parts, 0…1. A theme is worked out in numbers (contrast, mixing) before any of it
/// becomes a `Color`.
struct RGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `0xRRGGBB`.
    init(_ hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static let black = RGB(0x000000)
    static let white = RGB(0xFFFFFF)

    var color: Color { Color(red: red, green: green, blue: blue) }

    func opacity(_ alpha: Double) -> Color { Color(red: red, green: green, blue: blue, opacity: alpha) }

    /// How bright the colour is to the eye, 0…1, as WCAG measures it.
    var luminance: Double {
        func linear(_ part: Double) -> Double { part <= 0.03928 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast between two colours: 1 (the same) to 21 (black on white). Body text needs 4.5.
    func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This colour laid over `ground` at `alpha`.
    func over(_ ground: RGB, alpha: Double) -> RGB {
        RGB(red: red * alpha + ground.red * (1 - alpha), green: green * alpha + ground.green * (1 - alpha), blue: blue * alpha + ground.blue * (1 - alpha))
    }
}

/// The drawing a theme lays over its colours. Each has a little motion of its own (see `ThemeArt.swift`).
enum ThemeArt: String {
    case none
    /// A band of light crossing brushed metal.
    case sheen
    /// Northern lights: streaks of colour rising from the bottom edge.
    case curtain
    /// Washes of colour, as wet paint spreads, and gold flecks.
    case paint
    case stars
    case bubbles
    /// Wave curls and lines of swell.
    case waves
    /// Veins drifting through stone, and gold flecks.
    case marble
    /// Big soft circles, slow snow and a few hearts.
    case discs
    /// Print dots that swell and shrink inside one big circle.
    case halftone
    /// Split light.
    case prism
    /// A low sun behind two lines of hills.
    case hills
    /// Falling petals.
    case petals
}

/// A soft light laid over a theme's base colours: where its centre is and how big it is, as shares of the panel
/// (0…1, and beyond for one that sits off the edge), and how strong it is at the centre.
struct ThemeGlow {
    var color: RGB
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var strength: Double
}

/// A picture laid over a theme's base colours, filling the panel. `x` and `y` say which part stays on show where it
/// is cropped (0 the left or top, 1 the right or bottom), `zoom` how far past filling the panel it is scaled, and
/// `strength` how much of it shows over the base.
///
/// With `anchorsBottom` the whole width is shown instead, sitting on the bottom edge and fading into the base at its
/// top, so it never grows with the panel's height; `x`, `y` and `zoom` then do nothing. `offsetX` and `offsetY`
/// move it from there, as shares of its own width and height, rightwards and downwards.
/// Text contrast is worked out from the colours alone, so it doesn't see the picture.
struct ThemeImage {
    var picture: CGImage
    var x = 0.5
    var y = 0.5
    var zoom = 1.0
    var strength = 1.0
    var anchorsBottom = false
    var offsetX = 0.0
    var offsetY = 0.0
}

/// One version of a theme, light or dark.
struct ThemeVariant {
    var isDark: Bool
    /// Text, and everything drawn in the text's colour. Weaker text is this at lower strength.
    var ink: RGB
    /// The one strong colour: "on", "playing", the main button.
    var accent: RGB
    /// The panel's colours, along `angle`.
    var base: [RGB]
    /// The direction the base colours run, in degrees: 180 is top to bottom, 90 left to right.
    var angle: Double = 170
    /// What the black turns into on its way down from the header: one colour, or two in order.
    var dusk: [RGB]
    var glows: [ThemeGlow] = []
    var art: ThemeArt = .none
    var image: ThemeImage? = nil

    /// A plain black panel is the island as it was before themes: nothing is drawn and nothing moves.
    var isPlainBlack: Bool { base == [.black] && glows.isEmpty && art == .none && image == nil }

    /// Whether anything in it moves. Colours and a picture alone are drawn once.
    var moves: Bool { art != .none || !glows.isEmpty }

    /// Every colour text can end up on: each base colour, and each glow at full strength over each base colour.
    var grounds: [RGB] {
        base.flatMap { ground in [ground] + glows.map { $0.color.over(ground, alpha: $0.strength) } }
    }
}

extension ThemeVariant {
    /// A dark, softly lit tile in this version's colours, to carry white text: Calendar's date.
    var tile: ThemeVariant {
        let middle = base[base.count / 2]
        let deep = isDark ? RGB.white.over(middle, alpha: 0.1) : dusk[0]
        return ThemeVariant(isDark: true, ink: .white, accent: accent, base: [deep], dusk: [deep], glows: [
            ThemeGlow(color: accent.over(deep, alpha: 0.42), x: 0.25, y: 0.2, width: 0.9, height: 0.9, strength: 0.8),
            ThemeGlow(color: RGB.white.over(deep, alpha: 0.16), x: 0.3, y: 0.8, width: 1, height: 0.8, strength: 0.8),
            ThemeGlow(color: RGB.black.over(deep, alpha: 0.38), x: 0.75, y: 0.25, width: 0.8, height: 0.9, strength: 0.8),
        ])
    }
}

/// A theme for the island below its header. The header itself is always black, so the island still reads as part
/// of the notch; the theme starts where the black melts away.
struct IslandTheme: Identifiable {
    let id: String
    let name: String
    let dark: ThemeVariant
    let light: ThemeVariant

    func variant(dark isDark: Bool) -> ThemeVariant { isDark ? dark : light }

    /// The island as it was before themes, and what a new install starts with.
    static let midnight = IslandTheme(
        id: "midnight", name: "Midnight",
        // Spotify's green, in the numbers the island has always used for it.
        dark: ThemeVariant(isDark: true, ink: .white, accent: RGB(red: 0.118, green: 0.843, blue: 0.376), base: [.black], dusk: [.black]),
        light: ThemeVariant(isDark: false, ink: RGB(0x16161A), accent: RGB(0x0F7F38), base: [RGB(0xF7F7F9), RGB(0xE8E8EE)], dusk: [RGB(0x2C2C34)])
    )

    /// The themes written in code. Whether each ships is for `shipped-themes.json` to say.
    static let builtIn: [IslandTheme] = [
        midnight,
        IslandTheme(
            id: "graphite", name: "Graphite",
            dark: ThemeVariant(isDark: true, ink: RGB(0xF2F3F5), accent: RGB(0x9DB4FF), base: [RGB(0x32353E), RGB(0x1B1D22)], dusk: [RGB(0x121317)],
                               glows: [ThemeGlow(color: RGB(0x596075), x: 0.16, y: 0, width: 0.7, height: 0.9, strength: 0.45)], art: .sheen),
            light: ThemeVariant(isDark: false, ink: RGB(0x16181D), accent: RGB(0x3D5BD9), base: [RGB(0xE8EBF1), RGB(0xCDD3DE)], dusk: [RGB(0x30343F)],
                                glows: [ThemeGlow(color: RGB(0xFFFFFF), x: 0.16, y: 0, width: 0.7, height: 0.9, strength: 0.7)], art: .sheen)
        ),
        IslandTheme(
            id: "aurora", name: "Aurora",
            dark: ThemeVariant(isDark: true, ink: RGB(0xF3F0FF), accent: RGB(0x8FF0D8), base: [RGB(0x070B26), RGB(0x0C1136)], dusk: [RGB(0x04061A)],
                               glows: [ThemeGlow(color: RGB(0x0C7A78), x: 0.16, y: 1.08, width: 0.62, height: 0.84, strength: 0.6),
                                       ThemeGlow(color: RGB(0x5B34D6), x: 0.56, y: 1.14, width: 0.56, height: 0.88, strength: 0.55),
                                       ThemeGlow(color: RGB(0xA3206A), x: 0.96, y: 1.06, width: 0.5, height: 0.78, strength: 0.5)], art: .curtain),
            light: ThemeVariant(isDark: false, ink: RGB(0x16264A), accent: RGB(0x1F6F60), base: [RGB(0xE6F4F0), RGB(0xDDE7FB), RGB(0xECDFF7)], angle: 160,
                                dusk: [RGB(0x16264A), RGB(0x8FC9BE)],
                                glows: [ThemeGlow(color: RGB(0xBFF0DC), x: 0.2, y: 1.05, width: 0.6, height: 0.8, strength: 0.8),
                                        ThemeGlow(color: RGB(0xD9C8F7), x: 0.85, y: 1.05, width: 0.6, height: 0.8, strength: 0.8)], art: .curtain)
        ),
        IslandTheme(
            id: "watercolor", name: "Watercolor",
            dark: ThemeVariant(isDark: true, ink: RGB(0xF6EEFF), accent: RGB(0xF3CF7A), base: [RGB(0x1B1440), RGB(0x2A2060), RGB(0x173A5A)], angle: 100,
                               dusk: [RGB(0x0C0920)],
                               glows: [ThemeGlow(color: RGB(0x7A3F9C), x: 0.1, y: 0.4, width: 0.6, height: 0.9, strength: 0.5),
                                       ThemeGlow(color: RGB(0x1F6F86), x: 0.9, y: 0.8, width: 0.6, height: 0.9, strength: 0.5),
                                       ThemeGlow(color: RGB(0x8A4A2C), x: 0.3, y: 1.1, width: 0.5, height: 0.6, strength: 0.4)], art: .paint),
            light: ThemeVariant(isDark: false, ink: RGB(0x2A1A45), accent: RGB(0x1F5FA8), base: [RGB(0xF7E6CC), RGB(0xEAD8F0), RGB(0xD2E5F7)], angle: 100,
                                dusk: [RGB(0x3A2A5C), RGB(0xC9A6D9)],
                                glows: [ThemeGlow(color: RGB(0xFFE3AE), x: 0.04, y: 0.4, width: 0.5, height: 0.9, strength: 0.9),
                                        ThemeGlow(color: RGB(0xBCDDF8), x: 0.9, y: 0.9, width: 0.6, height: 0.8, strength: 0.85),
                                        ThemeGlow(color: RGB(0xF8CBDF), x: 0.8, y: 0.1, width: 0.5, height: 0.7, strength: 0.75)], art: .paint)
        ),
        IslandTheme(
            id: "starlight", name: "Starlight",
            dark: ThemeVariant(isDark: true, ink: RGB(0xF6ECD6), accent: RGB(0xAAB8FF), base: [RGB(0x0D1340), RGB(0x1A2468)], dusk: [RGB(0x060920)],
                               glows: [ThemeGlow(color: RGB(0x3F4CC0), x: 0.88, y: 1.08, width: 0.7, height: 0.8, strength: 0.55)], art: .stars),
            light: ThemeVariant(isDark: false, ink: RGB(0x4A1529), accent: RGB(0x4A5DB3), base: [RGB(0xF8EEDB), RGB(0xF3E4C9)], dusk: [RGB(0x141A4A), RGB(0x8793E6)], art: .stars)
        ),
        IslandTheme(
            id: "lagoon", name: "Lagoon",
            dark: ThemeVariant(isDark: true, ink: RGB(0xEAF6FF), accent: RGB(0xFF9ECB), base: [RGB(0x04183A), RGB(0x0A3263)], dusk: [RGB(0x020B1E)],
                               glows: [ThemeGlow(color: RGB(0x0C7896), x: 0.14, y: 1.06, width: 0.6, height: 0.8, strength: 0.6),
                                       ThemeGlow(color: RGB(0x8F2A72), x: 0.92, y: 0.96, width: 0.5, height: 0.7, strength: 0.55)], art: .bubbles),
            light: ThemeVariant(isDark: false, ink: RGB(0x0B2244), accent: RGB(0xA3165E), base: [RGB(0x6CB8F5), RGB(0xA4D6FB), RGB(0xD3E8FF)], angle: 180, dusk: [RGB(0x0B2F7A)],
                                glows: [ThemeGlow(color: RGB(0xFFB8D8), x: 0.9, y: 0.92, width: 0.5, height: 0.62, strength: 0.8),
                                        ThemeGlow(color: RGB(0xE6F6FF), x: 0.26, y: 0.04, width: 0.5, height: 0.6, strength: 0.5)], art: .bubbles)
        ),
        IslandTheme(
            id: "tide", name: "Tide",
            dark: ThemeVariant(isDark: true, ink: RGB(0xF4EAD4), accent: RGB(0xF0D9A8), base: [RGB(0x2E2556), RGB(0x1C4852)], angle: 105, dusk: [RGB(0x120E26)],
                               glows: [ThemeGlow(color: RGB(0x6A5AA8), x: 0.08, y: 0.3, width: 0.5, height: 0.7, strength: 0.4)], art: .waves),
            light: ThemeVariant(isDark: false, ink: RGB(0x241C3F), accent: RGB(0x56428F), base: [RGB(0xE2DAE9), RGB(0xBBAFD2), RGB(0xA2C6CA)], angle: 105, dusk: [RGB(0x2C2352)], art: .waves)
        ),
        IslandTheme(
            id: "lapis", name: "Lapis",
            dark: ThemeVariant(isDark: true, ink: RGB(0xEEF4FF), accent: RGB(0xF3CF7A), base: [RGB(0x0A1F66), RGB(0x123A9C), RGB(0x0A2A78)], angle: 140, dusk: [RGB(0x050F38)], art: .marble),
            light: ThemeVariant(isDark: false, ink: RGB(0x0A1F55), accent: RGB(0x1D4ED0), base: [RGB(0xBFDCFF), RGB(0xE4F0FF), RGB(0xA9CDFC)], angle: 140, dusk: [RGB(0x0C2A80)], art: .marble)
        ),
        IslandTheme(
            id: "mint", name: "Mint",
            dark: ThemeVariant(isDark: true, ink: RGB(0xE6FFFB), accent: RGB(0xFF8FB3), base: [RGB(0x073E44), RGB(0x0B5A5C)], dusk: [RGB(0x031C20)], art: .discs),
            light: ThemeVariant(isDark: false, ink: RGB(0x0E2A40), accent: RGB(0xB51C57), base: [RGB(0x8FE6DA), RGB(0x58D0C2)], dusk: [RGB(0x0A4A50)], art: .discs)
        ),
        IslandTheme(
            id: "cobalt", name: "Cobalt",
            dark: ThemeVariant(isDark: true, ink: RGB(0xFFF3E6), accent: RGB(0xFFB37A), base: [RGB(0x1C46D8), RGB(0x1538BE)], dusk: [RGB(0x0A1A66)], art: .halftone),
            light: ThemeVariant(isDark: false, ink: RGB(0x0F1F80), accent: RGB(0x1C46D8), base: [RGB(0xFFE9D6), RGB(0xFFDCC2)], dusk: [RGB(0x1C46D8)], art: .halftone)
        ),
        IslandTheme(
            id: "prism", name: "Prism",
            dark: ThemeVariant(isDark: true, ink: RGB(0xF5F5FA), accent: RGB(0xB9A7FF), base: [RGB(0x0B0B10), RGB(0x15151E)], dusk: [.black], art: .prism),
            light: ThemeVariant(isDark: false, ink: RGB(0x14141A), accent: RGB(0x6B4FE0), base: [RGB(0xFFFFFF), RGB(0xF3F3FA)], dusk: [RGB(0x1A1830)], art: .prism)
        ),
        IslandTheme(
            id: "sunset", name: "Sunset",
            dark: ThemeVariant(isDark: true, ink: RGB(0xFFF1E2), accent: RGB(0xFFC078), base: [RGB(0x14082E), RGB(0x4A1552), RGB(0x8C2A4A), RGB(0x8A340C)], angle: 180, dusk: [RGB(0x0A0418)], art: .hills),
            light: ThemeVariant(isDark: false, ink: RGB(0x3A1210), accent: RGB(0xB5350F), base: [RGB(0xFFB59A), RGB(0xFFD0A8), RGB(0xFFE6C2)], angle: 180, dusk: [RGB(0x3A0F4A), RGB(0xD9567A)], art: .hills)
        ),
        IslandTheme(
            id: "sakura", name: "Sakura",
            dark: ThemeVariant(isDark: true, ink: RGB(0xFFEAF2), accent: RGB(0xFF9CC0), base: [RGB(0x2A0F26), RGB(0x4D1C3E)], dusk: [RGB(0x12060F)],
                               glows: [ThemeGlow(color: RGB(0xA82F62), x: 0.86, y: 1.06, width: 0.6, height: 0.8, strength: 0.5)], art: .petals),
            light: ThemeVariant(isDark: false, ink: RGB(0x40122B), accent: RGB(0xB02A60), base: [RGB(0xFFC2D4), RGB(0xFFDCE6)], dusk: [RGB(0x4A1238), RGB(0xE8709A)],
                                glows: [ThemeGlow(color: RGB(0xFFF3F6), x: 0.2, y: 1.0, width: 0.6, height: 0.7, strength: 0.7)], art: .petals)
        ),
    ]

    /// What this version of the app offers, in the order Settings shows them: the ids listed in
    /// `Island/Themes/shipped-themes.json`, each one a theme above or a theme file beside that list. The theme lab
    /// ticks them on and off. Midnight is always there, as the one everything falls back to.
    static let all: [IslandTheme] = {
        let themes = shippedIDs.compactMap { id in builtIn.first { $0.id == id } ?? fromFile(id) }
        return themes.contains { $0.id == midnight.id } ? themes : [midnight] + themes
    }()

    static let shippedIDs: [String] = Bundle.main.url(forResource: "shipped-themes", withExtension: "json")
        .flatMap { try? JSONDecoder().decode([String].self, from: Data(contentsOf: $0)) } ?? builtIn.map(\.id)

    private static func fromFile(_ id: String) -> IslandTheme? {
        guard let url = Bundle.main.url(forResource: id, withExtension: "json") else { return nil }
        return try? JSONDecoder().decode(ThemeFile.self, from: Data(contentsOf: url)).theme(id: id) { name in
            guard let picture = Bundle.main.url(forResource: name, withExtension: nil) else { throw ThemeFile.Problem(description: "no \(name)") }
            return try ThemeFile.picture(at: picture)
        }
    }

    static func named(_ id: String?) -> IslandTheme {
        all.first { $0.id == id } ?? midnight
    }
}
