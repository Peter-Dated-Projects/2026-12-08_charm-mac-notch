import XCTest
@testable import Island

/// Phase 1: display placement for every display shape, and the collapsed/peek/pinned state machine.
@MainActor
final class WindowingTests: XCTestCase {
    private let metrics = IslandMetrics()

    // MARK: Placement

    func testNotchlessDisplayFloatsACapsuleBelowTheMenuBar() {
        let display = DisplayProfile.notchless.geometry
        let placement = IslandPlacement.compute(for: display, metrics: metrics)

        XCTAssertEqual(placement.style, .floating)
        XCTAssertEqual(placement.collapsed, CGRect(x: 580, y: 826, width: 280, height: 44))
        XCTAssertEqual(placement.expanded, CGRect(x: 510, y: 570, width: 420, height: 300))
        XCTAssertEqual(placement.collapsed.midX, display.frame.midX, "horizontally centred")
        XCTAssertEqual(placement.collapsed.maxY, display.visibleFrame.maxY - metrics.topInset, "inset below the menu bar")
    }

    func testNotchedDisplayHugsTheNotchUsingItsMeasuredSize() throws {
        let display = DisplayProfile.notched.geometry
        let notch = try XCTUnwrap(display.notch)
        let placement = IslandPlacement.compute(for: display, metrics: metrics)

        XCTAssertEqual(placement.style, .notch(width: 184, height: 32))
        XCTAssertEqual(placement.collapsed.maxY, display.frame.maxY, "flush with the top of the screen")
        XCTAssertEqual(placement.collapsed.height, notch.height)
        XCTAssertEqual(placement.collapsed.width, notch.width + 2 * metrics.notchEarWidth)
        XCTAssertEqual(placement.collapsed.midX, notch.midX)
        XCTAssertEqual(placement.expanded.height, notch.height + metrics.expandedSize.height, "content opens below the notch band")
        XCTAssertEqual(placement.expanded.maxY, display.frame.maxY)
    }

    func testNotchSizeIsNeverAssumed() throws {
        // A wider, taller, off-centre notch than any shipping Mac: placement must follow the measurements.
        let display = DisplayGeometry(
            frame: CGRect(x: 0, y: 0, width: 1800, height: 1100),
            visibleFrame: CGRect(x: 0, y: 0, width: 1800, height: 1050),
            safeAreaTop: 50,
            topLeftWidth: 700,
            topRightWidth: 800
        )
        let placement = IslandPlacement.compute(for: display, metrics: metrics)
        XCTAssertEqual(placement.style, .notch(width: 300, height: 50))
        XCTAssertEqual(placement.collapsed.midX, 850, "centred on the notch, not on the screen")
        XCTAssertEqual(placement.collapsed.height, 50)
    }

    func testSafeAreaWithoutSideStripsIsNotTreatedAsANotch() {
        var display = DisplayProfile.notchless.geometry
        display.safeAreaTop = 24
        XCTAssertNil(display.notch)
        XCTAssertEqual(IslandPlacement.compute(for: display, metrics: metrics).style, .floating)
    }

    func testExternalDisplayWithANonZeroOriginIsPositionedInItsOwnSpace() {
        let display = DisplayProfile.external.geometry
        let placement = IslandPlacement.compute(for: display, metrics: metrics)

        XCTAssertEqual(placement.style, .floating)
        XCTAssertEqual(placement.collapsed, CGRect(x: 2652, y: 1165, width: 280, height: 44))
        XCTAssertTrue(display.frame.contains(placement.collapsed))
        XCTAssertTrue(display.frame.contains(placement.expanded))
    }

    func testSmallDisplayClampsWidthAndHeight() {
        let display = DisplayGeometry(
            frame: CGRect(x: 0, y: 0, width: 320, height: 240),
            visibleFrame: CGRect(x: 0, y: 0, width: 320, height: 216)
        )
        let placement = IslandPlacement.compute(for: display, metrics: metrics)

        XCTAssertEqual(placement.collapsed.width, 280)
        XCTAssertEqual(placement.expanded.width, 304, "screen width minus the margins")
        XCTAssertEqual(placement.expanded.height, 202, "responsive height when 300 pt does not fit")
        XCTAssertTrue(display.frame.contains(placement.expanded))
    }

