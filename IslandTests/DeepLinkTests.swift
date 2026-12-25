import XCTest
@testable import Island

@MainActor
final class DeepLinkTests: XCTestCase {
    private func link(_ string: String) -> DeepLink? {
        DeepLink(url: URL(string: string)!)
    }

    func testParsesEveryRoute() {
        XCTAssertEqual(link("charmnotch://show"), .show)
        XCTAssertEqual(link("charmnotch://hide"), .hide)
        XCTAssertEqual(link("charmnotch://settings"), .settings)
        XCTAssertEqual(link("charmnotch://open"), .open(nil))
        XCTAssertEqual(link("charmnotch://open/files"), .open(.files))
        XCTAssertEqual(link("charmnotch://open/timer"), .open(.timer))
        XCTAssertEqual(link("charmnotch://open/spotify"), .open(.spotify))
        XCTAssertEqual(link("charmnotch://open/weather"), .open(.weather))
        XCTAssertEqual(link("charmnotch://open/calendar"), .open(.calendar))
        XCTAssertEqual(link("charmnotch://open/chat"), .open(.chat))
        XCTAssertEqual(link("charmnotch://timer/start"), .startTimer(nil))
        XCTAssertEqual(link("charmnotch://timer/start?minutes=25"), .startTimer(25 * 60))
        XCTAssertEqual(link("charmnotch://timer/pause"), .pauseTimer)
        XCTAssertEqual(link("charmnotch://timer/resume"), .resumeTimer)
        XCTAssertEqual(link("charmnotch://timer/cancel"), .cancelTimer)
        XCTAssertEqual(link("charmnotch://spotify/playpause"), .spotify(.playPause))
        XCTAssertEqual(link("charmnotch://spotify/next"), .spotify(.next))
        XCTAssertEqual(link("charmnotch://spotify/previous"), .spotify(.previous))
        XCTAssertEqual(link("CharmNotch://Open/Timer/"), .open(.timer), "case and a trailing slash don't matter")
    }

    func testRejectsAnythingElse() {
        for string in [
            "island://show", "https://show", "charmnotch://", "charmnotch://launch", "charmnotch://open/settings",
            "charmnotch://show/extra", "charmnotch://timer", "charmnotch://timer/start/now",
            "charmnotch://timer/start?minutes=0", "charmnotch://timer/start?minutes=1440",
            "charmnotch://timer/start?minutes=-5", "charmnotch://timer/start?minutes=2.5",
            "charmnotch://timer/start?minutes=lots", "charmnotch://spotify/seek", "charmnotch://spotify/launch",
            "charmnotch://files/clear", "charmnotch://files/add?path=/etc/hosts", "charmnotch://open/clipboard",
        ] {
            XCTAssertNil(link(string), string)
        }
        XCTAssertEqual(link("charmnotch://timer/start?minutes=1439"), .startTimer(1439 * 60), "23 h 59 min is the longest")
    }

    func testLinksDriveTheIslandAndTheTimer() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-data"], for: self)
        await environment.prepare()

        environment.handle(.open(.timer))
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertTrue(environment.panelController.staysOffScreen, "the test host never shows the island")
        XCTAssertFalse(environment.state.isPinned, "opened from outside, it leaves keyboard focus with the app in front")
        XCTAssertEqual(environment.state.selectedTab, .timer)

        environment.handle(.startTimer(10 * 60))
        guard case .running = environment.timer.phase else { return XCTFail("timer should be running") }
        XCTAssertEqual(environment.timer.duration, 10 * 60)
        environment.handle(.pauseTimer)
        guard case .paused = environment.timer.phase else { return XCTFail("timer should be paused") }
        environment.handle(.resumeTimer)
        guard case .running = environment.timer.phase else { return XCTFail("timer should be running again") }
        environment.handle(.cancelTimer)
        XCTAssertEqual(environment.timer.phase, .idle)

        environment.handle(.startTimer(nil))
        XCTAssertEqual(environment.timer.duration, environment.timer.length, "no minutes means the remembered length")
    }

    func testSpotifyLinksSendOnlyThePlaybackCommand() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-data"], for: self)
        await environment.spotify.refresh()
        let fake = try XCTUnwrap(environment.spotifyController as? FakeSpotifyController)

        environment.handle(.spotify(.next))
        await TestSupport.waitUntil { !fake.commands.isEmpty }
        XCTAssertEqual(fake.commands, [.next])
        XCTAssertEqual(fake.launchCount, 0, "a link never launches Spotify")
    }
}
