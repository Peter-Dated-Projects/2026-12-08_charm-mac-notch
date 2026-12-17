import Observation

@MainActor
@Observable
final class VoiceShortcutSettings {
    private(set) var enabled: Bool
    private(set) var shortcut: GlobalShortcut
    private(set) var error: String?
    private(set) var pendingInputMonitoringShortcut: GlobalShortcut?

    /// Push-to-talk: the chord went down, and later came up (`discard` when another key interrupted it).
    @ObservationIgnored var onPress: () -> Void = {}
    @ObservationIgnored var onRelease: (_ discard: Bool) -> Void = { _ in }
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let registrar: GlobalShortcutRegistering
    @ObservationIgnored private var registered: GlobalShortcut?

    init(preferences: Preferences, registrar: GlobalShortcutRegistering) {
        self.preferences = preferences
        self.registrar = registrar
        enabled = preferences.voiceShortcutEnabled
        shortcut = preferences.voiceShortcut
    }

    func start() {
        if enabled { _ = register(shortcut) }
    }

    func setEnabled(_ value: Bool) {
        if value {
            guard register(shortcut) else { return }
        } else {
            registrar.unregister()
            registered = nil
            endHold()
            clearError()
        }
        enabled = value
        preferences.voiceShortcutEnabled = value
    }

    func setShortcut(_ value: GlobalShortcut) {
        if enabled, !register(value) { return }
        shortcut = value
        preferences.voiceShortcut = value
        clearError()
    }

    func requestInputMonitoring() {
        guard let pending = pendingInputMonitoringShortcut else { return }
        guard registrar.requestInputMonitoring() else {
            // Ad-hoc builds: macOS ties the grant to one exact build, so an older copy's switch can look on and do nothing.
            error = "macOS hasn't allowed this copy yet. In Input Monitoring, remove Charm Notch with − if it's listed, add this copy with +, then quit and reopen it."
            return
        }
        guard register(pending) else { return }
        shortcut = pending
        enabled = true
        preferences.voiceShortcut = pending
        preferences.voiceShortcutEnabled = true
    }

    func captureChanged(_ isCapturing: Bool) {
        if isCapturing {
            // Let Settings see the current chord too, rather than have macOS intercept it first.
            registrar.unregister()
            registered = nil
            endHold()
            clearError()
        } else if enabled, registered == nil {
            let captureError = error
            let pending = pendingInputMonitoringShortcut
            if register(shortcut) {
                error = captureError
                pendingInputMonitoringShortcut = pending
            }
        }
    }

    func rejectCapture(_ message: String) {
        error = message
    }

    private func handle(_ phase: ShortcutPhase) {
        switch phase {
        case .pressed:
            guard !isHeld else { return }
            isHeld = true
            onPress()
        case .released, .cancelled:
            guard isHeld else { return }
            isHeld = false
            onRelease(phase == .cancelled)
        }
    }

    /// The shortcut went away while held: stop now rather than wait for a release that will never arrive.
    private func endHold() {
        handle(.released)
    }

    private func clearError() {
        error = nil
        pendingInputMonitoringShortcut = nil
    }

    private func register(_ value: GlobalShortcut) -> Bool {
        if registered?.matchesKeys(of: value) == true {
            clearError()
            return true
        }
        do {
            try registrar.register(value) { [weak self] in self?.handle($0) }
            endHold()
            registered = value
            clearError()
            return true
        } catch {
            if case GlobalShortcutError.inputMonitoringRequired = error {
                pendingInputMonitoringShortcut = value
                self.error = nil
            } else {
                pendingInputMonitoringShortcut = nil
                self.error = error.localizedDescription
            }
            return false
        }
    }
}
