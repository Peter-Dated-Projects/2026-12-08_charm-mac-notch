import SwiftData
import XCTest
@testable import Island

/// Phase 2: capture, filtering, deduplication, retention, persistence and permission handling.
/// Everything runs against `FakePasteboard` and in-memory storage; the system clipboard is never touched.
@MainActor
final class ClipboardTests: XCTestCase {
    private let day: TimeInterval = 86_400
    private let reference = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // MARK: Fixtures

    private struct Harness {
        let pasteboard: FakePasteboard
        let monitor: PollingClipboardMonitor
        let repository: SwiftDataClipboardRepository
        let store: ClipboardStore
        let preferences: Preferences
    }

    /// A store wired to fakes. The monitor's timer is effectively off, so tests step it with `poll()`.
    private func makeHarness(mode: CaptureMode = .on) async throws -> Harness {
        let pasteboard = FakePasteboard()
        let monitor = PollingClipboardMonitor(pasteboard: pasteboard, interval: .seconds(3600))
        let repository = try TestSupport.repository()
        let preferences = TestSupport.preferences(for: self)
        preferences.captureMode = mode
        let store = ClipboardStore(repository: repository, monitor: monitor, pasteboard: pasteboard, preferences: preferences)
        await store.start()
        addTeardownBlock { await MainActor.run { monitor.stop() } }
        return Harness(pasteboard: pasteboard, monitor: monitor, repository: repository, store: store, preferences: preferences)
    }

    private func copy(_ text: String?, in harness: Harness) async {
        harness.pasteboard.simulateCopy(text)
        await harness.monitor.poll()
    }

    // MARK: Classification

    func testPlainTextAndWebURLsAreClassified() throws {
        XCTAssertEqual(try TestSupport.clip("hello world").contentType, .text)
        XCTAssertEqual(try TestSupport.clip("https://example.com/a?b=c").contentType, .url)
        XCTAssertEqual(try TestSupport.clip("HTTP://EXAMPLE.COM").contentType, .url)
        XCTAssertEqual(try TestSupport.clip("  https://example.com\n").contentType, .url, "surrounding whitespace is ignored when classifying")
    }

    func testOnlyWholeHTTPAndHTTPSURLsCountAsURLs() throws {
        for text in ["ftp://example.com/file", "file:///etc/hosts", "mailto:a@b.c", "see https://example.com now", "https://", "example.com"] {
            XCTAssertEqual(try TestSupport.clip(text).contentType, .text, text)
        }
    }

    func testEmptyWhitespaceAndOversizedTextAreNotCaptured() {
        XCTAssertNil(CapturedClip(""))
        XCTAssertNil(CapturedClip("  \n\t "))
        XCTAssertNotNil(CapturedClip(String(repeating: "a", count: CapturedClip.maxBytes)))
        XCTAssertNil(CapturedClip(String(repeating: "a", count: CapturedClip.maxBytes + 1)))
    }

    func testCapturedTextIsStoredExactlyAsCopied() throws {
        let raw = "  indented line\n\ttabbed line\n"
        XCTAssertEqual(try TestSupport.clip(raw).text, raw)
    }

    func testPreviewIsOneReadableLine() {
        let item = ClipboardItem(id: UUID(), text: "\n\n   first real line  \nsecond line", contentType: .text, capturedAt: reference, isPinned: false)
        XCTAssertEqual(item.preview, "first real line")
        let long = ClipboardItem(id: UUID(), text: String(repeating: "x", count: 5000), contentType: .text, capturedAt: reference, isPinned: false)
        XCTAssertEqual(long.preview.count, 200)
    }

    func testTimeLabels() {
        func label(_ age: TimeInterval) -> String {
            ClipboardItem(id: UUID(), text: "t", contentType: .text, capturedAt: reference.addingTimeInterval(-age), isPinned: false)
                .timeLabel(now: reference)
        }
        XCTAssertEqual(label(5), "now")
        XCTAssertEqual(label(5 * 60), "5m")
        XCTAssertEqual(label(3 * 3600), "3h")
        XCTAssertEqual(label(2 * day), "2d")
        XCTAssertFalse(label(10 * day).hasSuffix("d"), "older entries show a calendar date")
        XCTAssertEqual(label(-30), "now", "a clock that moved backwards must not produce a negative age")
    }

