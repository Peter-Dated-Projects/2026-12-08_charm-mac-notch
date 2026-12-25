import SwiftUI

/// Settings → Calendar: access, how far ahead to look, and which calendars to show.
struct CalendarPage: View {
    let store: CalendarStore

    var body: some View {
        Group {
            SettingsCard {
                switch store.access {
                case .notAsked:
                    // This button is the only thing that makes macOS ask for calendar access.
                    SettingsRow(title: "Calendar access", detail: "Charm Notch reads events from the calendars on this Mac to list what's coming up. It never changes them, and nothing it reads leaves this Mac.") {
                        Button("Allow…") { Task { await store.requestAccess() } }
                            .accessibilityIdentifier("calendar.allow")
                    }
                case .denied:
                    SettingsRow(title: "Calendar access is off", detail: "Allow Charm Notch under Privacy & Security › Calendars, with full access: it has to read events to list them.") {
                        Button("Open System Settings", action: CalendarTabView.openPrivacySettings)
                    }
                case .allowed:
                    SettingsRow(title: "Show") {
                        Picker("Show", selection: Binding(get: { store.daysShown }, set: { store.daysShown = $0 })) {
                            Text("Today").tag(1)
                            Text("2 days").tag(2)
                            Text("3 days").tag(3)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            if store.access == .allowed {
                SettingsCard {
                    ForEach(store.calendars) { calendar in
                        SettingsRow(title: calendar.title, detail: calendar.account.isEmpty ? nil : calendar.account) {
                            HStack(spacing: 10) {
                                Circle().fill(calendar.color.color).frame(width: 10, height: 10).accessibilityHidden(true)
                                SettingsSwitch(title: "Show the \(calendar.title) calendar", isOn: Binding(get: { store.isShown(calendar) }, set: { store.setShown(calendar, $0) }))
                            }
                        }
                    }
                    if store.calendars.isEmpty {
                        SettingsNote("There are no calendars on this Mac yet.")
                    }
                }
            }
            SettingsCard {
                SettingsRow(title: "Add an account", detail: "Google, iCloud and Exchange calendars come from the accounts macOS knows. Add one there, with Calendars switched on, and it shows up here.") {
                    Button("Open Internet Accounts") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
                    }
                }
            }
        }
        .onAppear { store.reload() }
        // Access may have been changed in System Settings while this window was open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.reload() }
    }
}
