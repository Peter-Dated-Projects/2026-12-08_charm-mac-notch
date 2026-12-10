import ServiceManagement
import SwiftUI

/// Only preferences that actually do something.
struct SettingsView: View {
    let environment: AppEnvironment
    @AppStorage private var topInset: Double
    @State private var showsMenuBarIcon: Bool
    @State private var loginItemStatus = SMAppService.mainApp.status
    @State private var loginItemError: String?

    init(environment: AppEnvironment) {
        self.environment = environment
        let store = environment.preferences.defaults
        _topInset = AppStorage(wrappedValue: Preferences.defaultTopInset, Preferences.Key.topInset, store: store)
        _showsMenuBarIcon = State(initialValue: environment.preferences.showsMenuBarIcon)
    }

    var body: some View {
        let clipboard = environment.clipboard
        Form {
            Section("General") {
                Toggle("Open Island at login", isOn: Binding(
                    get: { loginItemStatus == .enabled || loginItemStatus == .requiresApproval },
                    set: setOpensAtLogin
                ))
                // Demo and test launches must not change what the Mac opens at login.
                .disabled(environment.configuration.usesFakeServices)
                if loginItemStatus == .requiresApproval {
                    HStack {
                        Text("macOS needs you to allow this in Login Items.")
                        Spacer()
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    .font(.callout)
                }
                if let loginItemError {
                    Text(loginItemError).font(.callout).foregroundStyle(.red)
                }
                Toggle("Show Island in the menu bar", isOn: Binding(
                    get: { showsMenuBarIcon },
                    set: { newValue in
                        environment.preferences.showsMenuBarIcon = newValue
                        showsMenuBarIcon = newValue
                        environment.statusItem.update()
                    }
                ))
                if !showsMenuBarIcon {
                    Text("Right-click the island for Settings and Quit. If you hide the island, open Island again from Spotlight or Finder to bring it back.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Clipboard") {
                Toggle("Capture clipboard history", isOn: Binding(
                    get: { clipboard.captureMode == .on },
                    set: { $0 ? clipboard.enableCapture() : clipboard.pauseCapture() }
                ))
                Text("Text and links only, kept on this Mac. The newest 100 unpinned entries are kept for 30 days. Passwords and codes that password managers mark as private are never saved.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Position") {
                Slider(value: $topInset, in: Preferences.topInsetRange, step: 1) {
                    Text("Gap below menu bar")
                } minimumValueLabel: {
                    Text("0")
                } maximumValueLabel: {
                    Text("24")
                }
                Text("Applies on displays without a notch. Beside a notch the island sits flush with the top of the screen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version", value: Self.version)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: topInset) { environment.panelController.reposition() }
        // The user can change it in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItemStatus = SMAppService.mainApp.status
        }
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginItemError = nil
        } catch {
            loginItemError = "Couldn't change this: \(error.localizedDescription)"
        }
        loginItemStatus = SMAppService.mainApp.status
    }

    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