    // MARK: Repository

    func testRecordsTextAndURLEntriesNewestFirst() async throws {
        let repository = try TestSupport.repository()
        try await repository.record(try TestSupport.clip("first"), at: reference)
        try await repository.record(try TestSupport.clip("https://example.com"), at: reference.addingTimeInterval(1))

        let items = try await repository.items(matching: "")
        XCTAssertEqual(items.map(\.text), ["https://example.com", "first"])
        XCTAssertEqual(items.map(\.contentType), [.url, .text])
        XCTAssertEqual(items.map(\.isPinned), [false, false])
    }

    func testAdjacentDuplicateMovesTheExistingEntryToTheTop() async throws {
        let repository = try TestSupport.repository()
        let original = try await repository.record(try TestSupport.clip("same"), at: reference)
        let again = try await repository.record(try TestSupport.clip("same"), at: reference.addingTimeInterval(60))

        let items = try await repository.items(matching: "")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(again.id, original.id, "the existing entry is reused")
        XCTAssertEqual(items[0].capturedAt, reference.addingTimeInterval(60), "its timestamp is updated")
    }

    func testNonAdjacentDuplicateIsANewEntryAndOrderIsPreserved() async throws {
        let repository = try TestSupport.repository()
        try await repository.record(try TestSupport.clip("a"), at: reference)
        try await repository.record(try TestSupport.clip("b"), at: reference.addingTimeInterval(1))
        try await repository.record(try TestSupport.clip("a"), at: reference.addingTimeInterval(2))

        let items = try await repository.items(matching: "")
        XCTAssertEqual(items.map(\.text), ["a", "b", "a"])
    }

    func testSearchIsCaseInsensitiveSubstringMatch() async throws {
        let repository = try TestSupport.repository()
        for (offset, text) in ["Deploy checklist", "git push origin main", "https://Example.com/DEPLOY"].enumerated() {
            try await repository.record(try TestSupport.clip(text), at: reference.addingTimeInterval(Double(offset)))
        }
        let deploy = try await repository.items(matching: "deploy")
        XCTAssertEqual(deploy.map(\.text), ["https://Example.com/DEPLOY", "Deploy checklist"])
        let padded = try await repository.items(matching: "  GIT  ")
        XCTAssertEqual(padded.map(\.text), ["git push origin main"])
        let none = try await repository.items(matching: "absent")
        XCTAssertTrue(none.isEmpty)
    }

    func testPinUnpinAndDelete() async throws {
        let repository = try TestSupport.repository()
        let keep = try await repository.record(try TestSupport.clip("keep"), at: .now.addingTimeInterval(-2))
        let drop = try await repository.record(try TestSupport.clip("drop"), at: .now.addingTimeInterval(-1))

        try await repository.setPinned(true, id: keep.id)
        var items = try await repository.items(matching: "")
        XCTAssertEqual(items.first { $0.id == keep.id }?.isPinned, true)

        try await repository.setPinned(false, id: keep.id)
        items = try await repository.items(matching: "")
        XCTAssertEqual(items.first { $0.id == keep.id }?.isPinned, false)

        try await repository.delete(id: drop.id)
        items = try await repository.items(matching: "")
        XCTAssertEqual(items.map(\.text), ["keep"])

        try await repository.delete(id: UUID())
        let count = try await repository.count()
        XCTAssertEqual(count, 1, "deleting an unknown id is a no-op")
    }

    func testClearAllRemovesPinnedEntriesToo() async throws {
        let repository = try TestSupport.repository()
        let pinned = try await repository.record(try TestSupport.clip("pinned"), at: reference)
        try await repository.setPinned(true, id: pinned.id)
        try await repository.record(try TestSupport.clip("recent"), at: .now)

        try await repository.clearAll()
        let count = try await repository.count()
        XCTAssertEqual(count, 0)
    }

