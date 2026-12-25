import Foundation

/// Spotify's sound as it plays, for the header's bars. Only the newest fraction of a second is ever held, in memory.
protocol SpotifyAudioTapping: AnyObject {
    /// Starts listening to Spotify's output, and does nothing if it already is. The first time, macOS asks for
    /// System Audio Recording.
    func start()
    func stop()
    /// The newest `count` samples in mono, oldest first, with their sample rate. Nil while nothing is being heard.
    func latest(_ count: Int) -> (samples: [Float], sampleRate: Double)?
}

/// Stands in for Spotify's sound in tests and demo mode: a made-up track worked out from the clock. It opens no tap.
final class FakeSpotifyAudioTap: SpotifyAudioTapping {
    private(set) var isRunning = false

    func start() { isRunning = true }
    func stop() { isRunning = false }

    func latest(_ count: Int) -> (samples: [Float], sampleRate: Double)? {
        guard isRunning else { return nil }
        let rate = 48_000.0
        // Kept small, so a sine's phase stays exact. The track jumps once a minute, which nobody will see.
        let end = Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        // A bass note struck twice a second, under four notes that swell and fade, each quieter than the one below
        // it as in real music.
        let notes: [(hertz: Double, level: Double, swell: Double)] = [(220, 0.25, 0.7), (880, 0.12, 1.1), (2_800, 0.06, 0.45), (9_000, 0.02, 1.6)]
        let samples = (0..<count).map { index -> Float in
            let time = end - Double(count - index) / rate
            var value = 0.5 * exp(-6 * time.truncatingRemainder(dividingBy: 0.5)) * sin(2 * .pi * 60 * time)
            for note in notes {
                value += note.level * (0.55 + 0.45 * sin(2 * .pi * note.swell * time)) * sin(2 * .pi * note.hertz * time)
            }
            return Float(value)
        }
        return (samples, rate)
    }
}
