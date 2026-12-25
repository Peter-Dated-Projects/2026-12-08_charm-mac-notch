import SwiftUI

/// The drawing each theme lays over its colours, and the little motion each one has.
///
/// Scattered things (stars, snow, petals) are placed by share of the panel, so they fill it at any size. Composed
/// things (wave curls, the halftone circle, the beams of light) are laid out on `ThemePainter.design` and pinned
/// to the bottom right corner.
extension ThemePainter {
    func drawArt(in context: inout GraphicsContext) {
        switch variant.art {
        case .none: break
        case .sheen: drawSheen(in: &context)
        case .curtain: drawCurtain(in: &context)
        case .paint: drawPaint(in: &context)
        case .stars: drawStars(in: &context)
        case .bubbles: drawBubbles(in: &context)
        case .waves: drawWaves(in: &context)
        case .marble: drawMarble(in: &context)
        case .discs: drawDiscs(in: &context)
        case .halftone: drawHalftone(in: &context)
        case .prism: drawPrism(in: &context)
        case .hills: drawHills(in: &context)
        case .petals: drawPetals(in: &context)
        }
    }

    // MARK: Shared pieces

    /// One scattered thing: where it is, as shares of the panel, and four numbers of its own to vary it by.
    struct Speck {
        let x: Double
        let y: Double
        let size: Double
        let phase: Double
        let speed: Double
    }

    static func specks(seed: UInt64, count: Int) -> [Speck] {
        var random = SeededRandom(seed: seed)
        return (0..<count).map { _ in
            Speck(x: random.next(), y: random.next(), size: random.next(), phase: random.next() * 2 * .pi, speed: 0.5 + random.next())
        }
    }

    /// A context whose coordinates are the design panel's, pinned to this panel's bottom right corner.
    private func designContext(_ context: GraphicsContext) -> GraphicsContext {
        var layer = context
        layer.translateBy(x: designOrigin.x, y: designOrigin.y)
        return layer
    }

    /// As `designContext`, for drawings that run the panel's whole width: on a panel wider than the design they
    /// are stretched sideways to fill it. Returns the stretch, for anything that has to stay round.
    private func wideDesignContext(_ context: GraphicsContext) -> (context: GraphicsContext, stretch: CGFloat) {
        let stretch = max(1, size.width / Self.design.width)
        var layer = context
        layer.translateBy(x: stretch > 1 ? 0 : designOrigin.x, y: designOrigin.y)
        layer.scaleBy(x: stretch, y: 1)
        return (layer, stretch)
    }

    /// 0…1 and back, slowly, each speck in its own time.
    private func twinkle(_ speck: Speck, rate: Double = 1.1) -> Double {
        0.5 + 0.5 * sin(time * rate * speck.speed + speck.phase)
    }

