import Foundation
import ImageIO

/// A theme written as a file: what the theme lab edits, and how a theme that isn't written in code ships.
struct ThemeFile: Codable {
    struct Glow: Codable { var color: String; var x, y, width, height, strength: Double }
    struct Picture: Codable { var file: String; var x, y, strength: Double; var zoom: Double?; var anchorBottom: Bool?; var offsetX, offsetY: Double? }
    struct Variant: Codable {
        var ink, accent: String
        var base, dusk: [String]
        var angle: Double
        var glows: [Glow]
        var art: String
        var image: Picture?
    }

    var name: String
    var dark, light: Variant

    struct Problem: Error, CustomStringConvertible {
        var description: String
    }

    /// `theme` written down. Its picture is left out: only a theme that came from a file knows the picture's name.
    init(_ theme: IslandTheme) {
        name = theme.name
        dark = Variant(theme.dark)
        light = Variant(theme.light)
    }

    /// The theme this file describes. `picture` reads the picture it names.
    func theme(id: String, picture: (String) throws -> CGImage) throws -> IslandTheme {
        IslandTheme(id: id, name: name,
                    dark: try dark.variant(isDark: true, picture: picture),
                    light: try light.variant(isDark: false, picture: picture))
    }

    static func picture(at url: URL) throws -> CGImage {
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            throw Problem(description: "can't read \(url.lastPathComponent)")
        }
        return image
    }
}

private func rgb(_ text: String) throws -> RGB {
    guard let value = UInt32(text.dropFirst(), radix: 16) else { throw ThemeFile.Problem(description: "not a #RRGGBB colour: \(text)") }
    return RGB(value)
}

private func hex(_ color: RGB) -> String {
    String(format: "#%02X%02X%02X", Int((color.red * 255).rounded()), Int((color.green * 255).rounded()), Int((color.blue * 255).rounded()))
}

private extension ThemeFile.Variant {
    init(_ variant: ThemeVariant) {
        self.init(ink: hex(variant.ink), accent: hex(variant.accent), base: variant.base.map(hex), dusk: variant.dusk.map(hex),
                  angle: variant.angle,
                  glows: variant.glows.map { .init(color: hex($0.color), x: $0.x, y: $0.y, width: $0.width, height: $0.height, strength: $0.strength) },
                  art: variant.art.rawValue)
    }

    func variant(isDark: Bool, picture: (String) throws -> CGImage) throws -> ThemeVariant {
        var backdrop: ThemeImage?
        if let image {
            backdrop = ThemeImage(picture: try picture(image.file), x: image.x, y: image.y, zoom: image.zoom ?? 1,
                                  strength: image.strength, anchorsBottom: image.anchorBottom ?? false,
                                  offsetX: image.offsetX ?? 0, offsetY: image.offsetY ?? 0)
        }
        return ThemeVariant(isDark: isDark, ink: try rgb(ink), accent: try rgb(accent), base: try base.map(rgb), angle: angle,
                            dusk: try dusk.map(rgb),
                            glows: try glows.map { ThemeGlow(color: try rgb($0.color), x: $0.x, y: $0.y, width: $0.width, height: $0.height, strength: $0.strength) },
                            art: ThemeArt(rawValue: art) ?? .none, image: backdrop)
    }
}
