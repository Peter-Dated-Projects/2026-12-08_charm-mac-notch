import Foundation

// MARK: What the Web API hands back, in Charm Notch's own terms

/// A song (or podcast episode) from a list: a playlist, the queue, the history.
struct SpotifySong: Equatable, Sendable, Identifiable {
    /// `spotify:track:…`. The same string the Spotify app reports as the current track's ID.
    var uri: String
    var title: String
    var artist: String?
    var album: String?
    /// Seconds.
    var duration: TimeInterval?
    /// The smallest cover that still looks sharp at row size.
    var artworkURL: URL?

    var id: String { uri }
}

/// One song from the history.
struct SpotifyPlay: Equatable, Sendable, Identifiable {
    var song: SpotifySong
    var playedAt: Date
    var id: String { "\(song.uri)@\(playedAt.timeIntervalSince1970)" }
}

struct SpotifyPlaylist: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    /// Who made it, as Spotify shows it.
    var owner: String
    var songCount: Int
    var artworkURL: URL?
    /// Spotify's own playlists (Discover Weekly, Daily Mix, editorial ones), whose songs apps can't read.
    var isSpotifys: Bool

    var uri: String { "spotify:playlist:\(id)" }
}

/// A list of songs that something can be played from.
enum SpotifySource: Equatable, Sendable {
    case liked
    case playlist(SpotifyPlaylist)
    case album(id: String, name: String)

    var name: String {
        switch self {
        case .liked: "Liked Songs"
        case .playlist(let playlist): playlist.name
        case .album(_, let name): name
        }
    }
}

/// What Spotify says it is playing from: a playlist, an album, Liked Songs, an artist, or nothing in particular.
struct SpotifyContext: Equatable, Sendable {
    var type: String
    var uri: String
}

struct SpotifyListPage<Item: Sendable>: Sendable {
    var items: [Item]
    var total: Int
    /// The offset of the next page, or nil when this was the last.
    var nextOffset: Int?
}

extension SpotifyListPage: Equatable where Item: Equatable {}

struct SpotifyAccount: Equatable, Sendable {
    var id: String
    var name: String
}

enum SpotifyAPIError: LocalizedError, Equatable {
    /// Nothing is signed in, or Spotify no longer accepts the sign-in.
    case signedOut
    case cancelled
    case premiumRequired
    /// A playlist Spotify won't share with apps, or one that's gone.
    case notFound
    /// Add to queue needs Spotify playing somewhere.
    case noActiveDevice
    /// The developer account's request quota is used up until then. Nothing should ask again before it.
    case limited(until: Date)
    case rateLimited
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .signedOut: "Spotify isn't connected. Connect it in Settings → Spotify."
        case .cancelled: "Signing in was cancelled."
        case .premiumRequired: "Adding to the queue needs Spotify Premium."
        case .notFound: "Spotify doesn't share this list with apps."
        case .noActiveDevice: "Start playing something in Spotify first."
        case .limited(let until): "Spotify's limit for your app is used up until \(until.formatted(date: .omitted, time: .shortened))."
        case .rateLimited: "Spotify asked Charm Notch to slow down. Try again in a moment."
        case .failed(let message): message
        }
    }
}

/// Spotify's Web API, as far as Charm Notch uses it. The live one is `SpotifyWebClient`; tests and demos use
/// `FakeSpotifyWebAPI`. Playing a song is not here: that goes through the Spotify app (`SpotifyControlling`), which
/// works without Premium.
protocol SpotifyWebAPI: Sendable {
    /// The account a saved sign-in belongs to, or nil when there is none.
    func savedAccount() async -> SpotifyAccount?
    /// Opens Spotify's sign-in page and waits for it. Only from the Connect button.
    func signIn(clientID: String) async throws -> SpotifyAccount
    func signOut() async
    func context() async throws -> SpotifyContext?
    func queue() async throws -> [SpotifySong]
    func recentlyPlayed() async throws -> [SpotifyPlay]
    func playlists(offset: Int) async throws -> SpotifyListPage<SpotifyPlaylist>
    /// One playlist's name, owner and size. `notFound` for Spotify's own.
    func playlist(id: String) async throws -> SpotifyPlaylist
    func songs(in source: SpotifySource, offset: Int) async throws -> SpotifyListPage<SpotifySong>
    func addToQueue(_ uri: String) async throws
}

