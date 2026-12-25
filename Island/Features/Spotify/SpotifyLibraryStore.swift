import Foundation
import Observation

/// The Spotify app's pages beside the player, once an account is connected: the list that's playing, and the
/// history with what's up next. Nothing here runs on a timer: a page is read when it comes into view and when the
/// song changes while it is on show, and a long list a page at a time as it is scrolled.
@MainActor
@Observable
final class SpotifyLibraryStore {
    enum Connection: Equatable {
        /// Not checked yet: the saved sign-in is still being read at launch.
        case unknown
        case signedOut
        case signingIn
        case connected(SpotifyAccount)
    }

    enum Page: Int, CaseIterable {
        case listening, playlist, queue
        var title: String {
            switch self {
            case .listening: "Listening"
            case .playlist: "Playlist"
            case .queue: "Queue"
            }
        }
    }

    private(set) var connection: Connection = .unknown
    /// The page on show. It lives here rather than in `IslandState.panes` because the island's height depends on
    /// it, and the composition root reads that height from this store.
    private(set) var page: Page = .listening

    // The Queue page
    private(set) var history: [SpotifyPlay] = []
    private(set) var upNext: [SpotifySong] = []
    private(set) var hasLoadedQueue = false

    // The Playlist page
    /// The list that's playing, when Spotify says what it is and it is one that can be listed.
    private(set) var source: SpotifySource?
    /// Said instead of a list: playing from an artist, from Spotify's own playlist, or from nothing in particular.
    private(set) var sourceNote: String?
    private(set) var songs: [SpotifySong] = []
    private(set) var songCount = 0
    private(set) var isLoadingSongs = false
    private(set) var hasLoadedSource = false
    private(set) var isPicking = false
    private(set) var playlists: [SpotifyPlaylist] = []
    var filter = ""

    /// Spotify's quota for the user's developer app is used up until then. Nothing is asked before it passes.
    private(set) var limitedUntil: Date?
    /// A line under the list after something went wrong, in Spotify's words where it gave any.
    private(set) var problem: String?
    /// A short message after an action, such as "Added … to the queue". It clears itself.
    private(set) var notice: (text: String, isWarning: Bool)?

    @ObservationIgnored private let api: SpotifyWebAPI
    @ObservationIgnored private let player: SpotifyStore
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let noticeDuration: Duration
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var nextSongOffset: Int?
    @ObservationIgnored private var nextPlaylistOffset: Int? = 0
    @ObservationIgnored private var contextURI: String?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    init(api: SpotifyWebAPI, player: SpotifyStore, preferences: Preferences, now: @escaping () -> Date = Date.init, noticeDuration: Duration = .seconds(2.5)) {
        self.api = api
        self.player = player
        self.preferences = preferences
        self.now = now
        self.noticeDuration = noticeDuration
    }

    var isConnected: Bool { if case .connected = connection { true } else { false } }
    var clientID: String { preferences.spotifyClientID ?? "" }

    /// Reads the saved sign-in, once at launch.
    func start() async {
        guard connection == .unknown else { return }
        connection = await api.savedAccount().map(Connection.connected) ?? .signedOut
    }

    // MARK: Connecting, from Settings

    /// Opens Spotify's sign-in page. Only the Connect button calls this.
    func connect(clientID: String) async {
        let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isClientID(id) else { problem = "A Client ID is 32 letters and digits."; return }
        preferences.spotifyClientID = id
        problem = nil
        connection = .signingIn
        do {
            connection = .connected(try await api.signIn(clientID: id))
        } catch {
            connection = .signedOut
            if error as? SpotifyAPIError != .cancelled { problem = error.localizedDescription }
        }
    }

    func disconnect() async {
        await api.signOut()
        reset()
        connection = .signedOut
    }

    static func isClientID(_ text: String) -> Bool {
        text.range(of: "^[0-9A-Fa-f]{32}$", options: .regularExpression) != nil
    }

    // MARK: Pages coming and going

    func show(_ page: Page) {
        self.page = page
        isVisible = true
        if page != .playlist { isPicking = false }
        Task { await load(page) }
    }

    /// The Spotify app is no longer on show.
    func hide() {
        isVisible = false
        isPicking = false
    }

