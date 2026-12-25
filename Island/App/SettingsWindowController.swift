import AppKit
import SwiftUI

/// Charm Notch's settings window. A plain window rather than SwiftUI's `Settings` scene, because that scene can
/// only be opened from inside a SwiftUI scene, and Charm Notch also opens settings from the island's right-click
/// menu, from an app's own panel, and when the app is launched again while it is running.
///
/// It is an app window, not a preferences panel: a sidebar under the window's buttons and no title bar. While it is
/// open Charm Notch is an ordinary app, with a Dock icon and a place in Command-Tab, and goes back to living in the
/// menu bar when it closes. The window handles the standard shortcuts itself (`SettingsWindow`), because a menu-bar
/// app has no menus for them to come from.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// Set by the composition root once the environment exists.
    var content: () -> AnyView = { AnyView(EmptyView()) }
    /// The page on show. Anything that opens Settings for a reason opens it on that reason's page.
    let navigation = SettingsNavigation()
    private(set) var window: NSWindow?
    static let identifier = "island.settings"

    func show(_ page: SettingsPage? = nil) {
        if let page { navigation.page = page }
        let window = self.window ?? makeWindow()
        NSApp.setActivationPolicy(.regular)
        // Charm Notch is never the active app, so without this the window opens behind whatever is in front.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func makeWindow() -> NSWindow {
        let window = SettingsWindow(contentViewController: NSHostingController(rootView: content()))
        window.title = "Charm Notch Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier(Self.identifier)
        window.setContentSize(DesignTokens.Settings.windowSize)
        window.contentMinSize = DesignTokens.Settings.minimumSize
        window.center()
        window.delegate = self
        self.window = window
        return window
    }
}

/// The settings window, answering the shortcuts a normal app's menus would: Command-W closes, Command-M minimises,
/// Command-Q quits, and cut, copy, paste, select all, undo and redo reach the text field in use.
final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let action: Selector? = switch (flags, key) {
        case ([.command], "w"): #selector(NSWindow.performClose(_:))
        case ([.command], "m"): #selector(NSWindow.performMiniaturize(_:))
        case ([.command], "x"): #selector(NSText.cut(_:))
        case ([.command], "c"): #selector(NSText.copy(_:))
        case ([.command], "v"): #selector(NSText.paste(_:))
        case ([.command], "a"): #selector(NSText.selectAll(_:))
        case ([.command], "z"): Selector(("undo:"))
        case ([.command, .shift], "z"): Selector(("redo:"))
        default: nil
        }
        if flags == [.command], key == "q" { NSApp.terminate(self); return true }
        // Along this window's responder chain, so a focused text field gets the editing ones first.
        if let action, (firstResponder ?? self).tryToPerform(action, with: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}
