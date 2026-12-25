import Observation
import SwiftUI

/// A theme version turned into the colours views ask `DesignTokens` for.
///
/// Nothing here is chosen by hand. Text strengths start where the island has always had them and are raised until
/// each passes its contrast on every colour the theme can put behind it; the status colours are pulled towards the
/// ink the same way. So a new theme only needs its base colours, an ink and an accent.
struct ThemePalette {
    let isDark: Bool
    /// The panel's middle colour: what is written on a control filled with `ink`.
    let background: Color
    /// Text at full strength, and controls filled with the text's colour.
    let ink: Color
    let textPrimary: Color
    let textSecondary: Color
    let textTertiary: Color
    /// Decorative glyphs only: enough for an icon, too low for text.
    let glyph: Color
    let surface: Color
    let surfaceStrong: Color
    let hairline: Color
    let accent: Color
    /// What is written on a control filled with `accent`.
    let onAccent: Color
    let warning: Color
    let danger: Color
    let timer: Color
    let recording: Color
    /// A temperature's colour, cold to warm, at `weatherStops`: pulled towards the ink until each reads as text.
    let weather: [RGB]
    /// The same choices as numbers, which is what the contrast tests check.
    let numbers: Numbers

    struct Numbers {
        var primary: Double
        var secondary: Double
        var tertiary: Double
        var glyph: Double
        var accent: RGB
        var onAccent: RGB
        /// Warning, danger, timer and recording, in that order.
        var status: [RGB]
    }

    /// The strengths text has on the island's black, where they are well clear of their minimums.
    static let strengths = (primary: 0.96, secondary: 0.66, tertiary: 0.52, glyph: 0.38)
    /// WCAG AA: body text, and anything that only has to be made out.
    static let textContrast = 4.5
    static let glyphContrast = 3.0

    static let warningBase = RGB(red: 1.0, green: 0.72, blue: 0.25)
    static let dangerBase = RGB(red: 1.0, green: 0.45, blue: 0.42)
    static let timerBase = RGB(red: 1.0, green: 0.624, blue: 0.039)
    static let recordingBase = RGB(red: 1.0, green: 0.27, blue: 0.23)
    /// Temperatures, in °C, and the colour each one is: cold blue, pale blue near freezing (so cool readings don't
    /// pass through the grey-green halfway between blue and yellow), mild yellow, warm orange.
    static let weatherStops: [Double] = [-10, 3, 14, 30]
    static let weatherBase = [RGB(red: 0.37, green: 0.68, blue: 0.99), RGB(red: 0.65, green: 0.83, blue: 1.0),
                              RGB(red: 0.97, green: 0.79, blue: 0.36), RGB(red: 1.0, green: 0.54, blue: 0.36)]

    init(_ variant: ThemeVariant) {
        let grounds = variant.grounds
        let ink = variant.ink
        isDark = variant.isDark
        background = variant.base[variant.base.count / 2].color
        self.ink = ink.color
        let tertiary = Self.strength(of: ink, from: Self.strengths.tertiary, on: grounds, reaching: Self.textContrast)
        let secondary = max(Self.strengths.secondary, min(1, tertiary + 0.1))
        let primary = max(Self.strengths.primary, min(1, secondary + 0.1))
        let glyph = Self.strength(of: ink, from: Self.strengths.glyph, on: grounds, reaching: Self.glyphContrast)
        let accent = Self.readable(variant.accent, towards: ink, on: grounds)
        let status = [Self.warningBase, Self.dangerBase, Self.timerBase, Self.recordingBase].map { Self.readable($0, towards: ink, on: grounds) }
        numbers = Numbers(primary: primary, secondary: secondary, tertiary: tertiary, glyph: glyph, accent: accent, onAccent: Self.label(on: accent), status: status)

        textPrimary = ink.opacity(primary)
        textSecondary = ink.opacity(secondary)
        textTertiary = ink.opacity(tertiary)
        self.glyph = ink.opacity(glyph)
        surface = ink.opacity(0.07)
        surfaceStrong = ink.opacity(0.14)
        hairline = ink.opacity(0.09)
        self.accent = accent.color
        onAccent = numbers.onAccent.color
        warning = status[0].color
        danger = status[1].color
        timer = status[2].color
        recording = status[3].color
        weather = Self.weatherBase.map { Self.readable($0, towards: ink, on: grounds) }
    }

    /// `celsius` on the temperature scale, the same for every place and unit; beyond either end it keeps the end's.
    /// `asText` false gives the colours as drawn, for decoration that carries no words (the week's bars).
    func weather(_ celsius: Double, asText: Bool = true) -> RGB {
        let stops = Self.weatherStops, weather = asText ? weather : Self.weatherBase
        let t = min(max(celsius, stops[0]), stops[stops.count - 1])
        let upper = max(1, stops.firstIndex { t <= $0 } ?? stops.count - 1)
        let share = (t - stops[upper - 1]) / (stops[upper] - stops[upper - 1])
        return weather[upper].over(weather[upper - 1], alpha: share)
    }

    /// The lowest strength, from `start` up, at which `ink` reaches `contrast` on every ground.
    static func strength(of ink: RGB, from start: Double, on grounds: [RGB], reaching contrast: Double) -> Double {
        var alpha = start
        while alpha < 1, !grounds.allSatisfy({ ink.over($0, alpha: alpha).contrast(with: $0) >= contrast }) {
            alpha = min(1, alpha + 0.02)
        }
        return alpha
    }

    /// `color`, moved towards `ink` only as far as it takes to read as text on every ground.
    static func readable(_ color: RGB, towards ink: RGB, on grounds: [RGB]) -> RGB {
        var mix = 0.0
        var result = color
        while mix < 1, !grounds.allSatisfy({ result.contrast(with: $0) >= textContrast }) {
            mix = min(1, mix + 0.04)
            result = ink.over(color, alpha: mix)
        }
        return result
    }

    /// White or near-black, whichever reads better on `fill`.
    static func label(on fill: RGB) -> RGB {
        let dark = RGB(0x101014)
        return fill.contrast(with: .white) >= fill.contrast(with: dark) ? .white : dark
    }
}

/// The palette on show, where `DesignTokens` can reach it. Reading it in a view's body makes the view follow a
/// change of theme, like any other observed value.
@Observable
final class ThemeBox {
    var palette = ThemePalette(IslandTheme.midnight.dark)
}
