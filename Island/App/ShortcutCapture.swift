import AppKit
import Carbon.HIToolbox

/// Accumulates a chord as long as at least one key in it is held. Only the Settings picker feeds this input.
struct ShortcutCapture {
    enum Input {
        case down(UInt16, String?, repeating: Bool = false)
        case up(UInt16)
        case modifiersChanged(UInt16)
    }

    enum Result: Equatable {
        case shortcut(GlobalShortcut)
        case rejected(String)
        case cancelled
    }

    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                                       kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    /// Keys Fn turns another key into. Pressing Fn to reach them binds the key itself, which needs no permission.
    private static let fnOutputs = Set(functionKeys + [kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown, kVK_ForwardDelete, kVK_ANSI_KeypadEnter])
    private var pressed: Set<UInt16> = []
    private var seen: [UInt16: String] = [:]
    private var sawCapsLock = false

    /// Modifiers already down when the picker starts count as part of the chord.
    init(heldFlags: UInt64 = 0) {
        for code in PhysicalKey.modifiers.keys + [PhysicalKey.fn] where PhysicalKey.isDown(code, flags: heldFlags) == true {
            pressed.insert(code)
            seen[code] = ""
        }
    }

    mutating func read(_ input: Input, flags: UInt64) -> Result? {
        switch input {
        case let .down(code, text, repeating):
            guard !repeating else { return nil }
            pressed.insert(code)
            seen[code] = Self.title(for: Int(code), text: text)
        case .up(let code):
            pressed.remove(code)
        case .modifiersChanged(let code):
            if code == PhysicalKey.capsLock {
                sawCapsLock = true
            } else if let down = PhysicalKey.isDown(code, flags: flags) {
                if down {
                    pressed.insert(code)
                    seen[code] = ""
                } else {
                    pressed.remove(code)
                }
            }
        }
        // A modifier's release can be missed while the picker gains focus; the flags say what's really down.
        pressed = pressed.filter { PhysicalKey.isDown($0, flags: flags) ?? true }
        guard pressed.isEmpty, !seen.isEmpty || sawCapsLock else { return nil }

        defer { self = Self() }
        if sawCapsLock { return .rejected("Caps Lock can't be held down, so it can't be part of a shortcut.") }
        if seen.keys.sorted() == [UInt16(kVK_Escape)] { return .cancelled }
        var keys = seen
        let regular = keys.keys.filter { !PhysicalKey.isModifier($0) }
        if keys[PhysicalKey.fn] != nil, !regular.isEmpty, regular.allSatisfy({ Self.fnOutputs.contains(Int($0)) }) {
            keys[PhysicalKey.fn] = nil
        }
        guard keys.count <= GlobalShortcut.maxKeys else { return .rejected("Use up to \(GlobalShortcut.maxKeys) keys.") }
        return .shortcut(GlobalShortcut(keys: keys))
    }

    private static func title(for code: Int, text: String?) -> String {
        if let index = functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        switch code {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_ANSI_KeypadEnter: return "Enter"
        case kVK_Escape: return "Esc"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_ForwardDelete: return "Forward Delete"
        case kVK_Home: return "Home"
        case kVK_End: return "End"
        case kVK_PageUp: return "Page Up"
        case kVK_PageDown: return "Page Down"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            guard let text, !text.isEmpty, text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
                return "Key \(code)"
            }
            return text.uppercased()
        }
    }
}
