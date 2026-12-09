import SwiftUI

/// Only preferences that actually do something: clipboard capture and the floating capsule's top gap.
struct SettingsView: View {
    let environment: AppEnvironment
    @AppStorage private var topInset: Double

    init(environment: AppEnvironment) {
        self.environment = environment
        _topInset = AppStorage(wrappedValue: Preferences.defaultTopInset, Preferences.Key.topInset, store: environment.preferences.defaults)
    }

    var body: some View {
        let clipboard = environment.clipboard
        Form {
            Section("Clipboard") {
                Toggle("Capture clipboard history", isOn: Binding(
                    get: { clipboard.captureMode == .on },
                    set: { $0 ? clipboard.enableCapture() : clipboard.pauseCapture() }
                ))
                Text("Text and links only, kept on this Mac. The newest 100 unpinned entries are kept for 30 days.")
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
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: topInset) { environment.panelController.reposition() }
    }
}