    private func dot(in context: inout GraphicsContext, at point: CGPoint, radius: CGFloat, color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)), with: .color(color))
    }

    /// A four-pointed star, its sides drawn in towards the centre.
    private static func star(at centre: CGPoint, radius: CGFloat) -> Path {
        let pinch = radius * 0.16
        let tips: [(x: Double, y: Double)] = [(0, -1), (1, 0), (0, 1), (-1, 0), (0, -1)]
        var path = Path()
        path.move(to: CGPoint(x: centre.x, y: centre.y - radius))
        for (last, tip) in zip(tips, tips.dropFirst()) {
            // The curve's control point sits in the quarter between the two tips, close to the centre.
            path.addQuadCurve(
                to: CGPoint(x: centre.x + tip.x * radius, y: centre.y + tip.y * radius),
                control: CGPoint(x: centre.x + (last.x + tip.x) * pinch, y: centre.y + (last.y + tip.y) * pinch)
            )
        }
        path.closeSubpath()
        return path
    }

    private func flecks(in context: inout GraphicsContext, _ specks: [Speck], color: RGB, largest: CGFloat) {
        for speck in specks {
            let point = CGPoint(x: speck.x * size.width, y: speck.y * size.height)
            dot(in: &context, at: point, radius: 0.4 + speck.size * largest, color: color.opacity(0.3 + 0.7 * twinkle(speck)))
        }
    }

    // MARK: Graphite

    /// A band of light that crosses the panel every quarter of a minute.
    private func drawSheen(in context: inout GraphicsContext) {
        let progress = (time / 16).truncatingRemainder(dividingBy: 1) * 1.6 - 0.3
        let strength = isDark ? 0.08 : 0.55
        context.fill(Path(bounds), with: .linearGradient(
            Gradient(stops: [
                .init(color: .white.opacity(0), location: max(0, min(1, progress - 0.14))),
                .init(color: .white.opacity(strength), location: max(0, min(1, progress))),
                .init(color: .white.opacity(0), location: max(0, min(1, progress + 0.14))),
            ]),
            startPoint: CGPoint(x: 0, y: size.height * 0.2), endPoint: CGPoint(x: size.width, y: size.height * 0.8)
        ))
    }

    // MARK: Aurora

    private static let curtainColors: [RGB] = [RGB(0x19D3A8), RGB(0x39E68F), RGB(0x6C7BFF), RGB(0xB45CFF), RGB(0xFF5FA8)]
    private static let curtainStars = specks(seed: 9, count: 54)

    /// Streaks of light standing on the bottom edge, each swaying and rising and falling on its own.
    private func drawCurtain(in context: inout GraphicsContext) {
        if isDark {
            for speck in Self.curtainStars {
                let point = CGPoint(x: speck.x * size.width, y: pow(speck.y, 1.5) * size.height * 0.8)
                dot(in: &context, at: point, radius: 0.3 + speck.size * 0.8, color: RGB(0xF3F0FF).opacity(0.25 + 0.6 * twinkle(speck)))
            }
        }
        let count = 18
        let strength = isDark ? 0.5 : 0.34
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 7))
            if isDark { layer.blendMode = .plusLighter }
            for index in 0..<count {
                let share = (Double(index) + 0.5) / Double(count)
                let color = Self.curtainColors[min(Self.curtainColors.count - 1, Int(share * Double(Self.curtainColors.count)))]
                let sway = sin(time * 0.23 + Double(index) * 1.9) * 7
                let height = size.height * (0.3 + 0.34 * (0.5 + 0.5 * sin(time * 0.31 + Double(index) * 1.3)))
                let width = size.width / Double(count) * 1.5
                let rect = CGRect(x: share * size.width - width / 2 + sway, y: size.height - height, width: width, height: height)
                layer.fill(Path(rect), with: .linearGradient(
                    Gradient(colors: [color.opacity(0), color.opacity(strength)]),
                    startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)
                ))
            }
        }
    }

    // MARK: Watercolor

    /// Where each wash sits on the design panel, how big it is, and its colour by day and by night.
    private static let washes: [(x: Double, y: Double, width: Double, height: Double, light: RGB, dark: RGB)] = [
        (40, 60, 150, 44, RGB(0xFFDCAE), RGB(0xB4703C)),
        (330, 40, 170, 46, RGB(0xBFE4FF), RGB(0x2F7FA8)),
        (200, 125, 190, 42, RGB(0xE6D0FF), RGB(0x7A4FC0)),
        (70, 200, 160, 44, RGB(0xFFCBE0), RGB(0xA8407A)),
        (370, 215, 160, 50, RGB(0xC8F3E0), RGB(0x2A8F86)),
        (240, 262, 170, 38, RGB(0xFFF2CF), RGB(0x9C6A2C)),
        (420, 130, 110, 36, RGB(0xFFF8EA), RGB(0x4A5FC0)),
    ]
    private static let goldFlecks = specks(seed: 5, count: 30)

    /// Washes of colour that drift across each other, the way wet paint spreads, under a scatter of gold.
    private func drawPaint(in context: inout GraphicsContext) {
        var design = wideDesignContext(context).context
        for (index, wash) in Self.washes.enumerated() {
            let drift = Double(index) * 2.1
            let centre = CGPoint(x: wash.x + sin(time * 0.07 + drift) * 16, y: wash.y + cos(time * 0.06 + drift) * 9)
            softEllipse(in: &design, centre: centre, radii: CGSize(width: wash.width, height: wash.height),
                        color: isDark ? wash.dark : wash.light, strength: isDark ? 0.42 : 0.78, rotation: .degrees(-22))
        }
        let gold = isDark ? RGB(0xF6D584) : RGB(0xE8A92C)
        flecks(in: &context, Self.goldFlecks, color: gold, largest: 1.2)
        var stars = Path()
        stars.addPath(Self.star(at: CGPoint(x: size.width - 54, y: size.height - 46), radius: 5))
        stars.addPath(Self.star(at: CGPoint(x: size.width * 0.22, y: size.height * 0.24), radius: 3.5))
        context.fill(stars, with: .color(gold.opacity(0.6 + 0.4 * sin(time * 0.9))))
    }

    // MARK: Starlight

    private static let starField = specks(seed: 7, count: 70)
    private static let brightStars: [(x: Double, y: Double, radius: CGFloat)] = [
        (0.89, 0.24, 7), (0.85, 0.85, 6), (0.76, 0.73, 3.5), (0.14, 0.82, 4.5), (0.56, 0.15, 3.5), (0.96, 0.57, 3.5), (0.31, 0.35, 3), (0.96, 0.95, 2.5),
    ]

    private func drawStars(in context: inout GraphicsContext) {
        let color = isDark ? RGB(0xFFF3D6) : RGB(0x7584DC)
        for speck in Self.starField.prefix(isDark ? 70 : 30) {
            let point = CGPoint(x: speck.x * size.width, y: speck.y * size.height)
            dot(in: &context, at: point, radius: 0.35 + speck.size * 0.95, color: color.opacity(0.2 + 0.8 * twinkle(speck)))
        }
        for (index, star) in Self.brightStars.enumerated() {
            let pulse = 0.75 + 0.25 * sin(time * 0.8 + Double(index) * 1.4)
            let path = Self.star(at: CGPoint(x: star.x * size.width, y: star.y * size.height), radius: star.radius * pulse)
            context.fill(path, with: .color(color.opacity(0.55 + 0.45 * pulse)))
        }
        if !isDark {
            // Cream paper with a periwinkle edge.
            context.fill(Path(CGRect(x: 0, y: size.height - 3, width: size.width, height: 3)), with: .color(RGB(0x8F9BE0).color))
        }
    }

    // MARK: Lagoon

    private static let bubbleField = specks(seed: 3, count: 12)

    /// Bubbles rising through two shafts of light. One that leaves the top comes back in at the bottom.
    private func drawBubbles(in context: inout GraphicsContext) {
        for (offset, strength) in [(0.28, isDark ? 0.05 : 0.2), (0.54, isDark ? 0.035 : 0.13)] {
            context.fill(Path(bounds), with: .linearGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(0), location: offset),
                    .init(color: .white.opacity(strength), location: offset + 0.07),
                    .init(color: .white.opacity(0), location: offset + 0.15),
                ]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: size.width, y: size.height * 0.5)
            ))
        }
        let line = Color.white.opacity(isDark ? 0.45 : 0.95)
        for speck in Self.bubbleField {
            let radius = 3 + speck.size * 11
            // Bigger bubbles rise faster.
            let rise = (speck.y - time * 0.012 * (0.4 + speck.size)).truncatingRemainder(dividingBy: 1)
            let y = (rise < 0 ? rise + 1 : rise) * (size.height + 2 * radius) - radius
            let x = speck.x * size.width + sin(time * 0.6 * speck.speed + speck.phase) * 4
            let circle = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            context.fill(circle, with: .color(.white.opacity(isDark ? 0.05 : 0.16)))
            context.stroke(circle, with: .color(line), lineWidth: 1)
            var shine = Path()
            shine.addArc(center: CGPoint(x: x, y: y), radius: radius * 0.62, startAngle: .degrees(190), endAngle: .degrees(260), clockwise: false)
            context.stroke(shine, with: .color(line), style: StrokeStyle(lineWidth: radius > 8 ? 1.6 : 1, lineCap: .round))
        }
    }

    // MARK: Tide

    /// A wave curl: a line that sweeps in from the lower left and rolls up into a spiral, drawn three times, each
    /// inside the last.
    private static func curl(at centre: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        for scale in [1.0, 0.72, 0.46] {
            let outer = radius * scale
            path.move(to: CGPoint(x: centre.x - outer * 2.3, y: centre.y + outer * 1.25))
            for step in 0...40 {
                let along = Double(step) / 40
                let angle = Double.pi * (1 + 2.9 * along)
                let reach = outer * (1 - 0.84 * pow(along, 0.85))
                let point = CGPoint(x: centre.x + cos(angle) * reach, y: centre.y + sin(angle) * reach)
                if step == 0 {
                    path.addQuadCurve(to: point, control: CGPoint(x: centre.x - outer * 1.02, y: centre.y + outer * 1.1))
                } else {
                    path.addLine(to: point)
                }
            }
        }
        return path
    }

    private static let curls: [(centre: CGPoint, radius: CGFloat, path: Path)] = {
        let places: [(x: CGFloat, y: CGFloat, radius: CGFloat)] = [(318, 198, 40), (384, 150, 25), (396, 232, 20), (246, 232, 24), (176, 250, 15), (404, 84, 13)]
        return places.map { place in
            let centre = CGPoint(x: place.x, y: place.y)
            return (centre, place.radius, curl(at: centre, radius: place.radius))
        }
    }()
    private static let foam = specks(seed: 13, count: 24)

    /// Curls that ride up and down on the swell, foam above them, and lines of swell running in along the bottom.
    private func drawWaves(in context: inout GraphicsContext) {
        var design = designContext(context)
        design.opacity = isDark ? 0.42 : 0.92
        let ink = GraphicsContext.Shading.color(RGB(0xFFF6E0).color)
        let stroke = StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
        for (index, curl) in Self.curls.enumerated() {
            let lift = sin(time * 0.7 + Double(index) * 1.1) * 2
            var layer = design
            layer.translateBy(x: 0, y: lift)
            layer.stroke(curl.path, with: ink, style: stroke)
            for speck in Self.foam[(index * 4)..<(index * 4 + 4)] {
                let angle = -1.9 + speck.x * 1.5
                let far = curl.radius * (1.2 + speck.y * 0.55)
                let point = CGPoint(x: curl.centre.x + cos(angle) * far, y: curl.centre.y + sin(angle) * far)
                let radius = 1.2 + speck.size * 2.4
                layer.stroke(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)), with: ink, lineWidth: 1)
            }
        }
        for line in 0..<3 {
            var swell = Path()
            let base = 252.0 - Double(line) * 6
            for x in stride(from: -10.0, through: 210.0, by: 6) {
                let y = base + sin(x * 0.045 + time * 0.8 + Double(line) * 0.7) * 5 * (1 - x / 260)
                if x == -10 { swell.move(to: CGPoint(x: x, y: y)) } else { swell.addLine(to: CGPoint(x: x, y: y)) }
            }
            design.stroke(swell, with: ink, style: stroke)
        }
    }

    // MARK: Lapis

    private static let marbleFlecks = specks(seed: 11, count: 46)

    /// A line that wanders across the whole panel, slowly changing its course.
    private func vein(_ index: Int, from left: Double, to right: Double) -> Path {
        var path = Path()
        let seed = Double(index) * 1.93
        for step in 0...28 {
            let along = Double(step) / 28
            let x = along * size.width
            let y = (left + (right - left) * along) * size.height
                + sin(along * 5.1 + seed + time * 0.12) * size.height * 0.11
                + sin(along * 11.3 + seed * 2.1 - time * 0.07) * size.height * 0.04
            if step == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }

    /// Soft veins drifting through blue stone, two fine ones over them, and gold.
    private func drawMarble(in context: inout GraphicsContext) {
        let courses: [(Double, Double, CGFloat)] = [(0.1, 0.5, 26), (0.45, 0.05, 18), (0.7, 1.0, 30), (0.95, 0.4, 16), (0.3, 0.85, 22)]
        let pale = isDark ? RGB(0x8FB8FF) : RGB(0xFFFFFF)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 6))
            for (index, course) in courses.enumerated() {
                layer.stroke(vein(index, from: course.0, to: course.1), with: .color(pale.opacity(isDark ? 0.16 : 0.7)),
                             style: StrokeStyle(lineWidth: course.2, lineCap: .round, lineJoin: .round))
            }
        }
        for (index, course) in courses.prefix(2).enumerated() {
            context.stroke(vein(index + 7, from: course.1, to: course.0), with: .color(pale.opacity(isDark ? 0.3 : 0.85)),
                           style: StrokeStyle(lineWidth: 0.8, lineCap: .round, lineJoin: .round))
        }
        flecks(in: &context, Self.marbleFlecks, color: isDark ? RGB(0xF6D584) : RGB(0xDFA52A), largest: 1.3)
    }

    // MARK: Mint

    private static let snow = specks(seed: 17, count: 38)
    private static let heart: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 3.4))
        path.addCurve(to: CGPoint(x: 0, y: -4.2), control1: CGPoint(x: -7, y: -2), control2: CGPoint(x: -3.4, y: -8))
        path.addCurve(to: CGPoint(x: 0, y: 3.4), control1: CGPoint(x: 3.4, y: -8), control2: CGPoint(x: 7, y: -2))
        path.closeSubpath()
        return path
    }()

    /// Big soft circles, snow that settles slowly, and three hearts that bob.
    private func drawDiscs(in context: inout GraphicsContext) {
        var design = designContext(context)
        for (x, y, radius, dark, light) in [(30.0, 262.0, 150.0, 0.045, 0.2), (170.0, 330.0, 130.0, 0.04, 0.17), (430.0, 20.0, 96.0, 0.04, 0.16)] {
            design.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(isDark ? dark : light)))
        }
        for speck in Self.snow {
            let fall = (speck.y + time * 0.01 * speck.speed).truncatingRemainder(dividingBy: 1)
            let point = CGPoint(x: speck.x * size.width + sin(time * 0.4 + speck.phase) * 3, y: fall * size.height)
            dot(in: &context, at: point, radius: 0.6 + speck.size * 1.3, color: .white.opacity((isDark ? 0.2 : 0.5) + 0.45 * speck.size))
        }
        let pink = (isDark ? RGB(0xFF8FB3) : RGB(0xE8477F)).color
        for (index, (x, y, scale, turn)) in [(372.0, 214.0, 1.5, -14.0), (398.0, 190.0, 0.8, 16.0), (338.0, 240.0, 0.6, -6.0)].enumerated() {
            var layer = design
            layer.translateBy(x: x, y: y + sin(time * 0.9 + Double(index) * 2) * 2.5)
            layer.rotate(by: .degrees(turn + sin(time * 0.6 + Double(index)) * 5))
            layer.scaleBy(x: scale, y: scale)
            layer.fill(Self.heart, with: .color(pink))
        }
    }

    // MARK: Cobalt

    /// One big flat circle, ringed, filled with print dots that thin out as they leave its edge. A slow wave runs
    /// through the dots.
    private func drawHalftone(in context: inout GraphicsContext) {
        var design = designContext(context)
        let centre = CGPoint(x: 396, y: 242)
        let radius = 124.0
        let circle = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
        design.fill(circle, with: .color(isDark ? RGB(0x1230AA).color : .white.opacity(0.6)))
        let ring = radius + 18
        design.stroke(Path(ellipseIn: CGRect(x: centre.x - ring, y: centre.y - ring, width: ring * 2, height: ring * 2)),
                      with: .color((isDark ? RGB(0xFFB37A) : RGB(0xF08A24)).color), lineWidth: 2)

        var dots = design
        dots.clip(to: circle)
        dots.opacity = isDark ? 0.62 : 0.5
        let color = GraphicsContext.Shading.color((isDark ? RGB(0xFFB37A) : RGB(0x1C46D8)).color)
        let pitch = 7.0
        // The rows run at 45°, as print screens do.
        let step = pitch / 2.0.squareRoot()
        var path = Path()
        var row = 0
        var y = centre.y - radius
        while y < min(centre.y + radius, Self.design.height + step) {
            var x = centre.x - radius + (row.isMultiple(of: 2) ? 0 : step)
            while x < min(centre.x + radius, Self.design.width + step) {
                // Biggest at the lower right, fading out towards the upper left, with a ripple passing through.
                let towardsCorner = ((x - centre.x) * 0.75 + (y - centre.y) * 0.25) / radius
                let dotRadius = (0.5 + 1.9 * max(0, min(1, towardsCorner + 0.55))) * (0.86 + 0.14 * sin(time * 1.1 - (x + y) * 0.035))
                path.addEllipse(in: CGRect(x: x - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                x += step * 2
            }
            y += step
            row += 1
        }
        dots.fill(path, with: color)
    }

    // MARK: Prism

    private static let rainbow: [RGB] = [RGB(0xFF8B6B), RGB(0xFDEB84), RGB(0xA7F9FF), RGB(0x887DFF), RGB(0xFF68D6)]

    private static func beam(_ a: (Double, Double), _ b: (Double, Double), _ c: (Double, Double), _ d: (Double, Double)) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: a.0, y: a.1))
        path.addCurve(to: CGPoint(x: d.0, y: d.1), control1: CGPoint(x: b.0, y: b.1), control2: CGPoint(x: c.0, y: c.1))
        return path
    }

    private static let softBeams = [(beam((452, 70), (380, 110), (372, 196), (250, 290)), 46.0), (beam((452, 150), (410, 176), (396, 226), (340, 290)), 24.0)]
    private static let fineBeams = [
        (beam((452, 52), (374, 94), (362, 184), (232, 284)), 1.0, 0.75),
        (beam((452, 84), (388, 122), (380, 204), (264, 292)), 0.7, 0.5),
        (beam((452, 164), (414, 188), (402, 232), (352, 290)), 0.7, 0.6),
    ]

    /// Beams of split light across the corner, their colours sliding along them, and a line of the same light
    /// along the bottom edge.
    private func drawPrism(in context: inout GraphicsContext) {
        // The colours repeat, so sliding the gradient along the beam by one whole length lands where it began.
        let slide = (time / 24).truncatingRemainder(dividingBy: 1)
        let colors = (Self.rainbow + Self.rainbow + [Self.rainbow[0]]).map(\.color)
        func light(from start: CGPoint, to end: CGPoint) -> GraphicsContext.Shading {
            let span = CGVector(dx: end.x - start.x, dy: end.y - start.y)
            return .linearGradient(
                Gradient(colors: colors),
                startPoint: CGPoint(x: start.x - span.dx * slide, y: start.y - span.dy * slide),
                endPoint: CGPoint(x: start.x + span.dx * (2 - slide), y: start.y + span.dy * (2 - slide))
            )
        }
        let design = designContext(context)
        let along = light(from: CGPoint(x: 452, y: 60), to: CGPoint(x: 240, y: 290))
        design.drawLayer { layer in
            layer.addFilter(.blur(radius: 10))
            for (index, beam) in Self.softBeams.enumerated() {
                layer.opacity = (isDark ? [0.3, 0.24] : [0.6, 0.5])[index]
                layer.stroke(beam.0, with: along, style: StrokeStyle(lineWidth: beam.1, lineCap: .round))
            }
        }
        for beam in Self.fineBeams {
            var layer = design
            layer.opacity = beam.2
            layer.stroke(beam.0, with: along, style: StrokeStyle(lineWidth: beam.1, lineCap: .round))
        }
        context.fill(Path(CGRect(x: 0, y: size.height - 2, width: size.width, height: 2)),
                     with: light(from: .zero, to: CGPoint(x: size.width, y: 0)))
    }

    // MARK: Sunset

    private static let farHills: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 233))
        path.addCurve(to: CGPoint(x: 170, y: 227), control1: CGPoint(x: 60, y: 214), control2: CGPoint(x: 110, y: 241))
        path.addCurve(to: CGPoint(x: 350, y: 225), control1: CGPoint(x: 230, y: 213), control2: CGPoint(x: 290, y: 206))
        path.addCurve(to: CGPoint(x: 420, y: 223), control1: CGPoint(x: 410, y: 244), control2: CGPoint(x: 400, y: 233))
        path.addLine(to: CGPoint(x: 420, y: 262))
        path.addLine(to: CGPoint(x: 0, y: 262))
        path.closeSubpath()
        return path
    }()

    private static let nearHills: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 248))
        path.addCurve(to: CGPoint(x: 200, y: 242), control1: CGPoint(x: 70, y: 233), control2: CGPoint(x: 120, y: 254))
        path.addCurve(to: CGPoint(x: 420, y: 247), control1: CGPoint(x: 280, y: 230), control2: CGPoint(x: 330, y: 233))
        path.addLine(to: CGPoint(x: 420, y: 262))
        path.addLine(to: CGPoint(x: 0, y: 262))
        path.closeSubpath()
        return path
    }()

    /// A low sun that swells and settles behind two lines of hills.
    private func drawHills(in context: inout GraphicsContext) {
        // The hills run the panel's whole width, however wide it is.
        var (design, stretch) = wideDesignContext(context)
        let breath = 0.5 + 0.5 * sin(time * 0.5)
        softEllipse(in: &design, centre: CGPoint(x: 318, y: 244), radii: CGSize(width: (58 + 10 * breath) / stretch, height: 58 + 10 * breath),
                    color: isDark ? RGB(0xFFB347) : RGB(0xFFF8E2), strength: isDark ? 0.3 + 0.12 * breath : 0.9)
        design.fill(Self.farHills, with: .color(isDark ? RGB(0x3D1146).opacity(0.72) : RGB(0xF39A92).opacity(0.5)))
        design.fill(Self.nearHills, with: .color(isDark ? RGB(0x190A2E).opacity(0.9) : RGB(0xDD7590).opacity(0.5)))
    }

    // MARK: Sakura

    private static let petalField = specks(seed: 21, count: 26)
    private static let petal: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -6))
        path.addCurve(to: CGPoint(x: 0, y: 6), control1: CGPoint(x: 4.6, y: -5), control2: CGPoint(x: 5, y: 2.4))
        path.addCurve(to: CGPoint(x: 0, y: -6), control1: CGPoint(x: -5, y: 2.4), control2: CGPoint(x: -4.6, y: -5))
        path.closeSubpath()
        return path
    }()

    /// Petals falling across the panel, turning as they go. One that leaves the bottom comes back in at the top.
    private func drawPetals(in context: inout GraphicsContext) {
        for (index, speck) in Self.petalField.enumerated() {
            let fall = (speck.y + time * 0.014 * speck.speed).truncatingRemainder(dividingBy: 1)
            let across = (speck.x + sin(time * 0.3 * speck.speed + speck.phase) * 0.03 - fall * 0.08).truncatingRemainder(dividingBy: 1)
            let scale = 0.5 + speck.size * 0.8
            var layer = context
            layer.translateBy(x: (across < 0 ? across + 1 : across) * size.width, y: fall * (size.height + 16) - 8)
            layer.rotate(by: .radians(speck.phase + time * 0.5 * speck.speed))
            layer.scaleBy(x: scale, y: scale)
            let pale = index.isMultiple(of: 2)
            let color = pale ? (isDark ? RGB(0xFFD3E2) : RGB(0xFFFFFF)) : (isDark ? RGB(0xFF8FB8) : RGB(0xFF8FB1))
            layer.fill(Self.petal, with: .color(color.opacity((isDark ? 0.3 : 0.65) + 0.3 * speck.size)))
        }
    }
}
