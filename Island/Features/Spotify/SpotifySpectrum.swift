import Accelerate
import Foundation
import Observation

/// One bar of the header's spectrum. Each value is 0…1 of the bars' height.
struct SpectrumBar: Equatable {
    /// How loud this slice of pitch is now.
    var live = 0.0
    /// A slower average of `live`: the part of the bar that has been sounding for a while.
    var slow = 0.0
    /// The highest `live` has been lately. It rises at once and sinks slowly.
    var peak = 0.0
}

/// Samples in, one loudness per bar out: a Blackman-windowed FFT, with the bars spaced evenly in pitch.
final class SpectrumAnalyser {
    /// How many samples one reading takes: 43 ms at 48 kHz.
    static let size = 2048
    /// The pitches the bars cover, low notes on the left.
    static let lowest = 40.0
    static let highest = 16_000.0

    private let setup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(size), .FORWARD)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .blackman, count: size, isHalfWindow: false)
    private let nothing = [Float](repeating: 0, count: size)
    private var real = [Float](repeating: 0, count: size)
    private var imaginary = [Float](repeating: 0, count: size)
    private var magnitudes = [Float](repeating: 0, count: size / 2)

    deinit { vDSP_DFT_DestroySetup(setup) }

    /// `count` values, on a scale where a full-volume tone is about 0.2 before the lift described below.
    func bars(_ count: Int, samples: [Float], sampleRate: Double) -> [Float] {
        guard count > 0, samples.count == Self.size, sampleRate > 0 else { return [Float](repeating: 0, count: max(count, 0)) }
        vDSP_DFT_Execute(setup, vDSP.multiply(samples, window), nothing, &real, &imaginary)
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(Self.size / 2))
            }
        }
        let hertzPerBin = sampleRate / Double(Self.size)
        func magnitude(_ bin: Int) -> Float { bin < magnitudes.count ? magnitudes[bin] / Float(Self.size) : 0 }
        func edge(_ bar: Int) -> Double { Self.lowest * pow(Self.highest / Self.lowest, Double(bar) / Double(count)) / hertzPerBin }
        return (0..<count).map { bar in
            let low = edge(bar), high = edge(bar + 1), centre = (low + high) / 2
            // A bar narrower than one bin reads between the two bins at its centre. A wider one takes its loudest bin.
            let bin = Int(centre)
            var loudest = magnitude(bin) + (magnitude(bin + 1) - magnitude(bin)) * Float(centre - Double(bin))
            var inside = Int(low.rounded(.up))
            while Double(inside) < high {
                loudest = max(loudest, magnitude(inside))
                inside += 1
            }
            // Music carries less energy the higher it goes. 3 dB an octave brings the high bars into view.
            return loudest * Float((centre * hertzPerBin / Self.lowest).squareRoot())
        }
    }
}

/// Turns each frame's raw bar values into heights: scaled against the loudest bar lately, quick to rise and slow to
/// fall.
struct SpectrumLevels {
    private(set) var bars: [SpectrumBar] = []
    /// The loudest any bar has been lately: the scale every bar is drawn against. It jumps at once and sinks over
    /// about 8 seconds, so a quiet track and a loud one both fill the height.
    private var loudest = 0.0

    mutating func advance(_ raw: [Float], by seconds: Double) {
        if bars.count != raw.count {
            bars = Array(repeating: SpectrumBar(), count: raw.count)
            loudest = 0
        }
        // The floor keeps near-silence small, where dividing by it alone would blow hiss up to full height.
        loudest = max(Double(raw.max() ?? 0), loudest * exp(-seconds / 8), 0.001)
        for index in raw.indices {
            // The square root lifts quiet bars into view.
            let target = (Double(max(raw[index], 0)) / loudest).squareRoot()
            var bar = bars[index]
            bar.live += (target - bar.live) * (1 - exp(-seconds * (target > bar.live ? 30 : 6)))
            bar.slow += (bar.live - bar.slow) * (1 - exp(-seconds * (bar.live > bar.slow ? 6 : 1.6)))
            bar.peak = max(bar.live, bar.peak - 0.35 * seconds)
            bars[index] = bar
        }
    }
}

/// Spotify's sound as one level per bar, for the header. It listens only while it is switched on in Settings and
/// Spotify is playing, and it keeps nothing: each frame reads the newest samples and forgets them.
@MainActor
@Observable
final class SpotifySpectrum {
    /// The Settings switch, off until the user turns it on. Turning it on is the only thing that makes macOS ask for
    /// System Audio Recording.
    var isEnabled: Bool {
        didSet {
            preferences.spotifySpectrum = isEnabled
            sync()
        }
    }
    private(set) var isPlaying = false
    /// True while the bars follow Spotify's sound.
    var isListening: Bool { isEnabled && isPlaying }

    @ObservationIgnored private let tap: SpotifyAudioTapping
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let analyser = SpectrumAnalyser()
    @ObservationIgnored private var levels = SpectrumLevels()
    @ObservationIgnored private var lastFrame: Date?

    init(tap: SpotifyAudioTapping, preferences: Preferences) {
        self.tap = tap
        self.preferences = preferences
        isEnabled = preferences.spotifySpectrum
    }

    /// Called on every reading of Spotify's state, so a tap that couldn't start is tried again on the next one.
    func setPlaying(_ playing: Bool) {
        if playing != isPlaying { isPlaying = playing }
        sync()
    }

    /// The bars to draw at `date`: `count` of them, low notes first. The view asks once a frame, so nothing is
    /// analysed while nothing is drawn.
    func bars(_ count: Int, at date: Date) -> [SpectrumBar] {
        // The first frame, and the first after a pause, goes straight to the sound as it is now.
        let elapsed = lastFrame.map { min(max(date.timeIntervalSince($0), 0), 1) } ?? 1
        lastFrame = date
        let raw = tap.latest(SpectrumAnalyser.size).map { analyser.bars(count, samples: $0.samples, sampleRate: $0.sampleRate) }
        levels.advance(raw ?? [Float](repeating: 0, count: count), by: elapsed)
        return levels.bars
    }

    private func sync() {
        if isListening { tap.start() } else { tap.stop() }
    }
}
