import AppKit
import OSLog
import SwiftUI

private let log = Logger(subsystem: "app.charm.Island", category: "app")

/// A menu-bar utility: no Dock icon and no main window (`LSUIElement`), only the floating island and, unless the
/// user turns it off, a menu bar icon. Both are AppKit, owned by `AppEnvironment`.
@main
struct IslandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // SwiftUI needs one scene. This one is never opened: settings live in SettingsWindowController, and with
        // its commands removed, Command-comma can't open this empty window either.
        Settings { EmptyView() }
            .commandsRemoved()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let configuration = LaunchConfiguration.current
        // Inside the unit-test host nothing is built, so tests never share state with, or poll through, a live app.
        guard !configuration.isRunningUnitTests else { return }
        do {
            let environment = try AppEnvironment(configuration: configuration)
            self.environment = environment
            environment.start()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Charm Notch couldn't open its Files folder."
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    /// `charmnotch://` URLs, from Raycast or anywhere else. One that arrives at launch is handled after
    /// `applicationDidFinishLaunching`, so the environment exists by then.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let environment else { return }
        for url in urls {
            guard let link = DeepLink(url: url) else {
                log.notice("ignored URL \(url.absoluteString, privacy: .public)")
                continue
            }
            environment.handle(link)
        }
    }

    /// Opening Charm Notch again while it runs (from Spotlight, Finder or the Dock) shows the island. With the menu
    /// bar icon turned off it also opens Settings, since that may be the only way the user has to reach them.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let environment else { return false }
        environment.panelController.show()
        if !environment.preferences.showsMenuBarIcon { environment.settingsWindow.show() }
        return false
    }
}
