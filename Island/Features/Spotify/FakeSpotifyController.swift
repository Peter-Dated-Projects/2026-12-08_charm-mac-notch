import Foundation

/// Scripted stand-in for Spotify, used by unit tests, UI tests and demo mode. It sends no Apple Events.
@MainActor
final class FakeSpotifyController: SpotifyControlling {
    nonisolated static let demoPlaylist = [
        SpotifyTrack(id: "demo:1", title: "Midnight Harbor", artist: "Paper Lanterns", album: "Tide Tables", duration: 214, artworkURL: nil),
        SpotifyTrack(id: "demo:2", title: "Glass Elevator", artist: "Northern Static", album: "Signal & Noise", duration: 187, artworkURL: nil),
        SpotifyTrack(id: "demo:3", title: "Slow Orbit", artist: "Mira Vale", album: "Low Gravity", duration: 251, artworkURL: nil),
    ]

    var playbackState: SpotifyPlayback
    /// When set, every request throws this instead of answering.
    var error: SpotifyError?
    /// Simulates a slow reply, such as one held up by the Automation consent prompt.
    var delay: Duration = .zero

    private(set) var commands: [SpotifyCommand] = []
    private(set) var statusReads = 0
    private(set) var launchCount = 0
    private var trackIndex = 0

    init(
        playbackState: SpotifyPlayback = SpotifyPlayback(state: .playing, track: FakeSpotifyController.demoPlaylist[0], position: 42, volume: 70),
        error: SpotifyError? = nil
    ) {
        self.playbackState = playbackState
        self.error = error
    }

    convenience init(scenario: DemoSpotifyScenario) {
        self.init()
        switch scenario {
        case .playing: break
        case .paused: playbackState.state = .paused
        case .stopped: playbackState = SpotifyPlayback(state: .stopped, track: nil, position: 0, volume: 70)
        case .notRunning: error = .notRunning
        case .notInstalled: error = .notInstalled
        case .denied: error = .permissionDenied
        case .error: error = .failed("Spotify got an error: Can’t get current track.")
        }
    }

    func playback() async throws -> SpotifyPlayback {
        statusReads += 1
        return try await respond()
    }

    @discardableResult
    func send(_ command: SpotifyCommand) async throws -> SpotifyPlayback {
        commands.append(command)
        try await Task.sleep(for: delay)
        if let error { throw error }

        switch command {
        case .playPause:
            playbackState.state = playbackState.state == .playing ? .paused : .playing
        case .next:
            step(by: 1)
        case .previous:
            step(by: -1)
        case .seek(let seconds):
            playbackState.position = seconds
        case .setVolume(let volume):
            playbackState.volume = volume
        }
        return playbackState
    }

    func launch() async throws {
        launchCount += 1
        if error == .notInstalled { throw SpotifyError.notInstalled }
        if error == .notRunning { error = nil }
    }

    private func respond() async throws -> SpotifyPlayback {
        try await Task.sleep(for: delay)
        if let error { throw error }
        return playbackState
    }

    private func step(by offset: Int) {
        let playlist = Self.demoPlaylist
        trackIndex = (trackIndex + offset + playlist.count) % playlist.count
        playbackState.track = playlist[trackIndex]
        playbackState.position = 0
    }
}
