import CoreAudio
import Foundation
import os

private let log = Logger(subsystem: "app.charm.Island", category: "spotify-audio")
private let unknownObject = AudioObjectID(kAudioObjectUnknown)

/// Hears Spotify through a Core Audio process tap (macOS 14.2 and later): a private tap on Spotify's own processes,
/// read through a private aggregate device. Spotify plays on as it was. Nothing is muted or rerouted, no other
/// app's sound is included, and the samples go no further than the ring below.
///
/// macOS has no call that says whether System Audio Recording was allowed. A refused tap starts, runs and
/// delivers silence, exactly as a quiet Spotify does.
final class ProcessTapSpotifyAudio: SpotifyAudioTapping, @unchecked Sendable {
    /// The first start blocks until macOS's permission prompt is answered, so setting up and tearing down happen
    /// here and never on the main thread.
    private let queue = DispatchQueue(label: "app.charm.Island.spotify-audio", qos: .userInitiated)
    private let ring = SampleRing()
    // The rest is touched only on `queue`.
    private var tap = unknownObject
    private var device = unknownObject
    private var ioProc: AudioDeviceIOProcID?
    private var lastFailure: String?

    func start() { queue.async { self.open() } }
    func stop() { queue.async { self.close() } }
    func latest(_ count: Int) -> (samples: [Float], sampleRate: Double)? { ring.latest(count) }

    private func open() {
        guard device == unknownObject else { return }
        do {
            let processes = Self.spotifyProcesses()
            // Spotify has no Core Audio object until it first plays something.
            guard !processes.isEmpty else { throw TapFailure(message: "Spotify hasn't opened an audio device") }
            let description = CATapDescription(monoMixdownOfProcesses: processes)
            description.name = "Charm Notch"
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try check(AudioHardwareCreateProcessTap(description, &tap), "create the tap")

            var format = AudioStreamBasicDescription()
            try check(read(kAudioTapPropertyFormat, of: tap, into: &format), "read the tap's format")
            guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mBitsPerChannel == 32 else { throw TapFailure(message: "the tap isn't 32-bit float") }

            // No output device inside it, so it doesn't care which speakers or headphones are in use.
            let composition: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Charm Notch",
                // A new one each time: a device isn't gone the moment it's destroyed, and a reused UID could collide.
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString]],
            ]
            try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &device), "create the device")
            // The device's rate is the one the samples arrive at.
            var rate = 0.0
            if read(kAudioDevicePropertyNominalSampleRate, of: device, into: &rate) != noErr || rate <= 0 { rate = format.mSampleRate }
            ring.reset(sampleRate: rate)

            // With no queue the block runs on Core Audio's IO thread, where it only copies into the ring.
            try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, nil) { [ring] _, input, _, _, _ in ring.write(input) }, "create the IOProc")
            try check(AudioDeviceStart(device, ioProc), "start the device")
            lastFailure = nil
            log.info("listening to Spotify at \(rate, privacy: .public) Hz")
        } catch {
            close()
            // Asked again on every reading of Spotify's state, so the same failure is logged once.
            let message = (error as? TapFailure)?.message ?? "\(error)"
            if message != lastFailure { log.error("not listening to Spotify: \(message, privacy: .public)") }
            lastFailure = message
        }
    }

    private func close() {
        if let ioProc {
            AudioDeviceStop(device, ioProc)
            AudioDeviceDestroyIOProcID(device, ioProc)
        }
        if device != unknownObject { AudioHardwareDestroyAggregateDevice(device) }
        if tap != unknownObject { AudioHardwareDestroyProcessTap(tap) }
        ioProc = nil
        device = unknownObject
        tap = unknownObject
        ring.reset(sampleRate: 0)
    }

    /// Core Audio's objects for Spotify's processes: the app, and any helper of its.
    private static func spotifyProcesses() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return [] }
        let spotify = AppleScriptSpotifyController.bundleIdentifier
        return objects.filter { object in
            var bundle: Unmanaged<CFString>?
            guard read(kAudioProcessPropertyBundleID, of: object, into: &bundle) == noErr,
                  let identifier = bundle?.takeRetainedValue() as String? else { return false }
            return identifier == spotify || identifier.hasPrefix(spotify + ".")
        }
    }
}

private struct TapFailure: Error {
    let message: String
}

private func check(_ status: OSStatus, _ step: String) throws {
    guard status == noErr else { throw TapFailure(message: "couldn't \(step) (\(status))") }
}

private func read<Value>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, into value: inout Value) -> OSStatus {
    var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<Value>.size)
    return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
}

/// The newest samples from the tap. Core Audio's IO thread writes and the main thread reads, so it is one fixed
/// block of memory behind a lock that is only ever held for a copy.
private final class SampleRing: @unchecked Sendable {
    /// A power of two, and at least the analyser's window.
    private static let capacity = 4096
    private let lock = OSAllocatedUnfairLock()
    private let storage = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    private var written = 0
    private var sampleRate = 0.0

    init() { storage.initialize(repeating: 0, count: Self.capacity) }
    deinit { storage.deallocate() }

    /// Empties it. A rate of zero means nothing is being heard.
    func reset(sampleRate: Double) {
        lock.withLockUnchecked {
            storage.update(repeating: 0, count: Self.capacity)
            written = 0
            self.sampleRate = sampleRate
        }
    }

    /// Keeps the first channel of the first buffer. The tap mixes Spotify down to mono, so that is all of it.
    func write(_ list: UnsafePointer<AudioBufferList>) {
        let buffer = list.pointee.mBuffers
        guard list.pointee.mNumberBuffers > 0, buffer.mNumberChannels > 0, let data = buffer.mData else { return }
        let channels = Int(buffer.mNumberChannels)
        let frames = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * channels)
        let samples = data.assumingMemoryBound(to: Float.self)
        lock.withLockUnchecked {
            for frame in 0..<frames {
                storage[(written + frame) & (Self.capacity - 1)] = samples[frame * channels]
            }
            written += frames
        }
    }

    func latest(_ count: Int) -> (samples: [Float], sampleRate: Double)? {
        lock.withLockUnchecked {
            guard sampleRate > 0, written > 0, count <= Self.capacity else { return nil }
            // Before the ring has filled, the oldest places still hold the silence it was reset to.
            let samples = (0..<count).map { storage[(written - count + $0) & (Self.capacity - 1)] }
            return (samples, sampleRate)
        }
    }
}
