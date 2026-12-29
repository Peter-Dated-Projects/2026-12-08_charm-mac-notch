import AVFoundation
import Accelerate
import CoreAudio
import os

private let log = Logger(subsystem: "app.charm.Island", category: "microphone")

/// The microphone.
@MainActor
protocol AudioRecording: AnyObject {
    /// The input level, 0…1, for the glow.
    var level: Double { get }
    /// The Core Audio UID of the microphone to record from. nil, or a device that isn't connected, means the system
    /// default. Read when a recording starts.
    var inputDeviceUID: String? { get set }
    /// The connected microphones, for Settings.
    func availableInputs() -> [AudioInput]
    /// Asks for the microphone, then starts only if Record is still requested. Throws if access is refused.
    func start(while shouldRecord: () -> Bool) async throws -> Bool
    /// What has been heard so far from sample `start` on, without stopping, for live transcription.
    func samples(from start: Int) -> [Float]
    /// Stops and returns what was heard, as 16 kHz mono samples.
    func stop() -> [Float]
}

extension AudioRecording {
    func start() async throws {
        _ = try await start(while: { true })
    }
}

enum RecordingError: LocalizedError {
    case denied
    case noInput

    var errorDescription: String? {
        switch self {
        case .denied: "Microphone access is off."
        case .noInput: "The microphone couldn't be opened. Try again, or choose another one in Settings."
        }
    }
}

struct AudioInput: Identifiable, Hashable {
    let uid: String
    let name: String
    var id: String { uid }
}

/// Records the chosen microphone, resampling each buffer to 16 kHz mono as it arrives.
///
/// Opening a microphone can take seconds, so it is opened and closed on `Capture.queue`, never the main thread:
/// there it froze the island and made macOS switch off the push-to-talk listener.
@MainActor
final class MicrophoneRecorder: AudioRecording {
    private var capture: Capture?
    var inputDeviceUID: String?

    var level: Double { capture?.collector.level ?? 0 }

    func availableInputs() -> [AudioInput] { CoreAudioInputs.all() }

    func start(while shouldRecord: () -> Bool) async throws -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw RecordingError.denied }
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw RecordingError.denied }
        guard shouldRecord() else { return false }
        let uid = inputDeviceUID
        let opened = try await withCheckedThrowingContinuation { continuation in
            Capture.queue.async { continuation.resume(with: Result { try Capture(deviceUID: uid) }) }
        }
        guard shouldRecord() else {
            Capture.queue.async { opened.close() }
            return false
        }
        capture = opened
        return true
    }

    func samples(from start: Int) -> [Float] {
        capture?.collector.samples(from: start) ?? []
    }

    func stop() -> [Float] {
        guard let capture else { return [] }
        self.capture = nil
        Capture.queue.async { capture.close() }
        return capture.collector.samples()
    }
}

/// One open microphone, read straight from Core Audio. Opened, checked and closed only on `queue`.
///
/// Not through `AVAudioEngine`: its input opens as a device joined to the speakers, which then has to be switched to
/// the chosen microphone. macOS could answer that switch by stopping the engine just after it had started, so the
/// recording heard nothing, or by never finishing opening it.
private final class Capture: @unchecked Sendable {
    static let queue = DispatchQueue(label: "app.charm.Island.microphone", qos: .userInteractive)
    /// A Bluetooth microphone can take a second or two to send its first sound, so silence shorter than this is normal.
    private static let longestGap = 3.0

    let collector = SampleCollector()
    private let deviceUID: String?
    /// Where Core Audio delivers the sound. Not `queue`: stopping waits for the delivery in progress.
    private let delivery = DispatchQueue(label: "app.charm.Island.microphone.delivery", qos: .userInteractive)
    private let sampleRate = OSAllocatedUnfairLock(initialState: 0.0)
    private var device = AudioDeviceID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var isClosed = false
    /// How much had been heard when it last grew, and when that was.
    private var heard = (samples: 0, at: 0.0)

    /// Opens the microphone with this Core Audio UID, or the system default when it's nil or not connected.
    init(deviceUID: String?) throws {
        self.deviceUID = deviceUID
        try open()
        checkLater()
    }

    func close() {
        isClosed = true
        shut()
    }

    private func open() throws {
        guard let device = deviceUID.flatMap(CoreAudioInputs.device(uid:)) ?? CoreAudioInputs.systemDefault(),
              let rate = CoreAudioInputs.sampleRate(of: device) else { throw RecordingError.noInput }
        self.device = device
        sampleRate.withLock { $0 = rate }
        var status = AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, delivery) { [collector, sampleRate] _, input, _, _, _ in
            if let buffer = CoreAudioInputs.mono(input, sampleRate: sampleRate.withLock { $0 }) { collector.append(buffer) }
        }
        if status == noErr { status = AudioDeviceStart(device, ioProc) }
        guard status == noErr else {
            log.error("the microphone didn't open (\(status, privacy: .public))")
            shut()
            throw RecordingError.noInput
        }
        // Opening a Bluetooth headset's microphone can change its rate, and take a while.
        sampleRate.withLock { $0 = CoreAudioInputs.sampleRate(of: device) ?? rate }
        heard = (collector.count, ProcessInfo.processInfo.systemUptime)
    }

    private func shut() {
        if let ioProc {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
        }
        ioProc = nil
    }

    private func checkLater() {
        Self.queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.check() }
    }

    /// Keeps a recording from sitting there hearing nothing: a microphone that was unplugged or has gone quiet is
    /// opened again, or the system default in its place. What was heard so far stays.
    private func check() {
        guard !isClosed else { return }
        defer { checkLater() }
        let now = ProcessInfo.processInfo.systemUptime
        let samples = collector.count
        if samples != heard.samples { heard = (samples, now) }
        if ioProc != nil, now - heard.at < Self.longestGap, let rate = CoreAudioInputs.sampleRate(of: device) {
            // Another app can change the rate while it's open.
            sampleRate.withLock { $0 = rate }
            return
        }
        log.error("the microphone stopped sending sound; opening it again")
        shut()
        try? open()
    }
}

