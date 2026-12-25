import SwiftUI

/// What the weather backdrop draws: the sky now, and whether it's windy on top of it.
struct WeatherScene: Equatable {
    enum Sky: CaseIterable {
        case sun, moon, partlySun, partlyMoon, cloudy, fog, drizzle, rain, thunder, sleet, snow
    }

    var sky: Sky
    var windy = false

    /// A reading with no sky (the forecast didn't say) draws clouds.
    init(condition: WeatherCondition?, windy: Bool) {
        self.windy = windy
        guard let condition else { sky = .cloudy; return }
        switch condition.kind {
        case .clear, .fair: sky = condition.isNight ? .moon : .sun
        case .partlyCloudy: sky = condition.isNight ? .partlyMoon : .partlySun
        case .cloudy: sky = .cloudy
        case .fog: sky = .fog
        case .rain: sky = condition.intensity == .light ? .drizzle : .rain
        case .thunder: sky = .thunder
        case .sleet: sky = .sleet
        case .snow: sky = .snow
        }
    }

    init(sky: Sky, windy: Bool = false) {
        self.sky = sky
        self.windy = windy
    }
}

/// The weather moving in the top right of the forecast: snow drifting, rain falling, slow sun rays, stars, clouds and
/// fog sliding by, a flash in a thunderstorm, gusts when it's windy. It fades out into the panel from the top right,
/// and in from the header's black along the top. Held still (a closed island, Reduce Motion, off-screen renders) it
/// shows one frame.
struct WeatherBackdrop: View {
    let scene: WeatherScene
    var isAnimating = true

    /// The moment a held frame shows: far enough in that every kind has something on show.
    static let heldTime = 2.2

    var body: some View {
        FrameCanvas(size: DesignTokens.weatherBackdropSize, isAnimating: isAnimating,
                    heldDate: Date(timeIntervalSinceReferenceDate: Self.heldTime)) { [scene] context, size, date in
            WeatherPainter(scene: scene, size: size, time: date.timeIntervalSinceReferenceDate).drawFaded(in: &context)
        }
    }
}

/// Draws one frame of a scene. Every particle's place is a function of its number and `time`, so nothing is kept
/// between frames.
struct WeatherPainter {
    typealias Sky = DesignTokens.WeatherSky

    let scene: WeatherScene
    let size: CGSize
    let time: Double

    var width: Double { size.width }
    var height: Double { size.height }

