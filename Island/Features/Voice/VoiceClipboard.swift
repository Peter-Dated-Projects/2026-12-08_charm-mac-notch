import AppKit
import Carbon.HIToolbox

/// Voice writes the clipboard and, when the user turns on auto-paste, pastes it into the app in front. The app
/// environment chooses the system clipboard or a fake.
@MainActor
protocol VoiceClipboardWriting {
    func write(_ text: String) -> Bool
    /// Whether macOS lets Charm Notch send ⌘V (Accessibility).
    var canPaste: Bool { get }
    /// Asks macOS for that permission. Only the Settings toggle calls this.
    func requestPasteAccess() -> Bool
    /// Sends ⌘V to the app in front. Does nothing when Charm Notch itself has keyboard focus.
    @discardableResult func paste() -> Bool
}

struct PasteboardVoiceClipboard: VoiceClipboardWriting {
    let pasteboard: NSPasteboard

    func write(_ text: String) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    var canPaste: Bool { CGPreflightPostEventAccess() }

    func requestPasteAccess() -> Bool { CGRequestPostEventAccess() }

    func paste() -> Bool {
        // A pinned island or Settings is key: ⌘V would land in Charm Notch, not the user's app.
        guard canPaste, NSApp.keyWindow == nil else { return false }
        // shortcut: the V key's position on a US layout, so ⌘V on layouts that move V (plain Dvorak); look the key up
        // with UCKeyTranslate if users report it.
        let key = CGKeyCode(kVK_ANSI_V)
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        // Explicit flags, so a modifier still held from push-to-talk doesn't turn this into another shortcut.
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cgSessionEventTap)
        up.post(tap: .cgSessionEventTap)
        return true
    }
}

final class FakeVoiceClipboard: VoiceClipboardWriting {
    private(set) var writes: [String] = []
    private(set) var pastes = 0
    var canPaste = true

    func write(_ text: String) -> Bool {
        writes.append(text)
        return true
    }

    func requestPasteAccess() -> Bool { canPaste }

    func paste() -> Bool {
        guard canPaste else { return false }
        pastes += 1
        return true
    }
}