    func testDisplayNarrowerThanTheCapsuleShrinksIt() {
        let display = DisplayGeometry(
            frame: CGRect(x: 0, y: 0, width: 200, height: 400),
            visibleFrame: CGRect(x: 0, y: 0, width: 200, height: 376)
        )
        let placement = IslandPlacement.compute(for: display, metrics: metrics)
        XCTAssertEqual(placement.collapsed.width, 184)
        XCTAssertEqual(placement.collapsed.minX, 8)
    }

    func testChangedGeometryProducesANewPlacement() {
        var display = DisplayProfile.notchless.geometry
        let before = IslandPlacement.compute(for: display, metrics: metrics)

        // Resolution change.
        display.frame.size = CGSize(width: 1920, height: 1080)
        display.visibleFrame.size = CGSize(width: 1920, height: 1055)
        let after = IslandPlacement.compute(for: display, metrics: metrics)

        XCTAssertNotEqual(before, after)
        XCTAssertEqual(after.collapsed.midX, 960)
        XCTAssertEqual(after.collapsed.maxY, 1055 - metrics.topInset)
    }

    func testAutoHiddenMenuBarKeepsTheInsetFromTheScreenTop() {
        let display = DisplayGeometry(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(IslandPlacement.compute(for: display, metrics: metrics).collapsed.maxY, 900 - metrics.topInset)
    }

    func testTopInsetIsConfigurable() {
        let display = DisplayProfile.notchless.geometry
        let placement = IslandPlacement.compute(for: display, metrics: IslandMetrics(topInset: 20))
        XCTAssertEqual(placement.collapsed.maxY, display.visibleFrame.maxY - 20)
    }

    func testWindowFramesShareTopEdgeAndCentreSoTheIslandNeverJumps() {
        for profile in DisplayProfile.allCases {
            let placement = IslandPlacement.compute(for: profile.geometry, metrics: metrics)
            let collapsed = placement.windowFrame(expanded: false)
            let expanded = placement.windowFrame(expanded: true)
            XCTAssertEqual(collapsed.maxY, expanded.maxY, "\(profile)")
            XCTAssertEqual(collapsed.midX, expanded.midX, "\(profile)")
            XCTAssertTrue(expanded.contains(placement.expanded), "\(profile)")
        }
    }

    // MARK: Simulated provider

    func testSimulatedProviderReturnsFixedGeometryWithoutAnAnchor() {
        for profile in DisplayProfile.allCases {
            XCTAssertEqual(SimulatedDisplayLayoutProvider(profile: profile).currentGeometry(), profile.geometry)
        }
    }

    func testSimulatedProviderPinsItsTopCentreToTheAnchor() throws {
        let real = CGRect(x: 0, y: 0, width: 1710, height: 1107)
        let provider = SimulatedDisplayLayoutProvider(profile: .external, anchor: { real })
        let geometry = try XCTUnwrap(provider.currentGeometry())

        XCTAssertEqual(geometry.frame.midX, real.midX)
        XCTAssertEqual(geometry.frame.maxY, real.maxY)
        XCTAssertEqual(geometry.frame.size, DisplayProfile.external.geometry.frame.size, "only the position changes")
        XCTAssertEqual(geometry.frame.maxY - geometry.visibleFrame.maxY, 25, "menu-bar height is preserved")
    }

    // MARK: State transitions

    /// Where the scripted pointer is, in screen coordinates. Starts well away from the island.
    private var pointer = CGPoint(x: -1000, y: -1000)

    /// A state with short hover delays and a scripted pointer, so no test depends on the real mouse.
    private func makeState(tab: IslandTab = .clipboard) -> IslandState {
        let state = IslandState(selectedTab: tab, placement: .compute(for: DisplayProfile.notchless.geometry))
        state.hoverOpenDelay = .milliseconds(30)
        state.hoverCloseDelay = .milliseconds(30)
        state.pointerLocation = { [unowned self] in self.pointer }
        return state
    }

    /// Longer than both hover delays: time for something that should not happen to have happened.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(150))
    }

