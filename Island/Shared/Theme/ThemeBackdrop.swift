import SwiftUI

/// What a theme draws below the header: its colours, its lights, its drawing, fine grain, and along the top the
/// header's black melting into all of it.
///
/// It is one `FrameCanvas`, redrawn at most 30 times a second outside SwiftUI's view tree, and only while it is
/// moving: a closed island, Reduce Motion, the small previews in Settings and off-screen renders all hold it still.
struct ThemeBackdrop: View {
    let variant: ThemeVariant
    /// How far down from the top the black reaches.
    var meltHeight: CGFloat = DesignTokens.meltHeight
    var isAnimating = true

    var body: some View {
        if variant.isPlainBlack {
            // The island's own black is already there.
            Color.clear
        } else {
            FrameCanvas(isAnimating: isAnimating && variant.moves) { [variant, meltHeight] context, size, date in
                ThemePainter(variant: variant, size: size, time: date.timeIntervalSinceReferenceDate).draw(in: &context, meltHeight: meltHeight)
            }
            .accessibilityHidden(true)
        }
    }
}

/// Draws one frame of a theme. `time` is in seconds; everything that moves is a slow function of it, so any two
/// frames close together look alike and a still frame is just one of them.
struct ThemePainter {
    let variant: ThemeVariant
    let size: CGSize
    let time: Double

    var isDark: Bool { variant.isDark }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }

    /// Drawings are laid out on a panel this size, the island's usual width and about its tallest content, and
    /// pinned to the bottom right corner, where each puts most of itself: away from where text starts. A shorter
    /// panel keeps that corner, and so does a small preview.
    static let design = CGSize(width: 420, height: 260)
    var designOrigin: CGPoint { CGPoint(x: size.width - Self.design.width, y: size.height - Self.design.height) }

    func draw(in context: inout GraphicsContext, meltHeight: CGFloat) {
        drawBase(in: &context)
        drawImage(in: &context)
        drawGlows(in: &context)
        drawArt(in: &context)
        drawGrain(in: &context)
        drawMelt(in: &context, height: meltHeight)
    }

    private func drawBase(in context: inout GraphicsContext) {
        guard variant.base.count > 1 else {
            return context.fill(Path(bounds), with: .color(variant.base[0].color))
        }
        // The same reading of an angle as CSS: 180° runs top to bottom, 90° left to right, corner to corner between.
        let radians = variant.angle * .pi / 180
        let direction = CGVector(dx: sin(radians), dy: -cos(radians))
        let reach = (abs(size.width * direction.dx) + abs(size.height * direction.dy)) / 2
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        context.fill(Path(bounds), with: .linearGradient(
            Gradient(colors: variant.base.map(\.color)),
            startPoint: CGPoint(x: centre.x - direction.dx * reach, y: centre.y - direction.dy * reach),
            endPoint: CGPoint(x: centre.x + direction.dx * reach, y: centre.y + direction.dy * reach)
        ))
    }

    /// Fills the panel, cropping whichever way the picture is too big, or sits full width on the bottom edge.
    private func drawImage(in context: inout GraphicsContext) {
        guard let image = variant.image else { return }
        let width = Double(image.picture.width), height = Double(image.picture.height)
        var layer = context
        layer.opacity = image.strength
        let frame: CGRect
        if image.anchorsBottom {
            let tall = size.width * height / width
            frame = CGRect(x: image.offsetX * size.width, y: size.height - tall + image.offsetY * tall, width: size.width, height: tall)
            // A picture taller than the panel is cut off at the top, so the fade starts where it can be seen.
            let top = max(0, frame.minY)
            layer.clipToLayer { mask in
                mask.fill(Path(bounds), with: .linearGradient(
                    Gradient(colors: [.clear, .black]), startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: top + tall * 0.35)
                ))
            }
        } else {
            let scale = image.zoom * max(size.width / width, size.height / height)
            let drawn = CGSize(width: width * scale, height: height * scale)
            frame = CGRect(origin: CGPoint(x: (size.width - drawn.width) * image.x, y: (size.height - drawn.height) * image.y), size: drawn)
        }
        layer.draw(Image(decorative: image.picture, scale: 1), in: frame)
    }

    /// Each glow wanders a little way round its place, each at its own pace.
    private func drawGlows(in context: inout GraphicsContext) {
        for (index, glow) in variant.glows.enumerated() {
            let phase = Double(index) * 1.7
            let centre = CGPoint(
                x: (glow.x + 0.04 * sin(time * 0.11 + phase)) * size.width,
                y: (glow.y + 0.04 * cos(time * 0.09 + phase * 1.3)) * size.height
            )
            softEllipse(in: &context, centre: centre, radii: CGSize(width: glow.width * size.width, height: glow.height * size.height),
                        color: glow.color, strength: glow.strength)
        }
    }

    /// An ellipse of colour, full at the centre and gone by three quarters of the way out.
    func softEllipse(in context: inout GraphicsContext, centre: CGPoint, radii: CGSize, color: RGB, strength: Double, rotation: Angle = .zero) {
        var layer = context
        layer.translateBy(x: centre.x, y: centre.y)
        layer.rotate(by: rotation)
        layer.scaleBy(x: max(radii.width, 1), y: max(radii.height, 1))
        layer.fill(
            Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
            with: .radialGradient(
                Gradient(stops: [.init(color: color.opacity(strength), location: 0), .init(color: color.opacity(0), location: 0.74)]),
                center: .zero, startRadius: 0, endRadius: 1
            )
        )
    }

    /// Fine grain over everything, so wide stretches of gradient read as a surface and don't band.
    private func drawGrain(in context: inout GraphicsContext) {
        var layer = context
        layer.blendMode = .overlay
        layer.opacity = isDark ? 0.5 : 0.35
        layer.fill(Path(bounds), with: .tiledImage(Self.grain))
    }

    /// The header's black, fading down through the theme's dusk colour into the theme.
    private func drawMelt(in context: inout GraphicsContext, height: CGFloat) {
        guard height > 0 else { return }
        let dusk = variant.dusk
        let stops: [Gradient.Stop] = dusk.count > 1
            ? [.init(color: .black, location: 0), .init(color: dusk[0].color, location: 0.34),
               .init(color: dusk[1].color, location: 0.72), .init(color: dusk[1].opacity(0), location: 1)]
            : [.init(color: .black, location: 0), .init(color: dusk[0].opacity(0.97), location: 0.38),
               .init(color: dusk[0].opacity(0.6), location: 0.7), .init(color: dusk[0].opacity(0), location: 1)]
        context.fill(
            Path(CGRect(x: 0, y: 0, width: size.width, height: height)),
            with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: 0, y: height))
        )
    }

    /// A small square of noise, made once and tiled.
    private static let grain: Image = {
        let side = 96
        var random = SeededRandom(seed: 41)
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for index in 0..<(side * side) {
            let grey = UInt8(random.next(in: 96...160))
            pixels[index * 4] = grey
            pixels[index * 4 + 1] = grey
            pixels[index * 4 + 2] = grey
            pixels[index * 4 + 3] = 255
        }
        let image = pixels.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        // Two pixels to the point, so the grain is fine on a Retina display.
        return image.map { Image(decorative: $0, scale: 2) } ?? Image(systemName: "circle")
    }()
}

/// The same "random" numbers every time, so a theme's stars and petals are where they were the last time it was drawn.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    /// 0 up to, not including, 1.
    mutating func next() -> Double {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Double(state >> 11) / Double(1 << 53)
    }

    mutating func next(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() * Double(range.count))
    }
}
