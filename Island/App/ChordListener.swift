import AppKit
import CoreGraphics
import Foundation

/// Tracks which physical keys are held and matches them against one chord. Only key codes and flags enter it;
/// no typed text and no history beyond what's held right now.
struct ChordGesture {
    private let target: Set<UInt16>
    private var held: Set<UInt16> = []
    private var active = false
    /// Another key was part of this press. Nothing starts until every key is up again, so Fn-arrow, ⌘C and the
    /// like never record once the extra key is released.
    private var spoiled = false
    /// Drops regular keys whose key-up was missed (macOS hides key events during secure text entry).
    var isStillDown: (UInt16) -> Bool = { _ in true }

    init(shortcut: GlobalShortcut) {
        target = Set(shortcut.keys)
    }

    /// `.pressed` when exactly the chord is down, `.released` when part of it lifts, `.cancelled` when another key
    /// joins in.
    mutating func read(_ type: CGEventType, code: UInt16, flags: UInt64, repeating: Bool = false) -> ShortcutPhase? {
        switch type {
        case .keyDown:
            guard !repeating else { return nil }
            held = held.filter { PhysicalKey.isModifier($0) || isStillDown($0) }
            held.insert(code)
        case .keyUp:
            held.remove(code)
        case .flagsChanged:
            guard let down = PhysicalKey.isDown(code, flags: flags) else { return nil }
            if down { held.insert(code) } else { held.remove(code) }
        default:
            return nil
        }
        // Every event carries the modifier state, so a missed modifier change heals on the next event.
        held = held.filter { PhysicalKey.isDown($0, flags: flags) ?? true }
        return evaluate()
    }

    /// The listener stopped seeing events. Ends a held chord rather than leaving the microphone on.
    mutating func reset() -> ShortcutPhase? {
        held = []
        spoiled = false
        guard active else { return nil }
        active = false
        return .released
    }

    private mutating func evaluate() -> ShortcutPhase? {
        if held.isEmpty { spoiled = false }
        let extra = !held.isSubset(of: target)
        if extra { spoiled = true }
        if active {
            guard held != target else { return nil }
            active = false
            return extra ? .cancelled : .released
        }
        guard held == target, !spoiled else { return nil }
        active = true
        return .pressed
    }
}

/// A passive event tap. It exists only for an enabled shortcut macOS can't register itself, and cannot suppress
/// or change keystrokes.
@MainActor
final class ChordListener {
    private var gesture: ChordGesture
    private let handler: ShortcutHandler
    private let resources = Resources()

    private final class Resources {
        var tap: CFMachPort?
        var source: CFRunLoopSource?

        deinit {
            if let source { CFRunLoopSourceInvalidate(source) }
            if let tap { CFMachPortInvalidate(tap) }
        }
    }

    init(shortcut: GlobalShortcut, handler: @escaping ShortcutHandler) throws {
        guard CGPreflightListenEventAccess() else { throw GlobalShortcutError.inputMonitoringRequired }
        gesture = ChordGesture(shortcut: shortcut)
        gesture.isStillDown = { CGEventSource.keyState(.combinedSessionState, key: $0) }
        self.handler = handler

        let mask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                         eventsOfInterest: mask, callback: { _, type, event, context in
            // Auto-paste's own ⌘V isn't the user joining another key to a held shortcut.
            let isOwnPaste = (type == .keyDown || type == .keyUp)
                && event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
            if let context, !isOwnPaste {
                let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
                let flags = event.flags.rawValue
                let repeating = type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
                let time = ChordListener.time(of: event, type: type)
                MainActor.assumeIsolated {
                    Unmanaged<ChordListener>.fromOpaque(context).takeUnretainedValue()
                        .receive(type, code: code, flags: flags, repeating: repeating, at: time)
                }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { throw GlobalShortcutError.fnListenerUnavailable }
        resources.tap = tap
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { throw GlobalShortcutError.fnListenerUnavailable }
        resources.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// When the keys moved. macOS's "your tap is now off" notices arrive here too and aren't events: making an
    /// `NSEvent` of one raises, and the tap then stayed off until the app was relaunched.
    nonisolated static func time(of event: CGEvent, type: CGEventType) -> TimeInterval {
        let now = ProcessInfo.processInfo.systemUptime
        guard type != .tapDisabledByTimeout, type != .tapDisabledByUserInput else { return now }
        return NSEvent(cgEvent: event)?.timestamp ?? now
    }

    private func receive(_ type: CGEventType, code: UInt16, flags: UInt64, repeating: Bool, at time: TimeInterval) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            let ended = gesture.reset()
            if let tap = resources.tap, CGPreflightListenEventAccess() { CGEvent.tapEnable(tap: tap, enable: true) }
            if let ended { deliver(ended, at: ProcessInfo.processInfo.systemUptime) }
        } else if let phase = gesture.read(type, code: code, flags: flags, repeating: repeating) {
            deliver(phase, at: time)
        }
    }

    /// Leaves the tap callback first. The main queue keeps press and release in order.
    private func deliver(_ phase: ShortcutPhase, at time: TimeInterval) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.handler(phase, time) }
        }
    }
}
