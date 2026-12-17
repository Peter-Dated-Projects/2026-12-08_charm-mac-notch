import ServiceManagement
import SwiftUI

/// Only preferences that actually do something.
struct SettingsView: View {
    let environment: AppEnvironment
    @AppStorage private var topInset: Double
    @AppStorage private var opensDuringTranscription: Bool
    @State private var showsMenuBarIcon: Bool
    @State private var loginItemStatus = SMAppService.mainApp.status
    @State private var loginItemError: String?
    @State private var inputs: [AudioInput] = []
    @State private var canPaste = false

    init(environment: AppEnvironment) {
        self.environment = environment
        let store = environment.preferences.defaults
        _topInset = AppStorage(wrappedValue: Preferences.defaultTopInset, Preferences.Key.topInset, store: store)
        _opensDuringTranscription = AppStorage(wrappedValue: true, Preferences.Key.voiceOpensDuringTranscription, store: store)
        _showsMenuBarIcon = State(initialValue: environment.preferences.showsMenuBarIcon)
    }

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open Charm Notch at login", isOn: Binding(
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
                Toggle("Show Charm Notch in the menu bar", isOn: Binding(
                    get: { showsMenuBarIcon },
                    set: { newValue in
                        environment.preferences.showsMenuBarIcon = newValue
                        showsMenuBarIcon = newValue
                        environment.statusItem.update()
                    }
                ))
                if !showsMenuBarIcon {
                    Text("Right-click the island for Settings and Quit. If you hide the island, open Charm Notch again from Spotlight or Finder to bring it back.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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
            Section("Voice") {
                let shortcuts = environment.voiceShortcuts
                let voice = environment.voice
                Picker("Microphone", selection: Binding(get: { voice.inputDeviceUID }, set: { voice.inputDeviceUID = $0 })) {
                    Text("System default").tag(String?.none)
                    ForEach(inputs) { Text($0.name).tag(Optional($0.uid)) }
                    if let chosen = voice.inputDeviceUID, !inputs.contains(where: { $0.uid == chosen }) {
                        Text("Not connected").tag(Optional(chosen))
                    }
                }
                if let chosen = voice.inputDeviceUID, !inputs.contains(where: { $0.uid == chosen }) {
                    Text("That microphone isn't connected, so recordings use the system default until it's back.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Toggle("Paste transcripts into the app you're in", isOn: Binding(get: { voice.autoPastesNotes }, set: setAutoPaste))
                if voice.autoPastesNotes {
                    Text(canPaste
                         ? "When a transcript finishes, Charm Notch copies it and presses ⌘V in the app in front. It doesn't paste while the notch or Settings has keyboard focus."
                         : "Auto-paste needs Accessibility permission, which lets Charm Notch press ⌘V for you. It doesn't read or record anything with it.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if !canPaste {
                        Link("Open Accessibility Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                Toggle("Open notch while transcribing", isOn: $opensDuringTranscription)
                Toggle("Enable push-to-talk shortcut", isOn: Binding(get: { shortcuts.enabled }, set: shortcuts.setEnabled))
                LabeledContent("Push to talk") {
                    ShortcutPicker(shortcut: shortcuts.shortcut, onChange: shortcuts.setShortcut,
                                   onCaptureChanged: shortcuts.captureChanged, onRejected: shortcuts.rejectCapture)
                }
                if let error = shortcuts.error {
                    Text(error).font(.callout).foregroundStyle(DesignTokens.danger)
                }
                if let needed = shortcuts.pendingInputMonitoringShortcut {
                    Text("\(needed.title) needs Input Monitoring. Charm Notch checks only for your chosen shortcut and doesn't save keystrokes.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    HStack {
                        Link("Open Input Monitoring Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
                        Spacer()
                        Button("Request Permission", action: shortcuts.requestInputMonitoring)
                    }
                }
                let chosen = shortcuts.pendingInputMonitoringShortcut ?? shortcuts.shortcut
                if chosen.hotKey == nil {
                    Text("Charm Notch only listens for this shortcut, so its keys still reach the app you're in."
                         + (chosen.usesFn ? " To stop Fn/Globe opening Emoji or Dictation, set ‘Press 🌐 key to’ to ‘Do Nothing’ in macOS Keyboard settings." : ""))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Text("Hold the shortcut in any app to record; release it to transcribe. To change it, hold up to three keys, then release them all. In Voice, holding Return works the same way.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version", value: Self.version)
                if let updater = environment.updater {
                    UpdateRow(updater: updater)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: topInset) { environment.panelController.reposition() }
        .onAppear(perform: refreshSystemState)
        // The user can change these in System Settings, or plug in a microphone, while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState()
        }
    }

    private func refreshSystemState() {
        loginItemStatus = SMAppService.mainApp.status
        inputs = environment.recorder.availableInputs()
        canPaste = environment.voiceClipboard.canPaste
    }

    /// Turning auto-paste on is the only place Charm Notch asks for Accessibility.
    private func setAutoPaste(_ on: Bool) {
        if on, !environment.voiceClipboard.canPaste {
            canPaste = environment.voiceClipboard.requestPasteAccess()
        }
        environment.voice.autoPastesNotes = on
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

    private struct UpdateRow: View {
        let updater: AppUpdater

        var body: some View {
            LabeledContent {
                if case .ready = updater.status {
                    Button("Install and Relaunch") { updater.install() }
                } else {
                    Button("Check Now") { Task { await updater.check() } }
                        .disabled(updater.isBusy)
                }
            } label: {
                Text("Updates")
                Text(updater.status.summary)
            }
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