    /// Wired to the player: a new song moves the queue and the history on, and may mean a new list.
    func trackChanged() {
        guard isVisible, page != .listening else { return }
        Task { await load(page) }
    }

    func load(_ page: Page) async {
        guard isConnected, !isLimited else { return }
        switch page {
        case .listening: return
        case .queue:
            do {
                async let next = api.queue()
                async let played = api.recentlyPlayed()
                (upNext, history) = try await (next, played)
                hasLoadedQueue = true
                problem = nil
            } catch {
                handle(error)
            }
        case .playlist:
            do {
                try await follow(api.context())
                problem = nil
            } catch {
                handle(error)
            }
        }
    }

    /// The next 50 songs, when the list has been scrolled near its end.
    func loadMoreSongs() async {
        guard let source, let offset = nextSongOffset, !isLoadingSongs, !isLimited else { return }
        await loadSongs(source, offset: offset)
    }

    // MARK: The playlist picker

    func openPicker() {
        isPicking = true
        filter = ""
        if playlists.isEmpty { Task { await loadMorePlaylists() } }
    }

    func closePicker() {
        isPicking = false
    }

    func loadMorePlaylists() async {
        guard let offset = nextPlaylistOffset, !isLimited else { return }
        nextPlaylistOffset = nil
        do {
            let page = try await api.playlists(offset: offset)
            playlists += page.items
            nextPlaylistOffset = page.nextOffset
        } catch {
            nextPlaylistOffset = offset
            handle(error)
        }
    }

