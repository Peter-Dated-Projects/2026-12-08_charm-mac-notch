import AppKit
import Foundation

/// Scripted stand-in for Spotify, used by unit tests, UI tests and demo mode. It sends no Apple Events.
@MainActor
final class FakeSpotifyController: SpotifyControlling {
    nonisolated static let demoPlaylist = [
        SpotifyTrack(id: "demo:1", title: "Midnight Harbor", artist: "Paper Lanterns", album: "Tide Tables", duration: 214, artworkURL: demoCover(ground: 0x10263F, disc: 0xF2E6C9, band: 0x0A1626)),
        SpotifyTrack(id: "demo:2", title: "Glass Elevator", artist: "Northern Static", album: "Signal & Noise", duration: 187, artworkURL: demoCover(ground: 0xD9552B, disc: 0xF7D9A8, band: 0x7A2412)),
        SpotifyTrack(id: "demo:3", title: "Slow Orbit", artist: "Mira Vale", album: "Low Gravity", duration: 251, artworkURL: demoCover(ground: 0x1E3B33, disc: 0xE9B44C, band: 0x10211C)),
    ]

    /// A flat stand-in cover, drawn here and handed over as a `data:` URL. The demo then loads artwork through
    /// the same path a real cover takes, with no file and no network.
    nonisolated static func demoCover(ground: UInt32, disc: UInt32, band: UInt32) -> URL? {
        let side = 240
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        func fill(_ hex: UInt32) {
            context.setFillColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        fill(ground)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        fill(disc)
        context.fillEllipse(in: CGRect(x: 96, y: 78, width: 104, height: 104))
        fill(band)
        context.fill(CGRect(x: 0, y: 0, width: side, height: 92))
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { return nil }
        return URL(string: "data:image/png;base64," + png.base64EncodedString())
    }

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
        case .play(let uri, _):
            let song = Int(uri.split(separator: ":").last ?? "").map { FakeSpotifyWebAPI.song($0 - 1) }
            playbackState.track = SpotifyTrack(id: uri, title: song?.title ?? uri, artist: song?.artist, album: song?.album, duration: song?.duration, artworkURL: song?.artworkURL)
            playbackState.position = 0
            playbackState.state = .playing
        case .playList:
            trackIndex = -1
            step(by: 1)
            playbackState.state = .playing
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