/// Collects microphone buffers, off the main thread, converted to what the speech model reads.
private final class SampleCollector: @unchecked Sendable {
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let lock = OSAllocatedUnfairLock()
    private var converter: AVAudioConverter?
    private var collected: [Float] = []
    private var latestRMS = 0.0

    /// RMS of the latest buffer, for the glow.
    var level: Double { lock.withLock { latestRMS } }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            if let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 {
                var rms: Float = 0
                vDSP_rmsqv(channel, 1, &rms, vDSP_Length(buffer.frameLength))
                latestRMS = Double(rms)
            }
            if converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: Self.format)
            }
            guard let converter else { return }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.format.sampleRate / buffer.format.sampleRate) + 64
            guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return }
            var supplied = false
            converter.convert(to: output, error: nil) { _, status in
                if supplied {
                    status.pointee = .noDataNow
                    return nil
                }
                supplied = true
                status.pointee = .haveData
                return buffer
            }
            if let channel = output.floatChannelData?[0] {
                collected.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
            }
        }
    }

    var count: Int { lock.withLock { collected.count } }

    func samples(from start: Int = 0) -> [Float] {
        lock.withLock { start < collected.count ? Array(collected[start...]) : [] }
    }
}

/// The Core Audio devices that have an input stream, and what comes out of one.
enum CoreAudioInputs {
    static func all() -> [AudioInput] {
        deviceIDs().compactMap { id in
            guard hasInput(id), let uid = string(kAudioDevicePropertyDeviceUID, of: id),
                  let name = string(kAudioObjectPropertyName, of: id) else { return nil }
            return AudioInput(uid: uid, name: name)
        }
    }

    static func device(uid: String) -> AudioDeviceID? {
        deviceIDs().first { hasInput($0) && string(kAudioDevicePropertyDeviceUID, of: $0) == uid }
    }

    static func systemDefault() -> AudioDeviceID? {
        let device: AudioDeviceID? = number(kAudioHardwarePropertyDefaultInputDevice, of: AudioObjectID(kAudioObjectSystemObject), initial: 0)
        return device == AudioDeviceID(kAudioObjectUnknown) ? nil : device
    }

    /// nil once the device is gone.
    static func sampleRate(of id: AudioDeviceID) -> Double? {
        number(kAudioDevicePropertyNominalSampleRate, of: id, initial: 0.0).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Every channel of every stream, averaged into one. Core Audio hands them over as interleaved 32-bit floats
    /// whatever the hardware uses.
    static func mono(_ list: UnsafePointer<AudioBufferList>, sampleRate: Double) -> AVAudioPCMBuffer? {
        let streams = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            .filter { $0.mData != nil && $0.mNumberChannels > 0 }
        guard let frames = streams.map({ Int($0.mDataByteSize) / (MemoryLayout<Float>.size * Int($0.mNumberChannels)) }).min(), frames > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
              let mono = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        let length = vDSP_Length(frames)
        vDSP_vclr(mono, 1, length)
        var channels: Float = 0
        for stream in streams {
            guard let samples = stream.mData?.assumingMemoryBound(to: Float.self) else { continue }
            for channel in 0..<Int(stream.mNumberChannels) {
                vDSP_vadd(samples + channel, vDSP_Stride(stream.mNumberChannels), mono, 1, mono, 1, length)
                channels += 1
            }
        }
        vDSP_vsdiv(mono, 1, &channels, mono, 1, length)
        return buffer
    }

    private static func number<Value>(_ selector: AudioObjectPropertySelector, of id: AudioObjectID, initial: Value) -> Value? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<Value>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private static func hasInput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                                 mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    private static func string(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0) }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Stands in for the microphone: a voice-like level, and a second of silence as the recording.
@MainActor
final class FakeAudioRecorder: AudioRecording {
    var deniesAccess = false
    var beforeStart: () async -> Void = {}
    private var startedAt: Date?

    var inputDeviceUID: String?
    var inputs = [AudioInput(uid: "fake-builtin", name: "MacBook Pro Microphone"), AudioInput(uid: "fake-usb", name: "USB Microphone")]

    func availableInputs() -> [AudioInput] { inputs }

    var level: Double {
        guard let startedAt else { return 0 }
        let t = Date().timeIntervalSince(startedAt)
        return 0.08 + 0.06 * abs(sin(t * 5.3)) * abs(sin(t * 1.7))
    }

    func start(while shouldRecord: () -> Bool) async throws -> Bool {
        await beforeStart()
        if deniesAccess { throw RecordingError.denied }
        guard shouldRecord() else { return false }
        startedAt = .now
        return true
    }

    /// The fake hears a quiet hum for as long as it has been recording.
    func samples(from start: Int) -> [Float] {
        guard let startedAt else { return [] }
        let heard = max(CohereTranscriber.sampleRate, Int(Date().timeIntervalSince(startedAt) * Double(CohereTranscriber.sampleRate)))
        return [Float](repeating: 0.01, count: max(0, heard - start))
    }

    func stop() -> [Float] {
        defer { startedAt = nil }
        return samples(from: 0)
    }
}
