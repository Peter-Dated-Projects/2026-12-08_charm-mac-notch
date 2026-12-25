import XCTest
@testable import Island

/// Settings → Apps: which apps are in the notch, their order, and what switching one off stops.
@MainActor
final class ModuleSettingsTests: XCTestCase {
    func testANewInstallStartsWithTheDefaultOrderAndNeverMoreThanSixApps() {
        let apps = ModuleSettings(preferences: TestSupport.preferences(for: self))
        XCTAssertEqual(Array(apps.order.prefix(ModuleSettings.defaultOrder.count)), ModuleSettings.defaultOrder)
        XCTAssertEqual(Set(apps.order), Set(IslandTab.allCases), "every app has a place, on or off")
        XCTAssertLessThanOrEqual(apps.active.count, ModuleSettings.maximum)
        XCTAssertEqual(apps.active, Array(apps.order.prefix(apps.active.count)), "the first apps in the order are the ones switched on")
    }

    func testAppsThatNeedSettingUpStartSwitchedOff() {
        let apps = ModuleSettings(preferences: TestSupport.preferences(for: self), startsOff: [.timer])
        XCTAssertFalse(apps.isOn(.timer))
        XCTAssertTrue(apps.order.contains(.timer), "it keeps its place for when it is switched on")
    }

    func testTheLastAppCannotBeSwitchedOffAndAFullDockTakesNoMore() {
        let apps = ModuleSettings(preferences: TestSupport.preferences(for: self))
        for module in apps.order.dropFirst() { apps.setOn(module, false) }
        let last = apps.order[0]
        XCTAssertEqual(apps.active, [last])
        XCTAssertFalse(apps.canSet(last, on: false))
        apps.setOn(last, false)
        XCTAssertEqual(apps.active, [last], "the notch is never left empty")

        for module in apps.order { apps.setOn(module, true) }
        XCTAssertEqual(apps.active.count, min(ModuleSettings.maximum, IslandTab.allCases.count))
        if let extra = apps.order.first(where: { !apps.isOn($0) }) {
            XCTAssertFalse(apps.canSet(extra, on: true), "six is the most the dock holds")
        }
    }

    func testOrderAndChoicesAreSavedAndEachChangeIsReported() {
        let preferences = TestSupport.preferences(for: self)
        let apps = ModuleSettings(preferences: preferences)
        var changes = 0
        apps.onChange = { changes += 1 }
        // With more apps than the dock holds, the ones past the sixth start off and stay off.
        let wasOn = Set(apps.active)

        apps.move(.spotify, by: -1)
        apps.move(.files, by: -1)  // already first: nothing to do
        apps.setOn(.timer, false)
        apps.setOn(.timer, false)  // already off
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(apps.active, apps.order.filter { wasOn.contains($0) && $0 != .timer })
        XCTAssertLessThan(apps.order.firstIndex(of: .spotify)!, apps.order.firstIndex(of: .voice)!)

        apps.move(.files, to: apps.order.count - 1)
        XCTAssertEqual(apps.order.last, .files, "a drag onto the last row moves it there")
        apps.move(.files, to: 99)
        XCTAssertEqual(changes, 3, "a drop nowhere changes nothing")

        let reopened = ModuleSettings(preferences: preferences)
        XCTAssertEqual(reopened.order, apps.order)
        XCTAssertEqual(reopened.active, apps.active)
        XCTAssertFalse(reopened.isOn(.timer), "an app the user switched off stays off")
    }

    func testAnAppTheSavedOrderDoesNotKnowIsAddedAtTheEndAndUnknownNamesAreDropped() {
        let preferences = TestSupport.preferences(for: self)
        // As saved by a build that had only two apps, plus a name this build has never heard of.
        preferences.defaults.set(["spotify", "clipboard", "files"], forKey: Preferences.Key.moduleOrder)
        preferences.defaults.set(["spotify"], forKey: Preferences.Key.enabledModules)
        let apps = ModuleSettings(preferences: preferences)
        XCTAssertEqual(Array(apps.order.prefix(2)), [.spotify, .files])
        XCTAssertEqual(Set(apps.order), Set(IslandTab.allCases))
        XCTAssertFalse(apps.isOn(.files), "what the user had switched off stays off")
        XCTAssertTrue(apps.isOn(.timer), "an app that arrived since starts as it would on a new install")
    }

    // MARK: What the choice does

    func testSwitchingAnAppOffTakesItOutOfTheDockAndStopsItsWork() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-timer=running", "--demo-spotify=playing"], for: self)
        await environment.prepare()
        let caller = try XCTUnwrap(environment.shortcutRegistrar as? FakeGlobalShortcut)
        caller.inputMonitoringAllowed = true
        environment.voiceShortcuts.setEnabled(true)
        environment.spotify.startPolling()
        environment.state.open(.spotify)
        XCTAssertTrue(environment.timer.isActive)
        XCTAssertNotNil(caller.registered)

        environment.apps.setOn(.spotify, false)
        XCTAssertFalse(environment.state.modules.all.contains(.spotify))
        XCTAssertNotEqual(environment.state.selectedTab, .spotify, "the app on show gives way to one that is still there")
        XCTAssertFalse(environment.spotify.isPolling, "Spotify is asked nothing while its app is off")

        environment.apps.setOn(.timer, false)
        XCTAssertFalse(environment.timer.isActive, "a timer doesn't run on with nowhere to show it")
        XCTAssertNil(environment.state.liveModule())

        environment.apps.setOn(.voice, false)
        XCTAssertNil(caller.registered, "the shortcut's keys go back to macOS")
        XCTAssertTrue(environment.voiceShortcuts.enabled, "the choice is kept for when Voice comes back")
        environment.apps.setOn(.voice, true)
        XCTAssertNotNil(caller.registered)
    }

    func testLinksToAnAppThatIsOffDoNothing() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        environment.apps.setOn(.timer, false)
        environment.handle(.startTimer(60))
        XCTAssertFalse(environment.timer.isActive)
        environment.handle(.open(.timer))
        XCTAssertFalse(environment.state.isExpanded)
        environment.handle(.open(.files))
        XCTAssertTrue(environment.state.isExpanded)
        XCTAssertEqual(environment.state.selectedTab, .files)
    }

    func testAChosenDockSurvivesARelaunchAndTheLastTabFallsBackToOneThatIsStillThere() throws {
        let preferences = TestSupport.preferences(for: self)
        preferences.lastTab = .spotify
        let apps = ModuleSettings(preferences: preferences)
        apps.setOn(.spotify, false)
        let state = IslandState(selectedTab: preferences.lastTab, placement: .compute(for: DisplayProfile.notchless.geometry))
        state.setModules(ModuleSettings(preferences: preferences).active)
        XCTAssertEqual(state.selectedTab, apps.active.first)
    }
}
