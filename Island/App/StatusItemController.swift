import AppKit

/// The menu bar icon and its menu. Plain AppKit rather than SwiftUI's `MenuBarExtra`: hiding a `MenuBarExtra`
/// through its `isInserted` binding put SwiftUI into an endless main-menu rebuild as soon as the island took
/// keyboard focus, pinning a CPU core.
@MainActor
final class StatusItemController: NSObject {
    private let preferences: Preferences
    private let showIsland: () -> Void
    private let hideIsland: () -> Void
    private let openSettings: () -> Void
    private var statusItem: NSStatusItem?

    init(preferences: Preferences, showIsland: @escaping () -> Void, hideIsland: @escaping () -> Void, openSettings: @escaping () -> Void) {
        self.preferences = preferences
        self.showIsland = showIsland
        self.hideIsland = hideIsland
        self.openSettings = openSettings
    }

    /// Shows or removes the icon to match the preference. Called at launch and when the setting changes.
    func update() {
        guard preferences.showsMenuBarIcon else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Island")
        item.button?.setAccessibilityTitle("Island")
        item.menu = makeMenu()
        statusItem = item
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Show Island", #selector(show)))
        menu.addItem(item("Hide Island", #selector(hide)))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(settings), key: ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit Island", #selector(quit), key: "q"))
        return menu
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func show() { showIsland() }
    @objc private func hide() { hideIsland() }
    @objc private func settings() { openSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
