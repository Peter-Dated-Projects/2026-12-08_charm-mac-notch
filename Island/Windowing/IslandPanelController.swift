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
        title = "Island"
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

/// Hosts the SwiftUI content and reports when the pointer enters or leaves the panel.
private final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var pointerEntered: (() -> Void)?
    var pointerExited: (() -> Void)?
    private var pointerTrackingArea: NSTrackingArea?

    /// Lets controls respond to the first click even though the app is never active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard pointerTrackingArea == nil else { return }
        // activeAlways, because Island is never the active app and the default only tracks for the active one.
        // inVisibleRect keeps the area matched to the panel as it grows and shrinks.
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerTrackingArea = area
    }

    // SwiftUI installs tracking areas on this view too, so only events for our own area count.
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if event.trackingArea === pointerTrackingArea { pointerEntered?() }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === pointerTrackingArea { pointerExited?() }
    }
}

/// Owns the panel: lifecycle, position, size, expansion, focus and screen changes.
/// It knows nothing about Clipboard or Spotify; it is handed an opaque root view.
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
    private var pendingShrink: DispatchWorkItem?
    private(set) var isVisible = false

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
        panel.setFrame(placement.windowFrame(expanded: state.isExpanded), display: true)
    }

    /// Wired to `IslandState.expansionDidChange` by the composition root.
    func expansionChanged(_ expanded: Bool) {
        pendingShrink?.cancel()
        pendingShrink = nil
        guard let panel else {
            state.isPresentedExpanded = expanded
            return
        }

        if expanded {
            // Grow the window first, with the collapsed content still drawn. Flipping the presented state on the
            // next turn means only the content animates, not its position inside a window that just jumped.
            panel.setFrame(state.placement.windowFrame(expanded: true), display: true)
            // Focus becomes possible, but is only taken when the island is pinned: see pinnedChanged.
            panel.allowsKey = true
            installDismissalMonitors()
            DispatchQueue.main.async { [state] in
                if state.isExpanded { state.isPresentedExpanded = true }
            }
        } else {
            removeDismissalMonitors()
            state.isPresentedExpanded = false
            returnKeyboardFocus()
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let shrink = DispatchWorkItem { [weak self] in self?.shrinkAfterCollapse() }
            pendingShrink = shrink
            DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : DesignTokens.transitionDuration + 0.05), execute: shrink)
        }
    }

    /// Wired to `IslandState.pinnedDidChange`. Pinning is a deliberate click, so the panel takes keyboard focus
    /// and Escape and keyboard navigation work. A hover peek never gets here.
    func pinnedChanged(_ pinned: Bool) {
        guard pinned, let panel, !panel.isKeyWindow else { return }
        panel.makeKey()
        // No field is focused until the user clicks one.
        panel.makeFirstResponder(nil)
    }

    private func shrinkAfterCollapse() {
        guard let panel, !state.isExpanded else { return }
        panel.setFrame(state.placement.windowFrame(expanded: false), display: true)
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
        // Resting on the island opens a peek and leaving closes it. The state owns the timing.
        hostingView.pointerEntered = { [state] in state.pointerEntered() }
        hostingView.pointerExited = { [state] in state.pointerExited() }
        panel.contentView = hostingView
        self.panel = panel

        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.reposition() }
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.reposition() }
        // Clicking the search field during a hover peek gives the panel focus, which pins it open.
        observe(NotificationCenter.default, NSWindow.didBecomeKeyNotification, object: panel) { $0.state.pin() }
        // Focus moving to another window dismisses a pinned island.
        observe(NotificationCenter.default, NSWindow.didResignKeyNotification, object: panel) { $0.state.collapse() }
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
            MainActor.assumeIsolated { self?.state.collapse() }
        }
        // Escape, plus clicks on Island's own other surfaces (its menu-bar item, Settings), which the global
        // monitor never reports.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseDowns.union(.keyDown)) { [weak self] event in
            let escapeKeyCode: UInt16 = 53
            let isKeyDown = event.type == .keyDown
            if isKeyDown, event.keyCode != escapeKeyCode { return event }
            let windowNumber = event.windowNumber
            let swallow = MainActor.assumeIsolated {
                guard let self, self.state.isExpanded else { return false }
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
