import SwiftData
import XCTest
@testable import Island

/// Phase 0: launch configuration, dependency composition, demo mode and test isolation.
@MainActor
final class FoundationTests: XCTestCase {
    // MARK: Launch configuration

    func testDefaultLaunchUsesRealServices() {
        let configuration = LaunchConfiguration(arguments: ["/Applications/Island.app/Contents/MacOS/Island"])
        XCTAssertFalse(configuration.isUITesting)
        XCTAssertFalse(configuration.useDemoData)
        XCTAssertFalse(configuration.usesFakeServices)
        XCTAssertNil(configuration.simulatedDisplay)
    }

    func testEitherTestFlagSelectsFakeServices() {
        XCTAssertTrue(LaunchConfiguration(arguments: ["--ui-testing"]).usesFakeServices)
        XCTAssertTrue(LaunchConfiguration(arguments: ["--demo-data"]).usesFakeServices)
    }

    func testEverySimulatedDisplayProfileIsSelectable() {
        for profile in DisplayProfile.allCases {
            let configuration = LaunchConfiguration(arguments: ["--simulate-display=\(profile.rawValue)"])
            XCTAssertEqual(configuration.simulatedDisplay, profile)
        }
        XCTAssertNil(LaunchConfiguration(arguments: ["--simulate-display=hologram"]).simulatedDisplay)
    }

    func testDemoScenariosDefaultFromTheDemoDataFlag() {
        let empty = LaunchConfiguration(arguments: ["--ui-testing"])
        XCTAssertEqual(empty.demoClipboard, .onboarding)
        XCTAssertEqual(empty.demoSpotify, .notRunning)

        let demo = LaunchConfiguration(arguments: ["--ui-testing", "--demo-data"])
        XCTAssertEqual(demo.demoClipboard, .populated)
        XCTAssertEqual(demo.demoSpotify, .playing)

        let chosen = LaunchConfiguration(arguments: ["--demo-data", "--demo-clipboard=denied", "--demo-spotify=not-installed"])
        XCTAssertEqual(chosen.demoClipboard, .denied)
        XCTAssertEqual(chosen.demoSpotify, .notInstalled)
    }

    func testUnitTestHostIsDetected() {
        XCTAssertTrue(LaunchConfiguration(environment: ["XCTestConfigurationFilePath": "/tmp/x"]).isRunningUnitTests)
        XCTAssertFalse(LaunchConfiguration().isRunningUnitTests)
        XCTAssertTrue(LaunchConfiguration.current.isRunningUnitTests, "this test bundle runs inside the app host")
    }

    // MARK: Composition

    func testUITestingModeNeverBuildsRealClipboardOrSpotifyAdapters() throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing"]))
        XCTAssertTrue(environment.pasteboard is FakePasteboard)
        XCTAssertFalse(environment.pasteboard is SystemPasteboard)
        XCTAssertTrue(environment.spotifyController is FakeSpotifyController)
        XCTAssertFalse(environment.spotifyController is AppleScriptSpotifyController)
        XCTAssertFalse(environment.preferences.defaults === UserDefaults.standard, "test runs must not touch real settings")
    }

    func testDemoDataModeAlsoUsesFakes() throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--demo-data"]))
        XCTAssertTrue(environment.pasteboard is FakePasteboard)
        XCTAssertTrue(environment.spotifyController is FakeSpotifyController)
    }

    func testSimulatedProfileReachesTheDisplayProviderAndDrivesPlacement() throws {
        let notched = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing", "--simulate-display=notched"]))
        XCTAssertEqual((notched.displayProvider as? SimulatedDisplayLayoutProvider)?.profile, .notched)
        XCTAssertNotNil(notched.state.placement.notchWidth)

        let external = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing", "--simulate-display=external"]))
        XCTAssertEqual((external.displayProvider as? SimulatedDisplayLayoutProvider)?.profile, .external)
        XCTAssertEqual(external.state.placement.style, .floating)
    }

    func testWithoutASimulatedProfileTheRealScreenProviderIsUsed() throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing"]))
        XCTAssertTrue(environment.displayProvider is ScreenDisplayLayoutProvider)
    }

    // MARK: Demo data

    func testDemoModeSuppliesDeterministicClipboardAndSpotifyState() async throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing", "--demo-data"]))
        await environment.prepare()
        await environment.spotify.refresh()

        XCTAssertEqual(environment.clipboard.totalCount, DemoData.clipboard.count)
        XCTAssertEqual(environment.clipboard.pinned.map(\.text), DemoData.clipboard.filter(\.isPinned).map(\.text))
        XCTAssertEqual(environment.clipboard.recent.map(\.text), DemoData.clipboard.filter { !$0.isPinned }.map(\.text))
        XCTAssertEqual(environment.clipboard.status, .capturing)

        guard case .ready(let playback) = environment.spotify.status else {
            return XCTFail("expected a playing demo track, got \(environment.spotify.status)")
        }
        XCTAssertEqual(playback.state, .playing)
        XCTAssertEqual(playback.track, FakeSpotifyController.demoPlaylist[0])
    }

    func testAFinishedTimerOpensTheIslandOnItselfWithoutTakingFocus() async throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing", "--demo-data", "--demo-timer=finished"]))
        await environment.prepare()
        await TestSupport.waitUntil { environment.state.isExpanded }
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .timer)
        XCTAssertFalse(environment.state.isPinned)
    }

    func testUITestingWithoutDemoDataStartsEmpty() async throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(arguments: ["--ui-testing"]))
        await environment.prepare()
        await environment.spotify.refresh()

        XCTAssertEqual(environment.clipboard.totalCount, 0)
        XCTAssertEqual(environment.clipboard.status, .onboarding, "capture is off until the user turns it on")
        XCTAssertEqual(environment.spotify.status, .notRunning)
    }

    func testDemoScenariosReachTheirErrorStates() async throws {
        let environment = try AppEnvironment(configuration: LaunchConfiguration(
            arguments: ["--ui-testing", "--demo-data", "--demo-clipboard=denied", "--demo-spotify=denied"]
        ))
        await environment.prepare()
        await environment.spotify.refresh()
        XCTAssertEqual(environment.clipboard.status, .denied)
        XCTAssertEqual(environment.spotify.status, .permissionDenied)
    }

    // MARK: Persistence

    func testInMemoryPersistenceInitialisesEmptyAndIsolated() async throws {
        let first = try TestSupport.repository()
        let second = try TestSupport.repository()
        try await first.record(try TestSupport.clip("only in the first store"), at: .now)

        let firstCount = try await first.count()
        let secondCount = try await second.count()
        XCTAssertEqual(firstCount, 1)
        XCTAssertEqual(secondCount, 0, "in-memory stores must not share data")
    }
}
