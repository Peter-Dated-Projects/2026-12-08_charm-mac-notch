import AppKit
import SwiftUI

/// Island's settings window. A plain window rather than SwiftUI's `Settings` scene, because that scene can only
/// be opened from inside a SwiftUI scene, and Island also opens settings from the island's right-click menu and
/// when the app is launched again while it is running.
@MainActor
final class SettingsWindowController {
    /// Set by the composition root once the environment exists.
    var content: () -> AnyView = { AnyView(EmptyView()) }
    private var window: NSWindow?

    func show() {
        let window = self.window ?? makeWindow()
        // Island is never the active app, so without this the window opens behind whatever is in front.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: content()))
        window.title = "Charm Notch Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("island.settings")
        window.center()
        self.window = window
        return window
    }
}
