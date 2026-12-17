import Foundation

/// Turns recorded speech into text. The real one runs a downloaded model; tests and demos use the fake.
protocol SpeechTranscribing: AnyObject, Sendable {
    /// True once the model is on disk and nothing needs downloading.
    func isInstalled() -> Bool
    /// Downloads the model, reporting 0…1 as it goes.
    func install(progress: @escaping @Sendable (Double) -> Void) async throws
    /// Loads the model into memory, once; later calls return the first load's figures. The first load on a Mac
    /// compiles the model for the Neural Engine and takes tens of seconds; macOS caches that, so later ones are quick.
    func load() async throws -> ModelLoad
    /// Frees the model's memory. The next transcription loads it again.
    func unload() async
    /// 16 kHz mono samples in, text out. Empty when nothing was said. `progress` hears each step, off the main actor.
    func transcribe(_ samples: [Float], progress: (@Sendable (TranscriptionProgress) -> Void)?) async throws -> String
}

extension SpeechTranscribing {
    func transcribe(_ samples: [Float]) async throws -> String {
        try await transcribe(samples, progress: nil)
    }
}

/// What loading the model cost.
struct ModelLoad: Equatable, Sendable {
    /// How much Charm Notch's own memory grew. The weights themselves are held by macOS's Neural Engine service,
    /// outside the app, so this is much smaller than the download.
    let memory: Int64
    let seconds: Double
}

/// Where a transcription has got to: the audio is cut into windows, each encoded and then written out token by token.
struct TranscriptionProgress: Equatable, Sendable {
    /// 0-based.
    var window: Int
    var windows: Int
    /// How long this window's audio is, which bounds how much text it can hold.
    var audioSeconds: Double
    /// Tokens written so far in this window; 0 while the audio is being encoded.
    var tokens: Int
    /// This window's text so far.
    var text: String

    /// 0…1 over the whole transcription. Within a window, encoding is the first fifth and writing the rest, paced
    /// at about four tokens a second of speech.
    var fraction: Double {
        let expected = max(4, audioSeconds * 4)
        let withinWindow = tokens == 0 ? 0.2 : 0.2 + 0.8 * min(0.95, Double(tokens) / expected)
        return (Double(window) + withinWindow) / Double(max(1, windows))
    }
}

enum TranscriptionError: LocalizedError {
    case modelMissing
    case downloadFailed
    case unexpectedModel

    var errorDescription: String? {
        switch self {
        case .modelMissing: "The speech model isn't downloaded."
        case .downloadFailed: "The download didn't finish. Check the connection and try again."
        case .unexpectedModel: "The speech model's files don't look right. Delete and download it again."
        }
    }
}

/// Stands in for the model: installs and loads instantly, and always hears the same sentence, word by word.
final class FakeTranscriber: SpeechTranscribing, @unchecked Sendable {
    static let sentence = "Pick up oat milk on the way home, and move Thursday's call to the afternoon."
    static let load = ModelLoad(memory: 22 * 1_048_576, seconds: 0.2)
    private var installed: Bool

    init(installed: Bool) { self.installed = installed }

    func isInstalled() -> Bool { installed }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(1)
        installed = true
    }

    func load() async throws -> ModelLoad { Self.load }

    func unload() async {}

    func transcribe(_ samples: [Float], progress: (@Sendable (TranscriptionProgress) -> Void)?) async throws -> String {
        guard !samples.isEmpty else { return "" }
        let words = Self.sentence.split(separator: " ")
        let seconds = Double(samples.count) / Double(CohereTranscriber.sampleRate)
        progress?(TranscriptionProgress(window: 0, windows: 1, audioSeconds: seconds, tokens: 0, text: ""))
        for count in 1...words.count {
            progress?(TranscriptionProgress(window: 0, windows: 1, audioSeconds: seconds, tokens: count, text: words.prefix(count).joined(separator: " ")))
        }
        return Self.sentence
    }
}
