import AppKit
import Carbon.HIToolbox

/// Modifier keys as physical keys, each side separately. Flags carry per-side bits on top of the generic ones.
enum PhysicalKey {
    struct Modifier {
        let side: UInt64
        let bothSides: UInt64
        let flag: UInt64
        let carbon: Int
        let symbol: String
        let name: String
    }

    static let fn = UInt16(kVK_Function)
    static let capsLock = UInt16(kVK_CapsLock)
    private static let command = CGEventFlags.maskCommand.rawValue
    private static let option = CGEventFlags.maskAlternate.rawValue
    private static let shift = CGEventFlags.maskShift.rawValue
    private static let control = CGEventFlags.maskControl.rawValue

    /// Device bits from IOLLEvent.h (NX_DEVICEL…KEYMASK).
    static let modifiers: [UInt16: Modifier] = [
        UInt16(kVK_Control): Modifier(side: 0x0001, bothSides: 0x2001, flag: control, carbon: controlKey, symbol: "⌃", name: "Left ⌃"),
        UInt16(kVK_RightControl): Modifier(side: 0x2000, bothSides: 0x2001, flag: control, carbon: controlKey, symbol: "⌃", name: "Right ⌃"),
        UInt16(kVK_Option): Modifier(side: 0x0020, bothSides: 0x0060, flag: option, carbon: optionKey, symbol: "⌥", name: "Left ⌥"),
        UInt16(kVK_RightOption): Modifier(side: 0x0040, bothSides: 0x0060, flag: option, carbon: optionKey, symbol: "⌥", name: "Right ⌥"),
        UInt16(kVK_Shift): Modifier(side: 0x0002, bothSides: 0x0006, flag: shift, carbon: shiftKey, symbol: "⇧", name: "Left ⇧"),
        UInt16(kVK_RightShift): Modifier(side: 0x0004, bothSides: 0x0006, flag: shift, carbon: shiftKey, symbol: "⇧", name: "Right ⇧"),
        UInt16(kVK_Command): Modifier(side: 0x0008, bothSides: 0x0018, flag: command, carbon: cmdKey, symbol: "⌘", name: "Left ⌘"),
        UInt16(kVK_RightCommand): Modifier(side: 0x0010, bothSides: 0x0018, flag: command, carbon: cmdKey, symbol: "⌘", name: "Right ⌘"),
    ]

    static func isModifier(_ code: UInt16) -> Bool { code == fn || modifiers[code] != nil }

    /// Whether a modifier key is down, from an event's raw flags. Nil for keys that aren't modifiers.
    static func isDown(_ code: UInt16, flags: UInt64) -> Bool? {
        if code == fn { return flags & CGEventFlags.maskSecondaryFn.rawValue != 0 }
        guard let modifier = modifiers[code] else { return nil }
        // Some keyboards don't report sides; then the key that changed is the one that's down.
        if flags & modifier.bothSides == 0 { return flags & modifier.flag != 0 }
        return flags & modifier.side != 0
    }
}

/// Up to three physical keys held together, modifiers included, plus the label shown when it was picked.
struct GlobalShortcut: Codable, Equatable {
    static let maxKeys = 3
    let keys: [UInt16]
    let title: String

    static let voiceDefault = Self(keys: [UInt16(kVK_Command): "", UInt16(kVK_Option): ""])
    static let fnAlone = Self(keys: [PhysicalKey.fn: ""])

