import AppKit
import OSLog
import SwiftUI

private let log = Logger(subsystem: "app.charm.Island", category: "window")

/// Borderless floating panel. It can take keyboard focus only while the island is expanded, and then only when the
/// user clicks a tab or a text field. Showing the capsule, or peeking at it on hover, never steals focus.
final class IslandPanel: NSPanel {
    var allowsKey = false

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        identifier = NSUserInterfaceItemIdentifier("island.panel")
        title = "Charm Notch"
        isFloatingPanel = true
        // Clicking a button leaves focus in the user's app; only a text field pulls it into the panel.
        becomesKeyOnlyIfNeeded = true
        // Above the menu bar, so the island can sit in the band beside a notch.
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

/// Hosts the SwiftUI content and reports pointer movement over the panel's window.
private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var pointerMoved: (() -> Void)?
    private var pointerTrackingArea: NSTrackingArea?

    /// Lets controls respond to the first click even though the app is never active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A click on SwiftUI content must not pull keyboard focus into the panel by itself. Left alone, the hosting
    /// view claims focus for some clicks (the header's middle) and not others (a file row), which pinned
    /// the island on mouse-down and let the same click's mouse-up close it. The search field is a real AppKit
    /// text view underneath, so it still takes focus when clicked.
    override var needsPanelToBecomeKey: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerTrackingArea == nil else { return }
        // activeAlways, because Island is never the active app and the default only tracks for the active one.
        // The area covers the whole window, most of which is transparent; the state decides what the pointer is over.
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerTrackingArea = area
    }

    // Every one of these means the same thing: look at where the pointer is now. SwiftUI's own tracking areas
    // deliver here too, which is harmless for that reason. `event.trackingArea` must not be read to tell them
    // apart: it raises an exception on a move event.
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        pointerMoved?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        pointerMoved?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointerMoved?()
    }
}

/// Owns the panel: lifecycle, position, focus, dismissal and screen changes.
///
/// The window is one fixed size, big enough for the largest expanded island, and mostly transparent. macOS
/// passes clicks and hover through transparent pixels to whatever is underneath, so the window never has to be
/// resized to open or close the island. Resizing it mid-animation is what used to make the island jump.
/// It knows nothing about the modules; it is handed an opaque root view.
@MainActor
final class IslandPanelController {
    private let state: IslandState
    private let displayProvider: DisplayLayoutProviding
    private let metrics: () -> IslandMetrics
    private let rootView: AnyView

    private var panel: IslandPanel?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var outsideClickMonitor: Any?
    private var localMonitor: Any?
    private(set) var isVisible = false
    /// Set inside the unit-test host: the controller keeps its state but never puts the panel on screen.
    var staysOffScreen = false

    init(state: IslandState, displayProvider: DisplayLayoutProviding, metrics: @escaping () -> IslandMetrics, rootView: AnyView) {
        self.state = state
        self.displayProvider = displayProvider
        self.metrics = metrics
        self.rootView = rootView
    }

    // MARK: Presentation

    func show() {
        let panel = self.panel ?? makePanel()
        isVisible = true
        reposition()
        guard !staysOffScreen else { return }
        // Unlike makeKeyAndOrderFront, this neither activates the app nor takes keyboard focus.
        panel.orderFrontRegardless()
    }

    func hide() {
        state.collapse()
        isVisible = false
        panel?.orderOut(nil)
    }

    /// Recomputes placement from the current display geometry. Called on show and whenever the display changes.
    func reposition() {
        guard let geometry = displayProvider.currentGeometry() else { return }
        let placement = IslandPlacement.compute(for: geometry, metrics: metrics())
        state.placement = placement
        guard let panel else { return }
        log.info("reposition: screen \(NSStringFromRect(geometry.frame), privacy: .public) visible \(NSStringFromRect(geometry.visibleFrame), privacy: .public) safeTop \(geometry.safeAreaTop) notch \(geometry.notch.map(NSStringFromRect) ?? "none", privacy: .public) -> collapsed \(NSStringFromRect(placement.collapsed), privacy: .public)")

        // Beside a notch the island lives in the menu-bar band, so it can follow the user into full-screen Spaces.
        // A floating capsule would sit on top of a full-screen app's own controls, so it stays out of them.
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if placement.style != .floating { behavior.insert(.fullScreenAuxiliary) }
        panel.collectionBehavior = behavior
        panel.setFrame(placement.windowFrame, display: true)
    }

