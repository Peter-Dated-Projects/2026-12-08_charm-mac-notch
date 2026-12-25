import XCTest
@testable import Island

/// The Web API side of Spotify: signing in, requests and replies, and the store behind the Playlist and Queue pages.
/// Nothing here reaches Spotify: HTTP, the sign-in page and the account are all fakes.
@MainActor
final class SpotifyLibraryTests: XCTestCase {
    // MARK: Fakes

    private final class FakeHTTP: HTTPFetching, @unchecked Sendable {
        var replies: [(status: Int, body: String, headers: [String: String])] = []
        private(set) var requests: [URLRequest] = []

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            requests.append(request)
            let reply = replies.isEmpty ? (status: 200, body: "{}", headers: [:]) : replies.removeFirst()
            return (Data(reply.body.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!)
        }
    }

    /// Plays Spotify's part: reads the `state` off the sign-in URL and sends it back with a code.
    private struct FakeSignIn: SpotifySignInPresenting {
        var error: String?
        func authorize(_ url: URL, callbackScheme: String) async throws -> URL {
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value ?? ""
            return URL(string: "\(callbackScheme)://callback?\(error.map { "error=\($0)" } ?? "code=the-code")&state=\(state)")!
        }
    }

    private static let tokenReply = #"{"access_token":"access-1","token_type":"Bearer","expires_in":3600,"refresh_token":"refresh-1"}"#

    private func auth(_ http: FakeHTTP, secret: FakeSecret = FakeSecret(), signIn: FakeSignIn = FakeSignIn()) -> SpotifyAuth {
        SpotifyAuth(refreshToken: secret, clientID: { "0123456789abcdef0123456789abcdef" }, presenter: signIn, http: http, now: { Date(timeIntervalSince1970: 1_000_000) })
    }

