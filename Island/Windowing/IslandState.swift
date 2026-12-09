import AppKit
import Observation

enum IslandTab: String, CaseIterable, Identifiable {
    case clipboard
    case spotify

    var id: Self { self }
    var title: String { self == .clipboard ? "Clipboard" : "Spotify" }
}

/// The island's interaction state: collapsed or expanded, pinned or just peeking, and which tab is selected.
/// Views send intents here; the panel controller reacts through the `…DidChange` callbacks.
///
/// Two ways to open it:
/// - **Hover** opens a *peek* on the tab under the pointer. It follows the pointer between tabs, closes when
///   the pointer leaves, and never takes keyboard focus.
/// - **Click** *pins* it open with keyboard focus, until Escape, a click outside, or the neutral area.
@MainActor
@Observable
final class IslandState {
    private(set) var isExpanded = false
    /// True once the user has clicked into the island. A pinned island stays open when the pointer leaves.
    private(set) var isPinned = false
    /// The last-used tab. Kept while collapsed so the neutral area reopens where the user left off.
    private(set) var selectedTab: IslandTab
    var placement: IslandPlacement

    @ObservationIgnored var expansionDidChange: ((Bool) -> Void)?
    @ObservationIgnored var pinnedDidChange: ((Bool) -> Void)?
    @ObservationIgnored var selectedTabDidChange: ((IslandTab) -> Void)?

    /// How long the pointer must rest before a peek opens or switches tab. Short enough to feel immediate,
    /// long enough that a pointer crossing the island at speed on its way elsewhere does not open it.
    @ObservationIgnored var hoverOpenDelay: Duration = .milliseconds(50)
    /// Grace period after the pointer leaves, so a brief overshoot past the edge does not close a peek.
    @ObservationIgnored var hoverCloseDelay: Duration = .milliseconds(120)
    /// Where the pointer is, in screen coordinates. Injected so tests need no real pointer.
    @ObservationIgnored var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }

    /// What the pointer's position is about to cause, once its delay has passed.
    private enum HoverIntent: Equatable {
        case open
        case show(IslandTab)
        case close
    }

    @ObservationIgnored private var pendingHover: HoverIntent?
    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    /// Set when the user dismisses the island with the pointer still on it, so it does not instantly re-peek.
    @ObservationIgnored private var ignoresHoverUntilExit = false

    init(selectedTab: IslandTab = .clipboard, placement: IslandPlacement) {
        self.selectedTab = selectedTab
        self.placement = placement
    }

    /// The island's body as currently shown, in screen coordinates.
    var currentBody: CGRect {
        placement.body(expanded: isExpanded, tab: selectedTab)
    }

    // MARK: Click intents

    /// A tab's hit target was clicked: opens pinned on that tab, or switches tab and pins if already open.
    func open(_ tab: IslandTab) {
        cancelHover()
        select(tab)
        setExpanded(true)
        setPinned(true)
    }

    /// The neutral area was clicked: dismisses a pinned island, and otherwise pins it open on the last-used tab.
    /// A peek counts as not yet open here. The pointer has to cross the island to reach it, so a peek has
    /// always opened by the time the click lands, and that click is the user asking for it to stay.
    func toggle() {
        if isPinned {
            collapse()
        } else {
            cancelHover()
            setExpanded(true)
            setPinned(true)
        }
    }

    /// Escape, a click outside, or Hide Island.
    func collapse() {
        cancelHover()
        guard isExpanded else { return }
        ignoresHoverUntilExit = placement.collapsed.contains(pointerLocation())
        setPinned(false)
        setExpanded(false)
    }

    /// Keyboard focus moved into the island (the user clicked the search field), so a peek becomes pinned.
    func pin() {
        guard isExpanded else { return }
        cancelHover()
        setPinned(true)
    }

    // MARK: Hover

    /// The pointer moved within, entered or left the panel's window. Which of those it was does not matter:
    /// everything is decided from where the pointer is now, so a missed or duplicated event cannot confuse it.
    func pointerMoved() {
        let point = pointerLocation()
        if !isExpanded, !placement.collapsed.contains(point) { ignoresHoverUntilExit = false }

        let wanted = hoverIntent(at: point)
        guard wanted != pendingHover else { return }
        cancelHover()
        guard let wanted else { return }
        pendingHover = wanted
        hoverTask = Task { [weak self, delay = wanted == .close ? hoverCloseDelay : hoverOpenDelay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.pendingHover = nil
            // Act only if the pointer is still asking for the same thing; otherwise start over from where it is.
            guard self.hoverIntent(at: self.pointerLocation()) == wanted else { return self.pointerMoved() }
            self.perform(wanted)
        }
    }

    private func hoverIntent(at point: CGPoint) -> HoverIntent? {
        let body = currentBody
        guard isExpanded else {
            return body.contains(point) && !ignoresHoverUntilExit ? .open : nil
        }
        // A pinned island is driven by clicks alone.
        guard !isPinned else { return nil }
        guard body.contains(point) else { return .close }
        if let tab = placement.headerTab(at: point, in: body), tab != selectedTab { return .show(tab) }
        return nil
    }

    private func perform(_ intent: HoverIntent) {
        switch intent {
        case .open:
            // The peek shows the side the pointer came to rest on; over the middle, the last-used tab.
            if let tab = placement.headerTab(at: pointerLocation(), in: currentBody) { select(tab) }
            setExpanded(true)
        case .show(let tab):
            select(tab)
        case .close:
            setExpanded(false)
        }
    }

    private func cancelHover() {
        hoverTask?.cancel()
        hoverTask = nil
        pendingHover = nil
    }

    // MARK: Private

    private func select(_ tab: IslandTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        selectedTabDidChange?(tab)
    }

    private func setPinned(_ pinned: Bool) {
        guard pinned != isPinned else { return }
        isPinned = pinned
        pinnedDidChange?(pinned)
    }

    private func setExpanded(_ expanded: Bool) {
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        expansionDidChange?(expanded)
    }
}
