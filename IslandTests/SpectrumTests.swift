import XCTest
@testable import Island

/// The header's bars: the analysis and smoothing as pure functions, and the store against `FakeSpotifyAudioTap`.
/// No tap is ever opened, and nothing here listens to the Mac.
@MainActor
final class SpectrumTests: XCTestCase {
    private func tone(_ hertz: Double, level: Float = 0.5) -> [Float] {
        (0..<SpectrumAnalyser.size).map { level * Float(sin(2 * .pi * hertz * Double($0) / 48_000)) }
    }

    private func loudestBar(_ bars: [Float]) -> Int? {
        bars.indices.max { bars[$0] < bars[$1] }
    }

    // MARK: Analysis

    func testAToneLandsInTheBarForItsPitch() {
        let analyser = SpectrumAnalyser()
        // Five bars split 40 Hz to 16 kHz evenly in pitch, so their edges fall at 133, 440, 1,457 and 4,829 Hz.
        for (hertz, bar) in [(60.0, 0), (250.0, 1), (1_000.0, 2), (3_000.0, 3), (9_000.0, 4)] {
            XCTAssertEqual(loudestBar(analyser.bars(5, samples: tone(hertz), sampleRate: 48_000)), bar, "\(hertz) Hz")
        }
        XCTAssertEqual(loudestBar(analyser.bars(64, samples: tone(1_000), sampleRate: 48_000)), 34, "964 to 1,059 Hz")

        // The scale the smoothing's floor relies on: a full-volume tone is about 0.2, times the lift for its bar.
        let full = analyser.bars(5, samples: tone(1_000, level: 1), sampleRate: 48_000)
        XCTAssertEqual(Double(full[2]), 0.96, accuracy: 0.15)
        XCTAssertEqual(analyser.bars(5, samples: tone(1_000, level: 0), sampleRate: 48_000), [0, 0, 0, 0, 0])
    }

    // MARK: Smoothing

    func testBarsAreScaledToTheLoudestAndRiseFasterThanTheyFall() {
        var levels = SpectrumLevels()
        // A whole second is long enough to arrive. The loudest bar fills the height, and one a quarter as loud
        // stands half as tall.
        levels.advance([0.1, 0.4], by: 1)
        XCTAssertEqual(levels.bars[1].live, 1, accuracy: 0.001)
        XCTAssertEqual(levels.bars[0].live, 0.5, accuracy: 0.001)

        levels.advance([0, 0], by: 1.0 / 60)
        XCTAssertEqual(levels.bars[1].live, exp(-0.1), accuracy: 0.001, "one frame of a fall covers a tenth of the way")
        XCTAssertGreaterThan(levels.bars[1].peak, 0.99, "the peak holds while the bar falls")

        var rising = SpectrumLevels()
        rising.advance([0, 0], by: 1)
        rising.advance([0, 0.4], by: 1.0 / 60)
        XCTAssertEqual(rising.bars[1].live, 1 - exp(-0.5), accuracy: 0.001, "one frame of a rise covers four tenths")

        var quiet = SpectrumLevels()
        quiet.advance([0.000_01, 0.000_02], by: 1)
        XCTAssertLessThan(quiet.bars[1].live, 0.15, "near-silence isn't blown up to full height")
    }

    // MARK: Store

    func testListensOnlyWhileSwitchedOnAndSpotifyIsPlaying() {
        let tap = FakeSpotifyAudioTap()
        let preferences = TestSupport.preferences(for: self)
        let spectrum = SpotifySpectrum(tap: tap, preferences: preferences)
        XCTAssertFalse(spectrum.isEnabled, "off until the user turns it on")

        spectrum.setPlaying(true)
        XCTAssertFalse(tap.isRunning, "playing alone opens nothing")
        spectrum.isEnabled = true
        XCTAssertTrue(tap.isRunning)
        XCTAssertTrue(SpotifySpectrum(tap: FakeSpotifyAudioTap(), preferences: preferences).isEnabled, "the switch is remembered")

        spectrum.setPlaying(false)
        XCTAssertFalse(tap.isRunning, "a pause stops listening")
        spectrum.setPlaying(true)
        spectrum.isEnabled = false
        XCTAssertFalse(tap.isRunning)
    }

    func testBarsFollowTheTapAndRestWithoutIt() {
        let spectrum = SpotifySpectrum(tap: FakeSpotifyAudioTap(), preferences: TestSupport.preferences(for: self))
        XCTAssertEqual(spectrum.bars(5, at: .now), Array(repeating: SpectrumBar(), count: 5), "nothing heard, nothing shown")

        spectrum.isEnabled = true
        spectrum.setPlaying(true)
        let bars = spectrum.bars(5, at: .now.addingTimeInterval(1))
        XCTAssertEqual(bars.map(\.live).max() ?? 0, 1, accuracy: 0.01, "the loudest bar fills the height")
        // The fake track keeps a note in every bar. The quietest it gets against the loudest is about 0.2.
        XCTAssertTrue(bars.allSatisfy { $0.live > 0.1 }, "\(bars.map(\.live))")
    }

    /// Moving, the bars are layers placed exactly where the still drawing puts them, and they never take a click.
    func testMovingBarsAreLayersWhereTheDrawingPutsThem() {
        let view = MovingSpectrumView(spectrum: SpotifySpectrum(tap: FakeSpotifyAudioTap(), preferences: TestSupport.preferences(for: self)))
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }

        let bars = [0.2, 0.9, 0.5, 0.0, 1.0].map { SpectrumBar(live: $0, slow: $0 * 0.7, peak: min(1, $0 + 0.1)) }
        view.show(bars)
        let segments = SpectrumBars.segments(bars, size: view.bounds.size, scale: window.backingScaleFactor, playing: true)
        XCTAssertEqual(segments.count, DesignTokens.spectrumBars * 4, "four parts a bar while playing")
        XCTAssertEqual(view.partFrames, segments.map { CGRect(x: $0.x, y: $0.bottom, width: $0.width, height: max(0, $0.top - $0.bottom)) })
        // Which part carries the point depends on the screen's scale; the dim peak above it doesn't count.
        XCTAssertGreaterThan(view.partFrames[3 * 4 + 1...3 * 4 + 3].map(\.height).reduce(0, +), 0, "a silent bar still shows a point of itself")
        XCTAssertEqual(SpectrumBars.segments(bars, size: view.bounds.size, scale: 2, playing: false).map(\.part), Array(repeating: .foreground, count: 5))
        XCTAssertNil(view.hitTest(CGPoint(x: 5, y: 5)))
        XCTAssertFalse(view.needsPanelToBecomeKey)
    }

    func testTestAndDemoLaunchesNeverOpenARealTap() async throws {
        let test = try TestSupport.environment(["--ui-testing", "--demo-spotify=playing"], for: self)
        await test.prepare()
        await test.spotify.refresh()
        XCTAssertTrue(test.spotifyAudio is FakeSpotifyAudioTap)
        XCTAssertEqual(test.spotify.spectrum?.isListening, false, "off until switched on, as in a real launch")

        let demo = try TestSupport.environment(["--demo-data"], for: self)
        await demo.prepare()
        await demo.spotify.refresh()
        let tap = try XCTUnwrap(demo.spotifyAudio as? FakeSpotifyAudioTap)
        XCTAssertTrue(tap.isRunning, "the demo's bars follow the fake track while it plays")
        await demo.spotify.send(.playPause)
        XCTAssertFalse(tap.isRunning, "and stop listening when it pauses")
    }
}