    /// Wired to `IslandState.expansionDidChange` by the composition root.
    func expansionChanged(_ expanded: Bool) {
        log.debug("expanded \(expanded) pinned \(self.state.isPinned) tab \(self.state.selectedTab.rawValue, privacy: .public)")
        guard let panel else { return }
        if expanded {
            // Focus becomes possible, but is only taken when the island is pinned: see pinnedChanged.
            panel.allowsKey = true
            installDismissalMonitors()
        } else {
            removeDismissalMonitors()
            returnKeyboardFocus()
        }
    }

    /// Wired to `IslandState.pinnedDidChange`. Pinning is a deliberate click, so the panel takes keyboard focus
    /// and Escape and keyboard navigation work. A hover peek never gets here.
    func pinnedChanged(_ pinned: Bool) {
        log.debug("pinned \(pinned)")
        guard pinned, !staysOffScreen, let panel, !panel.isKeyWindow else { return }
        panel.makeKey()
        // No field is focused until the user clicks one.
        panel.makeFirstResponder(nil)
    }

    /// Hands keyboard focus back to the app the user was in. A non-activating panel only gives up key status when
    /// it leaves the screen, so it is taken off and put straight back.
    private func returnKeyboardFocus() {
        guard let panel else { return }
        panel.allowsKey = false
        guard panel.isKeyWindow else { return }
        panel.orderOut(nil)
        if isVisible { panel.orderFrontRegardless() }
    }

    // MARK: Setup

    private func makePanel() -> IslandPanel {
        let panel = IslandPanel()
        let hostingView = IslandHostingView(rootView: rootView)
        // The controller owns the frame. Without this the hosting view tries to resize the window to fit its content.
        hostingView.sizingOptions = []
        // Resting on the island opens a peek and leaving closes it. The state owns the geometry and the timing.
        hostingView.pointerMoved = { [state] in state.pointerMoved() }
        panel.contentView = hostingView
        self.panel = panel

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.reposition() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.reposition() }
        // Clicking the search field during a hover peek gives the panel focus, which pins it open.
        observe(NotificationCenter.default, NSWindow.didBecomeKeyNotification, object: panel) {
            log.debug("panel gained keyboard focus")
            $0.state.pin()
        }
        // Focus moving to another window dismisses a pinned island.
        observe(NotificationCenter.default, NSWindow.didResignKeyNotification, object: panel) {
            log.debug("panel lost keyboard focus")
            $0.state.collapse()
        }
        return panel
    }

    private func observe(
        _ center: NotificationCenter,
        _ name: Notification.Name,
        object: AnyObject? = nil,
        _ handler: @escaping @MainActor (IslandPanelController) -> Void
    ) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { handler(self) }
            }
        }
        observers.append((center, token))
    }

    // MARK: Dismissal

    private func installDismissalMonitors() {
        removeDismissalMonitors()
        let mouseDowns: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Clicks in other apps. Mouse-down monitoring needs no Accessibility permission; only key events do.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseDowns) { [weak self] _ in
            log.debug("click outside")
            MainActor.assumeIsolated { self?.state.collapse() }
        }
        // Escape, Tab, plus clicks on Island's own other surfaces (its menu-bar item, Settings), which the global
        // monitor never reports.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDowns.union(.keyDown)) { [weak self] event in
            let escapeKeyCode: UInt16 = 53
            let tabKeyCode: UInt16 = 48
            let isKeyDown = event.type == .keyDown
            let windowNumber = event.windowNumber
            // Tab and Shift-Tab in the island switch module, unless content is using the keyboard (a timer segment).
            if isKeyDown, event.keyCode == tabKeyCode {
                let backward = event.modifierFlags.contains(.shift)
                let handled = MainActor.assumeIsolated {
                    guard let self, self.state.isExpanded, windowNumber == self.panel?.windowNumber,
                          !self.state.contentTakesEscape else { return false }
                    self.state.cycleModule(forward: !backward)
                    return true
                }
                return handled ? nil : event
            }
            if isKeyDown, event.keyCode != escapeKeyCode { return event }
            let swallow = MainActor.assumeIsolated {
                guard let self, self.state.isExpanded else { return false }
                if isKeyDown, self.state.contentTakesEscape { return false }
                let isInPanel = windowNumber == self.panel?.windowNumber
                guard isKeyDown == isInPanel else { return false }
                self.state.collapse()
                // Escape is consumed. An outside click still goes on to whatever was clicked.
                return isKeyDown
            }
            return swallow ? nil : event
        }
    }

    private func removeDismissalMonitors() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        outsideClickMonitor = nil
        localMonitor = nil
    }
}
