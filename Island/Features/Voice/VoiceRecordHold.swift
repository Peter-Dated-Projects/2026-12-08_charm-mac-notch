import AppKit

/// The Return press that activated the visible Record button. Only listens inside this app while it lasts.
@MainActor
final class VoiceRecordHold {
    private weak var store: VoiceNotesStore?
    private let resources = Resources()

    private final class Resources {
        var keys: Any?
        var focus: NSObjectProtocol?

        func remove() {
            if let keys { NSEvent.removeMonitor(keys) }
            if let focus { NotificationCenter.default.removeObserver(focus) }
            keys = nil
            focus = nil
        }

        deinit { remove() }
    }

    init?(store: VoiceNotesStore, window: NSWindow, keyCode: UInt16) {
        self.store = store
        guard let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp], handler: { [weak self] event in
            guard event.keyCode == keyCode else { return event }
            if event.type == .keyUp {
                MainActor.assumeIsolated { self?.release() }
                return nil
            }
            // Don't let autorepeat activate Stop when the recording view appears.
            return event.isARepeat ? nil : event
        }) else { return nil }
        resources.keys = monitor
        resources.focus = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.release() }
        }
        store.holdRecord()
    }

    func release() {
        resources.remove()
        store?.releaseRecord()
        store = nil
    }
}
