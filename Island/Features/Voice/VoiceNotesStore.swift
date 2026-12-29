import Foundation
import Observation

/// One transcribed recording. Only the text is kept; the audio is thrown away once it has been read.
struct VoiceNote: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let text: String
}

/// Voice notes: record from the microphone, transcribe on this Mac as the user speaks, keep the text.
///
/// While recording, the audio heard so far is transcribed again every `livePeriod`, so the text follows the voice.
/// Once that stretch passes `liveCommit`, it is cut at a pause and its text kept, and only the audio after the cut
/// is transcribed from then on. Stopping transcribes just that last stretch.
///
/// The notes live in one JSON file in `directory`. Tests and demos are handed a throwaway folder.
@MainActor
@Observable
final class VoiceNotesStore {
    enum Phase: Equatable {
        case idle
        /// Waiting for the microphone (and, the first time, for the user to allow it).
        case starting
        case recording(since: Date)
        case transcribing
    }

    /// Whether the model is on disk.
    enum ModelState: Equatable {
        case missing
        case downloading(Double)
        case ready
        case failed(String)
    }

    /// Whether the model is in memory.
    enum RuntimeState: Equatable {
        case unloaded
        case loading(since: Date)
        case loaded(ModelLoad)
        case failed(String)
    }

    enum Problem: Equatable {
        case microphoneDenied
        case nothingHeard
        /// The keys were let go before the microphone was open, so there is nothing to transcribe.
        case releasedEarly
        case transcriptionFailed(String)
    }

    private(set) var phase: Phase = .idle
    private(set) var model: ModelState
    private(set) var runtime: RuntimeState = .unloaded
    private(set) var notes: [VoiceNote] = []
    /// The note that has just been written, and when, so its row can catch the light once as it lands.
    @ObservationIgnored private var lastKept: (id: UUID, at: Date)?
    static let freshFor: TimeInterval = 4

    /// True for a few seconds after `note` is written. Never for a note read back from disk.
    func isFresh(_ note: VoiceNote, at now: Date = .now) -> Bool {
        guard let lastKept, lastKept.id == note.id else { return false }
        return now.timeIntervalSince(lastKept.at) < Self.freshFor
    }
    /// What went wrong with the last recording, shown until the next one starts.
    private(set) var problem: Problem?
    /// The words so far, while recording and transcribing.
    private(set) var liveText = ""
    /// 0…1 while the end of a recording is being transcribed.
    private(set) var progress: Double?
    /// True while a recording the shortcut started goes on with its keys let go, until the shortcut is pressed
    /// again: hands-free. It ends like any other recording, and at `longestRecording` at the latest.
    private(set) var isHandsFree = false
    /// Copy each finished transcript, never partial results. Remember the choice across launches.
    var autoCopiesNotes: Bool {
        didSet { preferences.voiceAutoCopy = autoCopiesNotes }
    }
    /// Paste each finished transcript into the app in front (it goes through the clipboard). Off until chosen.
    var autoPastesNotes: Bool {
        didSet { preferences.voiceAutoPaste = autoPastesNotes }
    }
    /// The microphone to record from, by Core Audio UID; nil follows the system default.
    var inputDeviceUID: String? {
        didSet {
            preferences.voiceInputDevice = inputDeviceUID
            recorder.inputDeviceUID = inputDeviceUID
        }
    }

    let recorder: AudioRecording
    let directory: URL
    private let transcriber: SpeechTranscribing
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let clipboard: VoiceClipboardWriting
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var heldRecord: UUID? {
        // However a held recording ends, it is no longer hands-free.
        didSet { if heldRecord == nil, isHandsFree { isHandsFree = false } }
    }
    /// The held recording whose microphone is still opening.
    @ObservationIgnored private var startingHold: UUID?
    /// Voice should come into view: the microphone is opening, recording has begun, or the final pass has.
    @ObservationIgnored var onTranscriptionBegan: () -> Void = {}
    /// The microphone couldn't start, so the problem needs showing.
    @ObservationIgnored var onRecordingFailed: () -> Void = {}
    /// Text of the stretches already cut off, and how many samples they covered.
    @ObservationIgnored private var committed: [String] = []
    @ObservationIgnored private var committedSamples = 0

    /// A forgotten recording stops itself, so the microphone is never left open for hours.
    @ObservationIgnored var longestRecording: Duration = .seconds(15 * 60)
    @ObservationIgnored var livePeriod: Duration = .milliseconds(1_500)
    @ObservationIgnored var liveCommit = 25 * CohereTranscriber.sampleRate

