import AVFoundation
import Accelerate
import CoreAudio
import VoiceGlowKit
import os

/// The microphone. The real one shares VoiceGlowKit's meter, so the glow and the recording hear the same input.
@MainActor
protocol AudioRecording: AnyObject {
    /// Set while recording from a real microphone; the glow reads its level and voice bands from it.
    var meter: VoiceMeter? { get }
    /// The input level, 0…1, for a glow without a meter.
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
}

struct AudioInput: Identifiable, Hashable {
    let uid: String
    let name: String
    var id: String { uid }
}

/// Records through `VoiceMeter`, resampling each buffer to 16 kHz mono as it arrives.
///
/// `VoiceMeter` only opens the system default input, so a chosen microphone gets its own `AVAudioEngine`. The glow
/// then follows `level` alone, without the meter's voice bands.
@MainActor
final class MicrophoneRecorder: AudioRecording {
    private let voiceMeter = VoiceMeter()
    private var collector: SampleCollector?
    private var handler: UUID?
    private var engine: AVAudioEngine?
    var inputDeviceUID: String?

    var meter: VoiceMeter? { voiceMeter }
    var level: Double { engine == nil ? voiceMeter.currentRMS() : collector?.level ?? 0 }

    func availableInputs() -> [AudioInput] { CoreAudioInputs.all() }

    func start(while shouldRecord: () -> Bool) async throws -> Bool {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw RecordingError.denied }
        }
        guard shouldRecord() else { return false }
        let collector = SampleCollector()
        self.collector = collector
        if let device = inputDeviceUID.flatMap(CoreAudioInputs.device(uid:)) {
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                _ = stop()
                throw RecordingError.denied
            }
            do {
                try startEngine(on: device, feeding: collector)
                if shouldRecord() { return true }
            } catch {
                _ = stop()
                throw error
            }
            _ = stop()
            return false
        }
        handler = voiceMeter.addBufferHandler { collector.append($0) }
        do {
            try await voiceMeter.start()
            if shouldRecord() { return true }
            _ = stop()
            return false
        } catch {
            _ = stop()
            if case VoiceMeter.MeterError.permissionDenied = error { throw RecordingError.denied }
            throw error
        }
    }

    func samples(from start: Int) -> [Float] {
        collector?.samples(from: start) ?? []
    }

    private func startEngine(on device: AudioDeviceID, feeding collector: SampleCollector) throws {
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        var device = device
        guard let unit = input.audioUnit else { throw VoiceMeter.MeterError.noInput }
        let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                          &device, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceMeter.MeterError.noInput }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in collector.append(buffer) }
        try engine.start()
    }

    func stop() -> [Float] {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        voiceMeter.stop()
        if let handler { voiceMeter.removeBufferHandler(handler) }
        handler = nil
        defer { collector = nil }
        return collector?.samples() ?? []
    }
}

/// Collects microphone buffers, off the main thread, converted to what the speech model reads.
private final class SampleCollector: @unchecked Sendable {
    private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private let lock = OSAllocatedUnfairLock()
    private var converter: AVAudioConverter?
    private var collected: [Float] = []
    private var latestRMS = 0.0

    /// RMS of the latest buffer, for the glow when there is no `VoiceMeter`.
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

    var meter: VoiceMeter? { nil }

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
