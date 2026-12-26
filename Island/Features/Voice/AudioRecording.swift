import AVFoundation
import Accelerate
import CoreAudio
import os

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

enum RecordingError: Error {
    case denied
    case noInput
}

struct AudioInput: Identifiable, Hashable {
    let uid: String
    let name: String
    var id: String { uid }
}

/// Records through its own `AVAudioEngine`, resampling each buffer to 16 kHz mono as it arrives.
///
/// Opening a microphone can take seconds, so the engine is opened and closed on `queue`, never the main thread:
/// there it froze the island and made macOS switch off the push-to-talk listener.
@MainActor
final class MicrophoneRecorder: AudioRecording {
    private static let queue = DispatchQueue(label: "app.charm.Island.microphone", qos: .userInteractive)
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
            Self.queue.async { continuation.resume(with: Result { try Capture(deviceUID: uid) }) }
        }
        guard shouldRecord() else {
            Self.queue.async { opened.close() }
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
        Self.queue.async { capture.close() }
        return capture.collector.samples()
    }
}

/// One open microphone. The engine is only ever touched on the recorder's queue.
private final class Capture: @unchecked Sendable {
    let collector = SampleCollector()
    private let engine = AVAudioEngine()

    /// Opens the microphone with this Core Audio UID, or the system default when it's nil or not connected.
    init(deviceUID: String?) throws {
        let input = engine.inputNode
        if var device = deviceUID.flatMap(CoreAudioInputs.device(uid:)) {
            guard let unit = input.audioUnit else { throw RecordingError.noInput }
            let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                              &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecordingError.noInput }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [collector] buffer, _ in collector.append(buffer) }
        try engine.start()
    }

    func close() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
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
                converter?.downmix = true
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

    func samples(from start: Int = 0) -> [Float] {
        lock.withLock { start < collected.count ? Array(collected[start...]) : [] }
    }
}

/// The Core Audio devices that have an input stream.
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
