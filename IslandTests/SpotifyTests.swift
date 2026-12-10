import XCTest
@testable import Island

/// Phase 3: reply parsing, error mapping, and the store's states and commands.
/// Everything runs against `FakeSpotifyController` or pure functions; no Apple Event is ever sent.
@MainActor
final class SpotifyTests: XCTestCase {
    private let separator = "\u{1F}"
    private let track = FakeSpotifyController.demoPlaylist[0]

    private func makeStore(_ fake: FakeSpotifyController, now: @escaping () -> Date = Date.init) -> SpotifyStore {
        SpotifyStore(controller: fake, expandedInterval: .seconds(3600), collapsedInterval: .seconds(3600), settleDelay: .zero, now: now)
    }

    private func reply(_ fields: String...) -> String {
        fields.joined(separator: separator) + "\n"
    }

    // MARK: Parsing the AppleScript reply

    func testParsesAFullReplyAndNormalisesUnits() throws {
        let playback = try AppleScriptSpotifyController.parse(reply(
            "playing", "74", "66.644996643066",
            "spotify:track:abc", "Song", "Artist", "Album", "127659", "https://i.scdn.co/image/abc"
        ))
        XCTAssertEqual(playback.state, .playing)
        XCTAssertEqual(playback.volume, 74)
        XCTAssertEqual(playback.position, 66.644996643066, accuracy: 0.0001, "position arrives in seconds")
        XCTAssertEqual(playback.track?.duration, 127.659, "duration arrives in milliseconds")
        XCTAssertEqual(playback.track?.id, "spotify:track:abc")
        XCTAssertEqual(playback.track?.title, "Song")
        XCTAssertEqual(playback.track?.artist, "Artist")
        XCTAssertEqual(playback.track?.album, "Album")
        XCTAssertEqual(playback.track?.artworkURL?.absoluteString, "https://i.scdn.co/image/abc")
    }

    func testParsesEveryPlayerStateIncludingRawConstants() throws {
        XCTAssertEqual(try AppleScriptSpotifyController.parse(reply("paused", "50", "0", "")).state, .paused)
        XCTAssertEqual(try AppleScriptSpotifyController.parse(reply("stopped", "50", "0", "")).state, .stopped)
        XCTAssertEqual(try AppleScriptSpotifyController.parse(reply("«constant ****kPSP»", "50", "0", "")).state, .playing)
    }

    func testNoCurrentTrackParsesAsNoTrack() throws {
        let playback = try AppleScriptSpotifyController.parse(reply("stopped", "70", "0", ""))
        XCTAssertNil(playback.track)
        XCTAssertEqual(playback.volume, 70)
    }

    func testMissingMetadataBecomesNilRatherThanInventedValues() throws {
        let playback = try AppleScriptSpotifyController.parse(reply("playing", "70", "12", "spotify:local:x", "Local File", "", "", "0", ""))
        XCTAssertEqual(playback.track?.title, "Local File")
        XCTAssertNil(playback.track?.artist)
        XCTAssertNil(playback.track?.album)
        XCTAssertNil(playback.track?.duration, "a zero duration means unknown")
        XCTAssertNil(playback.track?.artworkURL)
    }

    func testTrackWithNeitherIDNorTitleIsTreatedAsNoTrack() throws {
        XCTAssertNil(try AppleScriptSpotifyController.parse(reply("paused", "70", "0", "", "", "", "", "", "")).track)
    }

    func testAcceptsLocalisedDecimalSeparatorsAndScientificNotation() throws {
        XCTAssertEqual(try AppleScriptSpotifyController.parse(reply("playing", "70", "66,5", "")).position, 66.5)
        XCTAssertEqual(try AppleScriptSpotifyController.parse(reply("playing", "70", "1.08E+4", "")).position, 10_800)
    }

    func testOutOfRangeValuesAreClamped() throws {
        let playback = try AppleScriptSpotifyController.parse(reply("playing", "250", "-4", ""))
        XCTAssertEqual(playback.volume, 100)
        XCTAssertEqual(playback.position, 0)
    }

    func testTitlesContainingPunctuationSurviveParsing() throws {
        let title = "Don't Stop, Believin' | (Live) & \"More\""
        let playback = try AppleScriptSpotifyController.parse(reply("playing", "70", "1", "id", title, "A, B", "C | D", "1000", ""))
        XCTAssertEqual(playback.track?.title, title)
        XCTAssertEqual(playback.track?.artist, "A, B")
        XCTAssertEqual(playback.track?.album, "C | D")
    }

    func testNonHTTPArtworkIsDropped() throws {
        let playback = try AppleScriptSpotifyController.parse(reply("playing", "70", "1", "id", "T", "A", "B", "1000", "file:///etc/passwd"))
        XCTAssertNil(playback.track?.artworkURL)
    }