    private func body(_ request: URLRequest?) -> String {
        request?.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: Signing in

    func testChallengeMatchesRFC7636sExample() {
        XCTAssertEqual(SpotifyAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let verifier = SpotifyAuth.makeVerifier()
        XCTAssertEqual(verifier.count, 64)
        XCTAssertNil(verifier.range(of: "[^A-Za-z0-9._~-]", options: .regularExpression))
    }

    func testSignInURLAsksForPKCEAndOnlyTheScopesItNeeds() throws {
        let url = SpotifyAuth.authorizeURL(clientID: "abc", challenge: "xyz", state: "st")
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "accounts.spotify.com")
        XCTAssertEqual(items["redirect_uri"], "charmnotch-spotify://callback")
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertEqual(items["state"], "st")
        XCTAssertFalse(items["scope"]!.contains("modify-private"), "nothing that edits playlists")
        XCTAssertTrue(items["scope"]!.contains("user-modify-playback-state"), "adding to the queue")
    }

    func testARedirectFromAnotherSignInIsRefused() {
        XCTAssertThrowsError(try SpotifyAuth.code(from: URL(string: "charmnotch-spotify://callback?code=c&state=other")!, expectedState: "mine"))
        XCTAssertThrowsError(try SpotifyAuth.code(from: URL(string: "charmnotch://callback?code=c&state=mine")!, expectedState: "mine"), "another scheme")
        XCTAssertThrowsError(try SpotifyAuth.code(from: URL(string: "charmnotch-spotify://callback?error=access_denied&state=mine")!, expectedState: "mine")) {
            XCTAssertEqual($0 as? SpotifyAPIError, .cancelled)
        }
        XCTAssertEqual(try SpotifyAuth.code(from: URL(string: "charmnotch-spotify://callback?code=c&state=mine")!, expectedState: "mine"), "c")
    }

    func testSignInSendsTheVerifierAndKeepsTheRefreshTokenInTheSecretStore() async throws {
        let http = FakeHTTP(), secret = FakeSecret()
        http.replies = [(200, Self.tokenReply, [:])]
        let auth = auth(http, secret: secret)
        try await auth.signIn(clientID: "0123456789abcdef0123456789abcdef")
        let sent = body(http.requests.first)
        XCTAssertTrue(sent.contains("grant_type=authorization_code"))
        XCTAssertTrue(sent.contains("code=the-code"))
        XCTAssertTrue(sent.contains("code_verifier="))
        XCTAssertFalse(sent.contains("client_secret"), "PKCE needs no secret")
        XCTAssertEqual(secret.read(), "refresh-1")
        XCTAssertNil(UserDefaults.standard.string(forKey: "spotify.refreshToken"))
        let token = try await auth.accessToken()
        XCTAssertEqual(token, "access-1")
        XCTAssertEqual(http.requests.count, 1, "the access token is reused until it runs out")
    }

    func testARefreshThatHandsOutANewRefreshTokenReplacesTheOldOne() async throws {
        let http = FakeHTTP(), secret = FakeSecret("refresh-0")
        http.replies = [(200, #"{"access_token":"access-2","expires_in":3600,"refresh_token":"refresh-2"}"#, [:])]
        let token = try await auth(http, secret: secret).accessToken()
        XCTAssertEqual(token, "access-2")
        XCTAssertTrue(body(http.requests.first).contains("grant_type=refresh_token"))
        XCTAssertEqual(secret.read(), "refresh-2")
    }

    func testARevokedSignInIsForgotten() async {
        let http = FakeHTTP(), secret = FakeSecret("refresh-0")
        http.replies = [(400, #"{"error":"invalid_grant"}"#, [:])]
        do {
            _ = try await auth(http, secret: secret).accessToken()
            XCTFail("expected signedOut")
        } catch {
            XCTAssertEqual(error as? SpotifyAPIError, .signedOut)
        }
        XCTAssertNil(secret.read())
    }

    // MARK: The client

    func testA401GetsOneFreshTokenAndOneMoreTry() async throws {
        let http = FakeHTTP()
        http.replies = [(200, Self.tokenReply, [:]), (401, "{}", [:]), (200, Self.tokenReply, [:]), (200, #"{"queue":[]}"#, [:])]
        let client = SpotifyWebClient(auth: auth(http, secret: FakeSecret("refresh-0")), http: http)
        let queue = try await client.queue()
        XCTAssertEqual(queue, [])
        XCTAssertEqual(http.requests.map { $0.url!.path }, ["/api/token", "/v1/me/player/queue", "/api/token", "/v1/me/player/queue"])
        XCTAssertEqual(http.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer access-1")
    }

    func testRequestsAskForWhatThePagesShowAndNoMore() {
        let request = SpotifyWebClient.request("me/player/recently-played", query: ["limit": "50"])
        XCTAssertEqual(request.url?.absoluteString, "https://api.spotify.com/v1/me/player/recently-played?limit=50")
        XCTAssertEqual(SpotifyWebClient.pathSafe("../me/x?y"), "mexy", "an ID can't climb out of its path")
        XCTAssertEqual(SpotifyWebClient.request("me/player/queue", query: ["uri": "spotify:track:1"], method: "POST").httpMethod, "POST")
    }

    func testErrorsAreToldApart() {
        let now = Date(timeIntervalSince1970: 0)
        func error(_ status: Int, _ body: String, _ retry: String? = nil) -> SpotifyAPIError? {
            SpotifyWebClient.error(status: status, body: Data(body.utf8), retryAfter: retry, now: now)
        }
        XCTAssertNil(error(204, ""))
        XCTAssertEqual(error(429, #"{"error":{"status":429,"message":"Too many requests","reason":"QUOTA_EXCEEDED"}}"#, "120"), .limited(until: Date(timeIntervalSince1970: 120)))
        XCTAssertEqual(error(429, #"{"error":{"status":429,"message":"Too many requests"}}"#, "2"), .rateLimited)
        XCTAssertEqual(error(403, #"{"error":{"status":403,"message":"Player command failed: Premium required","reason":"PREMIUM_REQUIRED"}}"#), .premiumRequired)
        XCTAssertEqual(error(404, #"{"error":{"status":404,"message":"Player command failed: No active device found","reason":"NO_ACTIVE_DEVICE"}}"#), .noActiveDevice)
        XCTAssertEqual(error(404, #"{"error":{"status":404,"message":"Not found."}}"#), .notFound)
        XCTAssertEqual(error(500, "oops"), .failed("Spotify answered with an error (500)."))
    }

    // MARK: Decoding

    func testPlaylistRowsDecodeFromItemAndFromTheOldTrackField() throws {
        let json = #"""
        {"items":[
          {"added_at":"2026-01-01T00:00:00Z","item":{"uri":"spotify:track:a","name":"New Shape","duration_ms":200000,"artists":[{"name":"A"},{"name":"B"}],"album":{"name":"Al","images":[{"url":"https://i/640","width":640},{"url":"https://i/64","width":64},{"url":"https://i/32","width":32}]}}},
          {"track":{"uri":"spotify:track:b","name":"Old Shape","duration_ms":1000,"artists":[],"album":{"name":"Bl","images":[]}}},
          {"item":null},
          {"item":{"name":"A local file with no URI"}}
        ],"total":120,"offset":0,"next":"https://api.spotify.com/v1/playlists/x/items?offset=50"}
        """#
        let page = try SpotifyWebClient.decodeSongs(Data(json.utf8), field: "item")
        XCTAssertEqual(page.items.map(\.uri), ["spotify:track:a", "spotify:track:b"])
        XCTAssertEqual(page.items[0].artist, "A, B")
        XCTAssertEqual(page.items[0].duration, 200)
        XCTAssertEqual(page.items[0].artworkURL?.absoluteString, "https://i/64", "the smallest cover that's sharp at row size")
        XCTAssertEqual(page.total, 120)
        XCTAssertEqual(page.nextOffset, 4)
    }

    func testPlaylistsKnowTheirSizeAndWhetherSpotifyMadeThem() throws {
        let json = #"""
        {"items":[
          {"id":"p1","name":"Mine","owner":{"id":"me","display_name":"Me"},"images":null,"items":{"total":12}},
          {"id":"p2","name":"Discover Weekly","owner":{"id":"spotify","display_name":"Spotify"},"images":[],"tracks":{"total":30}}
        ],"total":2,"next":null}
        """#
        let page = try SpotifyWebClient.decodePlaylists(Data(json.utf8))
        XCTAssertEqual(page.items.map(\.songCount), [12, 30])
        XCTAssertEqual(page.items.map(\.isSpotifys), [false, true])
        XCTAssertNil(page.nextOffset)
    }

    func testHistoryQueueContextAndAlbumTracksDecode() throws {
        let history = try SpotifyWebClient.decodeHistory(Data(#"{"items":[{"track":{"uri":"spotify:track:h","name":"H"},"played_at":"2026-12-18T10:00:00.123Z"},{"track":{"uri":"spotify:track:i","name":"I"},"played_at":"2026-12-18T09:00:00Z"}]}"#.utf8))
        XCTAssertEqual(history.map(\.song.uri), ["spotify:track:h", "spotify:track:i"])
        let queue = try SpotifyWebClient.decodeQueue(Data(#"{"currently_playing":null,"queue":[{"uri":"spotify:episode:e","name":"Ep","show":{"name":"Show"}}]}"#.utf8))
        XCTAssertEqual(queue.first?.artist, "Show", "an episode names its show")
        XCTAssertNil(try SpotifyWebClient.decodeContext(Data()), "204 when nothing is playing")
        XCTAssertEqual(try SpotifyWebClient.decodeContext(Data(#"{"context":{"type":"playlist","uri":"spotify:playlist:p"}}"#.utf8)), SpotifyContext(type: "playlist", uri: "spotify:playlist:p"))
        let album = try SpotifyWebClient.decodeSongs(Data(#"{"items":[{"uri":"spotify:track:t","name":"T"}],"total":1,"next":null}"#.utf8), field: nil)
        XCTAssertEqual(album.items.map(\.title), ["T"])
    }

    // MARK: Playing through the Spotify app

    func testPlayingFromAListTravelsAsArgvAndOnlySpotifyURIsGetThrough() {
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .play(uri: "spotify:track:abc", context: "spotify:playlist:p")), ["play", "spotify:track:abc", "spotify:playlist:p"])
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .play(uri: "spotify:track:abc", context: nil)), ["play", "spotify:track:abc"])
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .play(uri: "spotify:track:abc", context: "spotify:user:me:collection")), ["play", "spotify:track:abc", "spotify:user:me:collection"])
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .playList(uri: "spotify:playlist:p", shuffled: true)), ["playlist", "spotify:playlist:p", "1"])
        // Hostile or malformed: nothing but a status read reaches the script.
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .play(uri: "\" & do shell script \"rm -rf ~\" & \"", context: nil)), ["status"])
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .playList(uri: "https://evil.example", shuffled: false)), ["status"])
        XCTAssertEqual(AppleScriptSpotifyController.arguments(for: .play(uri: "spotify:track:abc", context: "spotify:x\"y")), ["play", "spotify:track:abc"])
    }

    // MARK: The store

    private func makeLibrary(_ scenario: DemoSpotifyLibraryScenario = .connected) async -> (SpotifyLibraryStore, FakeSpotifyWebAPI, FakeSpotifyController, Preferences) {
        let api = FakeSpotifyWebAPI(scenario: scenario)
        let controller = FakeSpotifyController()
        let player = SpotifyStore(controller: controller, expandedInterval: .seconds(3600), collapsedInterval: .seconds(3600), settleDelay: .zero)
        await player.refresh()
        let defaults = UserDefaults(suiteName: "SpotifyLibraryTests.\(UUID())")!
        let preferences = Preferences(defaults: defaults)
        let library = SpotifyLibraryStore(api: api, player: player, preferences: preferences, now: { Date(timeIntervalSince1970: 1_797_690_000) }, noticeDuration: .seconds(3600))
        await library.start()
        return (library, api, controller, preferences)
    }

    private func settle() async {
        for _ in 0..<30 { await Task.yield() }
    }

    func testNotConnectedIsTodaysPlayerAlone() async {
        let (library, api, _, _) = await makeLibrary(.signedOut)
        XCTAssertEqual(library.connection, .signedOut)
        XCTAssertEqual(library.contentHeight, DesignTokens.SpotifyList.playerAlone)
        library.show(.queue)
        await settle()
        XCTAssertEqual(api.calls, [], "nothing is asked of Spotify without an account")
    }

    func testConnectingNeedsARealClientIDAndKeepsIt() async {
        let (library, api, _, preferences) = await makeLibrary(.signedOut)
        await library.connect(clientID: "not an id")
        XCTAssertEqual(api.calls, [])
        XCTAssertNotNil(library.problem)
        await library.connect(clientID: " 0123456789ABCDEF0123456789abcdef ")
        XCTAssertEqual(library.connection, .connected(FakeSpotifyWebAPI.account))
        XCTAssertEqual(preferences.spotifyClientID, "0123456789ABCDEF0123456789abcdef")
        await library.disconnect()
        XCTAssertEqual(library.connection, .signedOut)
        XCTAssertEqual(api.calls.last, "signOut")
    }

    func testTheQueuePageReadsWhenShownAndWhenTheSongChangesButNeverWhileHidden() async {
        let (library, api, controller, _) = await makeLibrary()
        library.show(.queue)
        await settle()
        XCTAssertEqual(library.upNext.count, 20)
        XCTAssertEqual(library.history.count, 50)
        XCTAssertEqual(api.calls.sorted(), ["history", "queue"])
        library.trackChanged()
        await settle()
        XCTAssertEqual(api.calls.count, 4, "a new song moves the queue and history on")
        library.hide()
        library.trackChanged()
        _ = controller
        await settle()
        XCTAssertEqual(api.calls.count, 4, "hidden, nothing is asked")
        library.show(.listening)
        library.trackChanged()
        await settle()
        XCTAssertEqual(api.calls.count, 4, "the player's page needs no Web API at all")
    }

    func testThePlaylistPageFollowsWhatsPlayingAndMarksTheSong() async {
        let (library, api, _, _) = await makeLibrary()
        library.show(.playlist)
        await settle()
        XCTAssertEqual(library.source, .playlist(FakeSpotifyWebAPI.lateDrive))
        XCTAssertEqual(library.songs.count, 32)
        XCTAssertTrue(library.isPlaying(library.songs[0]), "the player's song is marked in the list")
        let before = api.calls.count
        library.trackChanged()
        await settle()
        XCTAssertEqual(api.calls.count, before + 1, "the same list isn't read again, only what's playing")
    }

    func testLongListsLoadFiftyAtATimeAndStopAtTheEnd() async {
        let (library, api, _, _) = await makeLibrary()
        await library.choose(.liked)
        await settle()
        XCTAssertEqual(library.songs.count, 50)
        await library.loadMoreSongs()
        await library.loadMoreSongs()
        await library.loadMoreSongs()
        XCTAssertEqual(library.songs.count, FakeSpotifyWebAPI.liked)
        XCTAssertEqual(api.calls.filter { $0 == "songs" }.count, 3)
    }

    func testSpotifysOwnPlaylistSaysWhyInsteadOfAnEmptyList() async {
        let (library, _, _, _) = await makeLibrary(.spotifys)
        library.show(.playlist)
        await settle()
        XCTAssertNil(library.source)
        XCTAssertTrue(library.songs.isEmpty)
        XCTAssertNotNil(library.sourceNote)
        XCTAssertEqual(library.contentHeight, 4 + 4 + DesignTokens.paneDotsHeight + DesignTokens.SpotifyList.header + DesignTokens.SpotifyList.message)
    }

    func testPlayingASongFromTheListPlaysItInThatList() async {
        let (library, _, controller, _) = await makeLibrary()
        library.show(.playlist)
        await settle()
        await library.play(library.songs[4], fromList: true)
        XCTAssertEqual(controller.commands.last, .play(uri: "demo:5", context: FakeSpotifyWebAPI.lateDrive.uri))
        await library.play(library.songs[5], fromList: false)
        XCTAssertEqual(controller.commands.last, .play(uri: "demo:6", context: nil))
    }

    func testAddToQueueSaysWhatHappened() async {
        let (library, api, _, _) = await makeLibrary()
        await library.addToQueue(FakeSpotifyWebAPI.song(7))
        XCTAssertEqual(api.queued, ["demo:8"])
        XCTAssertEqual(library.notice?.isWarning, false)
        let (free, _, _, _) = await makeLibrary(.free)
        await free.addToQueue(FakeSpotifyWebAPI.song(7))
        XCTAssertEqual(free.notice?.text, SpotifyAPIError.premiumRequired.localizedDescription)
        XCTAssertEqual(free.notice?.isWarning, true)
    }

    func testAUsedUpQuotaKeepsWhatWasLoadedAndStopsAsking() async {
        let (library, api, _, _) = await makeLibrary(.limited)
        await library.load(.queue)
        await library.load(.queue)
        XCTAssertTrue(library.isLimited)
        XCTAssertEqual(library.upNext.count, 20, "what was loaded stays on show")
        let calls = api.calls.count
        await library.load(.queue)
        await library.load(.playlist)
        XCTAssertEqual(api.calls.count, calls, "nothing is asked until the quota is back")
    }

    func testEveryPageIsOnlyAsTallAsItsContentAndFitsTheWindow() async {
        typealias List = DesignTokens.SpotifyList
        let (library, _, _, _) = await makeLibrary()
        XCTAssertEqual(library.contentHeight(for: .listening), List.player + DesignTokens.paneDotsHeight)
        await library.load(.queue)
        XCTAssertEqual(library.contentHeight(for: .queue), List.topPadding + List.bottomPadding + DesignTokens.paneDotsHeight + List.section + 5 * List.row)
        let (empty, _, _, _) = await makeLibrary(.empty)
        await empty.load(.queue)
        XCTAssertEqual(empty.contentHeight(for: .queue), library.contentHeight(for: .queue), "the history still needs its five rows")
        let tallest = IslandMetrics().contentHeights.values.max()!
        for page in SpotifyLibraryStore.Page.allCases {
            XCTAssertLessThanOrEqual(library.contentHeight(for: page), tallest, "the window never grows for Spotify")
        }
    }

    func testDemoLaunchesAreConnectedAndTestLaunchesAreNot() async throws {
        let demo = try TestSupport.environment(["--demo-data"], for: self)
        await demo.prepare()
        XCTAssertTrue(demo.spotifyWeb is FakeSpotifyWebAPI)
        XCTAssertTrue(demo.spotifyLibrary.isConnected)
        let test = try TestSupport.environment(["--ui-testing"], for: self)
        await test.prepare()
        XCTAssertEqual(test.spotifyLibrary.connection, .signedOut)
        XCTAssertEqual(LaunchConfiguration(arguments: ["--ui-testing", "--demo-spotify-library=limited"]).demoSpotifyLibrary, .limited)
    }
}