    func testUnpinnedEntriesOlderThanThirtyDaysArePrunedAndPinnedOnesKept() async throws {
        let repository = try TestSupport.repository()
        let oldPinned = try await repository.record(try TestSupport.clip("old pinned"), at: reference.addingTimeInterval(-90 * day))
        try await repository.setPinned(true, id: oldPinned.id)
        try await repository.record(try TestSupport.clip("old"), at: reference.addingTimeInterval(-31 * day))
        try await repository.record(try TestSupport.clip("edge"), at: reference.addingTimeInterval(-29 * day))
        try await repository.record(try TestSupport.clip("fresh"), at: reference.addingTimeInterval(-1))

        try await repository.prune(now: reference)
        let items = try await repository.items(matching: "")
        XCTAssertEqual(Set(items.map(\.text)), ["old pinned", "edge", "fresh"])
    }

    func testCapIsOneHundredUnpinnedEntriesAndPinnedDoNotCount() async throws {
        let repository = try TestSupport.repository()
        var pinnedIDs: [UUID] = []
        for index in 0..<5 {
            let item = try await repository.record(try TestSupport.clip("pinned \(index)"), at: reference.addingTimeInterval(Double(index)))
            try await repository.setPinned(true, id: item.id)
            pinnedIDs.append(item.id)
        }
        for index in 0..<(ClipboardRetention.maxUnpinned + 20) {
            try await repository.record(try TestSupport.clip("entry \(index)"), at: reference.addingTimeInterval(100 + Double(index)))
        }

        let items = try await repository.items(matching: "")
        let unpinned = items.filter { !$0.isPinned }
        XCTAssertEqual(unpinned.count, ClipboardRetention.maxUnpinned)
        XCTAssertEqual(unpinned.first?.text, "entry 119", "the newest are kept")
        XCTAssertEqual(unpinned.last?.text, "entry 20", "the oldest are dropped")
        XCTAssertEqual(Set(items.filter(\.isPinned).map(\.id)), Set(pinnedIDs), "every pinned entry survives")
    }

    func testHistoryPersistsAcrossRepositoryReloads() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("island-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Clipboard.store")

        var pinnedID: UUID?
        do {
            let repository = SwiftDataClipboardRepository(modelContainer: try PersistenceContainer.make(inMemory: false, url: url))
            let pinned = try await repository.record(try TestSupport.clip("survives a restart"), at: reference)
            try await repository.setPinned(true, id: pinned.id)
            try await repository.record(try TestSupport.clip("https://example.com"), at: .now)
            pinnedID = pinned.id
        }

