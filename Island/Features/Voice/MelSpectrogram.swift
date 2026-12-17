import Accelerate

/// The log-mel features Cohere Transcribe reads: 16 kHz mono in, 128 Slaney mel bins every 10 ms out, each bin
/// normalised to zero mean and unit variance over the audio's frames (NeMo's `FilterbankFeatures`).
///
/// Ported from FluidAudio's `CohereMelSpectrogram` (Apache-2.0, FluidInference), which matches the upstream
/// front end frame for frame. Its licence notice is in `Acknowledgements.txt`.
struct MelSpectrogram {
    static let bins = 128
    static let hop = 160
    private static let window = 400
    private static let fftSize = 512
    private static let preemphasis: Float = 0.97
    private static let logGuard: Float = 5.960_464_5e-08  // 2^-24
    private static let epsilon: Float = 1e-5

    /// Row-major `[bins, fftSize / 2 + 1]`.
    private let filters: [Float]
    /// A symmetric Hann window, zero-padded at both ends to the FFT size as `torch.stft` does.
    private let paddedWindow: [Float]
    private let fft: vDSP.FFT<DSPSplitComplex>

    init() {
        var padded = [Float](repeating: 0, count: Self.fftSize)
        let left = (Self.fftSize - Self.window) / 2
        for n in 0..<Self.window {
            padded[left + n] = 0.5 * (1 - cos(2 * .pi * Float(n) / Float(Self.window - 1)))
        }
        paddedWindow = padded
        filters = Self.slaneyFilters()
        fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(Self.fftSize))), radix: .radix2, ofType: DSPSplitComplex.self)!
    }

    /// Features for `audio`, mel-major (`values[bin * frames + frame]`) and zero-padded or cut to `frames`.
    /// `valid` is how many frames carry audio.
    func features(_ audio: [Float], frames: Int) -> (values: [Float], valid: Int) {
        let valid = min(audio.count / Self.hop, frames)
        var output = [Float](repeating: 0, count: Self.bins * frames)
        guard valid > 0 else { return (output, 0) }

        // Pre-emphasis, then centre padding of half an FFT on each side.
        let pad = Self.fftSize / 2
        var signal = [Float](repeating: 0, count: audio.count + 2 * pad)
        signal[pad] = audio[0]
        for i in 1..<audio.count { signal[pad + i] = audio[i] - Self.preemphasis * audio[i - 1] }

        let count = min(1 + audio.count / Self.hop, frames)
        let fftBins = Self.fftSize / 2 + 1
        let half = Self.fftSize / 2
        var power = [Float](repeating: 0, count: fftBins * count)
        var real = [Float](repeating: 0, count: half)
        var imaginary = [Float](repeating: 0, count: half)
        var windowed = [Float](repeating: 0, count: Self.fftSize)

        signal.withUnsafeBufferPointer { signal in
            real.withUnsafeMutableBufferPointer { real in
                imaginary.withUnsafeMutableBufferPointer { imaginary in
                    var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                    for frame in 0..<count {
                        vDSP_vmul(signal.baseAddress! + frame * Self.hop, 1, paddedWindow, 1, &windowed, 1, vDSP_Length(Self.fftSize))
                        windowed.withUnsafeBytes {
                            vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                        }
                        fft.forward(input: split, output: &split)
                        // vDSP's real FFT is twice numpy's and packs the Nyquist bin into imaginary[0].
                        let dc = real[0] * 0.5, nyquist = imaginary[0] * 0.5
                        power[frame] = dc * dc
                        power[(fftBins - 1) * count + frame] = nyquist * nyquist
                        for k in 1..<half {
                            let r = real[k] * 0.5, i = imaginary[k] * 0.5
                            power[k * count + frame] = r * r + i * i
                        }
                    }
                }
            }
        }

        var mel = [Float](repeating: 0, count: Self.bins * count)
        vDSP_mmul(filters, 1, power, 1, &mel, 1, vDSP_Length(Self.bins), vDSP_Length(count), vDSP_Length(fftBins))
        var logGuard = Self.logGuard
        var total = Int32(mel.count)
        mel.withUnsafeMutableBufferPointer { mel in
            vDSP_vsadd(mel.baseAddress!, 1, &logGuard, mel.baseAddress!, 1, vDSP_Length(mel.count))
            vvlogf(mel.baseAddress!, mel.baseAddress!, &total)
        }

        // Per-bin normalisation over the valid frames (sample standard deviation); frames past them stay zero.
        for bin in 0..<Self.bins {
            let row = Array(mel[(bin * count)..<(bin * count + valid)])
            let mean = row.reduce(0, +) / Float(valid)
            var deviation: Float = 0
            if valid > 1 {
                let squares = row.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
                deviation = sqrt(squares / Float(valid - 1))
                if !deviation.isFinite { deviation = 0 }
            }
            for frame in 0..<valid {
                output[bin * frames + frame] = valid > 1 ? (row[frame] - mean) / (deviation + Self.epsilon) : row[frame]
            }
        }
        return (output, valid)
    }

    // MARK: Slaney mel filterbank (librosa's default, area-normalised)

    private static func slaneyFilters() -> [Float] {
        let fftBins = fftSize / 2 + 1
        let low = hzToMel(0), high = hzToMel(8_000)
        let edges = (0..<(bins + 2)).map { melToHz(low + Float($0) * (high - low) / Float(bins + 1)) }
        var filters = [Float](repeating: 0, count: bins * fftBins)
        for bin in 0..<bins {
            let lower = edges[bin], centre = edges[bin + 1], upper = edges[bin + 2]
            let norm = 2 / max(upper - lower, 1e-10)
            for k in 0..<fftBins {
                let f = 16_000 * Float(k) / Float(fftSize)
                guard f >= lower, f <= upper else { continue }
                let weight = f <= centre ? (f - lower) / max(centre - lower, 1e-10) : (upper - f) / max(upper - centre, 1e-10)
                filters[bin * fftBins + k] = weight * norm
            }
        }
        return filters
    }

    private static let logStep: Float = 0.068_751_777_42  // log(6.4) / 27

    private static func hzToMel(_ hz: Float) -> Float {
        hz >= 1_000 ? 15 + log(hz / 1_000) / logStep : hz * 3 / 200
    }

    private static func melToHz(_ mel: Float) -> Float {
        mel >= 15 ? 1_000 * exp(logStep * (mel - 15)) : mel * 200 / 3
    }
}
