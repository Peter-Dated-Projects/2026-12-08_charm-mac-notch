import Foundation

/// A made-up Spotify account for unit tests, UI tests and demo launches. It sends nothing anywhere.
/// The playlist that's playing holds `FakeSpotifyController`'s tracks, so the song the player shows is marked in it.
@MainActor
final class FakeSpotifyWebAPI: SpotifyWebAPI {
    static let account = SpotifyAccount(id: "demo-user", name: "Alex")
    static let lateDrive = SpotifyPlaylist(id: "latedrive", name: "Late Drive", owner: "Alex", songCount: 32, artworkURL: covers[0], isSpotifys: false)
    static let discoverWeekly = SpotifyPlaylist(id: "discover", name: "Discover Weekly", owner: "Spotify", songCount: 30, artworkURL: covers[3], isSpotifys: true)
    static let playlists = [
        lateDrive,
        SpotifyPlaylist(id: "focus", name: "Deep Focus", owner: "Alex", songCount: 64, artworkURL: covers[1], isSpotifys: false),
        discoverWeekly,
        SpotifyPlaylist(id: "sunday", name: "Sunday Run", owner: "Alex", songCount: 48, artworkURL: covers[2], isSpotifys: false),
        SpotifyPlaylist(id: "kitchen", name: "Kitchen Radio", owner: "Sam", songCount: 87, artworkURL: covers[4], isSpotifys: false),
    ]
    static let liked = 120

    private static let covers: [URL?] = [
        FakeSpotifyController.demoCover(ground: 0x10263F, disc: 0xF2E6C9, band: 0x0A1626),
        FakeSpotifyController.demoCover(ground: 0xD9552B, disc: 0xF7D9A8, band: 0x7A2412),
        FakeSpotifyController.demoCover(ground: 0x1E3B33, disc: 0xE9B44C, band: 0x10211C),
        FakeSpotifyController.demoCover(ground: 0x3B2A5C, disc: 0xC9B8F2, band: 0x1C1230),
        FakeSpotifyController.demoCover(ground: 0x5C4A12, disc: 0xF2D86B, band: 0x2A2008),
        FakeSpotifyController.demoCover(ground: 0x123F4A, disc: 0x9FE3E8, band: 0x081C21),
    ]
    private static let firsts = ["Glass", "Northern", "Paper", "Slow", "Velvet", "Quiet", "Copper", "Lantern", "Hollow", "Silver", "Little", "Open"]
    private static let seconds = ["Harbour", "Signals", "Weather", "Motel", "Orbit", "Avenue", "Season", "Rooms", "Tides", "Lights", "Hours", "Letters"]
    private static let artists = ["Mira Vale", "The Low Lanterns", "Oko Reyes", "Felt Arcade", "June Ferro", "Static Orchard", "Halden", "Pale Cassette"]

    /// Song `index` of the made-up library: the same every run, so renders don't change.
    static func song(_ index: Int) -> SpotifySong {
        if index < FakeSpotifyController.demoPlaylist.count {
            let track = FakeSpotifyController.demoPlaylist[index]
            return SpotifySong(uri: track.id, title: track.title, artist: track.artist, album: track.album, duration: track.duration, artworkURL: track.artworkURL)
        }
        return SpotifySong(
            uri: "demo:\(index + 1)",
            title: "\(firsts[(index * 7) % firsts.count]) \(seconds[(index * 5 + 3) % seconds.count])",
            artist: artists[(index * 3) % artists.count],
            album: "\(seconds[index % seconds.count]) EP",
            duration: TimeInterval(150 + (index * 37) % 140),
            artworkURL: covers[index % covers.count]
        )
    }

    var scenario: DemoSpotifyLibraryScenario
    /// When set, every request throws it.
    var error: SpotifyAPIError?
    private(set) var calls: [String] = []
    private(set) var queued: [String] = []
    private var signedIn: Bool
    /// The `limited` scenario answers each kind of request once, then says the quota is used up, so what was
    /// already loaded stays on show under the banner.
    private var answered: Set<String> = []
    static let limitedUntil = Date(timeIntervalSince1970: 1_797_700_000)

    init(scenario: DemoSpotifyLibraryScenario = .connected) {
        self.scenario = scenario
        signedIn = scenario != .signedOut
    }

    func savedAccount() async -> SpotifyAccount? {
        signedIn ? Self.account : nil
    }

    func signIn(clientID: String) async throws -> SpotifyAccount {
        calls.append("signIn")
        if let error { throw error }
        signedIn = true
        if scenario == .signedOut { scenario = .connected }
        return Self.account
    }

    func signOut() async {
        calls.append("signOut")
        signedIn = false
    }

    func context() async throws -> SpotifyContext? {
        try check("context")
        return scenario == .spotifys
            ? SpotifyContext(type: "playlist", uri: Self.discoverWeekly.uri)
            : SpotifyContext(type: "playlist", uri: Self.lateDrive.uri)
    }

    func queue() async throws -> [SpotifySong] {
        try check("queue")
        return scenario == .empty ? [] : queued.compactMap(Self.song(uri:)) + (1...20).map(Self.song)
    }

    func recentlyPlayed() async throws -> [SpotifyPlay] {
        try check("history")
        // Relative to now, so the page reads "4m", "8m", … whenever it is rendered.
        let start = Date()
        return (0..<50).map { SpotifyPlay(song: Self.song(40 + $0), playedAt: start.addingTimeInterval(-Double($0) * 260 - 240)) }
    }

    func playlists(offset: Int) async throws -> SpotifyListPage<SpotifyPlaylist> {
        try check("playlists")
        return SpotifyListPage(items: offset == 0 ? Self.playlists : [], total: Self.playlists.count, nextOffset: nil)
    }

    func playlist(id: String) async throws -> SpotifyPlaylist {
        try check("playlist")
        guard let playlist = Self.playlists.first(where: { $0.id == id }), !playlist.isSpotifys else { throw SpotifyAPIError.notFound }
        return playlist
    }

    func songs(in source: SpotifySource, offset: Int) async throws -> SpotifyListPage<SpotifySong> {
        try check("songs")
        let total: Int
        switch source {
        case .liked: total = Self.liked
        case .playlist(let playlist):
            if playlist.isSpotifys { throw SpotifyAPIError.notFound }
            total = playlist.songCount
        case .album: total = 12
        }
        let end = min(total, offset + SpotifyWebClient.pageSize)
        return SpotifyListPage(items: (offset..<end).map(Self.song), total: total, nextOffset: end < total ? end : nil)
    }

    func addToQueue(_ uri: String) async throws {
        try check("add")
        if scenario == .free { throw SpotifyAPIError.premiumRequired }
        queued.insert(uri, at: 0)
    }

    private func check(_ call: String) throws {
        calls.append(call)
        if !signedIn { throw SpotifyAPIError.signedOut }
        if let error { throw error }
        if scenario == .limited, !answered.insert(call).inserted { throw SpotifyAPIError.limited(until: Self.limitedUntil) }
    }

    private static func song(uri: String) -> SpotifySong? {
        guard uri.hasPrefix("demo:"), let number = Int(uri.dropFirst(5)) else { return nil }
        return song(number - 1)
    }
}