    func testStartsCollapsed() {
        let state = makeState()
        XCTAssertFalse(state.isExpanded)
        XCTAssertFalse(state.isPresentedExpanded)
    }

    func testEachHitTargetOpensItsOwnTab() {
        let state = makeState()
        state.open(.spotify)
        XCTAssertTrue(state.isExpanded)
        XCTAssertTrue(state.isPinned, "a click pins the island open")
        XCTAssertEqual(state.selectedTab, .spotify)

        state.collapse()
        state.open(.clipboard)
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .clipboard)
    }

    func testSelectingTheOtherTabWhileExpandedSwitchesWithoutCollapsing() {
        let state = makeState()
        state.open(.clipboard)
        state.open(.spotify)
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testNeutralAreaTogglesUsingTheLastUsedTab() {
        let state = makeState()
        state.open(.spotify)
        state.collapse()

        state.toggle()
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify, "reopens where the user left off")

        state.toggle()
        XCTAssertFalse(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testCollapseIsIdempotentAndNotifiesOnlyOnChange() {
        let state = makeState()
        var changes: [Bool] = []
        state.expansionDidChange = { changes.append($0) }

        state.collapse()
        state.open(.clipboard)
        state.open(.clipboard)
        state.collapse()
        state.collapse()
        XCTAssertEqual(changes, [true, false])
    }

    func testTabChangesAreReportedForPersistence() {
        let state = makeState()
        var tabs: [IslandTab] = []
        state.selectedTabDidChange = { tabs.append($0) }

        state.open(.clipboard)
        state.open(.spotify)
        state.open(.spotify)
        XCTAssertEqual(tabs, [.spotify])
    }

    func testWithoutAPanelControllerPresentationFollowsStateDirectly() {
        let state = makeState()
        state.open(.clipboard)
        XCTAssertTrue(state.isPresentedExpanded)
        state.collapse()
        XCTAssertFalse(state.isPresentedExpanded)
    }

    // MARK: Hover

    private let farAway = CGPoint(x: -1000, y: -1000)

    /// Moves the scripted pointer onto the capsule and delivers the events a real hover would.
    private func hover(_ state: IslandState, over tab: IslandTab? = nil) {
        pointer = CGPoint(x: state.placement.collapsed.midX, y: state.placement.collapsed.midY)
        state.pointerOver(tab)
        state.pointerEntered()
    }

    /// Moves the scripted pointer off the island and delivers the exit event.
    private func leave(_ state: IslandState) {
        pointer = farAway
        state.pointerExited()
    }

    func testRestingOnATargetPeeksAtItsTabWithoutPinning() async {
        let state = makeState()
        hover(state, over: .spotify)
        XCTAssertFalse(state.isExpanded, "nothing opens before the dwell time")

        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify)
        XCTAssertFalse(state.isPinned, "a peek must not take keyboard focus")
    }

    func testRestingOnTheNeutralAreaPeeksAtTheLastUsedTab() async {
        let state = makeState(tab: .spotify)
        hover(state, over: nil)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testPeekShowsTheAreaThePointerCameToRestOn() async {
        let state = makeState(tab: .clipboard)
        // The two signals come from different layers and can arrive in either order.
        pointer = CGPoint(x: state.placement.collapsed.midX, y: state.placement.collapsed.midY)
        state.pointerEntered()
        state.pointerOver(.clipboard)
        state.pointerOver(.spotify)

        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testEnteringWithNoAreaReportedStillPeeksOnTheLastUsedTab() async {
        let state = makeState(tab: .spotify)
        pointer = CGPoint(x: state.placement.collapsed.midX, y: state.placement.collapsed.midY)
        state.pointerEntered()
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded, "hover must work even if no view reports which area is under the pointer")
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testSweepingAcrossWithoutRestingDoesNotOpen() async {
        let state = makeState()
        hover(state, over: .clipboard)
        leave(state)
        await settle()
        XCTAssertFalse(state.isExpanded)
    }

    func testAPeekClosesAfterThePointerLeaves() async {
        let state = makeState()
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }

        leave(state)
        XCTAssertTrue(state.isExpanded, "the grace period has not elapsed yet")
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded)
    }

    func testComingBackWithinTheGracePeriodKeepsThePeekOpen() async {
        let state = makeState()
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }

        leave(state)
        pointer = CGPoint(x: state.placement.expanded.midX, y: state.placement.expanded.midY)
        state.pointerEntered()
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testAPeekStaysOpenWhileThePointerIsOverTheContent() async {
        let state = makeState()
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }

        // Well below the capsule, inside the expanded panel.
        pointer = CGPoint(x: state.placement.expanded.midX, y: state.placement.expanded.minY + 20)
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testAnExitEventWhileThePointerIsStillOnTheIslandIsIgnored() async {
        let state = makeState()
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }

        // Resizing the panel under a still pointer can emit this. The pointer has not actually left.
        state.pointerExited()
        await settle()
        XCTAssertTrue(state.isExpanded, "a peek must not close underneath the pointer")

        // The pointer then really leaves. No second exit event arrives, so the state has to notice by itself.
        pointer = farAway
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded, "a peek must not be left stuck open")
    }

    func testAnEarlyExitEventDoesNotCancelAPeekThatIsAboutToOpen() async {
        let state = makeState()
        hover(state, over: .clipboard)
        // Reported as leaving, but the pointer is still resting on the capsule.
        state.pointerExited()
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
    }

    func testAnEnterEventWhileThePointerIsElsewhereDoesNotOpen() async {
        let state = makeState()
        pointer = farAway
        state.pointerEntered()
        await settle()
        XCTAssertFalse(state.isExpanded, "a peek opened with the pointer elsewhere would never get the exit that closes it")
    }

    func testAPinnedIslandStaysOpenWhenThePointerLeaves() async {
        let state = makeState()
        state.open(.clipboard)
        leave(state)
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testClickingATabDuringAPeekPinsIt() async {
        let state = makeState()
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }

        state.open(.spotify)
        XCTAssertTrue(state.isPinned)
        XCTAssertEqual(state.selectedTab, .spotify)
        leave(state)
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testKeyboardFocusPinsAPeek() async {
        let state = makeState()
        var pinChanges: [Bool] = []
        state.pinnedDidChange = { pinChanges.append($0) }
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }

        // The user clicked the search field while peeking, then moved the pointer away to type.
        state.pin()
        leave(state)
        await settle()
        XCTAssertTrue(state.isExpanded, "typing in search must not be interrupted by the pointer leaving")
        XCTAssertEqual(pinChanges, [true])

        state.collapse()
        XCTAssertFalse(state.isPinned)
        XCTAssertEqual(pinChanges, [true, false])
    }

    func testPinDoesNothingWhileCollapsed() {
        let state = makeState()
        state.pin()
        XCTAssertFalse(state.isPinned)
        XCTAssertFalse(state.isExpanded)
    }

    func testDismissingUnderThePointerDoesNotInstantlyPeekAgain() async {
        let state = makeState()
        state.open(.clipboard)
        // Escape is pressed while the pointer rests on the capsule itself.
        pointer = CGPoint(x: state.placement.collapsed.midX, y: state.placement.collapsed.midY)
        state.collapse()

        state.pointerOver(.clipboard)
        state.pointerEntered()
        await settle()
        XCTAssertFalse(state.isExpanded, "it stays closed until the pointer leaves and comes back")

        leave(state)
        hover(state, over: .clipboard)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
    }

    func testDismissingWithThePointerElsewhereLeavesHoverArmed() async {
        let state = makeState()
        state.open(.clipboard)
        pointer = farAway
        state.collapse()

        hover(state, over: .spotify)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
    }

    func testAClickBeforeTheDwellTimeOpensPinnedExactlyOnce() async {
        let state = makeState()
        var changes: [Bool] = []
        state.expansionDidChange = { changes.append($0) }

        hover(state, over: .clipboard)
        state.open(.clipboard)
        await settle()
        XCTAssertEqual(changes, [true])
        XCTAssertTrue(state.isPinned)
    }

    func testLastUsedTabPersistsAcrossLaunches() throws {
        let preferences = TestSupport.preferences(for: self)
        XCTAssertEqual(preferences.lastTab, .clipboard)
        preferences.lastTab = .spotify
        XCTAssertEqual(Preferences(defaults: preferences.defaults).lastTab, .spotify)
    }
}