    /// Regular keys map to their label; modifier labels are derived.
    init(keys titles: [UInt16: String]) {
        let keys = titles.keys.sorted()
        // ⌃⌥⇧⌘, the order macOS menus use.
        let order = [controlKey, optionKey, shiftKey, cmdKey]
        let modifiers = keys.compactMap { PhysicalKey.modifiers[$0] }.sorted {
            (order.firstIndex(of: $0.carbon) ?? 0, $0.name) < (order.firstIndex(of: $1.carbon) ?? 0, $1.name)
        }
        let regular = keys.filter { !PhysicalKey.isModifier($0) }.map { titles[$0] ?? "Key \($0)" }
        if GlobalShortcut(keys: keys, title: "").hotKey != nil {
            // macOS matches either side of a modifier here, so don't name a side.
            self.init(keys: keys, title: modifiers.map(\.symbol).joined() + regular.joined())
        } else if keys == [PhysicalKey.fn] {
            self.init(keys: keys, title: "Fn/Globe")
        } else {
            let parts = (keys.contains(PhysicalKey.fn) ? ["Fn"] : []) + modifiers.map(\.name) + regular
            self.init(keys: keys, title: parts.joined(separator: " + "))
        }
    }

    private init(keys: [UInt16], title: String) {
        self.keys = keys
        self.title = title
    }

    var usesFn: Bool { keys.contains(PhysicalKey.fn) }
    var isSupported: Bool { (1...Self.maxKeys).contains(keys.count) && !keys.contains(PhysicalKey.capsLock) }

    /// One regular key plus any of ⌘⌥⇧⌃ can be a system hot key: no permission, and macOS keeps the keys from
    /// reaching other apps. Anything else needs the Input Monitoring listener.
    var hotKey: (code: UInt32, modifiers: UInt32)? {
        let regular = keys.filter { !PhysicalKey.isModifier($0) }
        guard regular.count == 1, !usesFn else { return nil }
        let modifiers = keys.compactMap { PhysicalKey.modifiers[$0]?.carbon }.reduce(0, |)
        return (UInt32(regular[0]), UInt32(modifiers))
    }

    func matchesKeys(of other: Self) -> Bool { keys == other.keys }

    private enum CodingKeys: String, CodingKey { case keys, title, keyCode, modifiers }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        if let keys = try container.decodeIfPresent([UInt16].self, forKey: .keys) {
            self.keys = keys
            return
        }
        // Earlier builds stored one key code and Carbon modifier masks.
        let code = try container.decode(UInt32.self, forKey: .keyCode)
        let mask = try container.decode(UInt32.self, forKey: .modifiers)
        var keys: Set<UInt16> = code == UInt32(kVK_Function) ? [] : [UInt16(code)]
        for (bit, key) in [(cmdKey, kVK_Command), (optionKey, kVK_Option), (shiftKey, kVK_Shift), (controlKey, kVK_Control),
                           (Int(kEventKeyModifierFnMask), kVK_Function)] where mask & UInt32(bit) != 0 {
            keys.insert(UInt16(key))
        }
        self.keys = keys.sorted()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keys, forKey: .keys)
        try container.encode(title, forKey: .title)
    }
}

/// `time` is when the key moved, in seconds since startup, not when the app got to it: opening the microphone holds
/// up the main thread for longer than a tap lasts.
typealias ShortcutHandler = @MainActor (_ phase: ShortcutPhase, _ time: TimeInterval) -> Void

/// A push-to-talk chord going down, coming up, or interrupted by another key.
enum ShortcutPhase: Equatable {
    case pressed
    case released
    case cancelled
}

@MainActor
protocol GlobalShortcutRegistering: AnyObject {
    /// Replaces the last registration only if the new chord was accepted.
    func register(_ shortcut: GlobalShortcut, handler: @escaping ShortcutHandler) throws
    func unregister()
    /// Called only from the user's explicit permission button in Settings.
    func requestInputMonitoring() -> Bool
}

enum GlobalShortcutError: LocalizedError {
    case inputMonitoringRequired
    case fnListenerUnavailable

    var errorDescription: String? {
        switch self {
        case .inputMonitoringRequired: "Allow Input Monitoring to use this shortcut."
        case .fnListenerUnavailable: "Couldn't listen for this shortcut. Check Input Monitoring, then quit and reopen Charm Notch."
        }
    }
}

