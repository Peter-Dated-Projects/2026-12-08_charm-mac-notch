import SwiftUI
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
        XCTAssertEqual(placement.expanded, CGRect(x: 510, y: 522, width: 420, height: 348), "the 44 pt header plus the tallest tab")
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
        XCTAssertEqual(placement.expanded.height, notch.height + 304, "content opens below the notch band")
        XCTAssertEqual(placement.neutralWidth, notch.width, "the header keeps clear of the notch")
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
        XCTAssertEqual(placement.expanded.height, 202, "responsive height when the full panel does not fit")
        XCTAssertEqual(placement.expanded(.spotify).height, 194, "a tab that fits keeps its own height")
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

    func testTheWindowIsOneFixedFrameThatHoldsEveryState() {
        for profile in DisplayProfile.allCases {
            let placement = IslandPlacement.compute(for: profile.geometry, metrics: metrics)
            let window = placement.windowFrame
            // Nothing the island can show falls outside it, so opening and closing never resize a window.
            XCTAssertTrue(window.contains(placement.collapsed), "\(profile)")
            for tab in IslandTab.allCases {
                XCTAssertTrue(window.contains(placement.expanded(tab)), "\(profile) \(tab)")
            }
            XCTAssertEqual(window.maxY, placement.collapsed.maxY, "\(profile)")
            XCTAssertEqual(window.midX, placement.collapsed.midX, "\(profile)")
        }
    }

    func testEveryStateSharesTopEdgeAndCentreSoTheIslandNeverJumps() {
        for profile in DisplayProfile.allCases {
            let placement = IslandPlacement.compute(for: profile.geometry, metrics: metrics)
            for tab in IslandTab.allCases {
                let body = placement.expanded(tab)
                XCTAssertEqual(body.maxY, placement.collapsed.maxY, "\(profile) \(tab)")
                XCTAssertEqual(body.midX, placement.collapsed.midX, "\(profile) \(tab)")
                XCTAssertEqual(body.width, placement.expanded.width, "\(profile) \(tab)")
                XCTAssertEqual(placement.body(expanded: true, tab: tab), body)
                XCTAssertEqual(placement.body(expanded: false, tab: tab), placement.collapsed)
            }
        }
    }

    func testEachTabHasItsOwnHeight() {
        let placement = IslandPlacement.compute(for: DisplayProfile.notched.geometry, metrics: metrics)
        XCTAssertEqual(placement.expanded(.files).height, 32 + 304)
        XCTAssertEqual(placement.expanded(.spotify).height, 32 + 150, "the player is compact, so the island is shorter for it")
        XCTAssertEqual(placement.expanded, placement.expanded(.files), "the envelope is the tallest tab")
    }

    func testHeaderSidesSitEitherSideOfTheNeutralMiddle() throws {
        for profile in [DisplayProfile.notched, .notchless] {
            let placement = IslandPlacement.compute(for: profile.geometry, metrics: metrics)
            for body in [placement.collapsed, placement.expanded(.files)] {
                let headerY = body.maxY - placement.collapsed.height / 2
                XCTAssertEqual(placement.headerSide(at: CGPoint(x: body.minX + 10, y: headerY), in: body), .leading, "\(profile)")
                XCTAssertEqual(placement.headerSide(at: CGPoint(x: body.maxX - 10, y: headerY), in: body), .trailing, "\(profile)")
                XCTAssertNil(placement.headerSide(at: CGPoint(x: body.midX, y: headerY), in: body), "the middle belongs to neither side")
                XCTAssertNil(placement.headerSide(at: CGPoint(x: body.minX - 5, y: headerY), in: body), "outside the island")
            }
            let expanded = placement.expanded(.files)
            XCTAssertNil(placement.headerSide(at: CGPoint(x: expanded.minX + 10, y: expanded.minY + 10), in: expanded), "content is not header")
        }
    }

    func testHeaderSlotsCountInFromTheOuterEdge() throws {
        let placement = IslandPlacement.compute(for: DisplayProfile.notched.geometry, metrics: metrics)
        let body = placement.expanded(.files)
        let y = body.maxY - placement.collapsed.height / 2
        let inset = DesignTokens.headerSlotInset, width = DesignTokens.headerSlotWidth
        func slot(_ x: CGFloat) -> (HeaderSide, Int)? { placement.headerSlot(at: CGPoint(x: x, y: y), in: body).map { ($0.side, $0.index) } }

        XCTAssertEqual(slot(body.minX + 2)?.1, 0, "the margin outside the first slot counts as the first")
        XCTAssertEqual(slot(body.minX + inset + width / 2)?.1, 0)
        XCTAssertEqual(slot(body.minX + inset + width * 1.5)?.0, .leading)
        XCTAssertEqual(slot(body.minX + inset + width * 1.5)?.1, 1)
        XCTAssertEqual(slot(body.maxX - inset - width / 2)?.0, .trailing)
        XCTAssertEqual(slot(body.maxX - inset - width / 2)?.1, 0, "the right side counts from the right edge")
        XCTAssertNil(slot(body.midX), "the notch is no slot")
    }

    /// The four apps the dock had before it could be changed, which these tests lay out.
    private static let four: [IslandTab] = [.files, .timer, .voice, .spotify]

    func testModulesSplitAroundTheMiddleFromTheOuterEdges() {
        let arrangement = ModuleArrangement(Self.four)
        XCTAssertEqual(arrangement.all, Self.four, "left to right, the order it was given")
        XCTAssertEqual(arrangement.leading, [.files, .timer])
        XCTAssertEqual(arrangement.trailing, [.spotify, .voice])
        XCTAssertEqual(arrangement.module(on: .leading, slot: 1), .timer)
        XCTAssertNil(arrangement.module(on: .leading, slot: 2), "past the last module")
        XCTAssertEqual(arrangement.module(on: .trailing, slot: 1), .voice)
        XCTAssertNil(arrangement.module(on: .trailing, slot: 2))

        let four = ModuleArrangement([.files, .timer, .spotify, .files])
        XCTAssertEqual(four.trailing, [.files, .spotify], "the right side lists its outermost module first")
    }

    func testCollapsedSidesShowTheirOuterModuleUnlessSomethingIsLive() {
        let arrangement = ModuleArrangement(Self.four)
        XCTAssertEqual(arrangement.collapsed(on: .leading, live: nil), .files)
        XCTAssertEqual(arrangement.collapsed(on: .trailing, live: nil), .spotify)
        XCTAssertEqual(arrangement.collapsed(on: .leading, live: .timer), .timer)
        XCTAssertEqual(arrangement.collapsed(on: .trailing, live: .timer), .timer, "a live activity fills both sides")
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
    private func makeState(tab: IslandTab = .files) -> IslandState {
        let state = IslandState(selectedTab: tab, placement: .compute(for: DisplayProfile.notchless.geometry))
        state.setModules(Self.four)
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
        XCTAssertFalse(state.isPinned)
        XCTAssertEqual(state.currentBody, state.placement.collapsed)
    }

    func testEachHitTargetOpensItsOwnTab() {
        let state = makeState()
        state.open(.spotify)
        XCTAssertTrue(state.isExpanded)
        XCTAssertTrue(state.isPinned, "a click pins the island open")
        XCTAssertEqual(state.selectedTab, .spotify)

        state.collapse()
        state.open(.files)
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .files)
    }

    func testSelectingTheOtherTabWhileExpandedSwitchesWithoutCollapsing() {
        let state = makeState()
        state.open(.files)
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
        state.open(.files)
        state.open(.files)
        state.collapse()
        state.collapse()
        XCTAssertEqual(changes, [true, false])
    }

    func testTabChangesAreReportedForPersistence() {
        let state = makeState()
        var tabs: [IslandTab] = []
        state.selectedTabDidChange = { tabs.append($0) }

        state.open(.files)
        state.open(.spotify)
        state.open(.spotify)
        XCTAssertEqual(tabs, [.spotify])
    }

    func testTheBodyFollowsTheStateAndTheSelectedTab() {
        let state = makeState()
        state.open(.files)
        XCTAssertEqual(state.currentBody, state.placement.expanded(.files))
        state.open(.spotify)
        XCTAssertEqual(state.currentBody, state.placement.expanded(.spotify))
        state.collapse()
        XCTAssertEqual(state.currentBody, state.placement.collapsed)
    }

    // MARK: Hover

    private let farAway = CGPoint(x: -1000, y: -1000)

    /// The middle of a tab's header area in the island as it is currently shown.
    private func header(_ tab: IslandTab, of state: IslandState) -> CGPoint {
        let body = state.currentBody
        let x = tab == .files ? body.minX + 20 : body.maxX - 20
        return CGPoint(x: x, y: body.maxY - state.placement.collapsed.height / 2)
    }

    /// Puts the scripted pointer somewhere and tells the state it moved, as the panel would.
    private func movePointer(to point: CGPoint, _ state: IslandState) {
        pointer = point
        state.pointerMoved()
    }

    func testRestingOnATargetPeeksAtItsTabWithoutPinning() async {
        let state = makeState()
        movePointer(to: header(.spotify, of: state), state)
        XCTAssertFalse(state.isExpanded, "nothing opens before the dwell time")

        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify)
        XCTAssertFalse(state.isPinned, "a peek must not take keyboard focus")
    }

    func testRestingOnTheNeutralAreaPeeksAtTheLastUsedTab() async {
        let state = makeState(tab: .spotify)
        movePointer(to: CGPoint(x: state.placement.collapsed.midX, y: state.placement.collapsed.midY), state)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testPeekShowsTheAreaThePointerCameToRestOn() async {
        let state = makeState(tab: .files)
        // The pointer crosses the Files side on its way to the Spotify side, all within the dwell time.
        movePointer(to: header(.files, of: state), state)
        movePointer(to: header(.spotify, of: state), state)

        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertEqual(state.selectedTab, .spotify)
    }

    func testSweepingAcrossWithoutRestingDoesNotOpen() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        movePointer(to: farAway, state)
        await settle()
        XCTAssertFalse(state.isExpanded)
    }

    func testAPointerThatLeavesWithoutAnEventDoesNotOpenThePeek() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        // It leaves, but no event says so. The state looks again before acting.
        pointer = farAway
        await settle()
        XCTAssertFalse(state.isExpanded, "a peek opened with the pointer elsewhere would never be closed")
    }

    func testAPeekClosesAfterThePointerLeaves() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        movePointer(to: farAway, state)
        XCTAssertTrue(state.isExpanded, "the grace period has not elapsed yet")
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded)
    }

    func testAFileDraggedOverTheIslandPeeksAtFilesAndClosesWhenThePointerLeaves() async {
        let state = makeState(tab: .spotify)
        movePointer(to: header(.spotify, of: state), state)
        state.peek(.files)
        XCTAssertTrue(state.isExpanded)
        XCTAssertFalse(state.isPinned, "a drag never takes keyboard focus")
        XCTAssertEqual(state.selectedTab, .files)

        movePointer(to: farAway, state)
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded, "like any peek, it closes once the pointer leaves")
    }

    func testADragOverAPinnedIslandSwitchesToFilesAndStaysPinned() {
        let state = makeState()
        state.open(.timer)
        state.peek(.files)
        XCTAssertTrue(state.isPinned)
        XCTAssertEqual(state.selectedTab, .files)
    }

    func testComingBackWithinTheGracePeriodKeepsThePeekOpen() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        movePointer(to: farAway, state)
        movePointer(to: CGPoint(x: state.currentBody.midX, y: state.currentBody.midY), state)
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testAPeekStaysOpenWhileThePointerIsOverTheContent() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        // Well below the header, near the bottom of the panel.
        movePointer(to: CGPoint(x: state.currentBody.midX, y: state.currentBody.minY + 20), state)
        await settle()
        XCTAssertTrue(state.isExpanded)
        XCTAssertEqual(state.selectedTab, .files)
    }

    func testAPeekFollowsThePointerToTheOtherTab() async {
        let state = makeState()
        var tabs: [IslandTab] = []
        state.selectedTabDidChange = { tabs.append($0) }
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        movePointer(to: header(.spotify, of: state), state)
        XCTAssertEqual(state.selectedTab, .files, "it waits out the dwell, so brushing past a tab does not flip it")
        await TestSupport.waitUntil { state.selectedTab == .spotify }
        XCTAssertEqual(state.selectedTab, .spotify)
        XCTAssertTrue(state.isExpanded)
        XCTAssertFalse(state.isPinned, "following the pointer is still only a peek")
        XCTAssertEqual(tabs, [.spotify])
    }

    func testThePointerStillCountsAsInsideAfterThePeekShrinksToAShorterTab() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }
        movePointer(to: header(.spotify, of: state), state)
        await TestSupport.waitUntil { state.selectedTab == .spotify }

        // Below the shorter Spotify panel, where the taller Files panel used to be.
        movePointer(to: CGPoint(x: state.currentBody.midX, y: state.placement.expanded(.files).minY + 10), state)
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded, "hover follows the shape that is actually drawn")
    }

    func testAPinnedIslandIgnoresThePointer() async {
        let state = makeState()
        state.open(.files)
        movePointer(to: header(.spotify, of: state), state)
        await settle()
        XCTAssertEqual(state.selectedTab, .files, "a pinned island changes tab on a click, not on hover")

        movePointer(to: farAway, state)
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testClickingATabDuringAPeekPinsIt() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        state.open(.spotify)
        XCTAssertTrue(state.isPinned)
        XCTAssertEqual(state.selectedTab, .spotify)
        movePointer(to: farAway, state)
        await settle()
        XCTAssertTrue(state.isExpanded)
    }

    func testClickingTheNeutralAreaDuringAPeekPinsItRatherThanClosingIt() async {
        let state = makeState(tab: .spotify)
        var changes: [Bool] = []
        state.expansionDidChange = { changes.append($0) }
        // Reaching the neutral area means hovering it, so the peek is already open when the click lands.
        movePointer(to: CGPoint(x: state.placement.collapsed.midX, y: state.placement.collapsed.midY), state)
        await TestSupport.waitUntil { state.isExpanded }

        state.toggle()
        XCTAssertTrue(state.isExpanded, "the click must not undo what the hover just opened")
        XCTAssertTrue(state.isPinned)
        XCTAssertEqual(state.selectedTab, .spotify)
        XCTAssertEqual(changes, [true])

        state.toggle()
        XCTAssertFalse(state.isExpanded, "a second click dismisses the pinned island")
    }

    func testKeyboardFocusPinsAPeek() async {
        let state = makeState()
        var pinChanges: [Bool] = []
        state.pinnedDidChange = { pinChanges.append($0) }
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        // The user clicked the search field while peeking, then moved the pointer away to type.
        state.pin()
        movePointer(to: farAway, state)
        await settle()
        XCTAssertTrue(state.isExpanded, "typing in search must not be interrupted by the pointer leaving")
        XCTAssertEqual(pinChanges, [true])

        state.collapse()
        XCTAssertFalse(state.isPinned)
        XCTAssertEqual(pinChanges, [true, false])
    }

    // MARK: More modules and live activities

    func testAPeekSwitchesToTheModuleUnderThePointer() async {
        let state = makeState()
        movePointer(to: header(.files, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }

        let body = state.currentBody
        let timerSlot = CGPoint(x: body.minX + DesignTokens.headerSlotInset + DesignTokens.headerSlotWidth * 1.5, y: body.maxY - state.placement.collapsed.height / 2)
        movePointer(to: timerSlot, state)
        await TestSupport.waitUntil { state.selectedTab == .timer }
        XCTAssertEqual(state.selectedTab, .timer, "the second slot on the left is the timer")

        // Further in on the left there is no module, so nothing changes.
        movePointer(to: CGPoint(x: body.midX - state.placement.neutralWidth / 2 - 4, y: timerSlot.y), state)
        await settle()
        XCTAssertEqual(state.selectedTab, .timer)
    }

    func testALiveTimerFillsBothSidesOfTheCollapsedIsland() async {
        let state = makeState(tab: .files)
        state.liveModule = { .timer }
        movePointer(to: header(.spotify, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertEqual(state.selectedTab, .timer, "the right side shows the countdown, so it opens the timer")
    }

    func testTheNeutralAreaOpensOnTheLiveModule() {
        let state = makeState(tab: .spotify)
        state.liveModule = { .timer }
        state.toggle()
        XCTAssertEqual(state.selectedTab, .timer)
        XCTAssertTrue(state.isPinned)
    }

    func testPresentingOpensWithoutTakingFocus() async {
        let state = makeState(tab: .files)
        state.present(.timer)
        XCTAssertTrue(state.isExpanded)
        XCTAssertFalse(state.isPinned, "a finished timer must not take keyboard focus from what the user is typing in")
        XCTAssertEqual(state.selectedTab, .timer)

        // The pointer happens to move nearby, never over the island: it must not count as leaving.
        movePointer(to: CGPoint(x: state.currentBody.maxX + 30, y: state.currentBody.minY - 30), state)
        await settle()
        XCTAssertTrue(state.isExpanded, "a finished timer must not vanish before the user has seen it")

        // It closes like a peek once the pointer has been over it and left.
        movePointer(to: CGPoint(x: state.currentBody.midX, y: state.currentBody.midY), state)
        movePointer(to: farAway, state)
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded)
    }

    func testARecordingHoldsAPeekOpenOnItsTab() async {
        let state = makeState(tab: .voice)
        var recording = true
        state.holdsOpen = { recording }
        state.peek(.voice)
        let body = state.currentBody

        // Resting on another module's slot would switch a peek; leaving would close it. Neither may while recording.
        let headerY = body.maxY - state.placement.collapsed.height / 2
        movePointer(to: CGPoint(x: body.minX + DesignTokens.headerSlotInset + DesignTokens.headerSlotWidth / 2, y: headerY), state)
        await settle()
        XCTAssertEqual(state.selectedTab, .voice, "the pointer must not switch away from a recording")
        movePointer(to: farAway, state)
        await settle()
        XCTAssertTrue(state.isExpanded, "the pointer leaving must not close a recording")

        // Escape still closes it, and once recording stops hover works as before.
        state.collapse()
        XCTAssertFalse(state.isExpanded)
        recording = false
        state.peek(.voice)
        movePointer(to: CGPoint(x: state.currentBody.midX, y: state.currentBody.midY), state)
        movePointer(to: farAway, state)
        await TestSupport.waitUntil { !state.isExpanded }
        XCTAssertFalse(state.isExpanded)
    }

    func testTabCyclesThroughTheModulesInDockOrder() {
        let state = makeState(tab: .files)
        state.cycleModule(forward: true)
        XCTAssertFalse(state.isExpanded, "nothing to cycle while collapsed")
        XCTAssertEqual(state.selectedTab, .files)

        state.open(.files)
        var seen: [IslandTab] = []
        for _ in Self.four {
            state.cycleModule(forward: true)
            seen.append(state.selectedTab)
        }
        XCTAssertEqual(seen, [.timer, .voice, .spotify, .files], "Tab walks the dock left to right and wraps")
        state.cycleModule(forward: false)
        XCTAssertEqual(state.selectedTab, .spotify, "Shift-Tab goes back, wrapping from the first to the last")
        XCTAssertTrue(state.isPinned)
    }

    func testTheDockFollowsTheChosenAppsAndAnAppTakenOutCannotBeShown() {
        let state = makeState(tab: .spotify)
        state.open(.spotify)
        state.setModules([.timer, .files])
        XCTAssertEqual(state.selectedTab, .timer, "the app on show was taken out, so the first one left takes its place")
        XCTAssertEqual(state.modules.leading, [.timer])
        XCTAssertEqual(state.modules.trailing, [.files])

        state.open(.voice)
        state.present(.spotify)
        state.peek(.voice)
        XCTAssertEqual(state.selectedTab, .timer, "an app that isn't in the dock can't be opened")

        var seen: [IslandTab] = []
        for _ in 0..<3 {
            state.cycleModule(forward: true)
            seen.append(state.selectedTab)
        }
        XCTAssertEqual(seen, [.files, .timer, .files], "Tab walks only the apps in the dock")
    }

    func testAWideNotchStillLeavesRoomForThreeButtonsASide() {
        var display = DisplayProfile.notched.geometry
        // A notch 260 pt wide: wider than any Mac has today.
        display.topLeftWidth = (display.frame.width - 260) / 2
        display.topRightWidth = display.topLeftWidth
        XCTAssertEqual(display.notch?.width, 260)
        let placement = IslandPlacement.compute(for: display, metrics: metrics)
        let side = (placement.expanded.width - placement.neutralWidth) / 2
        XCTAssertGreaterThanOrEqual(side, DesignTokens.headerSlotInset + 3 * DesignTokens.headerSlotWidth)
        XCTAssertEqual(placement.expanded.midX, placement.collapsed.midX)
    }

    func testPinDoesNothingWhileCollapsed() {
        let state = makeState()
        state.pin()
        XCTAssertFalse(state.isPinned)
        XCTAssertFalse(state.isExpanded)
    }

    func testDismissingUnderThePointerDoesNotInstantlyPeekAgain() async {
        let state = makeState()
        state.open(.files)
        // Escape is pressed while the pointer rests on the capsule itself.
        let onCapsule = CGPoint(x: state.placement.collapsed.minX + 20, y: state.placement.collapsed.midY)
        pointer = onCapsule
        state.collapse()

        movePointer(to: onCapsule, state)
        await settle()
        XCTAssertFalse(state.isExpanded, "it stays closed until the pointer leaves and comes back")

        movePointer(to: farAway, state)
        movePointer(to: onCapsule, state)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
    }

    func testDismissingWithThePointerElsewhereLeavesHoverArmed() async {
        let state = makeState()
        state.open(.files)
        pointer = farAway
        state.collapse()

        movePointer(to: header(.spotify, of: state), state)
        await TestSupport.waitUntil { state.isExpanded }
        XCTAssertTrue(state.isExpanded)
    }

    func testAClickBeforeTheDwellTimeOpensPinnedExactlyOnce() async {
        let state = makeState()
        var changes: [Bool] = []
        state.expansionDidChange = { changes.append($0) }

        movePointer(to: header(.files, of: state), state)
        state.open(.files)
        await settle()
        XCTAssertEqual(changes, [true])
        XCTAssertTrue(state.isPinned)
    }

    func testAStreamOfMoveEventsDoesNotKeepRestartingTheDwell() async {
        let state = makeState()
        state.hoverOpenDelay = .milliseconds(120)
        let start = header(.files, of: state)
        // Events arrive faster than the dwell time for longer than the dwell time, as a moving pointer sends them.
        for step in 0..<12 {
            movePointer(to: CGPoint(x: start.x + CGFloat(step % 3), y: start.y), state)
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(state.isExpanded, "the peek opens while the pointer is still moving about on the island")
    }

    func testLastUsedTabPersistsAcrossLaunches() throws {
        let preferences = TestSupport.preferences(for: self)
        XCTAssertEqual(preferences.lastTab, .files)
        preferences.lastTab = .spotify
        XCTAssertEqual(Preferences(defaults: preferences.defaults).lastTab, .spotify)
    }
}

@MainActor
final class PanePagerTests: XCTestCase {
    /// The anchor lines pane i's leading edge up with the view's: offset = anchor × (n·w − w) = i·w.
    func testTheStartingAnchorLandsOnTheSelectedPane() {
        let width: CGFloat = 420
        for count in 1...4 {
            for index in 0..<count {
                let anchor = PanePager<EmptyView>.anchor(for: index, of: count)
                XCTAssertEqual(anchor.x * (CGFloat(count) * width - width), CGFloat(index) * width, accuracy: 0.001, "pane \(index) of \(count)")
                XCTAssertEqual(anchor.y, 0)
            }
        }
    }
}
