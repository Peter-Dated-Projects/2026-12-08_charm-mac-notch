import AppKit
import AVFoundation
import Carbon.HIToolbox
import SwiftUI
import XCTest
@testable import Island

/// Voice notes: the store's flow with a fake microphone and model, the transcriber's text and windowing, and,
/// when a downloaded model is pointed to, a real transcription.
@MainActor
final class VoiceTests: XCTestCase {
    private func makeStore(
        installed: Bool = true, directory: URL? = nil, preferences: Preferences? = nil, clipboard: VoiceClipboardWriting? = nil
    ) -> (VoiceNotesStore, FakeAudioRecorder) {
        let recorder = FakeAudioRecorder()
        let store = VoiceNotesStore(
            directory: directory ?? TestSupport.temporaryDirectory(for: self),
            recorder: recorder,
            transcriber: FakeTranscriber(installed: installed),
            preferences: preferences ?? TestSupport.preferences(for: self),
            clipboard: clipboard ?? FakeVoiceClipboard()
        )
        return (store, recorder)
    }

    // MARK: Composition

    func testTestLaunchesUseFakeVoiceServices() throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        XCTAssertTrue(environment.recorder is FakeAudioRecorder)
        XCTAssertTrue(environment.transcriber is FakeTranscriber)
        XCTAssertTrue(environment.voiceClipboard is FakeVoiceClipboard)
        XCTAssertTrue(environment.shortcutRegistrar is FakeGlobalShortcut)
        XCTAssertTrue(environment.voice.directory.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertEqual(LaunchConfiguration(arguments: ["--demo-data"]).demoVoice, .notes)
        XCTAssertEqual(LaunchConfiguration(arguments: ["--demo-data", "--demo-voice=needs-model"]).demoVoice, .needsModel)
    }

