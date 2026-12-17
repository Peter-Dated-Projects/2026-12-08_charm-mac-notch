import AppKit
import SwiftUI

/// Only the focused recorder button in Settings handles keys while picking a shortcut.
struct ShortcutPicker: NSViewRepresentable {
    let shortcut: GlobalShortcut
    let onChange: (GlobalShortcut) -> Void
    let onCaptureChanged: (Bool) -> Void
    let onRejected: (String) -> Void

    func makeNSView(context: Context) -> ShortcutButton {
        ShortcutButton()
    }

    func updateNSView(_ view: ShortcutButton, context: Context) {
        view.shortcutTitle = shortcut.title
        view.onChange = onChange
        view.onCaptureChanged = onCaptureChanged
        view.onRejected = onRejected
        if !view.isCapturing { view.title = shortcut.title }
    }

    static func dismantleNSView(_ view: ShortcutButton, coordinator: ()) {
        view.endCapture()
    }

    final class ShortcutButton: NSButton {
        var shortcutTitle = ""
        var onChange: (GlobalShortcut) -> Void = { _ in }
        var onCaptureChanged: (Bool) -> Void = { _ in }
        var onRejected: (String) -> Void = { _ in }
        var isCapturing: Bool { capture != nil }
        private var capture: ShortcutCapture?
        private var keyMonitor: Any?
        private var windowObserver: NSObjectProtocol?

        init() {
            super.init(frame: .zero)
            bezelStyle = .rounded
            target = self
            action = #selector(beginCapture)
            setAccessibilityLabel("Change Voice shortcut")
            setAccessibilityHelp("Hold up to three keys, then release them all to save. Press Escape alone to cancel.")
            toolTip = "Click to change the Voice shortcut"
        }

        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { true }

        @objc private func beginCapture() {
            guard !isCapturing else { return endCapture() }
            guard let window, window.makeFirstResponder(self) else { return }
            // Local and temporary: this runs before menus handle the chord, and only when this button has focus.
            guard let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged], handler: { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self, let window = self.window, window.isKeyWindow, window.firstResponder === self,
                          event.window == nil || event.window === window, self.isCapturing else { return false }
                    self.read(event)
                    return true
                }
                return consumed ? nil : event
            }) else {
                onRejected("Couldn't read a shortcut. Try again.")
                return
            }
            keyMonitor = monitor
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.endCapture() }
            }
            capture = ShortcutCapture(heldFlags: UInt64(NSEvent.modifierFlags.rawValue))
            title = "Press a shortcut…"
            onCaptureChanged(true)
        }

        override func resignFirstResponder() -> Bool {
            endCapture()
            return super.resignFirstResponder()
        }

        private func read(_ event: NSEvent) {
            let input: ShortcutCapture.Input
            switch event.type {
            case .keyDown:
                title = "Release keys to save…"
                input = .down(event.keyCode, event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers,
                              repeating: event.isARepeat)
            case .keyUp: input = .up(event.keyCode)
            case .flagsChanged: input = .modifiersChanged(event.keyCode)
            default: return
            }
            switch capture?.read(input, flags: UInt64(event.modifierFlags.rawValue)) {
            case .shortcut(let shortcut): endCapture(accepting: shortcut)
            case .cancelled: endCapture()
            case .rejected(let message):
                title = "Try another shortcut…"
                onRejected(message)
            case nil: break
            }
        }

        func endCapture(accepting shortcut: GlobalShortcut? = nil) {
            guard isCapturing else { return }
            capture = nil
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
            keyMonitor = nil
            windowObserver = nil
            title = shortcutTitle
            if let shortcut { onChange(shortcut) }
            onCaptureChanged(false)
        }
    }
}
