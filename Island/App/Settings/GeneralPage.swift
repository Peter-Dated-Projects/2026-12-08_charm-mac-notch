import ServiceManagement
import SwiftUI

/// Settings → General: how Charm Notch starts, where it sits, and its version.
struct GeneralPage: View {
    let environment: AppEnvironment
    @AppStorage private var topInset: Double
    @State private var showsMenuBarIcon: Bool
    @State private var loginItemStatus = SMAppService.mainApp.status
    @State private var loginItemError: String?

    init(environment: AppEnvironment) {
        self.environment = environment
        _topInset = AppStorage(wrappedValue: Preferences.defaultTopInset, Preferences.Key.topInset, store: environment.preferences.defaults)
        _showsMenuBarIcon = State(initialValue: environment.preferences.showsMenuBarIcon)
    }

    var body: some View {
        SettingsPageLayout(title: "General") {
            SettingsCard {
                SettingsRow("Open Charm Notch at login", isOn: Binding(
                    get: { loginItemStatus == .enabled || loginItemStatus == .requiresApproval },
                    set: setOpensAtLogin
                ))
                // Demo and test launches must not change what the Mac opens at login.
                .disabled(environment.configuration.usesFakeServices)
                if loginItemStatus == .requiresApproval {
                    SettingsRow(title: "macOS needs you to allow this in Login Items.") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginItemError {
                    Text(loginItemError)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DesignTokens.Settings.rowInset)
                }
                SettingsRow(
                    "Show Charm Notch in the menu bar",
                    detail: showsMenuBarIcon ? nil : "Right-click the island for Settings and Quit. If you hide the island, open Charm Notch again from Spotlight or Finder to bring it back.",
                    isOn: Binding(
                        get: { showsMenuBarIcon },
                        set: { newValue in
                            environment.preferences.showsMenuBarIcon = newValue
                            showsMenuBarIcon = newValue
                            environment.statusItem.update()
                        }
                    )
                )
            }
            SettingsCard {
                SettingsRow(
                    title: "Gap below menu bar",
                    detail: "Applies on displays without a notch. Beside a notch the island sits flush with the top of the screen."
                ) {
                    Slider(value: $topInset, in: Preferences.topInsetRange, step: 1) {
                        Text("Gap below menu bar")
                    } minimumValueLabel: {
                        Text("0")
                    } maximumValueLabel: {
                        Text("24")
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }
            SettingsCard {
                SettingsRow(title: "Version") {
                    Text(Self.version).foregroundStyle(.secondary)
                }
                if let updater = environment.updater {
                    SettingsRow(title: "Updates", detail: updater.status.summary) {
                        if case .ready = updater.status {
                            Button("Install and Relaunch") { updater.install() }
                        } else {
                            Button("Check Now") { Task { await updater.check() } }
                                .disabled(updater.isBusy)
                        }
                    }
                }
            }
        }
        .onChange(of: topInset) { environment.panelController.reposition() }
        .onAppear { loginItemStatus = SMAppService.mainApp.status }
        // The user can change this in System Settings while the window is open.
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