    /// The picker's rows: Liked Songs first, then the user's playlists, narrowed by the filter.
    var pickerSources: [SpotifySource] {
        let all = [SpotifySource.liked] + playlists.map(SpotifySource.playlist)
        let query = filter.trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// Plays a list from the picker and shows it.
    func choose(_ chosen: SpotifySource, shuffled: Bool = false) async {
        isPicking = false
        await playList(chosen, shuffled: shuffled)
        guard chosen != source else { return }
        await show(chosen)
    }

    // MARK: Playing and queueing

    func play(_ song: SpotifySong, fromList: Bool) async {
        await player.send(.play(uri: song.uri, context: fromList ? source.flatMap(uri(of:)) : nil))
        if !fromList, page == .queue { await load(.queue) }
    }

    func playList(_ list: SpotifySource? = nil, shuffled: Bool) async {
        guard let list = list ?? source, let uri = uri(of: list) else { return }
        await player.send(.playList(uri: uri, shuffled: shuffled))
    }

    func addToQueue(_ song: SpotifySong) async {
        if let limitedUntil, isLimited { return say(SpotifyAPIError.limited(until: limitedUntil).localizedDescription, warning: true) }
        do {
            try await api.addToQueue(song.uri)
            say("Added \(song.title) to the queue")
            if isVisible, page == .queue { await load(.queue) }
        } catch {
            handle(error, aloud: true)
        }
    }

    func isPlaying(_ song: SpotifySong) -> Bool {
        player.currentTrackID == song.uri
    }

    // MARK: Height

    /// The Spotify app's content height for the page on show: just enough for what it holds.
    var contentHeight: CGFloat { contentHeight(for: page) }

    func contentHeight(for page: Page) -> CGFloat {
        typealias List = DesignTokens.SpotifyList
        guard isConnected else { return List.playerAlone }
        let chrome = List.topPadding + List.bottomPadding + DesignTokens.paneDotsHeight + (isLimited ? List.banner : 0)
        switch page {
        case .listening:
            return List.player + DesignTokens.paneDotsHeight
        case .playlist where isPicking:
            let rows = pickerSources.count
            return chrome + List.header + List.filter + (rows == 0 ? List.message : CGFloat(min(rows, List.pickerRows)) * List.row)
        case .playlist:
            let body = songs.isEmpty ? (isLoadingSongs ? 2 * List.row : List.message) : CGFloat(min(songs.count, List.visibleRows)) * List.row
            return chrome + List.header + body + (problem == nil || songs.isEmpty ? 0 : List.message)
        case .queue:
            func column(_ count: Int) -> CGFloat { count == 0 ? List.message : CGFloat(min(count, List.visibleRows)) * List.row }
            let body = hasLoadedQueue ? max(column(history.count), column(upNext.count)) : List.message
            return chrome + List.section + body + (problem == nil ? 0 : List.message)
        }
    }

    // MARK: Private

    var isLimited: Bool {
        guard let limitedUntil else { return false }
        return limitedUntil > now()
    }

    private func follow(_ context: SpotifyContext?) async throws {
        let uri = context?.uri
        let stalled = source != nil && songs.isEmpty && !isLoadingSongs
        guard uri != contextURI || !hasLoadedSource || stalled else { return }
        contextURI = uri
        let parts = (uri ?? "").split(separator: ":").map(String.init)
        switch context?.type {
        case "playlist" where parts.count == 3:
            do {
                await show(.playlist(try await api.playlist(id: parts[2])))
            } catch SpotifyAPIError.notFound {
                showNote("This is one of Spotify's own playlists. Spotify doesn't share their songs with apps, so they can't be listed here.")
            }
        case "collection":
            await show(.liked)
        case "album" where parts.count == 3:
            await show(.album(id: parts[2], name: (player.status.track?.album) ?? "This album"))
        case "artist":
            showNote("Playing from an artist. Pick a playlist to see what's in it.")
        default:
            showNote(context == nil ? "Nothing is playing from a list. Pick a playlist to play one." : "This isn't playing from a list Charm Notch can show. Pick a playlist instead.")
        }
        hasLoadedSource = true
    }

    private func show(_ list: SpotifySource) async {
        sourceNote = nil
        guard list != source || (songs.isEmpty && !isLoadingSongs) else { return }
        source = list
        songs = []
        songCount = 0
        nextSongOffset = 0
        await loadSongs(list, offset: 0)
    }

    private func showNote(_ note: String) {
        source = nil
        songs = []
        songCount = 0
        nextSongOffset = nil
        sourceNote = note
    }

    private func loadSongs(_ list: SpotifySource, offset: Int) async {
        isLoadingSongs = true
        defer { isLoadingSongs = false }
        do {
            let page = try await api.songs(in: list, offset: offset)
            guard list == source else { return }
            // An album's tracks come without covers; they all share the playing song's.
            let cover = player.status.track?.artworkURL
            songs += page.items.map { song in
                var song = song
                if song.artworkURL == nil, case .album = list { song.artworkURL = cover }
                return song
            }
            songCount = page.total
            nextSongOffset = page.nextOffset
        } catch SpotifyAPIError.notFound {
            showNote("Spotify doesn't share this list's songs with apps, so they can't be shown here.")
        } catch {
            handle(error)
        }
    }

    private func uri(of list: SpotifySource) -> String? {
        switch list {
        case .liked:
            guard case .connected(let account) = connection, !account.id.isEmpty else { return nil }
            return "spotify:user:\(account.id):collection"
        case .playlist(let playlist): return playlist.uri
        case .album(let id, _): return "spotify:album:\(id)"
        }
    }

    private func handle(_ error: Error, aloud: Bool = false) {
        let error = error as? SpotifyAPIError ?? .failed(error.localizedDescription)
        switch error {
        case .signedOut:
            reset()
            connection = .signedOut
        case .limited(let until):
            limitedUntil = until
            if aloud { say(error.localizedDescription, warning: true) }
        case .cancelled:
            break
        default:
            if aloud { say(error.localizedDescription, warning: true) } else { problem = error.localizedDescription }
        }
    }

    private func say(_ text: String, warning: Bool = false) {
        notice = (text, warning)
        noticeTask?.cancel()
        noticeTask = Task { [noticeDuration] in
            try? await Task.sleep(for: noticeDuration)
            if !Task.isCancelled { notice = nil }
        }
    }

    private func reset() {
        page = .listening
        history = []
        upNext = []
        hasLoadedQueue = false
        source = nil
        sourceNote = nil
        songs = []
        songCount = 0
        hasLoadedSource = false
        contextURI = nil
        isPicking = false
        playlists = []
        nextPlaylistOffset = 0
        limitedUntil = nil
        problem = nil
    }
}

private extension SpotifyStatus {
    var track: SpotifyTrack? {
        if case .ready(let playback) = self { playback.track } else { nil }
    }
}
