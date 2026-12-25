import AppKit
import SwiftUI

struct SpotifyTabView: View {
    let store: SpotifyStore

    var body: some View {
        Group {
            switch store.status {
            case .connecting:
                StatusMessage(
                    symbol: "music.note",
                    title: "Connecting to Spotify…",
                    message: "If macOS asks whether Charm Notch may control Spotify, choose Allow.",
                    showsProgress: true
                )
            case .notInstalled:
                StatusMessage(
                    symbol: "questionmark.app",
                    title: "Spotify isn't installed",
                    message: "Charm Notch controls the Spotify desktop app. Install and open it, and it shows up here."
                )
            case .notRunning:
                StatusMessage(
                    symbol: "zzz",
                    title: "Spotify isn't running",
                    message: "Open it to see and control what's playing.",
                    primary: StatusAction(title: "Open Spotify", identifier: "spotify.open") {
                        Task { await store.openSpotify() }
                    }
                )
            case .permissionDenied:
                StatusMessage(
                    symbol: "lock",
                    title: "Charm Notch can't control Spotify",
                    message: "Turn on Spotify for Charm Notch in System Settings → Privacy & Security → Automation.",
                    tint: DesignTokens.warning,
                    primary: StatusAction(title: "Open Settings", identifier: "spotify.settings") { Self.openAutomationSettings() },
                    secondary: StatusAction(title: "Try Again", identifier: "spotify.retry") {
                        Task { await store.retry() }
                    }
                )
            case .failed(let message):
                StatusMessage(
                    symbol: "exclamationmark.triangle",
                    title: "Couldn't reach Spotify",
                    message: message,
                    tint: DesignTokens.warning,
                    primary: StatusAction(title: "Try Again", identifier: "spotify.retry") {
                        Task { await store.retry() }
                    }
                )
            case .ready(let playback):
                SpotifyPlayerView(store: store, playback: playback)
            }
        }
    }

    private static func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// A compact player: artwork beside the track and its controls, with the scrubber across the bottom.
struct SpotifyPlayerView: View {
    let store: SpotifyStore
    let playback: SpotifyPlayback

    // While a slider is being dragged it shows the draft; the command is sent once, on release.
    @State private var seekDraft: Double?
    @State private var isSeeking = false
    @State private var volumeDraft: Double?
    @State private var isAdjustingVolume = false

