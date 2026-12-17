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
        XCTAssertEqual(empty.demoFiles, .empty)
        XCTAssertEqual(empty.demoSpotify, .notRunning)

        let demo = LaunchConfiguration(arguments: ["--ui-testing", "--demo-data"])
        XCTAssertEqual(demo.demoFiles, .populated)
        XCTAssertEqual(demo.demoSpotify, .playing)

        let chosen = LaunchConfiguration(arguments: ["--demo-data", "--demo-files=empty", "--demo-spotify=not-installed"])
        XCTAssertEqual(chosen.demoFiles, .empty)
        XCTAssertEqual(chosen.demoSpotify, .notInstalled)
    }

    func testUnitTestHostIsDetected() {
        XCTAssertTrue(LaunchConfiguration(environment: ["XCTestConfigurationFilePath": "/tmp/x"]).isRunningUnitTests)
        XCTAssertFalse(LaunchConfiguration().isRunningUnitTests)
        XCTAssertTrue(LaunchConfiguration.current.isRunningUnitTests, "this test bundle runs inside the app host")
    }

    // MARK: Composition

    func testUITestingModeNeverTouchesRealFilesOrSpotify() throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        XCTAssertNotEqual(environment.files.directory, try FilesStore.defaultDirectory())
        XCTAssertTrue(environment.files.directory.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertTrue(environment.spotifyController is FakeSpotifyController)
        XCTAssertFalse(environment.spotifyController is AppleScriptSpotifyController)
        XCTAssertFalse(environment.preferences.defaults === UserDefaults.standard, "test runs must not touch real settings")
    }

    func testDemoDataModeAlsoUsesFakes() throws {
        let environment = try TestSupport.environment(["--demo-data"], for: self)
        XCTAssertNotEqual(environment.files.directory, try FilesStore.defaultDirectory())
        XCTAssertTrue(environment.spotifyController is FakeSpotifyController)
    }

    func testSimulatedProfileReachesTheDisplayProviderAndDrivesPlacement() throws {
        let notched = try TestSupport.environment(["--ui-testing", "--simulate-display=notched"], for: self)
        XCTAssertEqual((notched.displayProvider as? SimulatedDisplayLayoutProvider)?.profile, .notched)
        XCTAssertNotNil(notched.state.placement.notchWidth)

        let external = try TestSupport.environment(["--ui-testing", "--simulate-display=external"], for: self)
        XCTAssertEqual((external.displayProvider as? SimulatedDisplayLayoutProvider)?.profile, .external)
        XCTAssertEqual(external.state.placement.style, .floating)
    }

    func testWithoutASimulatedProfileTheRealScreenProviderIsUsed() throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        XCTAssertTrue(environment.displayProvider is ScreenDisplayLayoutProvider)
    }

    // MARK: Demo data

    func testDemoModeSuppliesDeterministicFilesAndSpotifyState() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-data"], for: self)
        await environment.prepare()
        await environment.spotify.refresh()

        XCTAssertEqual(environment.files.items.map(\.name), DemoData.files.map(\.name))
        XCTAssertEqual(environment.files.items.map(\.size), DemoData.files.map { $0.size.map(Int64.init) })
        XCTAssertEqual(environment.gifs.items.map(\.name), DemoData.gifs.map(\.name))

        guard case .ready(let playback) = environment.spotify.status else {
            return XCTFail("expected a playing demo track, got \(environment.spotify.status)")
        }
        XCTAssertEqual(playback.state, .playing)
        XCTAssertEqual(playback.track, FakeSpotifyController.demoPlaylist[0])
    }

    func testAFinishedTimerOpensTheIslandOnItselfWithoutTakingFocus() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-data", "--demo-timer=finished"], for: self)
        await environment.prepare()
        await TestSupport.waitUntil { environment.state.isExpanded }
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .timer)
        XCTAssertFalse(environment.state.isPinned)
    }

    func testUITestingWithoutDemoDataStartsEmpty() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        await environment.prepare()
        await environment.spotify.refresh()

        XCTAssertTrue(environment.files.items.isEmpty)
        XCTAssertEqual(environment.spotify.status, .notRunning)
    }

    func testDemoScenariosReachTheirErrorStates() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-data", "--demo-spotify=denied"], for: self)
        await environment.prepare()
        await environment.spotify.refresh()
        XCTAssertEqual(environment.spotify.status, .permissionDenied)
    }

    // MARK: Isolation

    func testEachTestLaunchGetsItsOwnFilesFolder() throws {
        let first = try TestSupport.environment(["--ui-testing"], for: self)
        let second = try TestSupport.environment(["--ui-testing"], for: self)
        XCTAssertNotEqual(first.files.directory, second.files.directory)
    }
}