    func testNotRunningSentinelAndGarbageAreErrors() {
        XCTAssertThrowsError(try AppleScriptSpotifyController.parse("not-running\n")) { XCTAssertEqual($0 as? SpotifyError, .notRunning) }
        XCTAssertThrowsError(try AppleScriptSpotifyController.parse("")) { error in
            guard case .failed = error as? SpotifyError else { return XCTFail("expected .failed, got \(error)") }
        }
        XCTAssertThrowsError(try AppleScriptSpotifyController.parse(reply("dancing", "70", "0", "")))
    }

    func testAppleScriptFailuresMapToSpecificErrors() {
        typealias Controller = AppleScriptSpotifyController
        XCTAssertEqual(Controller.error(fromStandardError: "34:46: execution error: Not authorized to send Apple events to Spotify. (-1743)"), .permissionDenied)
        XCTAssertEqual(Controller.error(fromStandardError: "execution error: Spotify got an error: Application isn’t running. (-600)"), .notRunning)
        XCTAssertEqual(Controller.error(fromStandardError: "execution error: Spotify got an error: Connection is invalid. (-609)"), .notRunning)
        XCTAssertEqual(Controller.error(fromStandardError: "execution error: Spotify got an error: AppleEvent timed out. (-1712)"), .timeout)
        XCTAssertEqual(Controller.error(fromStandardError: "  something else broke (-2700)\n"), .failed("something else broke (-2700)"))
        XCTAssertEqual(Controller.error(fromStandardError: ""), .failed("Spotify didn't respond."))
    }

    func testCommandsBecomeFixedArgumentsWithWholeNumbers() {
        typealias Controller = AppleScriptSpotifyController
        XCTAssertEqual(Controller.arguments(for: .playPause), ["playpause"])
        XCTAssertEqual(Controller.arguments(for: .next), ["next"])
        XCTAssertEqual(Controller.arguments(for: .previous), ["previous"])
        XCTAssertEqual(Controller.arguments(for: .seek(61.6)), ["seek", "62"])
        XCTAssertEqual(Controller.arguments(for: .seek(-5)), ["seek", "0"])
        XCTAssertEqual(Controller.arguments(for: .setVolume(140)), ["volume", "100"])
        XCTAssertEqual(Controller.arguments(for: .setVolume(-3)), ["volume", "0"])
    }

    func testVolumeCompensatesForSpotifyStoringOneLessThanAsked() {
        typealias Controller = AppleScriptSpotifyController
        // Measured on Spotify 1.3.9: set 50 stores 49, set 51 stores 50, while 0 and 100 are exact.
        XCTAssertEqual(Controller.volumeToSend(for: 0), 0, "mute must stay mute")
        XCTAssertEqual(Controller.volumeToSend(for: 1), 2)
        XCTAssertEqual(Controller.volumeToSend(for: 50), 51)
        XCTAssertEqual(Controller.volumeToSend(for: 98), 99)
        XCTAssertEqual(Controller.volumeToSend(for: 99), 100, "99 is unreachable; the nearest value is sent")
        XCTAssertEqual(Controller.volumeToSend(for: 100), 100)
        XCTAssertEqual(Controller.arguments(for: .setVolume(50)), ["volume", "51"])
    }

    // MARK: Store states

    func testStartsInConnectingState() {
        XCTAssertEqual(makeStore(FakeSpotifyController()).status, .connecting)
    }

    func testNotInstalledAndNotRunning() async {
        let fake = FakeSpotifyController(error: .notInstalled)
        let store = makeStore(fake)
        await store.refresh()
        XCTAssertEqual(store.status, .notInstalled)
        XCTAssertNil(store.nowPlaying)

        fake.error = .notRunning
        await store.refresh()
        XCTAssertEqual(store.status, .notRunning)
    }

