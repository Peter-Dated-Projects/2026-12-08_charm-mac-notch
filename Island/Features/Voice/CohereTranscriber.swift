import Accelerate
import CoreML
import Foundation

/// Speech to text on this Mac with Cohere Transcribe 2.0 Nano (450M parameters, Apache-2.0), run through Core ML.
///
/// The model is not bundled: `install` downloads FluidInference's Core ML export from Hugging Face once, pinned to
/// one revision and checked file by file. The contract (inputs, prompt, cache) is documented on that model card.
final class CohereTranscriber: SpeechTranscribing {
    let directory: URL
    private let runtime: Runtime

    init(directory: URL) {
        self.directory = directory
        runtime = Runtime(directory: directory)
    }

    @MainActor static func defaultDirectory() throws -> URL {
        try FilesStore.defaultDirectory("Models").appendingPathComponent("cohere-transcribe-2.0-nano", isDirectory: true)
    }

    func isInstalled() -> Bool { Self.isComplete(directory) }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        try await Self.download(into: directory, progress: progress)
    }

    func load() async throws -> ModelLoad {
        try await runtime.loadAndMeasure()
    }

    func unload() async {
        await runtime.unload()
    }

    func transcribe(_ samples: [Float], progress: (@Sendable (TranscriptionProgress) -> Void)?) async throws -> String {
        try await runtime.transcribe(samples, progress: progress)
    }

    // MARK: Download

    static let repository = "FluidInference/cohere-transcribe-2.0-nano-coreml"
    /// A commit, not a branch, so the files can't change under a shipped app.
    static let revision = "98f452ae43451bd13c66d9a9ef697f439c5e8a61"
    /// The INT8 encoder and the decoder re-exported for the Neural Engine (FluidAudio #1242), and the vocabulary.
    static let files: [(path: String, size: Int64)] = [
        ("vocab.json", 322_131),
        ("cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", 243),
        ("cohere_encoder_v3.mlmodelc/coremldata.bin", 758),
        ("cohere_encoder_v3.mlmodelc/metadata.json", 3_600),
        ("cohere_encoder_v3.mlmodelc/model.mil", 1_276_775),
        ("cohere_encoder_v3.mlmodelc/weights/weight.bin", 359_977_728),
        ("cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", 243),
        ("cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", 1_127),
        ("cohere_decoder_cache_external_v4.mlmodelc/metadata.json", 8_703),
        ("cohere_decoder_cache_external_v4.mlmodelc/model.mil", 193_766),
        ("cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", 167_981_120),
    ]
    static let downloadSize = files.reduce(0) { $0 + $1.size }

    static func isComplete(_ directory: URL) -> Bool {
        files.allSatisfy { size(of: directory.appendingPathComponent($0.path)) == $0.size }
    }

    /// Fetches every file into a staging folder beside `directory`, then moves the folder into place, so a
    /// half-finished download is never mistaken for a model. Files already staged at the right size are kept,
    /// so a retry picks up where the last attempt stopped.
    static func download(into directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let manager = FileManager.default
        let staging = directory.appendingPathExtension("partial")
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        var done: Int64 = 0
        for file in files {
            let destination = staging.appendingPathComponent(file.path)
            if size(of: destination) != file.size {
                let url = URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/q8/\(file.path)")!
                let base = done
                let relay = ProgressRelay { progress((Double(base) + $0 * Double(file.size)) / Double(downloadSize)) }
                let (temporary, response) = try await URLSession.shared.download(from: url, delegate: relay)
                defer { try? manager.removeItem(at: temporary) }
                guard (response as? HTTPURLResponse)?.statusCode == 200, size(of: temporary) == file.size else {
                    throw TranscriptionError.downloadFailed
                }
                try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? manager.removeItem(at: destination)
                try manager.moveItem(at: temporary, to: destination)
            }
            done += file.size
            progress(Double(done) / Double(downloadSize))
        }
        try? manager.removeItem(at: directory)
        try manager.moveItem(at: staging, to: directory)
    }

    private static func size(of url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// Reports how much of one file has arrived, 0…1. A task's `progress` counts in its own units (hundredths, not
    /// bytes), so only its fraction means anything.
    private final class ProgressRelay: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: (Double) -> Void
        private var observation: NSKeyValueObservation?

        init(_ report: @escaping (Double) -> Void) { self.report = report }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) }
        }
    }

    // MARK: Inference

    /// Loads the models on first use and keeps them; one transcription runs at a time.
    actor Runtime {
        private let directory: URL
        private var models: (encoder: MLModel, decoder: MLModel, vocabulary: [Int: String])?
        private var measured: ModelLoad?
        private let mel = MelSpectrogram()

        init(directory: URL) { self.directory = directory }

        func transcribe(_ samples: [Float], progress: (@Sendable (TranscriptionProgress) -> Void)?) throws -> String {
            let models = try load()
            let windows = CohereTranscriber.windows(of: samples)
            return try windows.enumerated()
                .map { index, window in
                    try transcribeWindow(window, models: models) { tokens, text in
                        progress?(TranscriptionProgress(
                            window: index, windows: windows.count,
                            audioSeconds: Double(window.count) / Double(CohereTranscriber.sampleRate),
                            tokens: tokens, text: text
                        ))
                    }
                }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }

        /// Loads the models, runs half a second of silence through them so the Neural Engine is ready for real
        /// audio, and measures what that took.
        func loadAndMeasure() throws -> ModelLoad {
            if let measured, models != nil { return measured }
            let before = ProcessMemory.footprint()
            let start = Date()
            let models = try load()
            _ = try transcribeWindow([Float](repeating: 0, count: CohereTranscriber.sampleRate / 2)[...], models: models) { _, _ in }
            let result = ModelLoad(memory: max(0, ProcessMemory.footprint() - before), seconds: Date().timeIntervalSince(start))
            measured = result
            return result
        }

        func unload() {
            models = nil
            measured = nil
        }

        private func load() throws -> (encoder: MLModel, decoder: MLModel, vocabulary: [Int: String]) {
            if let models { return models }
            guard CohereTranscriber.isComplete(directory) else { throw TranscriptionError.modelMissing }
            let configuration = MLModelConfiguration()
            configuration.computeUnits = .cpuAndNeuralEngine
            let encoder = try MLModel(contentsOf: directory.appendingPathComponent("cohere_encoder_v3.mlmodelc"), configuration: configuration)
            let decoder = try MLModel(contentsOf: directory.appendingPathComponent("cohere_decoder_cache_external_v4.mlmodelc"), configuration: configuration)
            let pieces = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: directory.appendingPathComponent("vocab.json")))
            let vocabulary = Dictionary(uniqueKeysWithValues: pieces.compactMap { key, piece in Int(key).map { ($0, piece) } })
            models = (encoder, decoder, vocabulary)
            return models!
        }

        private func transcribeWindow(
            _ samples: ArraySlice<Float>,
            models: (encoder: MLModel, decoder: MLModel, vocabulary: [Int: String]),
            progress: (Int, String) -> Void
        ) throws -> String {
            // Encoder: 35 s of mel frames in, 438 frames of 1024 out.
            let features = mel.features(Array(samples), frames: CohereTranscriber.melFrames)
            guard features.valid > 0 else { return "" }
            progress(0, "")
            let melArray = try MLMultiArray(shape: [1, NSNumber(value: MelSpectrogram.bins), NSNumber(value: CohereTranscriber.melFrames)], dataType: .float32)
            features.values.withUnsafeBytes { melArray.dataPointer.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            let length = try MLMultiArray(shape: [1], dataType: .int32)
            length[0] = NSNumber(value: features.valid)
            let encoded = try models.encoder.prediction(from: MLDictionaryFeatureProvider(dictionary: [
                "input_features": melArray, "feature_length": length,
            ]))
            guard let hidden = encoded.featureValue(for: "hidden_states")?.multiArrayValue else { throw TranscriptionError.unexpectedModel }

            let tokens = try decode(hidden: hidden, validFrames: CohereTranscriber.encoderFrames(forMelFrames: features.valid), decoder: models.decoder) { tokens in
                progress(tokens.count, CohereTranscriber.text(from: tokens, vocabulary: models.vocabulary))
            }
            return CohereTranscriber.text(from: tokens, vocabulary: models.vocabulary)
        }

        /// Greedy decoding, one token per step, with the key/value cache passed back in each time.
        private func decode(hidden: MLMultiArray, validFrames: Int, decoder: MLModel, onToken: ([Int]) -> Void) throws -> [Int] {
            let inputs = decoder.modelDescription.inputDescriptionsByName
            let layers = inputs.keys.filter { $0.hasPrefix("k_cache_") }.count
            guard layers > 0, let cacheShape = inputs["k_cache_0"]?.multiArrayConstraint?.shape, cacheShape.count == 4 else {
                throw TranscriptionError.unexpectedModel
            }
            let slots = cacheShape[2].intValue
            let encoderFrames = hidden.shape[1].intValue

            // Additive masks in half precision, written as bit patterns: Float16 doesn't exist on Intel Macs.
            let crossMask = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: encoderFrames)], dataType: .float16)
            Self.fill(crossMask) { $0 < validFrames ? 0 : Self.masked }
            let selfMask = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: slots)], dataType: .float16)
            Self.fill(selfMask) { _ in Self.masked }
            var cache: [String: MLMultiArray] = [:]
            for layer in 0..<layers {
                for kind in ["k", "v"] {
                    let array = try MLMultiArray(shape: cacheShape, dataType: .float16)
                    Self.fill(array) { _ in 0 }
                    cache["\(kind)_cache_\(layer)"] = array
                }
            }
            let inputID = try MLMultiArray(shape: [1, 1], dataType: .int32)
            let position = try MLMultiArray(shape: [1, 1], dataType: .int32)

            let prompt = CohereTranscriber.prompt
            var output: [Int] = []
            for step in 0..<slots {
                inputID[0] = NSNumber(value: step < prompt.count ? prompt[step] : output.last!)
                position[0] = NSNumber(value: step)
                selfMask.dataPointer.assumingMemoryBound(to: UInt16.self)[step] = 0
                var features: [String: Any] = [
                    "input_id": inputID, "position_id": position, "encoder_hidden_states": hidden,
                    "cross_attention_mask": crossMask, "attention_mask": selfMask,
                ]
                features.merge(cache) { $1 }
                let result = try decoder.prediction(from: MLDictionaryFeatureProvider(dictionary: features))
                for name in cache.keys {
                    guard let next = result.featureValue(for: name + "_out")?.multiArrayValue else { throw TranscriptionError.unexpectedModel }
                    cache[name] = next
                }
                // The last prompt step already predicts the first word.
                guard step >= prompt.count - 1 else { continue }
                guard let logits = result.featureValue(for: "logits")?.multiArrayValue, logits.dataType == .float32 else {
                    throw TranscriptionError.unexpectedModel
                }
                let token = logits.withUnsafeBufferPointer(ofType: Float.self) { buffer in
                    var best: Float = 0
                    var index: vDSP_Length = 0
                    vDSP_maxvi(buffer.baseAddress!, 1, &best, &index, vDSP_Length(buffer.count))
                    return Int(index)
                }
                if token == CohereTranscriber.endOfText { break }
                output.append(token)
                onToken(output)
            }
            return output
        }

        /// -10000 in IEEE half precision: far enough below any score to switch a position off.
        private static let masked: UInt16 = 0xF0E2

        private static func fill(_ array: MLMultiArray, _ value: (Int) -> UInt16) {
            let pointer = array.dataPointer.assumingMemoryBound(to: UInt16.self)
            for index in 0..<array.count { pointer[index] = value(index) }
        }
    }

    // MARK: Model contract

    static let melFrames = 3_500
    static let endOfText = 3
    /// `▁ <|startofcontext|> <|startoftranscript|> <|pnc|> <|clean|> <|en|>`: punctuated, without fillers, English.
    // shortcut: English only. `<|unklang|>` (21) detects the language, but the model card trusts that only from about
    // 4 s of speech, and short notes are common. Make it a setting if anyone records in another language.
    static let prompt = [13_764, 7, 4, 5, 222, 62]
    /// Longest audio one encoder pass takes is 35 s; windows stay under that.
    static let sampleRate = 16_000
    private static let longestWindow = 30 * sampleRate
    private static let pauseSearch = 10 * sampleRate

    /// The encoder's three stride-2 convolutions, applied to a mel frame count.
    static func encoderFrames(forMelFrames frames: Int) -> Int {
        var n = frames
        for _ in 0..<3 { n = (n - 1) / 2 + 1 }
        return max(1, min(n, 438))
    }

    /// Splits audio longer than `longest` samples at the quietest 100 ms in the last 10 s of each window, so a cut
    /// lands in a pause rather than through a word.
    static func windows(of samples: [Float], longest longestWindow: Int = longestWindow) -> [ArraySlice<Float>] {
        let pauseSearch = min(pauseSearch, longestWindow / 2)
        var windows: [ArraySlice<Float>] = []
        var start = 0
        while samples.count - start > longestWindow {
            let searchStart = start + longestWindow - pauseSearch
            let step = sampleRate / 10
            var cut = start + longestWindow
            var quietest = Float.infinity
            for candidate in stride(from: searchStart, to: start + longestWindow - step, by: step / 2) {
                var energy: Float = 0
                samples.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress! + candidate, 1, &energy, vDSP_Length(step)) }
                if energy < quietest {
                    quietest = energy
                    cut = candidate + step / 2
                }
            }
            windows.append(samples[start..<cut])
            start = cut
        }
        if start < samples.count { windows.append(samples[start...]) }
        return windows
    }

    /// Joins SentencePiece pieces into text: `▁` starts a word, `<0xNN>` pieces are UTF-8 bytes, control tokens
    /// are dropped.
    static func text(from tokens: [Int], vocabulary: [Int: String]) -> String {
        var text = ""
        var bytes: [UInt8] = []
        func flush() {
            text += String(decoding: bytes, as: UTF8.self)
            bytes.removeAll()
        }
        for token in tokens {
            guard let piece = vocabulary[token], !piece.hasPrefix("<|"), !["<unk>", "<pad>"].contains(piece) else { continue }
            if piece.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">"), let byte = UInt8(piece.dropFirst(3).dropLast(), radix: 16) {
                bytes.append(byte)
                continue
            }
            flush()
            text += piece
        }
        flush()
        return text.replacingOccurrences(of: "\u{2581}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
