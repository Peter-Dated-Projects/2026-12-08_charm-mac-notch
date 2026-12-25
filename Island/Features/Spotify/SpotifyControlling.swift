import Foundation

enum SpotifyPlayerState: String, Equatable, Sendable {
    case playing
    case paused
    case stopped
}

struct SpotifyTrack: Equatable, Sendable {
    var id: String
    var title: String
    /// Nil when Spotify does not report one, as can happen for local files and remote Spotify Connect sessions.
    var artist: String?
    var album: String?
    /// Seconds. Nil when unknown or zero.
    var duration: TimeInterval?
    var artworkURL: URL?
}

/// What Spotify reported at one moment. Everything is normalised to seconds and 0–100 here, so no view
/// needs to know Spotify's own units.
struct SpotifyPlayback: Equatable, Sendable {
    var state: SpotifyPlayerState
    /// Nil when nothing is loaded.
    var track: SpotifyTrack?
    /// Seconds into the track.
    var position: TimeInterval
    /// Spotify's own volume, 0–100. Not the system output volume.
    var volume: Int

    /// The position to show `elapsed` seconds after this snapshot was taken: it advances only while playing
    /// and never leaves the track's bounds.
    func position(after elapsed: TimeInterval) -> TimeInterval {
        let advanced = max(0, position + (state == .playing ? max(0, elapsed) : 0))
        guard let duration = track?.duration else { return advanced }
        return min(advanced, duration)
    }

    /// 0–1 progress through the track, or nil when the duration is unknown.
    func progress(after elapsed: TimeInterval) -> Double? {
        guard let duration = track?.duration, duration > 0 else { return nil }
        return position(after: elapsed) / duration
    }
}

enum SpotifyCommand: Equatable, Sendable {
    case playPause
    case next
    case previous
    /// Seconds into the current track.
    case seek(TimeInterval)
    /// 0–100.
    case setVolume(Int)
    /// Plays a song, inside the list it came from when there is one, so what plays next comes from that list.
    case play(uri: String, context: String?)
    /// Plays a whole list from the top, or shuffled.
    case playList(uri: String, shuffled: Bool)

    /// What a Spotify URI looks like: `spotify:track:…`, `spotify:playlist:…`, `spotify:user:…:collection`.
    /// Anything else is never sent to Spotify.
    static func isSpotifyURI(_ text: String) -> Bool {
        text.range(of: #"^spotify(:[A-Za-z0-9._-]+){2,4}$"#, options: .regularExpression) != nil
    }
}

enum SpotifyError: Error, Equatable, Sendable {
    case notInstalled
    case notRunning
    /// macOS Automation consent was refused.
    case permissionDenied
    case timeout
    case failed(String)
}

/// Reads player state from, and sends playback commands to, the local Spotify desktop app.
/// Implementations must never launch Spotify except from `launch()`.
protocol SpotifyControlling: Sendable {
    func playback() async throws -> SpotifyPlayback
    /// Sends a command and returns the state Spotify reports immediately afterwards.
    @discardableResult func send(_ command: SpotifyCommand) async throws -> SpotifyPlayback
    /// Opens Spotify. Call only in response to an explicit user action.
    func launch() async throws
}