    func testPlayingPausedAndStoppedStates() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)

        await store.refresh()
        XCTAssertEqual(store.status, .ready(fake.playbackState))
        XCTAssertEqual(store.nowPlaying?.title, track.title)
        XCTAssertEqual(store.nowPlaying?.isPlaying, true)

        fake.playbackState.state = .paused
        await store.refresh()
        XCTAssertEqual(store.nowPlaying?.isPlaying, false)

        fake.playbackState = SpotifyPlayback(state: .stopped, track: nil, position: 0, volume: 70)
        await store.refresh()
        XCTAssertEqual(store.status, .ready(fake.playbackState))
        XCTAssertNil(store.nowPlaying, "stopped shows the neutral Spotify state")
    }

    func testMissingTrackFieldsAreCarriedThroughAsUnknown() async {
        let partial = SpotifyTrack(id: "x", title: "Only A Title", artist: nil, album: nil, duration: nil, artworkURL: nil)
        let fake = FakeSpotifyController(playbackState: SpotifyPlayback(state: .playing, track: partial, position: 5, volume: 40))
        let store = makeStore(fake)
        await store.refresh()

        guard case .ready(let playback) = store.status else { return XCTFail("expected ready") }
        XCTAssertEqual(playback.track, partial)
        XCTAssertEqual(store.nowPlaying?.title, "Only A Title")
        XCTAssertNil(playback.progress(after: 0))
    }

    func testFailuresMapToExplicitStates() async {
        let fake = FakeSpotifyController(error: .permissionDenied)
        let store = makeStore(fake)
        await store.refresh()
        XCTAssertEqual(store.status, .permissionDenied)

        fake.error = .timeout
        await store.refresh()
        XCTAssertEqual(store.status, .failed("Spotify didn't respond in time."))

        fake.error = .failed("boom")
        await store.refresh()
        XCTAssertEqual(store.status, .failed("boom"))
    }

    func testAFailedReadNeverLeavesStaleTrackData() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()
        XCTAssertNotNil(store.nowPlaying)

        fake.error = .notRunning
        await store.refresh()
        XCTAssertNil(store.nowPlaying)
        XCTAssertEqual(store.position(at: .now), 0)
    }

    // MARK: Commands

    func testEveryCommandIsDispatchedAndTheStatusUpdates() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()

        await store.send(.playPause)
        XCTAssertEqual(store.nowPlaying?.isPlaying, false)

        await store.send(.next)
        XCTAssertEqual(store.nowPlaying?.title, FakeSpotifyController.demoPlaylist[1].title)

        await store.send(.previous)
        XCTAssertEqual(store.nowPlaying?.title, track.title)

        await store.send(.seek(120))
        await store.send(.setVolume(25))
        guard case .ready(let playback) = store.status else { return XCTFail("expected ready") }
        XCTAssertEqual(playback.position, 120)
        XCTAssertEqual(playback.volume, 25)

        XCTAssertEqual(fake.commands, [.playPause, .next, .previous, .seek(120), .setVolume(25)])
    }

    func testStatusIsReadAgainAfterACommand() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()
        let readsBefore = fake.statusReads

        await store.send(.next)
        XCTAssertGreaterThan(fake.statusReads, readsBefore)
        XCTAssertNil(store.pendingCommand)
    }

    func testCommandsAreNotSentUnlessSpotifyIsReady() async {
        let fake = FakeSpotifyController(error: .notRunning)
        let store = makeStore(fake)
        await store.refresh()

        await store.send(.playPause)
        XCTAssertTrue(fake.commands.isEmpty)
    }

    func testCommandFailureSurfacesAsAState() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()

        fake.error = .permissionDenied
        await store.send(.playPause)
        XCTAssertEqual(store.status, .permissionDenied)
        XCTAssertNil(store.pendingCommand)
    }

    func testADelayedCommandLeavesTheMainActorFree() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()
        fake.delay = .milliseconds(300)

        let started = Date()
        let command = Task { await store.send(.next) }
        await TestSupport.waitUntil { store.pendingCommand == .next }
        XCTAssertEqual(store.pendingCommand, .next, "the pressed control shows as pending while Spotify is slow")

        // Other main-actor work runs to completion while the command is still in flight.
        var ticks = 0
        for _ in 0..<5 {
            await Task.yield()
            ticks += 1
        }
        XCTAssertEqual(ticks, 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.25, "nothing above waited on the delayed command")
        XCTAssertEqual(store.pendingCommand, .next)

        await command.value
        XCTAssertNil(store.pendingCommand)
        XCTAssertEqual(store.nowPlaying?.title, FakeSpotifyController.demoPlaylist[1].title)
    }

    func testSeekAndVolumeShowImmediatelyWhileTheCommandIsInFlight() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()
        fake.delay = .milliseconds(200)

        let command = Task { await store.send(.setVolume(10)) }
        await TestSupport.waitUntil { store.pendingCommand != nil }
        guard case .ready(let optimistic) = store.status else { return XCTFail("expected ready") }
        XCTAssertEqual(optimistic.volume, 10)
        await command.value
    }

    func testAnOlderSlowReplyCannotOverwriteANewerOne() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        await store.refresh()

        fake.delay = .milliseconds(150)
        let slow = Task { await store.refresh() }
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))

        fake.delay = .zero
        fake.playbackState.volume = 5
        await store.refresh()
        // What the older request will report when it finally returns. It must be discarded.
        fake.playbackState.volume = 99
        await slow.value

        guard case .ready(let playback) = store.status else { return XCTFail("expected ready") }
        XCTAssertEqual(playback.volume, 5)
    }

    // MARK: Launching

    func testReadingStatusNeverLaunchesSpotify() async {
        let fake = FakeSpotifyController(error: .notRunning)
        let store = makeStore(fake)
        for _ in 0..<5 { await store.refresh() }
        XCTAssertEqual(fake.launchCount, 0)
        XCTAssertEqual(store.status, .notRunning)
    }

    func testOpenSpotifyIsTheOnlyThingThatLaunches() async {
        let fake = FakeSpotifyController(error: .notRunning)
        let store = makeStore(fake)
        await store.refresh()

        await store.openSpotify()
        XCTAssertEqual(fake.launchCount, 1)
        XCTAssertEqual(store.status, .ready(fake.playbackState))
    }

    func testOpenSpotifyReportsWhenItIsNotInstalled() async {
        let fake = FakeSpotifyController(error: .notInstalled)
        let store = makeStore(fake)
        await store.openSpotify()
        XCTAssertEqual(store.status, .notInstalled)
    }

    // MARK: Polling

    func testPollingRefreshesOnItsOwnAndStopsAfterARefusal() async {
        let fake = FakeSpotifyController()
        let store = SpotifyStore(controller: fake, expandedInterval: .milliseconds(20), collapsedInterval: .milliseconds(20), settleDelay: .zero)
        store.startPolling()
        addTeardownBlock { await MainActor.run { store.stopPolling() } }

        await TestSupport.waitUntil { fake.statusReads >= 3 }
        XCTAssertGreaterThanOrEqual(fake.statusReads, 3)

        fake.error = .permissionDenied
        await TestSupport.waitUntil { store.status == .permissionDenied }
        let readsWhenDenied = fake.statusReads
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(fake.statusReads, readsWhenDenied, "no more Apple Events after consent is refused")

        fake.error = nil
        await store.retry()
        // Polling resumes too, and only the newest reply is kept, so the answer may come from the next poll.
        await TestSupport.waitUntil { store.status == .ready(fake.playbackState) }
        XCTAssertEqual(store.status, .ready(fake.playbackState), "an explicit retry resumes")
    }

    func testExpandingRefreshesImmediately() async {
        let fake = FakeSpotifyController()
        let store = makeStore(fake)
        store.startPolling()
        addTeardownBlock { await MainActor.run { store.stopPolling() } }
        await TestSupport.waitUntil { fake.statusReads == 1 }

        store.setExpanded(true)
        await TestSupport.waitUntil { fake.statusReads == 2 }
        XCTAssertEqual(fake.statusReads, 2, "the hour-long test interval proves this read came from expanding")
    }

    // MARK: Progress

    func testPositionAdvancesOnlyWhilePlayingAndClampsToTheTrack() {
        var playback = SpotifyPlayback(state: .playing, track: track, position: 200, volume: 70)
        XCTAssertEqual(playback.position(after: 5), 205)
        XCTAssertEqual(playback.position(after: 500), 214, "never past the end")
        XCTAssertEqual(playback.position(after: -5), 200, "a clock that moved backwards does not rewind")

        playback.state = .paused
        XCTAssertEqual(playback.position(after: 60), 200)

        playback.position = -10
        XCTAssertEqual(playback.position(after: 0), 0)
    }

    func testProgressHandlesZeroAndUnknownDuration() {
        var unknown = track
        unknown.duration = nil
        XCTAssertNil(SpotifyPlayback(state: .playing, track: unknown, position: 30, volume: 70).progress(after: 0))
        XCTAssertEqual(SpotifyPlayback(state: .playing, track: unknown, position: 30, volume: 70).position(after: 10), 40)

        var zero = track
        zero.duration = 0
        XCTAssertNil(SpotifyPlayback(state: .playing, track: zero, position: 30, volume: 70).progress(after: 0))
        XCTAssertNil(SpotifyPlayback(state: .playing, track: nil, position: 30, volume: 70).progress(after: 0))

        let halfway = SpotifyPlayback(state: .paused, track: track, position: 107, volume: 70).progress(after: 0)
        XCTAssertEqual(try XCTUnwrap(halfway), 0.5, accuracy: 0.001)
        XCTAssertEqual(SpotifyPlayback(state: .playing, track: track, position: 9999, volume: 70).progress(after: 0), 1)
    }

    func testStorePositionInterpolatesFromTheLastUpdate() async {
        var clock = Date(timeIntervalSinceReferenceDate: 1000)
        let fake = FakeSpotifyController()
        let store = makeStore(fake, now: { clock })
        await store.refresh()

        XCTAssertEqual(store.position(at: clock), 42)
        XCTAssertEqual(store.position(at: clock.addingTimeInterval(10)), 52)

        clock = clock.addingTimeInterval(100)
        fake.playbackState.state = .paused
        fake.playbackState.position = 60
        await store.refresh()
        XCTAssertEqual(store.position(at: clock.addingTimeInterval(30)), 60, "paused playback does not advance")
    }
}
