import SwiftUI

/// Spotify's sound in the header: one bar per slice of pitch, low notes on the left. Each bar is emerald where the
/// sound has held, lime where it is new, with a pale line between the two and its recent peak dim above.
///
/// It moves only while `spectrum` is listening, Spotify plays and motion is allowed. Moving, the bars are plain
/// coloured layers whose sizes change each frame (`MovingSpectrumView`): nothing is drawn, and SwiftUI isn't asked
/// for anything. Otherwise it holds a resting shape: in the same greens while Spotify plays, and in the foreground
/// style when it is paused.
struct SpectrumBars: View {
    let spectrum: SpotifySpectrum?
    let isPlaying: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let resting = [0.5, 0.85, 0.6, 0.95, 0.4].map { SpectrumBar(live: $0, slow: $0, peak: $0) }

    var body: some View {
        Group {
            if let spectrum, spectrum.isListening, isPlaying, !reduceMotion {
                MovingSpectrum(spectrum: spectrum)
            } else {
                Canvas { graphics, size in
                    for segment in Self.segments(Self.resting, size: size, scale: graphics.environment.displayScale, playing: isPlaying)
                    where segment.top > segment.bottom {
                        let rect = CGRect(x: segment.x, y: size.height - segment.top, width: segment.width, height: segment.top - segment.bottom)
                        graphics.fill(Path(rect), with: segment.part.colour.map { .color($0) } ?? .foreground)
                    }
                }
            }
        }
        .frame(width: DesignTokens.spectrumSize.width, height: DesignTokens.spectrumSize.height)
        .accessibilityHidden(true)
    }

    /// One coloured stretch of a bar, measured up from the bottom.
    struct Segment: Equatable {
        enum Part: CaseIterable {
            case foreground, peak, held, line, fresh

            /// Nil draws in the foreground style.
            var colour: Color? {
                switch self {
                case .foreground: nil
                case .peak: DesignTokens.spectrumPeak
                case .held: DesignTokens.spectrumHeld
                case .line: DesignTokens.spectrumLine
                case .fresh: DesignTokens.spectrumFresh
                }
            }
        }

        let part: Part
        let x: CGFloat
        let width: CGFloat
        let bottom: CGFloat
        let top: CGFloat
    }

    /// Where every part of every bar goes, with each edge on a pixel so bars this thin stay sharp. Playing, each bar
    /// has its four parts in this order (an empty one has `top <= bottom`); paused, one foreground part.
    static func segments(_ bars: [SpectrumBar], size: CGSize, scale: CGFloat, playing: Bool) -> [Segment] {
        func snapped(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let pitch = size.width / CGFloat(bars.count)
        let width = max(1 / scale, snapped(pitch * 0.62))
        return bars.enumerated().flatMap { index, bar -> [Segment] in
            let x = snapped(CGFloat(index) * pitch + (pitch - width) / 2)
            func segment(_ part: Segment.Part, from: CGFloat, to: CGFloat) -> Segment {
                Segment(part: part, x: x, width: width, bottom: snapped(from), top: snapped(to))
            }
            // A silent bar still shows a point of itself, so the row never disappears.
            let body = max(1, 0.94 * bar.live * size.height)
            guard playing else { return [segment(.foreground, from: 0, to: body)] }
            // Emerald's share: more while a sound holds, less when it has only just hit. All three always show.
            let held = body * min(0.85, max(0.35, 0.6 * bar.slow / (bar.live > 0 ? bar.live : 1)))
            let line = min(body - held, max(1 / scale, 0.05 * body))
            return [
                segment(.peak, from: body, to: max(body, 0.96 * bar.peak * size.height)),
                segment(.held, from: 0, to: held),
                segment(.line, from: held, to: held + line),
                segment(.fresh, from: held + line, to: body),
            ]
        }
    }
}

private struct MovingSpectrum: NSViewRepresentable {
    let spectrum: SpotifySpectrum

    func makeNSView(context: Context) -> MovingSpectrumView { MovingSpectrumView(spectrum: spectrum) }

    func updateNSView(_ view: MovingSpectrumView, context: Context) { view.spectrum = spectrum }
}

/// The bars while they move: four solid layers a bar, resized 60 times a second from the view's own display link
/// while it is in a window. Rendering an image a frame instead cost as much as the SwiftUI update it replaced
/// (`sample`, 20 Dec 2026); resizing layers costs next to nothing.
final class MovingSpectrumView: NSView {
    var spectrum: SpotifySpectrum
    private let parts: [CALayer]
    private var link: CADisplayLink?

    private static let playingParts: [SpectrumBars.Segment.Part] = [.peak, .held, .line, .fresh]

    init(spectrum: SpotifySpectrum) {
        self.spectrum = spectrum
        parts = (0..<DesignTokens.spectrumBars * Self.playingParts.count).map { index in
            let layer = CALayer()
            layer.backgroundColor = Self.playingParts[index % Self.playingParts.count].colour.map { NSColor($0).cgColor }
            return layer
        }
        super.init(frame: CGRect(origin: .zero, size: DesignTokens.spectrumSize))
        wantsLayer = true
        parts.forEach { layer?.addSublayer($0) }
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var needsPanelToBecomeKey: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(step))
        // 60 frames a second, on a 120 Hz display too.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        step()
    }

    @objc private func step() { show(spectrum.bars(DesignTokens.spectrumBars, at: Date())) }

    /// Sizes the layers for `bars`. A layer's origin is its bottom left here, so a segment's numbers are its frame.
    func show(_ bars: [SpectrumBar]) {
        let segments = SpectrumBars.segments(bars, size: bounds.size, scale: window?.backingScaleFactor ?? 2, playing: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (layer, segment) in zip(parts, segments) {
            layer.frame = CGRect(x: segment.x, y: segment.bottom, width: segment.width, height: max(0, segment.top - segment.bottom))
        }
        CATransaction.commit()
    }

    /// The layers' frames, for tests.
    var partFrames: [CGRect] { parts.map(\.frame) }
}
