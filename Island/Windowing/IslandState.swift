import AppKit
import Observation

/// The island's apps. Which of them are in the header, and in what order, is the user's choice.
enum IslandTab: String, CaseIterable, Identifiable {
    case files
    case timer
    case voice
    case spotify
    case weather
    case calendar
    case chat

    var id: Self { self }

    var title: String {
        switch self {
        case .files: "Files"
        case .timer: "Timer"
        case .voice: "Voice"
        case .spotify: "Spotify"
        case .weather: "Weather"
        case .calendar: "Calendar"
        case .chat: "Chat"
        }
    }
}

/// Where each module sits in the header: split around the neutral middle, the first half on the left.
///
/// Each side lists its modules from the island's outer edge inward. That is how the header lays them out and how
/// a pointer position is matched to one, so an icon never moves when modules are added on the other side.
struct ModuleArrangement: Equatable {
    let leading: [IslandTab]
    let trailing: [IslandTab]

    init(_ modules: [IslandTab] = IslandTab.allCases) {
        let leadingCount = (modules.count + 1) / 2
        leading = Array(modules.prefix(leadingCount))
        trailing = Array(modules.dropFirst(leadingCount).reversed())
    }

    func modules(on side: HeaderSide) -> [IslandTab] {
        side == .leading ? leading : trailing
    }

    /// Every module in the dock, left to right.
    var all: [IslandTab] { leading + trailing.reversed() }

    /// The module in a header slot, counted from the outer edge, or nil past the last one.
    func module(on side: HeaderSide, slot: Int) -> IslandTab? {
        let modules = modules(on: side)
        return modules.indices.contains(slot) ? modules[slot] : nil
    }

    /// Collapsed, each side shows only its outermost module, unless a live activity (a running timer) fills both.
    func collapsed(on side: HeaderSide, live: IslandTab?) -> IslandTab? {
        live ?? modules(on: side).first
    }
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
    /// The modules in the dock. The user picks them, so one that is asked for may not be there: see `setModules`.
    private(set) var modules = ModuleArrangement()
    /// Which pane each module with more than one is showing, by index. Kept while the app runs.
    var panes: [IslandTab: Int] = [:]
    /// True while content is editing something Escape should end first, such as a selected timer segment.
    /// Escape then goes to the content, and only the next one closes the island.
    @ObservationIgnored var contentTakesEscape = false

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
    /// The module with something going on that the collapsed island shows across both sides, if any.
    /// Opening the island without aiming at a module goes there.
    @ObservationIgnored var liveModule: () -> IslandTab? = { nil }
    /// True while something on show must not be closed or switched away from by the pointer, such as a voice note
    /// being recorded. Clicks, Escape and Tab still work.
    @ObservationIgnored var holdsOpen: () -> Bool = { false }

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
    /// Set while a presented island waits for the user: the pointer leaving cannot close what it never reached.
    @ObservationIgnored private var holdsUntilPointerArrives = false

    init(selectedTab: IslandTab = .files, placement: IslandPlacement) {
        self.selectedTab = selectedTab
        self.placement = placement
    }

    /// The island's body as currently shown, in screen coordinates.
    var currentBody: CGRect {
        placement.body(expanded: isExpanded, tab: selectedTab)
    }

    // MARK: Click intents

    /// The dock's modules changed. If the one on show was taken out, the first one left takes its place.
    func setModules(_ list: [IslandTab]) {
        modules = ModuleArrangement(list)
        if !list.contains(selectedTab), let first = list.first { select(first) }
    }

    /// A tab's hit target was clicked: opens pinned on that tab, or switches tab and pins if already open.
    func open(_ tab: IslandTab) {
        guard modules.all.contains(tab) else { return }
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
            if let live = liveModule() { select(live) }
            setExpanded(true)
            setPinned(true)
        }
    }

    /// Something needs the user's attention, such as a finished timer: opens on `tab` without taking keyboard
    /// focus. It stays until a click outside, or until the pointer has been over it and left, like a peek.
    func present(_ tab: IslandTab) {
        guard modules.all.contains(tab) else { return }
        cancelHover()
        select(tab)
        holdsUntilPointerArrives = true
        setExpanded(true)
    }

    /// Something is being dragged onto the island: opens a peek on `tab`, as if the pointer had come to rest
    /// there. Like any peek it closes once the pointer moves away, and a pinned island just switches tab.
    func peek(_ tab: IslandTab) {
        guard modules.all.contains(tab) else { return }
        cancelHover()
        ignoresHoverUntilExit = false
        holdsUntilPointerArrives = false
        select(tab)
        setExpanded(true)
    }

    /// Escape, a click outside, or Hide Island.
    func collapse() {
        cancelHover()
        guard isExpanded else { return }
        ignoresHoverUntilExit = placement.collapsed.contains(pointerLocation())
        setPinned(false)
        setExpanded(false)
    }

    /// Tab and Shift-Tab while the island has keyboard focus: the next or previous module in the dock, wrapping.
    func cycleModule(forward: Bool) {
        guard isExpanded else { return }
        let modules = self.modules.all
        guard !modules.isEmpty else { return }
        let index = modules.firstIndex(of: selectedTab) ?? 0
        select(modules[(index + (forward ? 1 : modules.count - 1)) % modules.count])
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
        if isExpanded, currentBody.contains(point) { holdsUntilPointerArrives = false }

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
        // A pinned island is driven by clicks alone, and so is one holding open for a recording.
        guard !isPinned, !holdsOpen() else { return nil }
        guard body.contains(point) else { return holdsUntilPointerArrives ? nil : .close }
        if let slot = placement.headerSlot(at: point, in: body),
           let tab = modules.module(on: slot.side, slot: slot.index),
           tab != selectedTab {
            return .show(tab)
        }
        return nil
    }

    /// Which module a peek opens on: the one shown on the side the pointer rests on, else the live one, else the
    /// last-used one.
    private func openingTab(at point: CGPoint) -> IslandTab {
        let live = liveModule()
        if let side = placement.headerSide(at: point, in: currentBody), let tab = modules.collapsed(on: side, live: live) {
            return tab
        }
        return live ?? selectedTab
    }

    private func perform(_ intent: HoverIntent) {
        switch intent {
        case .open:
            select(openingTab(at: pointerLocation()))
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
        if !expanded { holdsUntilPointerArrives = false }
        guard expanded != isExpanded else { return }
        isExpanded = expanded
        expansionDidChange?(expanded)
    }
}
