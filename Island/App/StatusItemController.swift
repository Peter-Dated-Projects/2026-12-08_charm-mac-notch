import AppKit

/// The menu bar icon and its menu. Plain AppKit rather than SwiftUI's `MenuBarExtra`: hiding a `MenuBarExtra`
/// through its `isInserted` binding put SwiftUI into an endless main-menu rebuild as soon as the island took
/// keyboard focus, pinning a CPU core.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let preferences: Preferences
    private let updater: AppUpdater?
    private let installItem = NSMenuItem(title: "", action: #selector(installUpdate), keyEquivalent: "")
    private let showIsland: () -> Void
    private let hideIsland: () -> Void
    private let openSettings: () -> Void
    private var statusItem: NSStatusItem?

    init(preferences: Preferences, updater: AppUpdater?, showIsland: @escaping () -> Void, hideIsland: @escaping () -> Void,
         openSettings: @escaping () -> Void) {
        self.preferences = preferences
        self.updater = updater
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
        item.button?.image = NSImage(systemSymbolName: "capsule.tophalf.filled", accessibilityDescription: "Charm Notch")
        item.button?.setAccessibilityTitle("Charm Notch")
        item.menu = makeMenu()
        statusItem = item
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(item("Show Charm Notch", #selector(show)))
        menu.addItem(item("Hide Charm Notch", #selector(hide)))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(settings), key: ","))
        if updater != nil {
            installItem.target = self
            menu.addItem(installItem)
            menu.addItem(item("Check for Updates…", #selector(checkForUpdates)))
            menu.delegate = self
        }
        menu.addItem(.separator())
        menu.addItem(item("Quit Charm Notch", #selector(quit), key: "q"))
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
    @objc private func installUpdate() { updater?.install() }

    /// Settings shows the result.
    @objc private func checkForUpdates() {
        openSettings()
        Task { await updater?.check() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard case .ready(let title) = updater?.status else { return installItem.isHidden = true }
        installItem.title = "Install Update \(title) and Relaunch"
        installItem.isHidden = false
    }
}
