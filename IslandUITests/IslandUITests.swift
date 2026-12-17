import XCTest

/// End-to-end checks of the island's interaction model.
///
/// Every launch passes `--ui-testing`, which replaces the Spotify adapter with a fake and uses a throwaway Files
/// folder and throwaway preferences. Nothing here touches the user's kept files or controls real Spotify.
/// Screenshots are attached to the test results (see README, "Screenshots").
final class IslandUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
    }

    // MARK: Helpers

    private func launch(display: String = "notchless", _ arguments: String...) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--simulate-display=\(display)"] + arguments
        app.launch()
        self.app = app
        XCTAssertTrue(element("island.files").waitForExistence(timeout: 10), "the island did not appear")
    }

    private func launchDemo(display: String = "notchless", _ arguments: String...) {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--demo-data", "--simulate-display=\(display)"] + arguments
        app.launch()
        self.app = app
        XCTAssertTrue(element("island.files").waitForExistence(timeout: 10), "the island did not appear")
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func elements(_ identifier: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: identifier)
    }

    /// The neutral area's label is the island's own report of its state.
    private func assertExpanded(_ expanded: Bool, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let label = expanded ? "Collapse Charm Notch" : "Expand Charm Notch"
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element("island.neutral"))
        let result = XCTWaiter.wait(for: [expectation], timeout: 5)
        XCTAssertEqual(result, .completed, "expected the island to be \(expanded ? "expanded" : "collapsed"). \(message)", file: file, line: line)
    }

    private func wait(for element: XCUIElement, label: String, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed, "expected label “\(label)”, got “\(element.label)”", file: file, line: line)
    }

    /// Captures just the island's own window region, never the whole screen.
    private func attachScreenshot(_ name: String) {
        let root = element("island.root")
        let target = root.exists ? root : app.windows.firstMatch
        let attachment = XCTAttachment(screenshot: target.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private var statusItem: XCUIElement {
        let named = app.menuBars.statusItems["Charm Notch"]
        return named.exists ? named : app.statusItems.firstMatch
    }

    // MARK: Collapsed capsule

    func testCollapsedCapsuleShowsBothAreasWithDemoData() {
        launchDemo()
        assertExpanded(false)
        XCTAssertEqual(element("island.files").label, "Files, 5 files")
        XCTAssertEqual(element("island.spotify").label, "Spotify, playing Midnight Harbor")
        XCTAssertFalse(element("files.row").exists)
        attachScreenshot("collapsed-notchless")
    }

    func testCollapsedCapsuleShowsNeutralStatesWithoutData() {
        launch()
        XCTAssertEqual(element("island.files").label, "Files, 0 files")
        XCTAssertEqual(element("island.spotify").label, "Spotify, nothing playing")
        attachScreenshot("collapsed-neutral")
    }

    // MARK: Hit targets and tabs

    func testFilesTargetOpensTheFilesTab() {
        launchDemo()
        element("island.files").click()
        assertExpanded(true)
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5))
        XCTAssertFalse(element("spotify.playpause").exists)
        attachScreenshot("files-tab-opened")
    }

    func testSpotifyTargetOpensTheSpotifyTab() {
        launchDemo()
        element("island.spotify").click()
        assertExpanded(true)
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5))
        XCTAssertFalse(element("files.row").exists)
        attachScreenshot("spotify-tab")
    }

    func testTabsSwitchWhileExpanded() {
        launchDemo()
        element("island.files").click()
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5))
        element("island.spotify").click()
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5))
        assertExpanded(true, "switching tabs must not collapse")
        element("island.files").click()
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5))
    }

    func testNeutralAreaTogglesUsingTheLastUsedTab() {
        launchDemo()
        element("island.spotify").click()
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5))

        element("island.neutral").click()
        assertExpanded(false)

        element("island.neutral").click()
        assertExpanded(true)
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5), "reopens on the last-used tab")
    }

    // MARK: Timer

    func testTimerStartsPausesAndShowsAsALiveActivity() {
        launchDemo()
        element("island.neutral").click()
        element("island.timer").click()
        element("timer.preset.10").click()
        element("timer.start").click()
        XCTAssertTrue(element("timer.pause").waitForExistence(timeout: 5))
        attachScreenshot("timer-running")

        element("timer.pause").click()
        XCTAssertTrue(element("timer.resume").waitForExistence(timeout: 5))
        element("timer.resume").click()

        element("island.neutral").click()
        assertExpanded(false)
        XCTAssertTrue(element("island.timer.remaining").waitForExistence(timeout: 5), "a running timer fills the collapsed island")
        XCTAssertFalse(element("island.spotify").exists)

        element("island.timer.remaining").click()
        element("timer.cancel").click()
        XCTAssertTrue(element("timer.start").waitForExistence(timeout: 5))
    }

    func testAFinishedTimerOpensTheIsland() {
        launchDemo("--demo-timer=finished")
        assertExpanded(true, "a finished timer opens the island on itself")
        element("timer.dismiss").click()
        assertExpanded(false, "dismissing closes it")
        XCTAssertTrue(element("island.spotify").waitForExistence(timeout: 5), "the usual modules come back")
    }

    // MARK: Dismissal

    func testEscapeCollapses() {
        launchDemo()
        element("island.files").click()
        assertExpanded(true)
        app.typeKey(.escape, modifierFlags: [])
        assertExpanded(false)
    }

    func testClickOutsideCollapses() {
        launchDemo()
        element("island.spotify").click()
        assertExpanded(true)
        // Island's own menu-bar item is a safe "elsewhere": nothing in another app is clicked.
        statusItem.click()
        assertExpanded(false)
        app.typeKey(.escape, modifierFlags: [])
    }

    func testHoverPeeksAndLeavingCloses() {
        launchDemo()
        element("island.spotify").hover()
        assertExpanded(true, "resting the pointer on a target peeks at its tab")
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5))

        // Still open while the pointer is over the content.
        element("spotify.playpause").hover()
        Thread.sleep(forTimeInterval: 1)
        assertExpanded(true)

        // Island's own menu-bar item is a safe place to park the pointer away from the island.
        statusItem.hover()
        assertExpanded(false, "a peek closes once the pointer leaves")
    }

    func testAPeekFollowsThePointerToTheOtherTab() {
        launchDemo()
        element("island.files").hover()
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5), "the peek opens on the side that was hovered")

        element("island.spotify").hover()
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5), "hovering the other tab switches the peek to it")
        assertExpanded(true)
        statusItem.hover()
        assertExpanded(false)
    }

    func testAClickedIslandStaysOpenWhenThePointerLeaves() {
        launchDemo()
        element("island.files").click()
        assertExpanded(true)
        statusItem.hover()
        Thread.sleep(forTimeInterval: 1.5)
        assertExpanded(true, "clicking pins the island open")
    }

    func testShowingAndExpandingNeverActivateTheApp() {
        launchDemo()
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        XCTAssertTrue(finder.wait(for: .runningForeground, timeout: 5))

        XCTAssertTrue(element("island.files").isHittable, "the island stays on top of other apps")
        XCTAssertNotEqual(app.state, .runningForeground, "showing the island must not activate it")

        element("island.spotify").click()
        assertExpanded(true)
        XCTAssertNotEqual(app.state, .runningForeground, "expanding uses a non-activating panel")
        XCTAssertEqual(finder.state, .runningForeground, "the app the user was in stays frontmost")
    }

    // MARK: Menu bar

    func testMenuBarHidesAndShowsTheIsland() {
        launchDemo()
        statusItem.click()
        app.menuItems["Hide Charm Notch"].click()
        XCTAssertTrue(element("island.files").waitForNonExistence(timeout: 5), "Hide Charm Notch removes the capsule")

        statusItem.click()
        app.menuItems["Show Charm Notch"].click()
        XCTAssertTrue(element("island.files").waitForExistence(timeout: 5))
        assertExpanded(false, "showing never expands")
    }

    func testMenuBarOffersTheDocumentedActions() {
        launchDemo()
        statusItem.click()
        for title in ["Show Charm Notch", "Hide Charm Notch", "Settings…", "Quit Charm Notch"] {
            XCTAssertTrue(app.menuItems[title].exists, "missing menu item \(title)")
        }
        app.typeKey(.escape, modifierFlags: [])
    }

    // MARK: Files tab

    func testFilesListsKeptFilesAndRemovesOne() {
        launchDemo()
        element("island.files").click()
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5))
        XCTAssertEqual(elements("files.row").count, 5)
        wait(for: element("files.summary"), label: "5 files · 2.9 MB")

        // A row's buttons appear once the pointer is on it.
        element("files.row").hover()
        element("files.remove").click()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 4"), object: elements("files.row"))
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        attachScreenshot("files-tab")
    }

    func testRemoveAllAsksFirst() {
        launchDemo()
        element("island.files").click()
        XCTAssertTrue(element("files.clear").waitForExistence(timeout: 5))

        element("files.clear").click()
        XCTAssertTrue(element("files.clear.confirm").waitForExistence(timeout: 5))
        element("files.clear.cancel").click()
        XCTAssertEqual(elements("files.row").count, 5, "cancelling keeps everything")

        element("files.clear").click()
        element("files.clear.confirm").click()
        XCTAssertTrue(element("files.row").waitForNonExistence(timeout: 5))
        XCTAssertTrue(element("files.add").exists, "the empty state offers Add Files")
        attachScreenshot("files-empty")
    }

    func testTheGIFsPaneShowsAGridAndRemovesOne() {
        launchDemo()
        element("island.files").click()
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5))
        element("pane.gifs").click()
        XCTAssertTrue(element("gifs.cell").waitForExistence(timeout: 5), "the GIFs dot switches panes")
        XCTAssertEqual(elements("gifs.cell").count, 7)
        wait(for: element("gifs.summary"), label: "7 GIFs · 23 KB")

        element("gifs.cell").hover()
        element("gifs.remove").click()
        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 6"), object: elements("gifs.cell"))
        XCTAssertEqual(XCTWaiter.wait(for: [removed], timeout: 5), .completed)
        attachScreenshot("gifs-pane")

        element("pane.files").click()
        XCTAssertTrue(element("files.row").waitForExistence(timeout: 5), "and the Files dot switches back")
    }

    // MARK: Spotify tab

    func testSpotifyShowsMetadataAndControls() {
        launchDemo()
        element("island.spotify").click()
        wait(for: element("spotify.title"), label: "Midnight Harbor")
        XCTAssertEqual(element("spotify.artist").label, "Paper Lanterns")
        XCTAssertEqual(element("spotify.album").label, "Tide Tables")
        for identifier in ["spotify.previous", "spotify.playpause", "spotify.next", "spotify.seek", "spotify.volume"] {
            XCTAssertTrue(element(identifier).exists, "missing \(identifier)")
        }
    }

    func testPlayPauseReflectsState() {
        launchDemo()
        element("island.spotify").click()
        let button = element("spotify.playpause")
        wait(for: button, label: "Pause")
        button.click()
        wait(for: button, label: "Play")
        wait(for: element("spotify.state"), label: "Playback paused")
        button.click()
        wait(for: button, label: "Pause")
    }

    func testNextAndPreviousChangeTheTrack() {
        launchDemo()
        element("island.spotify").click()
        wait(for: element("spotify.title"), label: "Midnight Harbor")
        element("spotify.next").click()
        wait(for: element("spotify.title"), label: "Glass Elevator")
        element("spotify.previous").click()
        wait(for: element("spotify.title"), label: "Midnight Harbor")
    }

    func testVolumeSliderChangesSpotifyVolume() {
        launchDemo()
        element("island.spotify").click()
        // The slider reports its own value; there is no separate number on screen.
        let slider = element("spotify.volume")
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        XCTAssertEqual(slider.normalizedSliderPosition, 0.7, accuracy: 0.02)
        slider.adjust(toNormalizedSliderPosition: 0.2)
        let lowered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in slider.normalizedSliderPosition < 0.5 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [lowered], timeout: 5), .completed)
    }

    func testSpotifyUnavailableStates() {
        launch()
        element("island.spotify").click()
        XCTAssertTrue(element("spotify.open").waitForExistence(timeout: 5), "a closed Spotify offers Open Spotify")
        attachScreenshot("spotify-not-running")
        element("spotify.open").click()
        XCTAssertTrue(element("spotify.playpause").waitForExistence(timeout: 5), "only the explicit action launches it")
        app.terminate()

        launchDemo("--demo-spotify=denied")
        element("island.spotify").click()
        XCTAssertTrue(element("spotify.settings").waitForExistence(timeout: 5))
        XCTAssertTrue(element("spotify.retry").exists)
        attachScreenshot("spotify-denied")
        app.terminate()

        launchDemo("--demo-spotify=stopped")
        element("island.spotify").click()
        wait(for: element("spotify.title"), label: "Nothing playing")
        attachScreenshot("spotify-stopped")
    }

    // MARK: Display profiles

    func testNotchedProfileKeepsBothTargetsEitherSideOfTheNotch() {
        launchDemo(display: "notched")
        let files = element("island.files").frame
        let neutral = element("island.neutral").frame
        let spotify = element("island.spotify").frame
        XCTAssertEqual(neutral.width, 184, accuracy: 1, "the neutral area spans the notch exactly")
        XCTAssertLessThanOrEqual(files.maxX, neutral.minX + 1)
        XCTAssertGreaterThanOrEqual(spotify.minX, neutral.maxX - 1)
        attachScreenshot("collapsed-notched")

        element("island.files").click()
        assertExpanded(true)
        attachScreenshot("files-notched")
    }

    func testExternalProfileShowsAFloatingCapsule() {
        launchDemo(display: "external")
        // The window is larger than the capsule and mostly transparent, so measure the capsule by its two ends.
        let width = element("island.spotify").frame.maxX - element("island.files").frame.minX
        XCTAssertEqual(width, 280, accuracy: 1)
        attachScreenshot("collapsed-external")
        element("island.spotify").click()
        assertExpanded(true)
        attachScreenshot("spotify-external")
    }
}
