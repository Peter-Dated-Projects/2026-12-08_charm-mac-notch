import Foundation
import Observation

/// The user's capture choice. Persisted, so a pause survives a restart.
enum CaptureMode: String {
    /// Never turned on. Capture is opt-in.
    case off
    case on
    case paused
}

/// What the Clipboard tab should present.
enum ClipboardStatus: Equatable {
    case onboarding
    case capturing
    case paused
    case needsPermission
    case denied
}

/// Observable state for the Clipboard tab and the collapsed indicator. Views call it; it calls the services.
@MainActor
@Observable
final class ClipboardStore {
    private(set) var pinned: [ClipboardItem] = []
    private(set) var recent: [ClipboardItem] = []
    /// Size of the whole history, independent of the current search.
    private(set) var totalCount = 0
    private(set) var captureMode: CaptureMode
    private(set) var monitorState: ClipboardMonitorState = .stopped
    /// The entry just copied back, for a brief on-row confirmation.
    private(set) var copiedItemID: UUID?
    private(set) var errorMessage: String?
    var query = ""

    @ObservationIgnored private let repository: ClipboardRepository
    @ObservationIgnored private let monitor: ClipboardMonitoring
    @ObservationIgnored private let pasteboard: PasteboardAccessing
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var confirmationReset: Task<Void, Never>?

    init(
        repository: ClipboardRepository,
        monitor: ClipboardMonitoring,
        pasteboard: PasteboardAccessing,
        preferences: Preferences,
        now: @escaping () -> Date = Date.init
    ) {
        self.repository = repository
        self.monitor = monitor
        self.pasteboard = pasteboard
        self.preferences = preferences
        self.now = now
        self.captureMode = preferences.captureMode

        monitor.onStateChange = { [weak self] state in self?.monitorState = state }
        monitor.onCapture = { [weak self] clip in await self?.record(clip) }
    }

    var status: ClipboardStatus {
        switch captureMode {
        case .off: return .onboarding
        case .paused: return .paused
        case .on:
            switch monitorState {
            case .denied: return .denied
            case .needsPermission: return .needsPermission
            case .stopped, .capturing: return .capturing
            }
        }
    }

    var isEmpty: Bool { pinned.isEmpty && recent.isEmpty }

    // MARK: Lifecycle

    /// Applies retention, loads history and resumes capture if the user had it on.
    func start() async {
        await perform { try await self.repository.prune(now: self.now()) }
        if captureMode == .on { monitor.start() }
    }

    func reload() async {
        do {
            let items = try await repository.items(matching: query)
            pinned = items.filter(\.isPinned)
            recent = items.filter { !$0.isPinned }
            totalCount = try await repository.count()
        } catch {
            errorMessage = "Clipboard history couldn't be loaded. \(error.localizedDescription)"
        }
    }

    // MARK: Capture control

    /// Turns capture on. Used for both the first opt-in and resuming after a pause.
    func enableCapture() {
        setCaptureMode(.on)
        monitor.start()
    }

    func pauseCapture() {
        setCaptureMode(.paused)
        monitor.stop()
    }

    func retryPermission() {
        monitor.retry()
    }

    // MARK: Entry actions

    /// Writes the entry back to the system clipboard. It is never pasted into another app.
    func copy(_ item: ClipboardItem) {
        monitor.ignoreChange(pasteboard.write(item.text))
        copiedItemID = item.id
        confirmationReset?.cancel()
        confirmationReset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.copiedItemID = nil }
        }
    }

    func togglePin(_ item: ClipboardItem) async {
        await perform { try await self.repository.setPinned(!item.isPinned, id: item.id) }
    }

    func delete(_ item: ClipboardItem) async {
        await perform { try await self.repository.delete(id: item.id) }
    }

    func clearAll() async {
        await perform { try await self.repository.clearAll() }
    }

    // MARK: Private

    private func record(_ clip: CapturedClip) async {
        await perform { try await self.repository.record(clip, at: self.now()) }
    }

    private func setCaptureMode(_ mode: CaptureMode) {
        captureMode = mode
        preferences.captureMode = mode
    }

    private func perform(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            errorMessage = nil
        } catch {
            errorMessage = "Clipboard history couldn't be updated. \(error.localizedDescription)"
        }
        await reload()
    }
}