// MARK: The live client

/// Sends one request. URLSession in the app; a recording fake in tests.
protocol HTTPFetching: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionFetcher: HTTPFetching {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SpotifyAPIError.failed("Spotify sent something that isn't HTTP.") }
        return (data, http)
    }
}

/// `api.spotify.com`, with the user's own sign-in. Every request is one the user's action or a page coming into view
/// asked for: nothing here runs on a timer.
actor SpotifyWebClient: SpotifyWebAPI {
    static let base = URL(string: "https://api.spotify.com/v1/")!
    /// Rows per page, Spotify's largest.
    static let pageSize = 50

    private let auth: SpotifyAuth
    private let http: HTTPFetching
    private let now: @Sendable () -> Date
    private var account: SpotifyAccount?

    init(auth: SpotifyAuth, http: HTTPFetching = URLSessionFetcher(), now: @escaping @Sendable () -> Date = { Date() }) {
        self.auth = auth
        self.http = http
        self.now = now
    }

    func savedAccount() async -> SpotifyAccount? {
        if let account { return account }
        guard await auth.hasSavedSignIn else { return nil }
        do {
            return try await fetchAccount()
        } catch SpotifyAPIError.signedOut {
            return nil
        } catch {
            // Offline at launch, say: still signed in, the name comes with the next request that works.
            return SpotifyAccount(id: "", name: "your Spotify account")
        }
    }

    func signIn(clientID: String) async throws -> SpotifyAccount {
        try await auth.signIn(clientID: clientID)
        return try await fetchAccount()
    }

    func signOut() async {
        account = nil
        await auth.signOut()
    }

    func context() async throws -> SpotifyContext? {
        let data = try await get("me/player")
        return try Self.decodeContext(data)
    }

    func queue() async throws -> [SpotifySong] {
        try Self.decodeQueue(try await get("me/player/queue"))
    }

    func recentlyPlayed() async throws -> [SpotifyPlay] {
        try Self.decodeHistory(try await get("me/player/recently-played", ["limit": "50"]))
    }

    func playlists(offset: Int) async throws -> SpotifyListPage<SpotifyPlaylist> {
        try Self.decodePlaylists(try await get("me/playlists", ["limit": "\(Self.pageSize)", "offset": "\(offset)"]))
    }

    func playlist(id: String) async throws -> SpotifyPlaylist {
        try Self.decodePlaylist(try await get("playlists/\(Self.pathSafe(id))", ["fields": "id,name,owner(id,display_name),images,items(total)"]))
    }

    func songs(in source: SpotifySource, offset: Int) async throws -> SpotifyListPage<SpotifySong> {
        let paging = ["limit": "\(Self.pageSize)", "offset": "\(offset)"]
        switch source {
        case .liked: return try Self.decodeSongs(try await get("me/tracks", paging), field: "track")
        case .playlist(let playlist): return try Self.decodeSongs(try await get("playlists/\(Self.pathSafe(playlist.id))/items", paging), field: "item")
        case .album(let id, _): return try Self.decodeSongs(try await get("albums/\(Self.pathSafe(id))/tracks", paging), field: nil)
        }
    }

    func addToQueue(_ uri: String) async throws {
        _ = try await send(Self.request("me/player/queue", query: ["uri": uri], method: "POST"))
    }

    // MARK: Requests

    private func fetchAccount() async throws -> SpotifyAccount {
        let account = try Self.decodeAccount(try await get("me"))
        self.account = account
        return account
    }

    private func get(_ path: String, _ query: [String: String] = [:]) async throws -> Data {
        try await send(Self.request(path, query: query))
    }

    /// Sends with the current token. A 401 gets one fresh token and one more try; the second 401 means signed out.
    private func send(_ unsigned: URLRequest, retried: Bool = false) async throws -> Data {
        var request = unsigned
        request.setValue("Bearer \(try await auth.accessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await http.data(for: request)
        if response.statusCode == 401, !retried {
            await auth.discardAccessToken()
            return try await send(unsigned, retried: true)
        }
        if let error = Self.error(status: response.statusCode, body: data, retryAfter: response.value(forHTTPHeaderField: "Retry-After"), now: now()) {
            if error == .signedOut { await auth.signOut() }
            throw error
        }
        return data
    }

    static func request(_ path: String, query: [String: String] = [:], method: String = "GET") -> URLRequest {
        var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.timeoutInterval = 15
        return request
    }

    /// IDs come from Spotify, but they are still kept to the characters a Spotify ID can have before going into a path.
    static func pathSafe(_ id: String) -> String {
        String(id.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Nil for success. Spotify's 429 says which limit was hit: `QUOTA_EXCEEDED` is the developer account's quota,
    /// which only time fixes; without a reason it is a short-term rate limit.
    static func error(status: Int, body: Data, retryAfter: String?, now: Date) -> SpotifyAPIError? {
        guard !(200..<300).contains(status) else { return nil }
        let detail = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["error"] as? [String: Any]
        let reason = detail?["reason"] as? String
        let message = detail?["message"] as? String
        switch status {
        case 401: return .signedOut
        case 403 where reason == "PREMIUM_REQUIRED": return .premiumRequired
        case 404 where reason == "NO_ACTIVE_DEVICE": return .noActiveDevice
        case 404: return .notFound
        case 429 where reason == "QUOTA_EXCEEDED":
            let seconds = retryAfter.flatMap(TimeInterval.init) ?? 3600
            return .limited(until: now.addingTimeInterval(seconds))
        case 429: return .rateLimited
        default: return .failed(message.map { "Spotify: \($0)" } ?? "Spotify answered with an error (\(status)).")
        }
    }

    // MARK: Decoding, unit-tested against recorded-shape responses

    private struct Image: Decodable { var url: String; var width: Int? }
    private struct Named: Decodable { var name: String? }
    private struct Album: Decodable { var name: String?; var images: [Image]? }
    private struct Show: Decodable { var name: String?; var images: [Image]? }
    /// A track or an episode. Local files and unavailable items come back with missing fields or as null.
    private struct Item: Decodable {
        var uri: String?
        var name: String?
        var duration_ms: Double?
        var artists: [Named]?
        var album: Album?
        var show: Show?
        var images: [Image]?
    }
    private struct Paging<T: Decodable>: Decodable { var items: [T?]?; var total: Int?; var offset: Int?; var next: String? }
    private struct Wrapped: Decodable { var item: Item?; var track: Item? }
    private struct Owner: Decodable { var id: String?; var display_name: String? }
    private struct Count: Decodable { var total: Int? }
    private struct Playlist: Decodable { var id: String; var name: String?; var owner: Owner?; var images: [Image]?; var items: Count?; var tracks: Count? }
    private struct Play: Decodable { var track: Item?; var played_at: String? }
    private struct Queue: Decodable { var queue: [Item?]? }
    private struct Player: Decodable { var context: Context? }
    private struct Context: Decodable { var type: String?; var uri: String? }
    private struct Me: Decodable { var id: String; var display_name: String? }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw SpotifyAPIError.failed("Spotify sent a reply Charm Notch didn't understand.")
        }
    }

    /// The smallest image at least 60 pixels wide: rows are 30 points, so 60 pixels on a Retina screen.
    private static func thumbnail(_ images: [Image]?) -> URL? {
        guard let images, !images.isEmpty else { return nil }
        let sharp = images.filter { ($0.width ?? 0) >= 60 }.min { ($0.width ?? 0) < ($1.width ?? 0) }
        return URL(string: (sharp ?? images[0]).url)
    }

    private static func song(_ item: Item?, artwork: URL? = nil) -> SpotifySong? {
        guard let item, let uri = item.uri, !uri.isEmpty, let name = item.name else { return nil }
        let artists = (item.artists ?? []).compactMap(\.name).filter { !$0.isEmpty }
        return SpotifySong(
            uri: uri,
            title: name,
            artist: artists.isEmpty ? item.show?.name : artists.joined(separator: ", "),
            album: item.album?.name,
            duration: item.duration_ms.map { $0 / 1000 },
            artworkURL: thumbnail(item.album?.images ?? item.images ?? item.show?.images) ?? artwork
        )
    }

    private static func nextOffset<T>(_ paging: Paging<T>, count: Int) -> Int? {
        guard paging.next != nil else { return nil }
        return (paging.offset ?? 0) + count
    }

    static func decodeAccount(_ data: Data) throws -> SpotifyAccount {
        let me = try decode(Me.self, data)
        return SpotifyAccount(id: me.id, name: me.display_name.flatMap { $0.isEmpty ? nil : $0 } ?? me.id)
    }

    /// `GET /me/player` answers 204, with no body, when nothing is playing anywhere.
    static func decodeContext(_ data: Data) throws -> SpotifyContext? {
        guard !data.isEmpty else { return nil }
        guard let context = try decode(Player.self, data).context, let type = context.type, let uri = context.uri else { return nil }
        return SpotifyContext(type: type, uri: uri)
    }

    static func decodeQueue(_ data: Data) throws -> [SpotifySong] {
        (try decode(Queue.self, data).queue ?? []).compactMap { song($0) }
    }

    static func decodeHistory(_ data: Data) throws -> [SpotifyPlay] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        return (try decode(Paging<Play>.self, data).items ?? []).compactMap { play in
            guard let play, let song = song(play.track), let text = play.played_at,
                  let date = iso.date(from: text) ?? plain.date(from: text) else { return nil }
            return SpotifyPlay(song: song, playedAt: date)
        }
    }

    static func decodePlaylists(_ data: Data) throws -> SpotifyListPage<SpotifyPlaylist> {
        let paging = try decode(Paging<Playlist>.self, data)
        let items = (paging.items ?? []).compactMap { $0 }
        let playlists = items.map(playlist)
        return SpotifyListPage(items: playlists, total: paging.total ?? playlists.count, nextOffset: nextOffset(paging, count: items.count))
    }

    static func decodePlaylist(_ data: Data) throws -> SpotifyPlaylist {
        playlist(try decode(Playlist.self, data))
    }

    private static func playlist(_ playlist: Playlist) -> SpotifyPlaylist {
        SpotifyPlaylist(
            id: playlist.id,
            name: playlist.name ?? "Untitled",
            owner: playlist.owner?.display_name ?? playlist.owner?.id ?? "",
            songCount: playlist.items?.total ?? playlist.tracks?.total ?? 0,
            artworkURL: thumbnail(playlist.images),
            isSpotifys: playlist.owner?.id == "spotify"
        )
    }

    /// A page of songs. Playlist rows wrap the song in `item` (`track` before February 2026), Liked Songs in
    /// `track`, and an album's tracks aren't wrapped at all.
    static func decodeSongs(_ data: Data, field: String?) throws -> SpotifyListPage<SpotifySong> {
        let songs: [SpotifySong]
        let total: Int, next: Int?
        if field == nil {
            let paging = try decode(Paging<Item>.self, data)
            songs = (paging.items ?? []).compactMap { song($0) }
            total = paging.total ?? songs.count
            next = nextOffset(paging, count: paging.items?.count ?? 0)
        } else {
            let paging = try decode(Paging<Wrapped>.self, data)
            songs = (paging.items ?? []).compactMap { song($0?.item ?? $0?.track) }
            total = paging.total ?? songs.count
            next = nextOffset(paging, count: paging.items?.count ?? 0)
        }
        return SpotifyListPage(items: songs, total: total, nextOffset: next)
    }
}