    init(directory: URL, recorder: AudioRecording, transcriber: SpeechTranscribing, preferences: Preferences, clipboard: VoiceClipboardWriting) {
        self.directory = directory
        self.recorder = recorder
        self.transcriber = transcriber
        self.preferences = preferences
        self.clipboard = clipboard
        autoCopiesNotes = preferences.voiceAutoCopy
        autoPastesNotes = preferences.voiceAutoPaste
        inputDeviceUID = preferences.voiceInputDevice
        recorder.inputDeviceUID = preferences.voiceInputDevice
        model = transcriber.isInstalled() ? .ready : .missing
    }

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    private var file: URL { directory.appendingPathComponent("notes.json") }

    func reload() {
        notes = (try? JSONDecoder().decode([VoiceNote].self, from: Data(contentsOf: file))) ?? []
    }

    // MARK: Recording

    func record() async { await record(heldBy: nil) }

    /// Records for as long as Return on Record, or the user's enabled push-to-talk shortcut, is held.
    func holdRecord() {
        guard model == .ready, heldRecord == nil else { return }
        // An earlier press was let go while its microphone was still opening: this one takes it over.
        if phase == .starting, let startingHold {
            heldRecord = startingHold
            problem = nil
            return
        }
        guard phase == .idle || phase == .transcribing else { return }
        let id = UUID()
        heldRecord = id
        // The last note is still being written: `stop()` starts this recording as soon as it's done.
        guard phase == .idle else { return }
        Task { [weak self] in await self?.record(heldBy: id) }
    }

    func releaseRecord() {
        guard heldRecord != nil else { return }
        heldRecord = nil
        if phase == .starting || phase == .transcribing { problem = .releasedEarly }
        if case .recording(let since) = phase {
            Task { [weak self] in
                guard let self, self.phase == .recording(since: since) else { return }
                await self.stop()
            }
        }
    }

    /// The shortcut was tapped twice: the recording it started goes on after its keys are let go, until
    /// `releaseRecord()`. Nothing else about the recording changes.
    func latchHeldRecord() {
        guard heldRecord != nil else { return }
        isHandsFree = true
    }

    /// Another key interrupted a push-to-talk chord: keep nothing.
    func cancelHeldRecord() {
        guard heldRecord != nil else { return }
        heldRecord = nil
        // Still starting: the start sees the hold is gone and doesn't open the mic.
        discard()
    }

    private func record(heldBy id: UUID?) async {
        guard phase == .idle, model == .ready, id == nil || id == heldRecord else { return }
        problem = nil
        liveText = ""
        committed = []
        committedSamples = 0
        phase = .starting
        startingHold = id
        defer { startingHold = nil }
        onTranscriptionBegan()
        do {
            let started = try await recorder.start(while: { id == nil || id == heldRecord })
            guard started, id == nil || id == heldRecord else {
                if started { _ = recorder.stop() }
                phase = .idle
                return
            }
        } catch {
            phase = .idle
            // The hold has nothing left to end.
            if id == heldRecord { heldRecord = nil }
            problem = error as? RecordingError == .denied ? .microphoneDenied : .transcriptionFailed(error.localizedDescription)
            onRecordingFailed()
            return
        }
        phase = .recording(since: .now)
        onTranscriptionBegan()
        liveTask = Task { [weak self] in
            await self?.loadModel()
            while let self, self.isRecording, !Task.isCancelled {
                await self.transcribeLive()
                try? await Task.sleep(for: self.livePeriod)
            }
        }
        limitTask = Task { [weak self, longestRecording] in
            try? await Task.sleep(for: longestRecording)
            guard !Task.isCancelled else { return }
            await self?.stop()
        }
    }

    /// One live pass: cuts off a long stretch at a pause if needed, then transcribes what's left.
    private func transcribeLive() async {
        guard case .loaded = runtime else { return }
        var tail = recorder.samples(from: committedSamples)
        guard tail.count >= CohereTranscriber.sampleRate / 2 else { return }
        if tail.count > liveCommit, let first = CohereTranscriber.windows(of: tail, longest: liveCommit).first {
            guard let text = try? await transcriber.transcribe(Array(first)) else { return }
            committed.append(text)
            committedSamples += first.count
            tail = Array(tail[first.count...])
        }
        guard let text = try? await transcriber.transcribe(tail), isRecording else { return }
        liveText = joined(committed + [text])
    }