    func testARecordingIsTheLiveModuleAndHoldsTheIslandOpen() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-voice=recording", "--demo-timer=running"], for: self)
        await environment.prepare()
        XCTAssertTrue(environment.voice.isRecording)
        XCTAssertEqual(environment.state.liveModule(), .voice, "a recording outranks a running timer")
        XCTAssertTrue(environment.state.holdsOpen())
        environment.voice.discard()
        XCTAssertEqual(environment.state.liveModule(), .timer)
        XCTAssertFalse(environment.state.holdsOpen())
    }

    func testHoldingTheShortcutRecordsAndReleasingTranscribes() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        let caller = try XCTUnwrap(environment.shortcutRegistrar as? FakeGlobalShortcut)
        caller.inputMonitoringAllowed = true  // the default chord uses the listener
        let voice = environment.voice
        environment.voiceShortcuts.start()
        caller.trigger(.pressed)
        XCTAssertEqual(voice.phase, .idle, "the shortcut is opt-in")

        environment.voiceShortcuts.setEnabled(true)
        environment.voiceShortcuts.tapLimit = .milliseconds(40)
        caller.trigger(.pressed)
        caller.trigger(.pressed)  // key repeat
        await TestSupport.waitUntil { voice.isRecording }
        XCTAssertTrue(voice.isRecording)
        // Voice is shown once the press has lasted longer than a tap.
        await TestSupport.waitUntil { environment.state.isExpanded }
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .voice)
        XCTAssertFalse(environment.state.isPinned, "focus stays in the app the user is typing in")

        caller.trigger(.released)
        await TestSupport.waitUntil { voice.phase == .idle }
        XCTAssertTrue(environment.recorder.samples(from: 0).isEmpty, "the mic is off once released")
        XCTAssertEqual(voice.notes.map(\.text), [FakeTranscriber.sentence])
        XCTAssertFalse(voice.isHandsFree)
    }

    /// The notice that macOS switched the listener off isn't a key event; treating it as one raised, and the
    /// shortcut stayed dead.
    func testTheTapSwitchedOffNoticeIsNotReadAsAnEvent() throws {
        let event = try XCTUnwrap(CGEvent(source: nil))
        for type in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            event.type = type
            XCTAssertGreaterThan(ChordListener.time(of: event, type: type), 0)
        }
    }

    func testAPressWhileTheMicrophoneIsStillOpeningIsNotLost() async {
        let (store, recorder) = makeStore()
        var opened: CheckedContinuation<Void, Never>?
        var shown = 0
        recorder.beforeStart = { await withCheckedContinuation { opened = $0 } }
        store.onTranscriptionBegan = { shown += 1 }

        store.holdRecord()
        await TestSupport.waitUntil { opened != nil }
        XCTAssertEqual(store.phase, .starting)
        XCTAssertEqual(shown, 1, "Voice comes into view without waiting for the microphone")
        store.releaseRecord()
        XCTAssertEqual(store.problem, .releasedEarly)

        store.holdRecord()
        XCTAssertNil(store.problem)
        opened?.resume()
        await TestSupport.waitUntil { store.isRecording }
        XCTAssertTrue(store.isRecording, "the second press takes over the microphone the first asked for")
        store.discard()
    }

    func testAPressWhileTheLastNoteIsBeingWrittenRecordsOnceItIsDone() async {
        let (store, _) = makeStore()
        await store.record()
        store.onTranscriptionBegan = { if store.phase == .transcribing { store.holdRecord() } }
        await store.stop()
        await TestSupport.waitUntil { store.isRecording }
        XCTAssertTrue(store.isRecording, "the press isn't dropped")
        XCTAssertEqual(store.notes.count, 1, "and the note it waited for is kept")

        // Let go again before the note is done: nothing records, and Voice says why.
        store.onTranscriptionBegan = {
            guard store.phase == .transcribing else { return }
            store.holdRecord()
            store.releaseRecord()
        }
        await store.stop()
        XCTAssertEqual(store.phase, .idle)
        XCTAssertEqual(store.problem, .releasedEarly)
    }

    func testAMicrophonesChannelsAndStreamsAreAveragedIntoOne() throws {
        // A stereo stream and a mono one, two frames each, as Core Audio hands them over.
        var stereo: [Float] = [0.1, 0.2, 0.4, 0.5]
        var single: [Float] = [0.3, 0.9]
        let list = AudioBufferList.allocate(maximumBuffers: 2)
        defer { free(list.unsafeMutablePointer) }
        try stereo.withUnsafeMutableBytes { stereo in
            try single.withUnsafeMutableBytes { single in
                list[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(stereo.count), mData: stereo.baseAddress)
                list[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(single.count), mData: single.baseAddress)
                let buffer = try XCTUnwrap(CoreAudioInputs.mono(list.unsafePointer, sampleRate: 44_100))
                XCTAssertEqual(buffer.frameLength, 2)
                XCTAssertEqual(buffer.format.sampleRate, 44_100)
                let samples = try XCTUnwrap(buffer.floatChannelData?[0])
                XCTAssertEqual(samples[0], 0.2, accuracy: 0.0001)
                XCTAssertEqual(samples[1], 0.6, accuracy: 0.0001)
            }
        }
    }

    /// Opt-in, because it opens this Mac's real microphone: `TEST_RUNNER_REAL_MICROPHONE=1 ./frieren.sh test unit`.
    /// Also checks the main thread keeps running while the microphone opens. The audio is thrown away.
    func testTheRealMicrophoneOpensOffTheMainThreadAndRecords() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["REAL_MICROPHONE"] != nil)
        try XCTSkipUnless(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        let recorder = MicrophoneRecorder()
        // The system default, the built-in microphone by name, then the default again after a close.
        for uid in [nil, "BuiltInMicrophoneDevice", nil] {
            recorder.inputDeviceUID = uid
            var longestStall = 0.0
            let ticker = Task { @MainActor in
                var last = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                    let now = ProcessInfo.processInfo.systemUptime
                    longestStall = max(longestStall, now - last)
                    last = now
                }
            }
            let asked = ProcessInfo.processInfo.systemUptime
            let started = try await recorder.start(while: { true })
            let opening = ProcessInfo.processInfo.systemUptime - asked
            try await Task.sleep(for: .seconds(1))
            ticker.cancel()
            let samples = recorder.stop()
            print("microphone \(uid ?? "default"): opened in \(opening) s, longest main-thread stall \(longestStall) s, \(samples.count) samples")
            XCTAssertTrue(started)
            XCTAssertGreaterThan(samples.count, CohereTranscriber.sampleRate / 2)
            XCTAssertLessThan(longestStall, 0.2)
        }
    }

    // MARK: Hands-free

    /// An environment with the shortcut on, and the shortcut's caller.
    private func handsFreeEnvironment(_ arguments: String...) throws -> (AppEnvironment, FakeGlobalShortcut) {
        let environment = try TestSupport.environment(["--ui-testing"] + arguments, for: self)
        let caller = try XCTUnwrap(environment.shortcutRegistrar as? FakeGlobalShortcut)
        caller.inputMonitoringAllowed = true  // the default chord uses the listener
        environment.voiceShortcuts.setEnabled(true)
        // Long enough that a slow test machine can't turn the second tap into a new press.
        environment.voiceShortcuts.doubleTapWindow = .seconds(5)
        return (environment, caller)
    }

    private func tap(_ caller: FakeGlobalShortcut) {
        caller.trigger(.pressed)
        caller.trigger(.released)
    }

    func testTappingTheShortcutTwiceRecordsHandsFreeUntilItIsPressedAgain() async throws {
        let (environment, caller) = try handsFreeEnvironment()
        let voice = environment.voice
        XCTAssertTrue(environment.voiceShortcuts.handsFree, "on until it is switched off")

        tap(caller)
        await TestSupport.waitUntil { voice.isRecording }
        XCTAssertTrue(voice.isRecording, "the microphone opened with the first tap, so nothing said is lost")
        XCTAssertFalse(environment.state.isExpanded, "one tap may be a slip, so nothing is shown for it yet")
        XCTAssertFalse(voice.isHandsFree)

        caller.trigger(.pressed)
        XCTAssertTrue(voice.isHandsFree)
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .voice)
        XCTAssertFalse(environment.state.isPinned, "focus stays in the app the user is typing in")
        caller.trigger(.released)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(voice.isRecording, "it goes on with the keys let go")
        XCTAssertTrue(environment.state.holdsOpen())

        // The shortcut's keys used together with another key are not a press of the shortcut.
        caller.trigger(.pressed)
        caller.trigger(.cancelled)
        XCTAssertTrue(voice.isRecording)
        XCTAssertTrue(voice.isHandsFree)

        caller.trigger(.pressed)
        XCTAssertTrue(voice.isRecording, "it ends when the press is let go, so a chord can still be told apart")
        caller.trigger(.released)
        await TestSupport.waitUntil { voice.phase == .idle }
        XCTAssertEqual(voice.notes.map(\.text), [FakeTranscriber.sentence])
        XCTAssertFalse(voice.isHandsFree)
        XCTAssertTrue(environment.recorder.samples(from: 0).isEmpty, "the mic is off")
    }

    /// Opening the microphone holds up the main thread, so the first tap's release is handled long after it happened.
    func testADoubleTapStillLatchesWhenTheAppIsBusyOpeningTheMicrophone() async throws {
        let (environment, caller) = try handsFreeEnvironment()
        let voice = environment.voice
        let pressed = ProcessInfo.processInfo.systemUptime

        caller.trigger(.pressed, at: pressed)
        await TestSupport.waitUntil { voice.isRecording }
        try await Task.sleep(for: .milliseconds(400))  // past the tap limit, its timer included
        caller.trigger(.released, at: pressed + 0.08)
        caller.trigger(.pressed, at: pressed + 0.2)
        caller.trigger(.released, at: pressed + 0.28)

        XCTAssertTrue(voice.isRecording)
        XCTAssertTrue(voice.isHandsFree)
        voice.discard()
    }

    func testALoneTapKeepsNothingAndShowsNothing() async throws {
        let (environment, caller) = try handsFreeEnvironment()
        let voice = environment.voice
        environment.voiceShortcuts.doubleTapWindow = .milliseconds(80)

        tap(caller)
        XCTAssertTrue(environment.voiceShortcuts.isUndecided)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(voice.phase, .idle, "no second tap came, so the recording was thrown away")
        XCTAssertTrue(voice.notes.isEmpty)
        XCTAssertNil(voice.problem, "a slip is not an error")
        XCTAssertFalse(environment.state.isExpanded)
        XCTAssertTrue(environment.recorder.samples(from: 0).isEmpty, "the mic is off")
        XCTAssertFalse(environment.voiceShortcuts.isUndecided)

        // A second tap that comes too late starts over as a first one.
        tap(caller)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(voice.phase, .idle)
        XCTAssertFalse(voice.isHandsFree)
    }

    func testWithHandsFreeOffATapIsAShortHoldAndVoiceShowsAtOnce() async throws {
        let (environment, caller) = try handsFreeEnvironment()
        let voice = environment.voice
        environment.voiceShortcuts.setHandsFree(false)
        XCTAssertFalse(Preferences(defaults: environment.preferences.defaults).voiceHandsFree, "the choice is kept")

        caller.trigger(.pressed)
        XCTAssertFalse(environment.voiceShortcuts.isUndecided)
        await TestSupport.waitUntil { voice.isRecording }
        XCTAssertTrue(environment.state.isExpanded, "there is no tap to wait for")
        caller.trigger(.released)
        await TestSupport.waitUntil { voice.phase == .idle }
        XCTAssertEqual(voice.notes.count, 1)

        caller.trigger(.pressed)
        await TestSupport.waitUntil { voice.isRecording }
        XCTAssertFalse(voice.isHandsFree, "a second press is only a second press")
        caller.trigger(.released)
        await TestSupport.waitUntil { voice.phase == .idle }
    }

    func testAHandsFreeRecordingEndsWhenTheShortcutGoesAwayAndKeepsWhatWasSaid() async throws {
        for end in ["disabled", "hands-free switched off", "Voice switched off"] {
            let (environment, caller) = try handsFreeEnvironment()
            let voice = environment.voice
            tap(caller)
            await TestSupport.waitUntil { voice.isRecording }
            tap(caller)
            XCTAssertTrue(voice.isHandsFree, end)

            switch end {
            case "disabled": environment.voiceShortcuts.setEnabled(false)
            case "hands-free switched off": environment.voiceShortcuts.setHandsFree(false)
            default: environment.apps.setOn(.voice, false)
            }
            await TestSupport.waitUntil { voice.phase == .idle }
            XCTAssertEqual(voice.notes.count, 1, end)
            XCTAssertFalse(voice.isHandsFree, end)
            XCTAssertTrue(environment.recorder.samples(from: 0).isEmpty, end)
        }
    }

    func testAHandsFreeRecordingStillStopsAtTheTimeLimitAndTheNextPressStartsANewOne() async throws {
        let (environment, caller) = try handsFreeEnvironment()
        let voice = environment.voice
        environment.voiceShortcuts.tapLimit = .milliseconds(40)
        voice.longestRecording = .milliseconds(250)

        caller.trigger(.pressed)
        caller.trigger(.released)
        await TestSupport.waitUntil { voice.isRecording }
        tap(caller)
        XCTAssertTrue(voice.isHandsFree)
        await TestSupport.waitUntil { voice.phase == .idle && voice.notes.count == 1 }
        XCTAssertEqual(voice.notes.count, 1, "a forgotten hands-free recording stops itself like any other")
        XCTAssertFalse(voice.isHandsFree)

        // Stop in the notch, or the limit, ended it without the shortcut. The next press is an ordinary one.
        caller.trigger(.pressed)
        await TestSupport.waitUntil { voice.isRecording }
        XCTAssertTrue(voice.isRecording)
        try await Task.sleep(for: .milliseconds(80))
        caller.trigger(.released)
        await TestSupport.waitUntil { voice.phase == .idle && voice.notes.count == 2 }
        XCTAssertEqual(voice.notes.count, 2)
    }

    func testDiscardingAHandsFreeRecordingInTheNotchEndsHandsFree() async throws {
        let (environment, caller) = try handsFreeEnvironment()
        let voice = environment.voice
        tap(caller)
        await TestSupport.waitUntil { voice.isRecording }
        tap(caller)
        XCTAssertTrue(voice.isHandsFree)
        voice.discard()
        XCTAssertFalse(voice.isHandsFree)
        XCTAssertTrue(voice.notes.isEmpty)
    }

    func testAnInterruptedChordKeepsNothingAndDisablingWhileHeldFinishes() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        let caller = try XCTUnwrap(environment.shortcutRegistrar as? FakeGlobalShortcut)
        caller.inputMonitoringAllowed = true  // the default chord uses the listener
        let voice = environment.voice
        environment.voiceShortcuts.setEnabled(true)

        caller.trigger(.pressed)
        await TestSupport.waitUntil { voice.isRecording }
        caller.trigger(.cancelled)
        XCTAssertEqual(voice.phase, .idle)
        XCTAssertTrue(voice.notes.isEmpty, "Fn used as a modifier for something else isn't a note")

        caller.trigger(.pressed)
        await TestSupport.waitUntil { voice.isRecording }
        environment.voiceShortcuts.setEnabled(false)
        await TestSupport.waitUntil { voice.phase == .idle }
        XCTAssertTrue(environment.recorder.samples(from: 0).isEmpty)
        XCTAssertEqual(voice.notes.count, 1, "turning the shortcut off stops and keeps what was said")
    }

    func testWithoutTheModelThePressShowsVoiceInsteadOfRecording() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-voice=needs-model"], for: self)
        let caller = try XCTUnwrap(environment.shortcutRegistrar as? FakeGlobalShortcut)
        caller.inputMonitoringAllowed = true  // the default chord uses the listener
        environment.voiceShortcuts.setEnabled(true)
        caller.trigger(.pressed)
        XCTAssertEqual(environment.voice.phase, .idle)
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .voice)
        caller.trigger(.released)
    }

    func testChangingShortcutReplacesItAndSavesItUnlessRegistrationFails() {
        let preferences = TestSupport.preferences(for: self)
        let registrar = FakeGlobalShortcut()
        registrar.inputMonitoringAllowed = true
        let settings = VoiceShortcutSettings(preferences: preferences, registrar: registrar)
        let custom = GlobalShortcut(keys: [UInt16(kVK_Control): "", UInt16(kVK_Shift): "", 9: "V"])
        settings.setEnabled(true)
        registrar.rejectsRegistration = true
        settings.setShortcut(custom)
        XCTAssertEqual(registrar.registered, .voiceDefault)
        XCTAssertEqual(preferences.voiceShortcut, .voiceDefault)
        XCTAssertNotNil(settings.error)

        registrar.rejectsRegistration = false
        settings.setShortcut(custom)
        XCTAssertEqual(registrar.registered, custom)
        XCTAssertNil(settings.error)
        let reopenedRegistrar = FakeGlobalShortcut()
        reopenedRegistrar.inputMonitoringAllowed = true
        let reopened = VoiceShortcutSettings(preferences: Preferences(defaults: preferences.defaults), registrar: reopenedRegistrar)
        reopened.start()
        XCTAssertEqual(reopenedRegistrar.registered, custom)
    }

    func testCaptureSuspendsTheGlobalShortcutAndRestoresItAfterAFailedChange() {
        let registrar = FakeGlobalShortcut()
        registrar.inputMonitoringAllowed = true
        let settings = VoiceShortcutSettings(preferences: TestSupport.preferences(for: self), registrar: registrar)
        settings.setEnabled(true)
        settings.captureChanged(true)
        XCTAssertNil(registrar.registered, "Settings needs to see the previous key chord while capturing")
        XCTAssertTrue(settings.enabled, "pausing capture doesn't change the user's setting")
        registrar.rejectsRegistration = true
        settings.setShortcut(GlobalShortcut(keys: [9: "V"]))
        let error = settings.error
        XCTAssertNotNil(error)
        registrar.rejectsRegistration = false
        settings.captureChanged(false)
        XCTAssertEqual(registrar.registered, .voiceDefault)
        XCTAssertEqual(settings.error, error)
    }

    func testRecordingAndFinishingPresentVoiceWithoutTakingFocus() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        await environment.voice.record()
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .voice)
        XCTAssertFalse(environment.state.isPinned)

        environment.state.collapse()
        environment.state.peek(.files)
        await environment.voice.stop()
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .voice)
        XCTAssertFalse(environment.state.isPinned)
        XCTAssertFalse(environment.state.holdsOpen())
    }

    func testTurningOffAutomaticPresentationLeavesTheNotchAlone() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.preferences.voiceOpensDuringTranscription = false
        await environment.voice.record()
        XCTAssertFalse(environment.state.isExpanded)
        environment.state.peek(.files)
        await environment.voice.stop()
        XCTAssertEqual(environment.state.selectedTab, .files)
        XCTAssertEqual(environment.voice.notes.count, 1)
    }

    // MARK: Store

    func testReleasingRecordStopsTheMicAndFinishesTheNote() async {
        let (store, recorder) = makeStore()
        store.holdRecord()
        await TestSupport.waitUntil { store.isRecording }
        XCTAssertTrue(store.isRecording)
        XCTAssertFalse(recorder.samples(from: 0).isEmpty)
        store.releaseRecord()
        await TestSupport.waitUntil { store.phase == .idle }
        XCTAssertTrue(recorder.samples(from: 0).isEmpty)
        XCTAssertEqual(store.notes.map(\.text), [FakeTranscriber.sentence])
    }

    func testReleasingRecordDuringMicApprovalDoesNotOpenTheMicLater() async throws {
        let (store, recorder) = makeStore()
        var approval: CheckedContinuation<Void, Never>?
        recorder.beforeStart = { await withCheckedContinuation { approval = $0 } }
        store.holdRecord()
        await TestSupport.waitUntil { approval != nil }
        XCTAssertEqual(store.phase, .starting)
        store.releaseRecord()
        try XCTUnwrap(approval).resume()
        await TestSupport.waitUntil { store.phase == .idle }
        XCTAssertEqual(store.phase, .idle)
        XCTAssertTrue(recorder.samples(from: 0).isEmpty)
        XCTAssertTrue(store.notes.isEmpty)
    }

    func testRecordingTranscribesAndKeepsTheNoteAcrossLaunches() async {
        let (store, _) = makeStore()
        await store.record()
        XCTAssertTrue(store.isRecording)
        await store.stop()
        XCTAssertEqual(store.phase, .idle)
        XCTAssertEqual(store.notes.map(\.text), [FakeTranscriber.sentence])
        // The new note catches the light for a few seconds, and only the copy that was just written.
        XCTAssertTrue(store.isFresh(store.notes[0]))
        XCTAssertFalse(store.isFresh(store.notes[0], at: store.notes[0].date.addingTimeInterval(VoiceNotesStore.freshFor)))

        let (reopened, _) = makeStore(directory: store.directory)
        reopened.reload()
        XCTAssertEqual(reopened.notes, store.notes)
        XCTAssertFalse(reopened.isFresh(reopened.notes[0]))

        reopened.remove(reopened.notes[0])
        let (again, _) = makeStore(directory: store.directory)
        again.reload()
        XCTAssertTrue(again.notes.isEmpty)
    }

    func testDiscardKeepsNothing() async {
        let clipboard = FakeVoiceClipboard()
        let (store, _) = makeStore(clipboard: clipboard)
        await store.record()
        store.discard()
        XCTAssertEqual(store.phase, .idle)
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertTrue(clipboard.writes.isEmpty)
    }

    func testAutoCopyCanBeTurnedOffAndDoesNotAffectManualCopy() async throws {
        let defaults = TestSupport.preferences(for: self).defaults
        let clipboard = FakeVoiceClipboard()
        let (store, _) = makeStore(preferences: Preferences(defaults: defaults), clipboard: clipboard)
        XCTAssertTrue(store.autoCopiesNotes, "auto-copy starts on")
        store.autoCopiesNotes = false

        let (reopened, _) = makeStore(preferences: Preferences(defaults: defaults), clipboard: clipboard)
        XCTAssertFalse(reopened.autoCopiesNotes, "the off setting survives relaunching")
        await reopened.record()
        await reopened.stop()
        let note = try XCTUnwrap(reopened.notes.first)
        XCTAssertTrue(clipboard.writes.isEmpty)
        XCTAssertTrue(reopened.copy(note))
        XCTAssertEqual(clipboard.writes, [note.text])
    }

    func testAutoPasteStartsOffThenCopiesAndPastesEachFinishedNote() async throws {
        let defaults = TestSupport.preferences(for: self).defaults
        let clipboard = FakeVoiceClipboard()
        let (store, _) = makeStore(preferences: Preferences(defaults: defaults), clipboard: clipboard)
        XCTAssertFalse(store.autoPastesNotes, "auto-paste is opt-in")
        await store.record()
        await store.stop()
        XCTAssertEqual(clipboard.pastes, 0)

        store.autoCopiesNotes = false
        store.autoPastesNotes = true
        let (reopened, _) = makeStore(preferences: Preferences(defaults: defaults), clipboard: clipboard)
        XCTAssertTrue(reopened.autoPastesNotes, "the setting survives relaunching")
        await reopened.record()
        await reopened.stop()
        XCTAssertEqual(clipboard.writes.last, try XCTUnwrap(reopened.notes.first).text, "pasting goes through the clipboard even with auto-copy off")
        XCTAssertEqual(clipboard.pastes, 1)

        clipboard.canPaste = false
        await reopened.record()
        await reopened.stop()
        XCTAssertEqual(clipboard.pastes, 1, "nothing is pasted without permission")
    }

    func testTheChosenMicrophoneReachesTheRecorderAndSurvivesRelaunching() {
        let defaults = TestSupport.preferences(for: self).defaults
        let (store, recorder) = makeStore(preferences: Preferences(defaults: defaults))
        XCTAssertNil(store.inputDeviceUID, "the system default until one is chosen")
        XCTAssertNil(recorder.inputDeviceUID)

        store.inputDeviceUID = "fake-usb"
        XCTAssertEqual(recorder.inputDeviceUID, "fake-usb")
        let (reopened, reopenedRecorder) = makeStore(preferences: Preferences(defaults: defaults))
        XCTAssertEqual(reopened.inputDeviceUID, "fake-usb")
        XCTAssertEqual(reopenedRecorder.inputDeviceUID, "fake-usb")

        reopened.inputDeviceUID = nil
        XCTAssertNil(Preferences(defaults: defaults).voiceInputDevice)
    }

    func testMicrophonesAreListedWithAUIDAndName() {
        // Real Core Audio, read-only: never opens a device. A Mac in CI may have no input at all.
        for input in CoreAudioInputs.all() {
            XCTAssertFalse(input.uid.isEmpty)
            XCTAssertFalse(input.name.isEmpty)
            XCTAssertNotNil(CoreAudioInputs.device(uid: input.uid))
        }
        XCTAssertNil(CoreAudioInputs.device(uid: "no-such-device"))
    }

    func testAutoCopyReplacesTheClipboardWithPlainText() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("previous contents", forType: .string)
        let (store, _) = makeStore(clipboard: PasteboardVoiceClipboard(pasteboard: pasteboard))
        await store.record()
        await store.stop()
        XCTAssertEqual(pasteboard.string(forType: .string), FakeTranscriber.sentence)
    }

    func testARefusedMicrophoneIsReportedAndNothingRecords() async {
        let (store, recorder) = makeStore()
        recorder.deniesAccess = true
        await store.record()
        XCTAssertEqual(store.phase, .idle)
        XCTAssertEqual(store.problem, .microphoneDenied)
    }

    func testNothingRecordsUntilTheModelIsInstalled() async {
        let (store, _) = makeStore(installed: false)
        XCTAssertEqual(store.model, .missing)
        await store.record()
        XCTAssertEqual(store.phase, .idle, "no recording that couldn't be transcribed")

        store.installModel()
        await TestSupport.waitUntil { store.model == .ready }
        XCTAssertEqual(store.model, .ready)
    }

    func testALongRecordingStopsItself() async {
        let (store, _) = makeStore()
        store.longestRecording = .milliseconds(20)
        await store.record()
        await TestSupport.waitUntil { !store.notes.isEmpty }
        XCTAssertFalse(store.isRecording)
        XCTAssertEqual(store.notes.count, 1, "what was said is still transcribed")
    }

    func testTheModelLoadsOnceWhileRecordingAndReportsWhatItCost() async {
        let (store, _) = makeStore()
        XCTAssertEqual(store.runtime, .unloaded)
        await store.record()
        await TestSupport.waitUntil { store.runtime == .loaded(FakeTranscriber.load) }
        XCTAssertEqual(store.runtime, .loaded(FakeTranscriber.load), "recording starts loading the model")

        await store.unloadModel()
        XCTAssertEqual(store.runtime, .loaded(FakeTranscriber.load), "not while it's in use")
        await store.stop()
        await store.unloadModel()
        XCTAssertEqual(store.runtime, .unloaded)
        await store.loadModel()
        XCTAssertEqual(store.runtime, .loaded(FakeTranscriber.load))
    }

    func testWordsAppearWhileRecording() async {
        let (store, _) = makeStore()
        store.livePeriod = .milliseconds(20)
        await store.record()
        await TestSupport.waitUntil { !store.liveText.isEmpty }
        XCTAssertEqual(store.liveText, FakeTranscriber.sentence, "the words so far show before Stop")
        XCTAssertTrue(store.isRecording)
        await store.stop()
        XCTAssertEqual(store.notes.first?.text, FakeTranscriber.sentence)
    }

    func testALongStretchIsLockedInAtAPauseAndKeptInTheNote() async {
        let clipboard = FakeVoiceClipboard()
        let (store, _) = makeStore(clipboard: clipboard)
        store.livePeriod = .milliseconds(20)
        store.liveCommit = CohereTranscriber.sampleRate / 2
        await store.record()
        // The fake has heard a second already, past the half-second limit, so the first pass cuts it.
        await TestSupport.waitUntil { store.liveText.components(separatedBy: FakeTranscriber.sentence).count > 2 }
        XCTAssertTrue(clipboard.writes.isEmpty, "live transcription never writes the clipboard")
        await store.stop()
        let note = store.notes.first?.text ?? ""
        XCTAssertGreaterThanOrEqual(note.components(separatedBy: FakeTranscriber.sentence).count - 1, 2,
                                    "the locked-in text and the last stretch both end up in the note")
        XCTAssertEqual(clipboard.writes, [note], "only the full, final transcript is copied")
        XCTAssertNil(store.progress)
        XCTAssertEqual(store.phase, .idle)
    }

    func testProgressRunsFromReadingToWritingAcrossWindows() {
        let encoding = TranscriptionProgress(window: 0, windows: 2, audioSeconds: 10, tokens: 0, text: "")
        let writing = TranscriptionProgress(window: 0, windows: 2, audioSeconds: 10, tokens: 20, text: "")
        let second = TranscriptionProgress(window: 1, windows: 2, audioSeconds: 10, tokens: 0, text: "")
        XCTAssertEqual(encoding.fraction, 0.1, accuracy: 1e-9)
        XCTAssertGreaterThan(writing.fraction, encoding.fraction)
        XCTAssertLessThan(writing.fraction, 0.5, "a window never claims to be done before its last token")
        XCTAssertGreaterThan(second.fraction, writing.fraction)
    }

    // MARK: Transcriber

    func testTokensBecomeTextWithBytesAndControlTokensHandled() {
        let vocabulary = [3: "<|endoftext|>", 62: "<|en|>", 100: "▁Caf", 101: "<0xC3>", 102: "<0xA9>", 103: "▁open", 104: "."]
        XCTAssertEqual(CohereTranscriber.text(from: [62, 100, 101, 102, 103, 104], vocabulary: vocabulary), "Café open.")
        XCTAssertEqual(CohereTranscriber.text(from: [], vocabulary: vocabulary), "")
    }

    func testLongAudioSplitsAtAPauseIntoWindowsTheEncoderTakes() {
        let rate = CohereTranscriber.sampleRate
        // 50 s of tone with a silent half second at 25 s.
        var samples = (0..<(50 * rate)).map { Float(sin(Double($0) * 0.05)) }
        for i in (25 * rate)..<(25 * rate + rate / 2) { samples[i] = 0 }
        let windows = CohereTranscriber.windows(of: samples)
        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows.map(\.count).reduce(0, +), samples.count, "no audio lost or repeated")
        XCTAssertTrue((25 * rate...(25 * rate + rate / 2)).contains(windows[0].count), "cut inside the pause")
        XCTAssertTrue(windows.allSatisfy { $0.count <= 35 * rate })
        XCTAssertEqual(CohereTranscriber.windows(of: Array(samples.prefix(rate))).count, 1)
    }

    func testEncoderFrameCountFollowsTheSubsampling() {
        XCTAssertEqual(CohereTranscriber.encoderFrames(forMelFrames: 3_500), 438)
        XCTAssertEqual(CohereTranscriber.encoderFrames(forMelFrames: 100), 13)
        XCTAssertEqual(CohereTranscriber.encoderFrames(forMelFrames: 0), 1)
    }

    func testMelFeaturesAreNormalisedOverTheValidFramesAndZeroPastThem() {
        let audio = (0..<16_000).map { Float(sin(Double($0) * 0.1)) * 0.3 }
        let features = MelSpectrogram().features(audio, frames: 200)
        XCTAssertEqual(features.valid, 100)
        let firstBin = features.values[0..<100]
        XCTAssertEqual(firstBin.reduce(0, +) / 100, 0, accuracy: 1e-3)
        XCTAssertTrue(features.values[100..<200].allSatisfy { $0 == 0 })
    }

    /// The glow's pixel look: a smooth gradient comes out as lit cells with dark gaps, and fades by thinning out
    /// rather than dimming. (`cacheDisplay` snapshots can't run layer effects; `ImageRenderer` can.)
    func testVoicePixelsBreakAGlowIntoLitCellsWithGaps() throws {
        let cell = DesignTokens.voicePixel
        let view = LinearGradient(colors: [.blue, .blue.opacity(0)], startPoint: .bottom, endPoint: .top)
            .frame(width: 64, height: 64)
            .layerEffect(ShaderLibrary.voicePixels(.float(cell)), maxSampleOffset: CGSize(width: cell, height: cell))
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2  // a Retina screen: 2 pt cells are 4 pixels, with a 1 pixel gap
        let image = try XCTUnwrap(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let side = bitmap.pixelsWide
        func alpha(_ x: Int, _ y: Int) -> CGFloat { bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0 }

        let values = (0..<side).flatMap { y in (0..<side).map { alpha($0, y) } }
        XCTAssertTrue(values.allSatisfy { $0 < 0.02 || $0 > 0.98 }, "every point is a lit cell or empty, never translucent")
        let pixelsPerCell = Int(cell * 2)
        XCTAssertEqual(alpha(pixelsPerCell - 1, side - 2), 0, accuracy: 0.02, "a one pixel gap runs between cells")
        let lit = { (rows: Range<Int>) in rows.flatMap { y in (0..<side).map { alpha($0, y) } }.filter { $0 > 0.5 }.count }
        XCTAssertGreaterThan(lit((side * 3 / 4)..<side), lit(0..<(side / 4)) * 2, "the strong end is dense, the faint end sparse")
    }

    /// Opt-in: `TEST_RUNNER_COHERE_MODEL_DIR=<folder with the q8 files> ./frieren.sh test unit`.
    func testTheRealModelTranscribesSpeech() async throws {
        guard let path = ProcessInfo.processInfo.environment["COHERE_MODEL_DIR"], !path.isEmpty else {
            throw XCTSkip("set TEST_RUNNER_COHERE_MODEL_DIR to a downloaded model to run this")
        }
        let speech = TestSupport.temporaryDirectory(for: self)
        try FileManager.default.createDirectory(at: speech, withIntermediateDirectories: true)
        let file = speech.appendingPathComponent("speech.wav")
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "--data-format=LEF32@16000", "Book a table for four at seven thirty on Friday."]
        try say.run()
        say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        let samples = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))

        let transcriber = CohereTranscriber(directory: URL(fileURLWithPath: path))
        XCTAssertTrue(transcriber.isInstalled())
        let load = try await transcriber.load()
        XCTAssertGreaterThan(load.memory, 0)
        let steps = Steps()
        let text = try await transcriber.transcribe(samples) { steps.append($0) }
        XCTAssertTrue(text.lowercased().contains("table for four"), text)
        let seen = steps.all
        XCTAssertEqual(seen.first?.tokens, 0, "encoding is reported before any words")
        XCTAssertEqual(seen.last?.text, text, "the last step carries the whole text")
        XCTAssertEqual(seen.map(\.fraction), seen.map(\.fraction).sorted(), "progress never goes backwards")
    }
}

/// Collects progress reported off the main actor.
private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [TranscriptionProgress] = []
    func append(_ step: TranscriptionProgress) { lock.withLock { steps.append(step) } }
    var all: [TranscriptionProgress] { lock.withLock { steps } }
}
