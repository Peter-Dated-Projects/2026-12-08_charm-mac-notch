import SwiftUI

/// Settings → Voice: the microphone, what happens to a finished transcript, and the push-to-talk shortcut.
struct VoicePage: View {
    let environment: AppEnvironment
    @AppStorage private var opensDuringTranscription: Bool
    @State private var inputs: [AudioInput] = []
    @State private var canPaste = false

    init(environment: AppEnvironment) {
        self.environment = environment
        _opensDuringTranscription = AppStorage(wrappedValue: true, Preferences.Key.voiceOpensDuringTranscription, store: environment.preferences.defaults)
    }

    var body: some View {
        let shortcuts = environment.voiceShortcuts
        let voice = environment.voice
        let missing = voice.inputDeviceUID.map { chosen in !inputs.contains { $0.uid == chosen } } ?? false
        Group {
            SettingsCard {
                SettingsRow(
                    title: "Microphone",
                    detail: missing ? "That microphone isn't connected, so recordings use the system default until it's back." : nil
                ) {
                    Picker("Microphone", selection: Binding(get: { voice.inputDeviceUID }, set: { voice.inputDeviceUID = $0 })) {
                        Text("System default").tag(String?.none)
                        ForEach(inputs) { Text($0.name).tag(Optional($0.uid)) }
                        if missing, let chosen = voice.inputDeviceUID {
                            Text("Not connected").tag(Optional(chosen))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow(
                    "Paste transcripts into the app you're in",
                    detail: !voice.autoPastesNotes ? nil : canPaste
                        ? "When a transcript finishes, Charm Notch copies it and presses ⌘V in the app in front. It doesn't paste while the notch or Settings has keyboard focus."
                        : "Auto-paste needs Accessibility permission, which lets Charm Notch press ⌘V for you. It doesn't read or record anything with it.",
                    isOn: Binding(get: { voice.autoPastesNotes }, set: setAutoPaste)
                )
                if voice.autoPastesNotes, !canPaste {
                    SettingsRow(title: "Accessibility isn't allowed yet") {
                        Link("Open Accessibility Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
                SettingsRow("Open notch while transcribing", isOn: $opensDuringTranscription)
            }
            SettingsCard {
                SettingsRow("Enable push-to-talk shortcut", isOn: Binding(get: { shortcuts.enabled }, set: shortcuts.setEnabled))
                SettingsRow(title: "Push to talk") {
                    ShortcutPicker(shortcut: shortcuts.shortcut, onChange: shortcuts.setShortcut,
                                   onCaptureChanged: shortcuts.captureChanged, onRejected: shortcuts.rejectCapture)
                        .fixedSize()
                }
                SettingsRow(
                    "Double-tap for hands-free",
                    detail: "Tap the shortcut twice and recording stays on until you press it again. A single tap records nothing.",
                    isOn: Binding(get: { shortcuts.handsFree }, set: shortcuts.setHandsFree)
                )
                if let error = shortcuts.error {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, DesignTokens.Settings.rowInset)
                }
                if let needed = shortcuts.pendingInputMonitoringShortcut {
                    SettingsRow(
                        title: "\(needed.title) needs Input Monitoring",
                        detail: "Charm Notch checks only for your chosen shortcut and doesn't save keystrokes."
                    ) {
                        VStack(alignment: .trailing, spacing: 6) {
                            Button("Request Permission", action: shortcuts.requestInputMonitoring)
                            Link("Open Input Monitoring Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
                        }
                    }
                }
                let chosen = shortcuts.pendingInputMonitoringShortcut ?? shortcuts.shortcut
                if chosen.hotKey == nil {
                    SettingsNote("Charm Notch only listens for this shortcut, so its keys still reach the app you're in."
                                 + (chosen.usesFn ? " To stop Fn/Globe opening Emoji or Dictation, set ‘Press 🌐 key to’ to ‘Do Nothing’ in macOS Keyboard settings." : ""))
                }
                SettingsNote("Hold the shortcut in any app to record; release it to transcribe. To change it, hold up to three keys, then release them all. In Voice, holding Return works the same way.")
            }
        }
        .onAppear(perform: refreshSystemState)
        // The user can change these in System Settings, or plug in a microphone, while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemState()
        }
    }

    private func refreshSystemState() {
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
}
