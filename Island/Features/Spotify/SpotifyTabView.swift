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
                    message: "If macOS asks whether Island may control Spotify, choose Allow.",
                    showsProgress: true
                )
            case .notInstalled:
                StatusMessage(
                    symbol: "questionmark.app",
                    title: "Spotify isn't installed",
                    message: "Island controls the Spotify desktop app. Install it, open it, and it will appear here."
                )
            case .notRunning:
                StatusMessage(
                    symbol: "play.slash",
                    title: "Spotify isn't running",
                    message: "Open Spotify to see what's playing and control it from here.",
                    primary: StatusAction(title: "Open Spotify", identifier: "spotify.open") {
                        Task { await store.openSpotify() }
                    }
                )
            case .permissionDenied:
                StatusMessage(
                    symbol: "lock",
                    title: "Island can't control Spotify",
                    message: "Turn on Spotify for Island in System Settings → Privacy & Security → Automation, then try again.",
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
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
    }

    private static func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }
}

private struct SpotifyPlayerView: View {
    let store: SpotifyStore
    let playback: SpotifyPlayback

    // While a slider is being dragged it shows the draft; the command is sent once, on release.
    @State private var seekDraft: Double?
    @State private var isSeeking = false
    @State private var volumeDraft: Double?
    @State private var isAdjustingVolume = false

    var body: some View {
        // Spread over the full height so the panel reads as one composition rather than a block with a gap below.
        VStack(spacing: 0) {
            nowPlaying
            Spacer(minLength: 6)
            progress
            Spacer(minLength: 6)
            transport
            Spacer(minLength: 6)
            volume
        }
        .padding(.top, 8)
    }

    // MARK: Now playing

    private var nowPlaying: some View {
        HStack(spacing: 12) {
            Artwork(url: playback.track?.artworkURL)
            VStack(alignment: .leading, spacing: 2) {
                if let track = playback.track {
                    Group {
                        Text(track.title.isEmpty ? "Unknown track" : track.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(DesignTokens.textPrimary)
                            .accessibilityIdentifier("spotify.title")
                        Text(track.artist ?? "Unknown artist")
                            .font(.system(size: 12.5))
                            .foregroundStyle(DesignTokens.textSecondary)
                            .accessibilityIdentifier("spotify.artist")
                        if let album = track.album {
                            Text(album)
                                .font(.system(size: 11.5))
                                .foregroundStyle(DesignTokens.textTertiary)
                                .accessibilityIdentifier("spotify.album")
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                } else {
                    Text("Nothing playing")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DesignTokens.textPrimary)
                        .accessibilityIdentifier("spotify.title")
                    Text("Pick something in Spotify and it will show up here.")
                        .font(.system(size: 12))
                        .foregroundStyle(DesignTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Text(stateTitle)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(playback.state == .playing ? DesignTokens.accent : DesignTokens.textSecondary)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(DesignTokens.surface))
                .accessibilityIdentifier("spotify.state")
                .accessibilityLabel("Playback \(stateTitle.lowercased())")
        }
    }

    private var stateTitle: String {
        switch playback.state {
        case .playing: "PLAYING"
        case .paused: "PAUSED"
        case .stopped: "STOPPED"
        }
    }

    // MARK: Progress

    private var progress: some View {
        // Ticks twice a second so the position advances between polls without waiting on Spotify.
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = playback.track?.duration
            let position = seekDraft ?? store.position(at: context.date)
            HStack(spacing: 8) {
                Text(Self.clock(position))
                    .frame(width: 36, alignment: .trailing)
                Slider(
                    value: Binding(
                        get: { min(position, duration ?? 0) },
                        set: { newValue in
                            // Keyboard and VoiceOver adjust in single steps with no drag, so those commit directly.
                            if isSeeking { seekDraft = newValue } else { commitSeek(newValue) }
                        }
                    ),
                    in: 0...max(duration ?? 1, 1)
                ) { editing in
                    isSeeking = editing
                    if !editing, let target = seekDraft { commitSeek(target) }
                }
                .controlSize(.small)
                .tint(DesignTokens.textPrimary)
                .disabled(duration == nil)
                .accessibilityLabel("Track position")
                .accessibilityValue(Self.clock(position))
                .accessibilityIdentifier("spotify.seek")
                Text(duration.map(Self.clock) ?? "--:--")
                    .frame(width: 36, alignment: .leading)
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(DesignTokens.textSecondary)
        }
    }

    private func commitSeek(_ seconds: Double) {
        seekDraft = nil
        Task { await store.send(.seek(seconds)) }
    }

    // MARK: Transport

    private var transport: some View {
        HStack(spacing: 28) {
            TransportButton(systemName: "backward.fill", label: "Previous track", identifier: "spotify.previous", isPending: store.pendingCommand == .previous) {
                Task { await store.send(.previous) }
            }
            Button {
                Task { await store.send(.playPause) }
            } label: {
                Image(systemName: playback.state == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(DesignTokens.textPrimary))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(store.pendingCommand == .playPause ? 0.55 : 1)
            .accessibilityLabel(playback.state == .playing ? "Pause" : "Play")
            .accessibilityIdentifier("spotify.playpause")
            TransportButton(systemName: "forward.fill", label: "Next track", identifier: "spotify.next", isPending: store.pendingCommand == .next) {
                Task { await store.send(.next) }
            }
        }
    }

    // MARK: Volume

    private var volume: some View {
        let shown = volumeDraft ?? Double(playback.volume)
        return HStack(spacing: 8) {
            Image(systemName: shown == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11))
                .frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { shown },
                    set: { newValue in
                        if isAdjustingVolume { volumeDraft = newValue } else { commitVolume(newValue) }
                    }
                ),
                in: 0...100
            ) { editing in
                isAdjustingVolume = editing
                if !editing, let target = volumeDraft { commitVolume(target) }
            }
            .controlSize(.small)
            .tint(DesignTokens.textPrimary)
            .accessibilityLabel("Spotify volume")
            .accessibilityValue("\(Int(shown)) percent")
            .accessibilityIdentifier("spotify.volume")
            Text("\(Int(shown))")
                .font(.system(size: 11))
                .monospacedDigit()
                .frame(width: 36, alignment: .leading)
                .accessibilityIdentifier("spotify.volume.value")
        }
        .foregroundStyle(DesignTokens.textSecondary)
        .help("Spotify's own volume, not the system volume")
    }

    private func commitVolume(_ value: Double) {
        volumeDraft = nil
        Task { await store.send(.setVolume(Int(value.rounded()))) }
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
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DesignTokens.textPrimary)
                .frame(width: 34, height: 34)
                .background(Circle().fill(isHovered ? DesignTokens.surfaceStrong : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isPending ? 0.45 : 1)
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

/// Album art is a nice-to-have: any failure to load or decode leaves the placeholder in place.
private struct Artwork: View {
    let url: URL?

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    DesignTokens.surface
                    Image(systemName: "music.note")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(DesignTokens.textTertiary)
                }
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}
