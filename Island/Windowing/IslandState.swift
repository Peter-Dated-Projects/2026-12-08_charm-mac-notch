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
/// - **Hover** opens a *peek*. It closes when the pointer leaves and never takes keyboard focus.
/// - **Click** *pins* it open with keyboard focus, until Escape, a click outside, or the neutral area.
@MainActor
@Observable
final class IslandState {
    private(set) var isExpanded = false
    /// True once the user has clicked into the island. A pinned island stays open when the pointer leaves.
    private(set) var isPinned = false
    /// The last-used tab. Kept while collapsed so the neutral area reopens where the user left off.
    private(set) var selectedTab: IslandTab

    /// What the views draw. It trails `isExpanded` by one run-loop turn on the way open, so the window can be
    /// resized before the content starts animating into it.
    var isPresentedExpanded = false
    var placement: IslandPlacement

    @ObservationIgnored var expansionDidChange: ((Bool) -> Void)?
    @ObservationIgnored var pinnedDidChange: ((Bool) -> Void)?
    @ObservationIgnored var selectedTabDidChange: ((IslandTab) -> Void)?

    /// How long the pointer must rest before a peek opens. Long enough that sweeping across the menu bar
    /// on the way to something else does not open it.
    @ObservationIgnored var hoverOpenDelay: Duration = .milliseconds(200)
    /// Grace period after the pointer leaves, so a brief overshoot does not close a peek.
    @ObservationIgnored var hoverCloseDelay: Duration = .milliseconds(350)
    /// Where the pointer is, in screen coordinates. Injected so tests need no real pointer.
    @ObservationIgnored var pointerLocation: () -> CGPoint = { NSEvent.mouseLocation }

    @ObservationIgnored private var hoverTask: Task<Void, Never>?
    /// The header area under the pointer, when a view has reported one. Decides which tab a peek shows.
    @ObservationIgnored private var hoveredTab: IslandTab?
    /// Set when the user dismisses the island with the pointer still on it, so it does not instantly re-peek.
    @ObservationIgnored private var ignoresHoverUntilExit = false

    init(selectedTab: IslandTab = .clipboard, placement: IslandPlacement) {
        self.selectedTab = selectedTab
        self.placement = placement
    }

    // MARK: Click intents

    /// A tab's hit target was clicked: opens pinned on that tab, or switches tab and pins if already open.
    func open(_ tab: IslandTab) {
        hoverTask?.cancel()
        select(tab)
        setExpanded(true)
        setPinned(true)
    }

    /// The neutral area was clicked: opens pinned on the last-used tab, or dismisses.
    func toggle() {
        if isExpanded {
            collapse()
        } else {
            hoverTask?.cancel()
            setExpanded(true)
            setPinned(true)
        }
    }

    /// Escape, a click outside, or Hide Island.
    func collapse() {
        hoverTask?.cancel()
        guard isExpanded else { return }
        ignoresHoverUntilExit = placement.collapsed.contains(pointerLocation())
        setPinned(false)
        setExpanded(false)
    }

    /// Keyboard focus moved into the island (the user clicked the search field), so a peek becomes pinned.
    func pin() {
        guard isExpanded else { return }
        hoverTask?.cancel()
        setPinned(true)
    }

    // MARK: Hover intents

    /// The pointer moved onto the island. Collapsed, this starts the dwell timer for a peek; during a peek's
    /// grace period it cancels the pending close.
    func pointerEntered() {
        hoverTask?.cancel()
        guard !isExpanded, !ignoresHoverUntilExit else { return }
        hoverTask = Task { [weak self, hoverOpenDelay] in
            try? await Task.sleep(for: hoverOpenDelay)
            guard !Task.isCancelled, let self, !self.isExpanded, self.isPointerOnIsland else { return }
            // Read when the dwell ends, so the peek shows whichever area the pointer came to rest on.
            if let tab = self.hoveredTab { self.select(tab) }
            self.setExpanded(true)
        }
    }

    /// A header area reports that the pointer is over it. Nil is the neutral area, which means the last-used tab.
    func pointerOver(_ tab: IslandTab?) {
        hoveredTab = tab
    }

    /// The panel reported the pointer leaving. A peek closes after the grace period; a pinned island stays.
    ///
    /// The event is a prompt to look, not proof: a panel that resizes under a still pointer emits one too, and
    /// one can arrive while the pointer is still in the panel's shadow margin. So the real position decides.
    func pointerExited() {
        let hasLeft = !isPointerOnIsland
        if hasLeft {
            hoveredTab = nil
            ignoresHoverUntilExit = false
        }
        guard isExpanded else {
            // Collapsed: only a real exit cancels a peek that is about to open.
            if hasLeft { hoverTask?.cancel() }
            return
        }
        hoverTask?.cancel()
        guard !isPinned else { return }
        hoverTask = Task { [weak self, hoverCloseDelay] in
            // Keeps looking until the pointer has really gone, or an enter event cancels this.
            while !Task.isCancelled {
                try? await Task.sleep(for: hoverCloseDelay)
                guard !Task.isCancelled, let self, self.isExpanded, !self.isPinned else { return }
                if !self.isPointerOnIsland {
                    self.setExpanded(false)
                    return
                }
            }
        }
    }

    // MARK: Private

    /// Whether the pointer really is over the panel right now. Enter and exit events are only hints: a window
    /// that resizes under a still pointer can emit either, so both are checked against the actual position.
    private var isPointerOnIsland: Bool {
        placement.windowFrame(expanded: isExpanded).contains(pointerLocation())
    }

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
        if let expansionDidChange {
            expansionDidChange(expanded)
        } else {
            isPresentedExpanded = expanded
        }
    }
}