    /// The frame, faded out into the panel from the top right and in from the header's black along the top.
    func drawFaded(in context: inout GraphicsContext) {
        context.drawLayer { layer in
            draw(in: &layer)
            // Keep only what the fades leave: each fill covers the whole frame, so nothing outside them survives.
            layer.blendMode = .destinationIn
            // An ellipse wider than it is tall, so the fade has finished before the bottom edge.
            let across = width * 1.15, down = height * 1.1
            var corner = layer
            corner.translateBy(x: width, y: 0)
            corner.scaleBy(x: 1, y: down / across)
            corner.fill(Path(CGRect(x: -across * 2, y: -across * 2, width: across * 4, height: across * 4)),
                        with: .radialGradient(Gradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.55), location: 0.38),
                                                                .init(color: .clear, location: 0.72)]),
                                              center: .zero, startRadius: 0, endRadius: across))
            let melt = DesignTokens.weatherBackdropMelt / height
            layer.fill(bounds, with: .linearGradient(Gradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: melt)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: height)))
        }
    }

    func draw(in context: inout GraphicsContext) {
        glow(in: &context)
        let clouds = scene.windy ? 26.0 : 6.0
        switch scene.sky {
        case .sun: sun(in: &context)
        case .moon: stars(in: &context)
        case .partlySun: sun(in: &context); self.clouds(in: &context, speed: clouds, strength: 0.08)
        case .partlyMoon: stars(in: &context); self.clouds(in: &context, speed: clouds, strength: 0.07)
        case .cloudy: self.clouds(in: &context, speed: clouds, strength: 0.10)
        case .fog: fog(in: &context)
        case .drizzle: rain(in: &context, drops: 30, speed: 150, length: 7, strength: 0.32, width: 1.9)
        case .rain: rain(in: &context, drops: 60, speed: 260, length: 13, strength: 0.3, width: 2.2)
        case .thunder: rain(in: &context, drops: 70, speed: 300, length: 14, strength: 0.34, width: 2.4); flash(in: &context)
        case .sleet: rain(in: &context, drops: 26, speed: 180, length: 9, strength: 0.3, width: 1.9); snow(in: &context, flakes: 24)
        case .snow: snow(in: &context, flakes: 46)
        }
        if scene.windy {
            if ![.partlySun, .partlyMoon, .cloudy].contains(scene.sky) { self.clouds(in: &context, speed: clouds, strength: 0.07) }
            gusts(in: &context)
        }
    }

    /// A number in 0..<1 that is always the same for the same particle and purpose.
    static func random(_ index: Int, _ purpose: Int) -> Double {
        let x = sin(Double(index) * 127.1 + Double(purpose) * 311.7) * 43_758.5453
        return x - floor(x)
    }

    private func random(_ index: Int, _ purpose: Int) -> Double { Self.random(index, purpose) }

    private func radial(_ color: Color, _ strength: Double, at center: CGPoint, radius: Double) -> GraphicsContext.Shading {
        .radialGradient(Gradient(colors: [color.opacity(strength), color.opacity(0)]), center: center, startRadius: 0, endRadius: radius)
    }

    private var bounds: Path { Path(CGRect(origin: .zero, size: size)) }

    private func glow(in context: inout GraphicsContext) {
        let (color, strength): (Color, Double) = if scene.windy { (Sky.glowWind, 0.22) } else {
            switch scene.sky {
            case .snow, .sleet: (Sky.glowSnow, 0.30)
            case .sun: (Sky.glowSun, 0.22)
            case .partlySun: (Sky.glowPartlySun, 0.24)
            case .drizzle, .rain, .thunder: (Sky.glowRain, 0.32)
            case .cloudy, .fog: (Sky.glowCloud, 0.22)
            case .moon, .partlyMoon: (Sky.glowNight, 0.28)
            }
        }
        context.fill(bounds, with: radial(color, strength, at: CGPoint(x: width * 0.85, y: 0), radius: width * 0.75))
    }

    private func snow(in context: inout GraphicsContext, flakes: Int) {
        for index in 0..<flakes {
            let speed = 9 + random(index, 1) * 14
            let y = (random(index, 2) * height + time * speed).truncatingRemainder(dividingBy: height + 10) - 5
            let x = random(index, 3) * width + sin(time * 0.6 + Double(index)) * 6
            let radius = 0.8 + random(index, 4) * 1.6
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)),
                         with: .color(Sky.snow.opacity(0.35 + random(index, 5) * 0.45)))
        }
    }

    private func rain(in context: inout GraphicsContext, drops: Int, speed: Double, length: Double, strength: Double, width lineWidth: Double) {
        for index in 0..<drops {
            let fall = speed * (0.8 + random(index, 1) * 0.4)
            let y = (random(index, 2) * (height + 40) + time * fall).truncatingRemainder(dividingBy: height + 40) - 20
            // Slanted: each drop drifts left as it falls.
            let x = random(index, 3) * (width + 40) - y * 0.18
            var drop = Path()
            drop.move(to: CGPoint(x: x, y: y))
            drop.addLine(to: CGPoint(x: x - length * 0.18, y: y + length))
            context.stroke(drop, with: .color(Sky.rain.opacity(strength * (0.5 + random(index, 4) * 0.5))),
                           style: StrokeStyle(lineWidth: lineWidth * (0.8 + random(index, 6) * 0.45), lineCap: .round))
        }
    }

    /// Two quick pulses about every six seconds, then nothing.
    private func flash(in context: inout GraphicsContext) {
        let phase = time.truncatingRemainder(dividingBy: 6.3)
        let strength = phase < 0.12 ? 1 - phase / 0.12 : (0.22..<0.4).contains(phase) ? (1 - (phase - 0.22) / 0.18) * 0.6 : 0
        guard strength > 0 else { return }
        context.fill(bounds, with: radial(Sky.flash, 0.45 * strength, at: CGPoint(x: width * 0.8, y: 0), radius: width))
    }

    private func sun(in context: inout GraphicsContext) {
        let center = CGPoint(x: width - 34, y: 30)
        context.fill(bounds, with: radial(Sky.sun, 0.2 + sin(time * 0.8) * 0.04, at: center, radius: 150))
        for ray in 0..<12 {
            let angle = Double(ray) / 12 * 2 * .pi + time * 0.05
            var wedge = Path()
            wedge.move(to: center)
            wedge.addArc(center: center, radius: 240, startAngle: .radians(angle - 0.09), endAngle: .radians(angle + 0.09), clockwise: false)
            wedge.closeSubpath()
            context.fill(wedge, with: .color(Sky.sunRay.opacity(0.045 + 0.03 * sin(time * 0.7 + Double(ray) * 1.7))))
        }
    }

    private func stars(in context: inout GraphicsContext) {
        for index in 0..<34 {
            let twinkle = 0.5 + 0.5 * sin(time * (0.6 + random(index, 3)) + Double(index))
            let radius = 0.6 + random(index, 4) * 0.9
            let x = random(index, 1) * width, y = random(index, 2) * height
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)),
                         with: .color(Sky.star.opacity(0.15 + twinkle * 0.55)))
        }
        context.fill(bounds, with: radial(Sky.moon, 0.22, at: CGPoint(x: width - 40, y: 32), radius: 110))
    }

    private func clouds(in context: inout GraphicsContext, speed: Double, strength: Double) {
        for index in 0..<5 {
            let cloudWidth = 120 + random(index, 1) * 90
            let span = width + cloudWidth
            let travel = random(index, 2) * span - time * speed * (0.6 + random(index, 3) * 0.6)
            let x = (travel.truncatingRemainder(dividingBy: span) + span).truncatingRemainder(dividingBy: span) - cloudWidth * 0.5
            let y = 10 + random(index, 4) * 90
            let rect = CGRect(x: x - cloudWidth * 0.5, y: y - cloudWidth * 0.28, width: cloudWidth, height: cloudWidth * 0.56)
            context.fill(Path(ellipseIn: rect), with: radial(Sky.cloud, strength + random(index, 5) * 0.06, at: CGPoint(x: x, y: y), radius: cloudWidth * 0.5))
        }
    }

    private func fog(in context: inout GraphicsContext) {
        for band in 0..<6 {
            let y = 18 + Double(band) * 26 + sin(time * 0.3 + Double(band)) * 5
            let x = sin(time * 0.12 + Double(band) * 2) * 40
            let strength = 0.10 + 0.04 * sin(time * 0.4 + Double(band))
            let gradient = Gradient(stops: [.init(color: Sky.fog.opacity(0), location: 0), .init(color: Sky.fog.opacity(strength), location: 0.5),
                                            .init(color: Sky.fog.opacity(0), location: 1)])
            context.fill(Path(CGRect(x: x - 40, y: y - 12, width: width + 80, height: 24)),
                         with: .linearGradient(gradient, startPoint: CGPoint(x: 0, y: y - 12), endPoint: CGPoint(x: 0, y: y + 12)))
        }
    }

    /// Thin curved lines that sweep across, fading in and out, with gaps between them.
    private func gusts(in context: inout GraphicsContext) {
        for index in 0..<9 {
            let period = 3 + random(index, 1) * 2.5
            let phase = (time + random(index, 2) * period).truncatingRemainder(dividingBy: period) / period
            let length = 60 + random(index, 3) * 70
            let x = -length + phase * (width + length * 2), y = 14 + random(index, 4) * (height - 40)
            var gust = Path()
            gust.move(to: CGPoint(x: x, y: y))
            gust.addCurve(to: CGPoint(x: x + length, y: y - 2), control1: CGPoint(x: x + length * 0.35, y: y - 6), control2: CGPoint(x: x + length * 0.65, y: y + 6))
            context.stroke(gust, with: .color(Sky.gust.opacity(sin(phase * .pi) * 0.32)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
        }
    }
}
