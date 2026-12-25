import SwiftUI

/// One app's page: whether it is in the notch, then its own settings.
struct AppPage: View {
    let module: IslandTab
    let environment: AppEnvironment

    var body: some View {
        let apps = environment.apps
        let isOn = apps.isOn(module)
        let canChange = apps.canSet(module, on: !isOn)
        SettingsPageLayout(title: module.title, subtitle: module.blurb) {
            SettingsCard {
                SettingsRow(
                    "Show \(module.title) in the notch",
                    detail: canChange ? nil : isOn ? "At least one app stays on." : "The notch is full. Switch another app off first.",
                    isOn: Binding(get: { isOn }, set: { apps.setOn(module, $0) })
                )
                .disabled(!canChange)
            }
            switch module {
            case .files:
                Text("Drop files or GIFs on the notch to keep them there. Removing one from the shelf never touches the original.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .timer:
                Text("Set the length in the notch. It opens ready to run the last one again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .voice:
                VoicePage(environment: environment)
            case .spotify:
                SpotifyAccountSettings(library: environment.spotifyLibrary)
                if let spectrum = environment.spotify.spectrum {
                    SpotifyPage(spectrum: spectrum)
                }
            case .weather:
                WeatherPage(store: environment.weather, search: environment.placeSearch)
            case .calendar:
                CalendarPage(store: environment.calendar)
            case .chat:
                ChatPage(store: environment.chat)
            }
        }
    }
}

/// Settings → Spotify: connecting the user's own Spotify developer app, which turns on the Playlist and Queue pages.
struct SpotifyAccountSettings: View {
    let library: SpotifyLibraryStore
    @State private var clientID = ""
    @State private var copied = false

    var body: some View {
        SettingsCard {
            switch library.connection {
            case .connected(let account):
                SettingsRow(title: "Signed in as \(account.name)", detail: "Swipe left on the Spotify player for the playlist that's playing and your queue. The sign-in is kept in this Mac's Keychain.") {
                    Button("Disconnect") { Task { await library.disconnect() } }
                        .accessibilityLabel("Disconnect Spotify")
                }
            case .unknown, .signedOut, .signingIn:
                SettingsRow(title: "Show your playlist, history and queue", detail: "Spotify lets apps like Charm Notch in only through a developer app of your own. It's free and takes about five minutes. The account that creates it needs Spotify Premium.") {
                    EmptyView()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open the Spotify developer dashboard and create an app with any name. Tick Web API.")
                    HStack(spacing: 6) {
                        Text("2. Under Redirect URIs, add")
                        Text(SpotifyAuth.redirectURI)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(SpotifyAuth.redirectURI, forType: .string)
                            copied = true
                        }
                        .controlSize(.small)
                        .accessibilityLabel("Copy the redirect URI")
                    }
                    Text("3. Copy the app's Client ID and paste it here.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, DesignTokens.Settings.rowInset)
                SettingsRow(title: "Client ID", detail: library.connection == .signingIn ? "Finish signing in on the Spotify page that opened. Charm Notch never sees your password." : nil) {
                    HStack(spacing: 6) {
                        TextField("32 letters and digits", text: $clientID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .frame(width: 230)
                            .onSubmit(connect)
                            .accessibilityLabel("Spotify Client ID")
                        if library.connection == .signingIn {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Connect…", action: connect)
                                .fixedSize()
                                .disabled(!SpotifyLibraryStore.isClientID(clientID.trimmingCharacters(in: .whitespacesAndNewlines)))
                        }
                    }
                }
            }
            if let problem = library.problem, !library.isConnected {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, DesignTokens.Settings.rowInset)
            }
        }
        .onAppear { if clientID.isEmpty { clientID = library.clientID } }
        Link("Open the Spotify developer dashboard", destination: URL(string: "https://developer.spotify.com/dashboard")!)
    }

    private func connect() {
        Task { await library.connect(clientID: clientID) }
    }
}

/// Settings → Spotify: whether the header's bars follow the music.
struct SpotifyPage: View {
    let spectrum: SpotifySpectrum

    var body: some View {
        SettingsCard {
            // Turning this on is the only place Charm Notch asks for System Audio Recording.
            SettingsRow(
                "Move the bars with Spotify's sound",
                detail: "While Spotify plays, Charm Notch listens to it, and to nothing else, to draw the bars beside the notch. It keeps and sends nothing. macOS asks for System Audio Recording the first time, and shows its recording indicator in the menu bar while Charm Notch listens.",
                isOn: Binding(get: { spectrum.isEnabled }, set: { spectrum.isEnabled = $0 })
            )
            if spectrum.isEnabled {
                SettingsRow(title: "If the bars stay flat while Spotify plays", detail: "Allow Charm Notch under System Audio Recording Only.") {
                    Link("Open Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
                }
            }
        }
    }
}
