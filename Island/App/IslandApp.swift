import AppKit
import SwiftUI

/// A menu-bar utility: no Dock icon and no main window (`LSUIElement`), only the status item and the floating island.
@main
struct IslandApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Island", systemImage: "capsule.tophalf.filled") {
            IslandMenu(environment: appDelegate.environment)
        }
        Settings {
            if let environment = appDelegate.environment {
                SettingsView(environment: environment)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Built on first use, which is when SwiftUI first evaluates the scenes.
    private(set) lazy var environment: AppEnvironment? = makeEnvironment()
    private var startupError: Error?

    private func makeEnvironment() -> AppEnvironment? {
        let configuration = LaunchConfiguration.current
        // Inside the unit-test host nothing is built, so tests never share state with, or poll through, a live app.
        guard !configuration.isRunningUnitTests else { return nil }
        do {
            return try AppEnvironment(configuration: configuration)
        } catch {
            startupError = error
            return nil
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let environment = environment
        if let startupError {
            let alert = NSAlert()
            alert.messageText = "Island couldn't open its clipboard history."
            alert.informativeText = startupError.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        environment?.start()
    }
}

private struct IslandMenu: View {
    let environment: AppEnvironment?
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Show Island") { environment?.panelController.show() }
        Button("Hide Island") { environment?.panelController.hide() }
        Divider()
        Button("Settings…") {
            // A menu-bar app is not active, so without this the window can open behind whatever is in front.
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit Island") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
