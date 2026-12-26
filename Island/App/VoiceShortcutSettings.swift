import Foundation
import Observation

@MainActor
@Observable
final class VoiceShortcutSettings {
    private(set) var enabled: Bool
    private(set) var shortcut: GlobalShortcut
    private(set) var error: String?
    private(set) var pendingInputMonitoringShortcut: GlobalShortcut?
    /// Whether tapping the shortcut twice records hands-free, until it is pressed again.
    private(set) var handsFree: Bool

    /// Push-to-talk: the chord went down, and later the recording it started is to end (`discard` when nothing of
    /// it is to be kept: another key interrupted the chord, or it was one stray tap).
    @ObservationIgnored var onPress: () -> Void = {}
    @ObservationIgnored var onRelease: (_ discard: Bool) -> Void = { _ in }
    /// The shortcut was tapped twice, so the recording goes on with the keys let go.
    @ObservationIgnored var onLatch: () -> Void = {}
    /// The press has turned out to be more than a stray tap: it was held, or tapped again.
    @ObservationIgnored var onCommit: () -> Void = {}
    /// Whether the recording a double-tap left running is still going. It can end without the shortcut: Stop in
    /// the notch, or the time limit.
    @ObservationIgnored var isLatched: () -> Bool = { false }
    /// A press shorter than this is a tap.
    @ObservationIgnored var tapLimit: Duration = .milliseconds(220)
    /// How long after one tap a second still makes a double-tap. Counted from the first tap's release.
    @ObservationIgnored var doubleTapWindow: Duration = .milliseconds(300)

    /// Where the shortcut is in a press, a double-tap or a hands-free recording.
    private enum Press {
        case up
        /// Held: recording until release.
        case down(since: TimeInterval)
        /// Let go after a tap. The recording goes on while a second tap may still come.
        case tapped
        /// The second tap, still down. Letting go changes nothing.
        case latchedDown
        /// Hands-free: recording until the next press.
        case latched
        /// Hands-free, and the press that ends it is down.
        case stopping
    }

    @ObservationIgnored private var press = Press.up
    @ObservationIgnored private var isCommitted = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let registrar: GlobalShortcutRegistering
    @ObservationIgnored private var registered: GlobalShortcut?
    /// False while Voice is switched off in Settings → Apps. The choices are kept; the shortcut is let go.
    @ObservationIgnored private var isAvailable = true

    init(preferences: Preferences, registrar: GlobalShortcutRegistering) {
        self.preferences = preferences
        self.registrar = registrar
        enabled = preferences.voiceShortcutEnabled
        shortcut = preferences.voiceShortcut
        handsFree = preferences.voiceHandsFree
    }

    /// True while a press may still turn out to be one stray tap. Nothing is shown for it until it is settled.
    var isUndecided: Bool {
        switch press {
        case .down, .tapped: !isCommitted
        default: false
        }
    }

    /// Off, a hands-free recording that is running finishes, as it does when the shortcut is switched off.
    func setHandsFree(_ value: Bool) {
        if !value { endHold() }
        handsFree = value
        preferences.voiceHandsFree = value
    }

    func start() {
        if enabled { _ = register(shortcut) }
    }

    /// Voice was switched on or off in Settings → Apps. Off, macOS gets the shortcut's keys back and a held
    /// recording finishes; on, the shortcut is registered again if it is enabled.
    func setAvailable(_ available: Bool) {
        guard available != isAvailable else { return }
        isAvailable = available
        if available {
            if enabled { _ = register(shortcut) }
        } else {
            registrar.unregister()
            registered = nil
            endHold()
        }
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

    /// Held, the shortcut records until it is let go. Tapped twice, with hands-free on, it records until it is
    /// pressed again. A press that is already down arriving again (key repeat) changes nothing.
    private func handle(_ phase: ShortcutPhase, at time: TimeInterval) {
        // The recording a double-tap left running has ended some other way, so this is a new press.
        if case .latched = press, phase == .pressed, !isLatched() { press = .up }

        switch (phase, press) {
        case (.pressed, .up):
            press = .down(since: time)
            // Without hands-free there are no taps to wait for.
            isCommitted = !handsFree
            onPress()
            if handsFree { after(tapLimit) { $0.holdOutlastedATap() } }
        case (.pressed, .tapped):
            timer?.cancel()
            press = .latchedDown
            onLatch()
            commit()
        case (.pressed, .latched):
            press = .stopping
        case (.released, .down(let since)):
            // The keys' own times decide, not when the app or its timer got to run: opening the microphone can
            // hold both up for longer than a tap.
            if handsFree, .seconds(time - since) < tapLimit {
                press = .tapped
                after(doubleTapWindow) { $0.tapWasAlone() }
            } else {
                end(discard: false)
            }
        case (.cancelled, .down):
            end(discard: true)
        case (.released, .stopping):
            end(discard: false)
        // The second tap coming up, or the shortcut's keys being used with another key during a hands-free
        // recording: neither ends it.
        case (.released, .latchedDown), (.cancelled, .latchedDown), (.cancelled, .stopping):
            press = .latched
        default:
            break
        }
    }

    private func holdOutlastedATap() {
        if case .down = press { commit() }
    }

    /// No second tap came: the first was a slip, and nothing of it is kept.
    private func tapWasAlone() {
        if case .tapped = press { end(discard: true) }
    }

    private func commit() {
        guard !isCommitted else { return }
        isCommitted = true
        onCommit()
    }

    private func end(discard: Bool) {
        timer?.cancel()
        timer = nil
        press = .up
        onRelease(discard)
    }

    private func after(_ delay: Duration, _ action: @escaping @MainActor (VoiceShortcutSettings) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    /// The shortcut went away mid-press or mid-recording: stop now rather than wait for a press or a release
    /// that will never arrive. What was said is kept, unless it was only one tap.
    private func endHold() {
        switch press {
        case .up: break
        case .tapped: end(discard: true)
        default: end(discard: false)
        }
    }

    private func clearError() {
        error = nil
        pendingInputMonitoringShortcut = nil
    }

    private func register(_ value: GlobalShortcut) -> Bool {
        // With Voice off there is nothing to register; the choice is saved and registered when Voice comes back.
        guard isAvailable else { return true }
        if registered?.matchesKeys(of: value) == true {
            clearError()
            return true
        }
        do {
            try registrar.register(value) { [weak self] in self?.handle($0, at: $1) }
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