        let reopened = SwiftDataClipboardRepository(modelContainer: try PersistenceContainer.make(inMemory: false, url: url))
        let items = try await reopened.items(matching: "")
        XCTAssertEqual(items.map(\.text), ["https://example.com", "survives a restart"])
        XCTAssertEqual(items.last?.id, pinnedID, "ids are stable")
        XCTAssertEqual(items.last?.isPinned, true)
        XCTAssertEqual(items.first?.contentType, .url)
    }

    func testDefaultStoreLivesInIslandsOwnFolder() throws {
        let url = try PersistenceContainer.defaultStoreURL()
        XCTAssertEqual(url.lastPathComponent, "Clipboard.store")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Island")
    }

    // MARK: Capture

    func testCaptureIsOffUntilExplicitlyEnabled() async throws {
        let harness = try await makeHarness(mode: .off)
        XCTAssertEqual(harness.store.status, .onboarding)
        XCTAssertEqual(harness.monitor.state, .stopped)

        await copy("copied before opting in", in: harness)
        XCTAssertEqual(harness.pasteboard.readAttempts, 0)
        XCTAssertEqual(harness.store.totalCount, 0)

        harness.store.enableCapture()
        XCTAssertEqual(harness.store.status, .capturing)
        XCTAssertEqual(harness.preferences.captureMode, .on)

        await harness.monitor.poll()
        XCTAssertEqual(harness.store.totalCount, 0, "what was on the clipboard before opting in stays private")

        await copy("copied after opting in", in: harness)
        XCTAssertEqual(harness.store.recent.map(\.text), ["copied after opting in"])
    }

    func testCapturesTextAndURLThroughTheFakePasteboard() async throws {
        let harness = try await makeHarness()
        await copy("some text", in: harness)
        await copy("https://example.com/page", in: harness)

        XCTAssertEqual(harness.store.recent.map(\.text), ["https://example.com/page", "some text"])
        XCTAssertEqual(harness.store.recent.map(\.contentType), [.url, .text])
        XCTAssertEqual(harness.store.totalCount, 2)
    }

    func testUnsupportedEmptyAndOversizedContentIsIgnored() async throws {
        let harness = try await makeHarness()
        await copy(nil, in: harness)
        await copy("", in: harness)
        await copy("   \n ", in: harness)
        await copy(String(repeating: "x", count: CapturedClip.maxBytes + 1), in: harness)

        XCTAssertEqual(harness.store.totalCount, 0)
        XCTAssertEqual(harness.store.status, .capturing, "ignoring content is not an error state")
    }

    func testCopiesMarkedPrivateByAPasswordManagerAreNeverStored() async throws {
        let harness = try await makeHarness()
        harness.pasteboard.simulateCopy("hunter2-correct-horse", marked: true)
        await harness.monitor.poll()
        XCTAssertEqual(harness.store.totalCount, 0)
        XCTAssertEqual(harness.store.status, .capturing, "a skipped password is not an error")

        await copy("an ordinary copy afterwards", in: harness)
        XCTAssertEqual(harness.store.recent.map(\.text), ["an ordinary copy afterwards"])
    }

    func testTheMarkersAreTheNSPasteboardOrgConvention() {
        XCTAssertEqual(PasteboardMarker.types, [
            "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        ])
    }

    func testLargeContentWithinTheLimitRoundTripsIntact() async throws {
        let harness = try await makeHarness()
        let large = String(repeating: "line of text\n", count: 20_000)
        await copy(large, in: harness)

        XCTAssertEqual(harness.store.recent.first?.text, large)
        XCTAssertLessThanOrEqual(try XCTUnwrap(harness.store.recent.first).preview.count, 200)
    }

    func testDuplicateCopiesMergeThroughTheWholePipeline() async throws {
        let harness = try await makeHarness()
        await copy("repeat", in: harness)
        await copy("repeat", in: harness)
        XCTAssertEqual(harness.store.totalCount, 1)
    }

    func testNoChangeMeansNoRead() async throws {
        let harness = try await makeHarness()
        await copy("once", in: harness)
        let reads = harness.pasteboard.readAttempts
        await harness.monitor.poll()
        await harness.monitor.poll()
        XCTAssertEqual(harness.pasteboard.readAttempts, reads, "an unchanged pasteboard is never re-read")
    }

    func testPausedCaptureNeitherReadsNorStores() async throws {
        let harness = try await makeHarness()
        harness.store.pauseCapture()
        XCTAssertEqual(harness.store.status, .paused)
        XCTAssertEqual(harness.preferences.captureMode, .paused)

        await copy("copied while paused", in: harness)
        XCTAssertEqual(harness.pasteboard.readAttempts, 0)
        XCTAssertEqual(harness.pasteboard.detectionAttempts, 0)
        XCTAssertEqual(harness.store.totalCount, 0)

        harness.store.enableCapture()
        await harness.monitor.poll()
        XCTAssertEqual(harness.store.totalCount, 0, "resuming does not pick up what was copied during the pause")

        await copy("copied after resume", in: harness)
        XCTAssertEqual(harness.store.recent.map(\.text), ["copied after resume"])
    }

    func testPauseSurvivesARelaunch() async throws {
        let harness = try await makeHarness()
        harness.store.pauseCapture()

        let monitor = PollingClipboardMonitor(pasteboard: harness.pasteboard, interval: .seconds(3600))
        let relaunched = ClipboardStore(repository: harness.repository, monitor: monitor, pasteboard: harness.pasteboard, preferences: harness.preferences)
        await relaunched.start()
        XCTAssertEqual(relaunched.status, .paused)
        XCTAssertEqual(monitor.state, .stopped)
    }

    func testCopyingAnEntryBackIsNotRecapturedAndShowsConfirmation() async throws {
        let harness = try await makeHarness()
        await copy("older", in: harness)
        await copy("newer", in: harness)
        let older = try XCTUnwrap(harness.store.recent.last)

        harness.store.copy(older)
        XCTAssertEqual(harness.pasteboard.string, "older", "the entry is written to the clipboard")
        XCTAssertEqual(harness.store.copiedItemID, older.id)

        let reads = harness.pasteboard.readAttempts
        await harness.monitor.poll()
        XCTAssertEqual(harness.pasteboard.readAttempts, reads, "Island does not read back its own write")
        XCTAssertEqual(harness.store.recent.map(\.text), ["newer", "older"], "order and count are unchanged")
    }

    // MARK: Permission states

    func testAlwaysDenyStopsCaptureWithoutEverReading() async throws {
        let harness = try await makeHarness()
        harness.pasteboard.accessBehavior = .alwaysDeny

        await copy("secret", in: harness)
        await copy("another secret", in: harness)
        XCTAssertEqual(harness.store.status, .denied)
        XCTAssertEqual(harness.pasteboard.readAttempts, 0)
        XCTAssertEqual(harness.pasteboard.detectionAttempts, 0)
        XCTAssertEqual(harness.store.totalCount, 0)
    }

    func testStartingWhileDeniedReportsDeniedImmediately() async throws {
        let pasteboard = FakePasteboard()
        pasteboard.accessBehavior = .alwaysDeny
        let monitor = PollingClipboardMonitor(pasteboard: pasteboard, interval: .seconds(3600))
        monitor.start()
        addTeardownBlock { await MainActor.run { monitor.stop() } }
        XCTAssertEqual(monitor.state, .denied)
    }

    func testLeavingAlwaysDenyResumesWithoutCapturingWhatWasCopiedMeanwhile() async throws {
        let harness = try await makeHarness()
        harness.pasteboard.accessBehavior = .alwaysDeny
        await copy("copied while denied", in: harness)

        harness.pasteboard.accessBehavior = .alwaysAllow
        await harness.monitor.poll()
        XCTAssertEqual(harness.store.status, .capturing, "a settings change is detected without user action in Island")
        XCTAssertEqual(harness.store.totalCount, 0)

        await copy("copied after allowing", in: harness)
        XCTAssertEqual(harness.store.recent.map(\.text), ["copied after allowing"])
    }

    func testDecliningThePasteAlertStopsFurtherReadsUntilTheUserRetries() async throws {
        let harness = try await makeHarness()
        harness.pasteboard.accessBehavior = .ask
        harness.pasteboard.declinesReads = true

        await copy("first", in: harness)
        XCTAssertEqual(harness.store.status, .needsPermission)
        XCTAssertEqual(harness.pasteboard.readAttempts, 1)

        // More copies and more polls must not trigger the alert again.
        await copy("second", in: harness)
        await copy("third", in: harness)
        await harness.monitor.poll()
        XCTAssertEqual(harness.pasteboard.readAttempts, 1, "no repeated prompts after a refusal")
        XCTAssertEqual(harness.store.status, .needsPermission)

        // The user presses Try Again and this time allows it.
        harness.pasteboard.declinesReads = false
        harness.store.retryPermission()
        await harness.monitor.poll()
        XCTAssertEqual(harness.pasteboard.readAttempts, 2)
        XCTAssertEqual(harness.store.status, .capturing)
        XCTAssertEqual(harness.store.recent.map(\.text), ["third"])
    }

    func testSwitchingToAlwaysAllowAfterARefusalResumesOnItsOwn() async throws {
        let harness = try await makeHarness()
        harness.pasteboard.accessBehavior = .ask
        harness.pasteboard.declinesReads = true
        await copy("declined", in: harness)
        XCTAssertEqual(harness.store.status, .needsPermission)

        harness.pasteboard.accessBehavior = .alwaysAllow
        harness.pasteboard.declinesReads = false
        await harness.monitor.poll()
        XCTAssertEqual(harness.store.status, .capturing)
        XCTAssertEqual(harness.store.totalCount, 0, "the declined content is not read retroactively")

        await copy("allowed", in: harness)
        XCTAssertEqual(harness.store.recent.map(\.text), ["allowed"])
    }

    func testAskModeChecksForSupportedContentBeforePrompting() async throws {
        let harness = try await makeHarness()
        harness.pasteboard.accessBehavior = .ask

        await copy(nil, in: harness)
        XCTAssertEqual(harness.pasteboard.detectionAttempts, 1)
        XCTAssertEqual(harness.pasteboard.readAttempts, 0, "an image or file never triggers the paste alert")
        XCTAssertEqual(harness.store.status, .capturing)

        await copy("text", in: harness)
        XCTAssertEqual(harness.pasteboard.readAttempts, 1)
        XCTAssertEqual(harness.store.recent.map(\.text), ["text"])
    }

    func testAlwaysAllowReadsDirectlyWithoutDetection() async throws {
        let harness = try await makeHarness()
        await copy("text", in: harness)
        XCTAssertEqual(harness.pasteboard.detectionAttempts, 0)
        XCTAssertEqual(harness.pasteboard.readAttempts, 1)
    }

    func testRetryDoesNothingUnlessPermissionIsNeeded() async throws {
        let harness = try await makeHarness()
        await copy("text", in: harness)
        let reads = harness.pasteboard.readAttempts
        harness.store.retryPermission()
        await harness.monitor.poll()
        XCTAssertEqual(harness.pasteboard.readAttempts, reads)
    }

    // MARK: Store

    func testSearchPinDeleteAndClearThroughTheStore() async throws {
        let harness = try await makeHarness()
        await copy("alpha", in: harness)
        await copy("beta", in: harness)
        await copy("https://example.com/alpha", in: harness)

        harness.store.query = "ALPHA"
        await harness.store.reload()
        XCTAssertEqual(harness.store.recent.map(\.text), ["https://example.com/alpha", "alpha"])
        XCTAssertEqual(harness.store.totalCount, 3, "the count ignores the search")

        harness.store.query = ""
        await harness.store.reload()
        let beta = try XCTUnwrap(harness.store.recent.first { $0.text == "beta" })
        await harness.store.togglePin(beta)
        XCTAssertEqual(harness.store.pinned.map(\.text), ["beta"])
        XCTAssertEqual(harness.store.recent.map(\.text), ["https://example.com/alpha", "alpha"])

        await harness.store.togglePin(try XCTUnwrap(harness.store.pinned.first))
        XCTAssertTrue(harness.store.pinned.isEmpty)

        await harness.store.delete(try XCTUnwrap(harness.store.recent.first { $0.text == "alpha" }))
        XCTAssertEqual(harness.store.recent.map(\.text), ["https://example.com/alpha", "beta"])

        await harness.store.clearAll()
        XCTAssertTrue(harness.store.isEmpty)
        XCTAssertEqual(harness.store.totalCount, 0)
    }

    func testStartAppliesRetentionToExistingHistory() async throws {
        let repository = try TestSupport.repository()
        // Recorded newest first, so neither insert's own pruning pass removes the old entry.
        try await repository.record(try TestSupport.clip("recent"), at: reference.addingTimeInterval(-1 * day))
        try await repository.record(try TestSupport.clip("ancient"), at: reference.addingTimeInterval(-40 * day))
        let before = try await repository.count()
        XCTAssertEqual(before, 2)

        let pasteboard = FakePasteboard()
        let store = ClipboardStore(
            repository: repository,
            monitor: PollingClipboardMonitor(pasteboard: pasteboard, interval: .seconds(3600)),
            pasteboard: pasteboard,
            preferences: TestSupport.preferences(for: self),
            now: { self.reference }
        )
        await store.start()
        XCTAssertEqual(store.recent.map(\.text), ["recent"])
    }

    func testPermissionStatesMapToTabStatus() async throws {
        let harness = try await makeHarness(mode: .off)
        XCTAssertEqual(harness.store.status, .onboarding)
        harness.store.enableCapture()
        XCTAssertEqual(harness.store.status, .capturing)
        harness.store.pauseCapture()
        XCTAssertEqual(harness.store.status, .paused)

        harness.store.enableCapture()
        harness.pasteboard.accessBehavior = .alwaysDeny
        await harness.monitor.poll()
        XCTAssertEqual(harness.store.status, .denied)

        harness.store.pauseCapture()
        XCTAssertEqual(harness.store.status, .paused, "pausing wins over a permission state")
    }
}