    private static let artworkSize: CGFloat = 88

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Artwork(url: playback.track?.artworkURL, state: playback.state, size: Self.artworkSize)
                VStack(alignment: .leading, spacing: 0) {
                    nowPlaying
                    Spacer(minLength: 4)
                    controls
                }
                .frame(height: Self.artworkSize)
            }
            Spacer(minLength: 8)
            progress
        }
        .padding(.horizontal, DesignTokens.contentInset)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    // MARK: Now playing

    @ViewBuilder private var nowPlaying: some View {
        if let track = playback.track {
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title.isEmpty ? "Unknown track" : track.title)
                    .font(.islandTitle)
                    .foregroundStyle(DesignTokens.textPrimary)
                    .accessibilityIdentifier("spotify.title")
                Text(track.artist ?? "Unknown artist")
                    .font(.islandBody)
                    .foregroundStyle(DesignTokens.textSecondary)
                    .accessibilityIdentifier("spotify.artist")
                if let album = track.album {
                    Text(album)
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.textTertiary)
                        .padding(.top, 1)
                        .accessibilityIdentifier("spotify.album")
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("Nothing playing")
                    .font(.islandTitle)
                    .foregroundStyle(DesignTokens.textPrimary)
                    .accessibilityIdentifier("spotify.title")
                Text("Pick something in Spotify and it shows up here.")
                    .font(.islandFootnote)
                    .foregroundStyle(DesignTokens.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 2) {
            TransportButton(systemName: "backward.fill", label: "Previous track", identifier: "spotify.previous", isPending: store.pendingCommand == .previous) {
                Task { await store.send(.previous) }
            }
            Button {
                Task { await store.send(.playPause) }
            } label: {
                Image(systemName: playback.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(DesignTokens.background)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(DesignTokens.textPrimary))
                    .contentShape(Circle())
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, 4)
            .accessibilityLabel(playback.state == .playing ? "Pause" : "Play")
            .accessibilityIdentifier("spotify.playpause")
            TransportButton(systemName: "forward.fill", label: "Next track", identifier: "spotify.next", isPending: store.pendingCommand == .next) {
                Task { await store.send(.next) }
            }
            Spacer(minLength: 12)
            volume
        }
        // The first button's glyph, not its hover circle, lines up with the text above it.
        .padding(.leading, -6)
    }

    private var volume: some View {
        let shown = volumeDraft ?? Double(playback.volume)
        return HStack(spacing: 6) {
            Image(systemName: shown == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(DesignTokens.glyph)
                .frame(width: 16)
                .accessibilityHidden(true)
            SlimSlider(
                value: Binding(
                    get: { shown },
                    set: { newValue in
                        // Keyboard and VoiceOver adjust in single steps with no drag, so those commit directly.
                        if isAdjustingVolume { volumeDraft = newValue } else { commitVolume(newValue) }
                    }
                ),
                range: 0...100
            ) { editing in
                isAdjustingVolume = editing
                if !editing, let target = volumeDraft { commitVolume(target) }
            }
            .frame(width: 72)
            .accessibilityLabel("Spotify volume")
            .accessibilityValue("\(Int(shown.rounded())) percent")
            .accessibilityIdentifier("spotify.volume")
        }
        .help("Spotify's own volume, not the system volume")
    }

    private func commitVolume(_ value: Double) {
        volumeDraft = nil
        Task { await store.send(.setVolume(Int(value.rounded()))) }
    }

    // MARK: Progress

    private var progress: some View {
        // Ticks twice a second so the position advances between polls without waiting on Spotify.
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = playback.track?.duration
            let position = seekDraft ?? store.position(at: context.date)
            HStack(spacing: 10) {
                Text(Self.clock(position))
                    .frame(width: 32, alignment: .leading)
                SlimSlider(
                    value: Binding(
                        get: { min(position, duration ?? 0) },
                        set: { newValue in
                            if isSeeking { seekDraft = newValue } else { commitSeek(newValue) }
                        }
                    ),
                    range: 0...max(duration ?? 1, 1)
                ) { editing in
                    isSeeking = editing
                    if !editing, let target = seekDraft { commitSeek(target) }
                }
                .disabled(duration == nil)
                .accessibilityLabel("Track position")
                .accessibilityValue(Self.clock(position))
                .accessibilityIdentifier("spotify.seek")
                Text(duration.map(Self.clock) ?? "--:--")
                    .frame(width: 32, alignment: .trailing)
            }
            .font(.islandCaption)
            .monospacedDigit()
            .foregroundStyle(DesignTokens.textTertiary)
        }
    }

    private func commitSeek(_ seconds: Double) {
        seekDraft = nil
        Task { await store.send(.seek(seconds)) }
    }

    /// Formats seconds as m:ss, tolerating negative and non-finite input.
    static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "--:--" }
        let total = Int(max(0, seconds))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct TransportButton: View {
    let systemName: String
    let label: String
    let identifier: String
    let isPending: Bool
    let action: () -> Void

    var body: some View {
        IconButton(systemName: systemName, label: label, tint: DesignTokens.textPrimary, size: 30, glyphSize: 13, action: action)
            .opacity(isPending ? 0.45 : 1)
            .accessibilityIdentifier(identifier)
    }
}

/// Album art, which also carries the playback state: it dims under a pause mark when nothing is sounding.
/// The art is a nice-to-have, so any failure to load or decode leaves the placeholder in place.
private struct Artwork: View {
    let url: URL?
    let state: SpotifyPlayerState
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous)
        AsyncImage(url: url, transaction: Transaction(animation: DesignTokens.quick)) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    DesignTokens.surface
                    Image(systemName: "music.note")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(DesignTokens.glyph)
                }
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if state != .playing, url != nil {
                ZStack {
                    Color.black.opacity(0.45)
                    Image(systemName: state == .paused ? "pause.fill" : "stop.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .transition(.opacity)
            }
        }
        .clipShape(shape)
        // Keeps a dark cover from dissolving into the black around it.
        .overlay(shape.strokeBorder(DesignTokens.hairline))
        .animation(DesignTokens.quick, value: state)
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Playback \(state.rawValue)")
        .accessibilityIdentifier("spotify.state")
    }
}
