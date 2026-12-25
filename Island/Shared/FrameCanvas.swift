import SwiftUI

/// A drawing that moves, drawn outside SwiftUI's view tree.
///
/// Moving, each frame comes from the view's own display link and goes straight into its layer: no layout and no
/// SwiftUI update. A `TimelineView` instead made SwiftUI walk the whole island every frame, which cost far more than
/// any drawing (`sample`, 20 Dec 2026: Weather's backdrop about 7% of a core, Spotify's bars about 9%). Held still,
/// it is a plain `Canvas` of one frame, which costs nothing and is what off-screen renders capture.
struct FrameCanvas: View {
    /// Draws the frame for a moment.
    typealias Draw = (inout GraphicsContext, CGSize, Date) -> Void

    /// Nil fills the space offered.
    var size: CGSize?
    /// Any rate: below what the display link offers, ticks are skipped.
    var framesPerSecond: Float = 30
    let isAnimating: Bool
    /// The moment drawn while held still.
    var heldDate = Date(timeIntervalSinceReferenceDate: 0)
    let draw: Draw

    var body: some View {
        Group {
            if isAnimating {
                MovingFrames(size: size, framesPerSecond: framesPerSecond, draw: draw)
            } else {
                Canvas { context, size in draw(&context, size, heldDate) }
            }
        }
        .frame(width: size?.width, height: size?.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct MovingFrames: NSViewRepresentable {
    let size: CGSize?
    let framesPerSecond: Float
    let draw: FrameCanvas.Draw

    func makeNSView(context: Context) -> FrameCanvasView {
        FrameCanvasView(size: size, framesPerSecond: framesPerSecond, draw: draw)
    }

    func updateNSView(_ view: FrameCanvasView, context: Context) {
        view.draw = draw
        view.framesPerSecond = framesPerSecond
    }
}

/// Redraws `draw` from a display link while it is in a window, and stops when it leaves one.
final class FrameCanvasView: NSView {
    var draw: FrameCanvas.Draw
    var framesPerSecond: Float {
        didSet { if framesPerSecond != oldValue { viewDidMoveToWindow() } }
    }
    private let renderer = ImageRenderer(content: AnyView(EmptyView()))
    private var link: CADisplayLink?
    private var lastFrame = Date.distantPast

    init(size: CGSize?, framesPerSecond: Float, draw: @escaping FrameCanvas.Draw) {
        self.framesPerSecond = framesPerSecond
        self.draw = draw
        super.init(frame: CGRect(origin: .zero, size: size ?? .zero))
        wantsLayer = true
        layer?.contentsGravity = .resize
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // Only drawn: clicks and hover go to whatever is beneath, and it never asks for the panel's focus.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        // Display links don't go much below 10 a second; slower rates skip ticks.
        let rate = max(framesPerSecond, 10)
        let link = displayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate / 2, maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
        render(at: Date())
    }

    /// A new size (the island opening, say) is drawn at once rather than stretched until the next tick.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if window != nil { render(at: Date()) }
    }

    @objc private func step() {
        let now = Date()
        // A little early still counts, so a tick that lands just short of the interval isn't skipped.
        guard now.timeIntervalSince(lastFrame) >= 0.9 / Double(framesPerSecond) else { return }
        render(at: now)
    }

    /// Draws the frame for `date` into the layer. A new content each time, so the renderer can't hand back an old one.
    func render(at date: Date) {
        let size = bounds.size
        guard size.width > 0, size.height > 0 else { return }
        lastFrame = date
        let scale = window?.backingScaleFactor ?? 2
        let draw = self.draw
        renderer.content = AnyView(
            Canvas { context, size in draw(&context, size, date) }
                .frame(width: size.width, height: size.height)
                .environment(\.displayScale, scale)
        )
        renderer.scale = scale
        layer?.contents = renderer.cgImage
    }
}
