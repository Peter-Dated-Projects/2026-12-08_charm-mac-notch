import Foundation

enum ClipboardMonitorState: Equatable, Sendable {
    case stopped
    case capturing
    /// The user declined the system paste alert. Nothing is read again until they ask, or allow access in Settings.
    case needsPermission
    /// Island is set to Always Deny. Nothing is read until that setting changes.
    case denied
}

/// Observes the pasteboard change count and reads supported content, only while started and only when allowed.
@MainActor
protocol ClipboardMonitoring: AnyObject {
    var state: ClipboardMonitorState { get }
    var onCapture: ((CapturedClip) async -> Void)? { get set }
    var onStateChange: ((ClipboardMonitorState) -> Void)? { get set }
    func start()
    func stop()
    /// An explicit user request to read again after a declined paste alert.
    func retry()
    /// Marks a change as Island's own write, so copying an old entry back is not captured as a new one.
    func ignoreChange(_ changeCount: Int)
}

@MainActor
final class PollingClipboardMonitor: ClipboardMonitoring {
    private let pasteboard: PasteboardAccessing
    private let interval: Duration
    private var lastChangeCount = 0
    private var loop: Task<Void, Never>?

    private(set) var state: ClipboardMonitorState = .stopped
    var onCapture: ((CapturedClip) async -> Void)?
    var onStateChange: ((ClipboardMonitorState) -> Void)?

    init(pasteboard: PasteboardAccessing, interval: Duration = .milliseconds(500)) {
        self.pasteboard = pasteboard
        self.interval = interval
    }

    func start() {
        guard loop == nil else { return }
        // Whatever was copied before capture was on stays private: only later changes are read.
        lastChangeCount = pasteboard.changeCount
        setState(pasteboard.accessBehavior == .alwaysDeny ? .denied : .capturing)
        // One loop, so a read that is waiting on the system alert can never overlap the next poll.
        loop = Task { [weak self, interval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                await self?.poll()
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        setState(.stopped)
    }

    func retry() {
        guard state == .needsPermission else { return }
        // Force the next poll to read what is on the pasteboard now, which re-shows the alert.
        lastChangeCount = -1
        setState(.capturing)
    }

    func ignoreChange(_ changeCount: Int) {
        lastChangeCount = changeCount
    }

    /// One polling step. Internal so tests can drive it without waiting on the timer.
    func poll() async {
        guard state != .stopped else { return }
        let behavior = pasteboard.accessBehavior
        let changeCount = pasteboard.changeCount

        if behavior == .alwaysDeny {
            // Never read. Skipping the change means nothing copied while denied is picked up later.
            lastChangeCount = changeCount
            setState(.denied)
            return
        }
        if state == .denied {
            setState(.capturing)
        }
        if state == .needsPermission {
            // After a declined alert, only an explicit retry or a switch to Always Allow resumes reading.
            guard behavior == .alwaysAllow else {
                lastChangeCount = changeCount
                return
            }
            setState(.capturing)
        }

        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount

        // Where a read would prompt, check first that there is something worth prompting for.
        if behavior != .alwaysAllow, await !pasteboard.hasSupportedContent() { return }

        let raw: String
        switch await pasteboard.read() {
        case .text(let text):
            raw = text
        case .marked:
            // A password or one-time code. Skipped like an image: not an error, nothing to tell the user.
            return
        case .unavailable:
            if behavior != .alwaysAllow { setState(.needsPermission) }
            return
        }
        // stop() may have been called while the alert was up.
        guard state == .capturing, let clip = CapturedClip(raw) else { return }
        await onCapture?(clip)
    }

    private func setState(_ newState: ClipboardMonitorState) {
        guard newState != state else { return }
        state = newState
        onStateChange?(newState)
    }
}