/// Uses a registered hot key where macOS supports one, and an opt-in passive listener for any other chord.
@MainActor
final class SystemGlobalShortcut: GlobalShortcutRegistering {
    private static let signature: OSType = 0x43684E74 // ChNt
    private let resources = Resources()
    private var chordListener: ChordListener?
    private var serial: UInt32 = 0
    private var activeID: UInt32?
    private var handler: ShortcutHandler?
    private var isDown = false

    private final class Resources {
        var hotKey: EventHotKeyRef?
        var handler: EventHandlerRef?

        deinit {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            if let handler { RemoveEventHandler(handler) }
        }
    }

    func register(_ shortcut: GlobalShortcut, handler: @escaping ShortcutHandler) throws {
        guard let key = shortcut.hotKey else {
            let listener = try ChordListener(shortcut: shortcut, handler: handler)
            unregister()
            chordListener = listener
            return
        }
        let target = GetApplicationEventTarget()
        if resources.handler == nil {
            let types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            let status = InstallEventHandler(target, { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var hotKey = EventHotKeyID()
                let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                               nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
                guard status == noErr else { return status }
                let phase: ShortcutPhase = GetEventKind(event) == UInt32(kEventHotKeyPressed) ? .pressed : .released
                let time = GetEventTime(event)
                return MainActor.assumeIsolated {
                    let owner = Unmanaged<SystemGlobalShortcut>.fromOpaque(context).takeUnretainedValue()
                    guard hotKey.signature == SystemGlobalShortcut.signature, hotKey.id == owner.activeID else { return OSStatus(eventNotHandledErr) }
                    owner.deliver(phase, at: time)
                    return noErr
                }
            }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &resources.handler)
            guard status == noErr else { throw RegistrationError(status: status) }
        }
        serial &+= 1
        let identifier = EventHotKeyID(signature: Self.signature, id: serial)
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(key.code, key.modifiers, identifier, target, OptionBits(kEventHotKeyExclusive), &hotKey)
        guard status == noErr, let hotKey else { throw RegistrationError(status: status) }
        unregister()
        resources.hotKey = hotKey
        activeID = identifier.id
        self.handler = handler
    }

    /// Key repeat can resend the press; only the first press and the matching release go through.
    private func deliver(_ phase: ShortcutPhase, at time: TimeInterval) {
        switch phase {
        case .pressed:
            guard !isDown else { return }
            isDown = true
        case .released, .cancelled:
            guard isDown else { return }
            isDown = false
        }
        handler?(phase, time)
    }

    func requestInputMonitoring() -> Bool {
        CGPreflightListenEventAccess() || CGRequestListenEventAccess()
    }

    func unregister() {
        chordListener = nil
        if let hotKey = resources.hotKey { UnregisterEventHotKey(hotKey) }
        resources.hotKey = nil
        activeID = nil
        handler = nil
        isDown = false
    }

    private struct RegistrationError: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            status == eventHotKeyExistsErr ? "That shortcut is already in use. Choose another." : "macOS couldn't register that shortcut. Try another."
        }
    }
}

@MainActor
final class FakeGlobalShortcut: GlobalShortcutRegistering {
    var rejectsRegistration = false
    var inputMonitoringAllowed = false
    var grantsInputMonitoringOnRequest = false
    private(set) var inputMonitoringRequests = 0
    private(set) var registered: GlobalShortcut?
    private var handler: ShortcutHandler?

    func register(_ shortcut: GlobalShortcut, handler: @escaping ShortcutHandler) throws {
        if rejectsRegistration { throw CocoaError(.featureUnsupported) }
        if shortcut.hotKey == nil, !inputMonitoringAllowed { throw GlobalShortcutError.inputMonitoringRequired }
        registered = shortcut
        self.handler = handler
    }

    func unregister() {
        registered = nil
        handler = nil
    }

    func requestInputMonitoring() -> Bool {
        inputMonitoringRequests += 1
        inputMonitoringAllowed = inputMonitoringAllowed || grantsInputMonitoringOnRequest
        return inputMonitoringAllowed
    }

    func trigger(_ phase: ShortcutPhase, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        handler?(phase, time)
    }
}