    /// Stops recording, finishes the transcript, and keeps the note at the top of the list.
    func stop() async {
        guard isRecording else { return }
        heldRecord = nil
        limitTask?.cancel()
        liveTask?.cancel()
        phase = .transcribing
        let samples = recorder.stop()
        onTranscriptionBegan()
        progress = 0
        // End mic capture immediately. Wait for any live pass before applying its last committed cut.
        await liveTask?.value
        let tail = Array(samples.dropFirst(committedSamples))
        defer {
            phase = .idle
            progress = nil
            // The shortcut was pressed again meanwhile, and is still held.
            if let heldRecord { Task { [weak self] in await self?.record(heldBy: heldRecord) } }
        }
        await loadModel()
        do {
            let committed = self.committed
            let last = try await transcriber.transcribe(tail) { [weak self] step in
                Task { @MainActor in
                    guard let self, self.phase == .transcribing else { return }
                    self.progress = step.fraction
                    self.liveText = self.joined(committed + [step.text])
                }
            }
            let text = joined(committed + [last])
            liveText = text
            guard !text.isEmpty else {
                problem = .nothingHeard
                return
            }
            let note = VoiceNote(id: UUID(), date: .now, text: text)
            lastKept = (note.id, note.date)
            notes.insert(note, at: 0)
            save()
            if autoCopiesNotes || autoPastesNotes, copy(note), autoPastesNotes { clipboard.paste() }
        } catch {
            problem = .transcriptionFailed(error.localizedDescription)
        }
    }

    /// Stops without transcribing.
    func discard() {
        guard isRecording else { return }
        heldRecord = nil
        limitTask?.cancel()
        liveTask?.cancel()
        _ = recorder.stop()
        liveText = ""
        phase = .idle
    }

    @discardableResult
    func copy(_ note: VoiceNote) -> Bool {
        clipboard.write(note.text)
    }

    func remove(_ note: VoiceNote) {
        notes.removeAll { $0.id == note.id }
        save()
    }

    func dismissProblem() {
        problem = nil
    }

    private func joined(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: Model in memory

    /// Loads the model if it isn't loaded. Calls while it loads wait for the same load.
    func loadModel() async {
        guard model == .ready else { return }
        if case .loaded = runtime { return }
        if let loadTask { return await loadTask.value }
        runtime = .loading(since: .now)
        let task = Task { [transcriber] in
            do {
                runtime = .loaded(try await transcriber.load())
            } catch {
                runtime = .failed(error.localizedDescription)
            }
        }
        loadTask = task
        await task.value
        loadTask = nil
    }

    /// Frees the model's memory. Not while it's needed.
    func unloadModel() async {
        guard case .loaded = runtime, phase == .idle else { return }
        await transcriber.unload()
        runtime = .unloaded
    }

    // MARK: Model on disk

    func installModel() {
        guard installTask == nil, model != .ready else { return }
        model = .downloading(0)
        installTask = Task { [weak self, transcriber] in
            do {
                try await transcriber.install { fraction in
                    Task { @MainActor in
                        if case .downloading = self?.model { self?.model = .downloading(fraction) }
                    }
                }
                self?.model = .ready
            } catch is CancellationError {
                self?.model = .missing
            } catch let error as URLError where error.code == .cancelled {
                self?.model = .missing
            } catch {
                self?.model = .failed(error.localizedDescription)
            }
            self?.installTask = nil
        }
    }

    func cancelInstall() {
        installTask?.cancel()
    }

    // MARK: Persistence

    private func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(notes).write(to: file, options: .atomic)
        } catch {
            problem = .transcriptionFailed("The note couldn't be saved: \(error.localizedDescription)")
        }
    }

    // MARK: Demos and screenshots

    func seed(_ notes: [VoiceNote], runtime: RuntimeState = .unloaded) {
        self.notes = notes
        self.runtime = runtime
    }

    /// The recording state, with words already heard, without a microphone or a live loop.
    func seedRecording(since date: Date, liveText: String, handsFree: Bool = false) async {
        try? await recorder.start()
        phase = .recording(since: date)
        self.liveText = liveText
        isHandsFree = handsFree
    }

    /// The end of a recording being transcribed.
    func seedTranscribing(liveText: String, progress: Double) {
        phase = .transcribing
        self.liveText = liveText
        self.progress = progress
    }
}
