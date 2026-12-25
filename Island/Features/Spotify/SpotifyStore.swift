import Foundation
import Observation

/// What the Spotify tab should present. Anything other than `.ready` carries no track data, so a failed read
/// can never leave stale or invented metadata on screen.
enum SpotifyStatus: Equatable {
    /// Waiting on the first reply, which the Automation consent prompt can hold up.
    case connecting
    case notInstalled
    case notRunning
    case permissionDenied
    case failed(String)
    case ready(SpotifyPlayback)
}

/// Observable state for the Spotify tab and the collapsed now-playing summary. Owns polling.
@MainActor
@Observable
final class SpotifyStore {
    private(set) var status: SpotifyStatus = .connecting
    /// The command in flight, so its button can show it was pressed.
    private(set) var pendingCommand: SpotifyCommand?
    /// Called when the song changes, so lists that depend on it (the queue, the history) can be read again.
    @ObservationIgnored var onTrackChange: () -> Void = {}
    /// Spotify's sound for the header's bars. It is told what every reading finds, and listens only while playing.
    @ObservationIgnored let spectrum: SpotifySpectrum?

    @ObservationIgnored private let controller: SpotifyControlling
    @ObservationIgnored private let expandedInterval: Duration
    @ObservationIgnored private let collapsedInterval: Duration
    @ObservationIgnored private let settleDelay: Duration
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var isExpanded = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var updatedAt = Date.distantPast
    /// Bumped per request so a slow, older reply cannot overwrite a newer one.
    @ObservationIgnored private var requestGeneration = 0

    init(
        controller: SpotifyControlling,
        spectrum: SpotifySpectrum? = nil,
        expandedInterval: Duration = .seconds(2),
        collapsedInterval: Duration = .seconds(5),
        settleDelay: Duration = .milliseconds(350),
        now: @escaping () -> Date = Date.init
    ) {
        self.controller = controller
        self.spectrum = spectrum
        self.expandedInterval = expandedInterval
        self.collapsedInterval = collapsedInterval
        self.settleDelay = settleDelay
        self.now = now
    }

    /// Title and play state for the collapsed capsule, or nil for the neutral Spotify state.
    var nowPlaying: (title: String, isPlaying: Bool)? {
        guard case .ready(let playback) = status, playback.state != .stopped,
              let title = playback.track?.title, !title.isEmpty
        else { return nil }
        return (title, playback.state == .playing)
    }

    /// Playback position at `date`, advanced locally between polls so the progress bar moves smoothly.
    func position(at date: Date) -> TimeInterval {
        guard case .ready(let playback) = status else { return 0 }
        return playback.position(after: date.timeIntervalSince(updatedAt))
    }

    // MARK: Polling

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                // After a refusal nothing is sent again until the user asks: see retry().
                if self.status != .permissionDenied { await self.refresh() }
                try? await Task.sleep(for: self.isExpanded ? self.expandedInterval : self.collapsedInterval)
            }
        }
    }

    /// Spotify was switched off in Settings: nothing more is asked of it, and nothing listens to it.
    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        spectrum?.setPlaying(false)
    }

    var isPolling: Bool { pollTask != nil }

    /// Switches cadence (about 2 s expanded, 5 s collapsed) and refreshes at once.
    func setExpanded(_ expanded: Bool) {
        isExpanded = expanded
        if pollTask != nil { startPolling() }
    }

    func refresh() async {
        await run { try await self.controller.playback() }
    }

    // MARK: User actions

    func send(_ command: SpotifyCommand) async {
        guard case .ready(var playback) = status else { return }
        // Start from where playback has got to, not from the last poll, or the scrubber would jump back.
        playback.position = playback.position(after: now().timeIntervalSince(updatedAt))
        // Show the result straight away, rather than waiting on Spotify's reply. The reply then confirms or corrects it.
        switch command {
        case .seek(let seconds): playback.position = seconds
        case .setVolume(let volume): playback.volume = volume
        case .playPause where playback.state == .playing: playback.state = .paused
        case .playPause where playback.state == .paused: playback.state = .playing
        default: break
        }
        apply(.ready(playback))

        pendingCommand = command
        await run { try await self.controller.send(command) }
        pendingCommand = nil

        // A track change can land a moment after the command returns, so read once more.
        try? await Task.sleep(for: settleDelay)
        if case .ready = status { await refresh() }
    }

    /// The only path that launches Spotify, and only from the Open Spotify button.
    func openSpotify() async {
        do {
            try await controller.launch()
            status = .connecting
            try? await Task.sleep(for: settleDelay)
            await refresh()
        } catch {
            apply(Self.status(for: error))
        }
    }

    /// Asks again after a refusal or failure.
    func retry() async {
        status = .connecting
        await refresh()
    }

    // MARK: Private

    private func run(_ request: () async throws -> SpotifyPlayback) async {
        requestGeneration += 1
        let generation = requestGeneration
        let result: SpotifyStatus
        do {
            result = .ready(try await request())
        } catch {
            result = Self.status(for: error)
        }
        guard generation == requestGeneration else { return }
        apply(result)
    }

    /// The Spotify URI of the song loaded in the player, if any.
    var currentTrackID: String? {
        guard case .ready(let playback) = status else { return nil }
        return playback.track?.id
    }

    private func apply(_ newStatus: SpotifyStatus) {
        let previous = currentTrackID
        updatedAt = now()
        status = newStatus
        if currentTrackID != previous, currentTrackID != nil { onTrackChange() }
        spectrum?.setPlaying(nowPlaying?.isPlaying == true)
    }

    static func status(for error: Error) -> SpotifyStatus {
        switch error as? SpotifyError {
        case .notInstalled: .notInstalled
        case .notRunning: .notRunning
        case .permissionDenied: .permissionDenied
        case .timeout: .failed("Spotify didn't respond in time.")
        case .failed(let message): .failed(message)
        case nil: .failed(error.localizedDescription)
        }
    }
}
