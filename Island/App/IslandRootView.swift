import SwiftUI

/// The island itself: a header that is always visible, plus the selected tab's content when expanded.
///
/// The window around it never changes size. Opening, closing and changing tab only change the size of the shape
/// drawn here, so the whole transition is one SwiftUI animation with nothing to fall out of step.
struct IslandRootView: View {
    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
    let timer: TimerStore
    /// Shown in the island's right-click menu, which is the way in when the menu bar icon is turned off.
    var openSettings: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let placement = state.placement
        let expanded = state.isExpanded
        let tab = state.selectedTab
        let size = placement.body(expanded: expanded, tab: tab).size
        let headerHeight = placement.collapsed.height
        let radius = cornerRadius(expanded: expanded)
        let motion = reduceMotion ? nil : (expanded ? DesignTokens.open : DesignTokens.close)

        ZStack(alignment: .top) {
            if expanded {
                // The shadow around the island belongs to the window, so a click on it still counts as outside.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { state.collapse() }
                    .accessibilityHidden(true)
            }

            VStack(spacing: 0) {
                IslandHeader(state: state, clipboard: clipboard, spotify: spotify, timer: timer, expanded: expanded)
                    .frame(height: headerHeight)
                // One slot, anchored at its top, so a tab that is fading out stays exactly where it was.
                ZStack(alignment: .top) {
                    if expanded {
                        Group {
                            switch tab {
                            case .clipboard: ClipboardTabView(store: clipboard)
                            case .timer:
                                TimerTabView(store: timer, onDismiss: state.collapse, requestKeyboard: state.pin) { editing in
                                    state.contentTakesEscape = editing
                                }
                            case .spotify: SpotifyTabView(store: spotify)
                            }
                        }
                        // Laid out at its final size from the first frame, so nothing reflows while the shape grows.
                        .frame(width: placement.expanded.width, height: placement.expanded(tab).height - headerHeight)
                        .id(tab)
                        .transition(reduceMotion ? .identity : Self.contentTransition)
                    }
                }
                .frame(width: placement.expanded.width, height: max(0, size.height - headerHeight), alignment: .top)
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .overlay {
                if expanded, tab == .timer, timer.isCounting {
                    TimerOutline(store: timer, style: placement.style, cornerRadius: radius)
                        .transition(.opacity)
                }
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: placement.style == .floating ? radius : 0,
                    bottomLeadingRadius: radius,
                    bottomTrailingRadius: radius,
                    topTrailingRadius: placement.style == .floating ? radius : 0,
                    style: .continuous
                )
            )
            .background(IslandBackground(style: placement.style, radius: radius, expanded: expanded))
            .contextMenu {
                Button("Settings…", action: openSettings)
                Divider()
                Button("Quit Island") { NSApp.terminate(nil) }
            }
            .animation(motion, value: expanded)
            .animation(motion, value: tab)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("island.root")
        .accessibilityLabel("Island")
        .accessibilityValue(expanded ? "expanded" : "collapsed")
    }

    /// The outgoing tab is gone before the incoming one arrives, so two screens of text are never read through
    /// each other.
    private static let contentTransition = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.16).delay(0.05)),
        removal: .opacity.animation(.easeIn(duration: 0.06))
    )

    private func cornerRadius(expanded: Bool) -> CGFloat {
        if expanded { return DesignTokens.expandedRadius }
        return state.placement.style == .floating ? DesignTokens.floatingCollapsedRadius : DesignTokens.notchCollapsedRadius
    }
}

// MARK: - Header

/// The header is the module dock. Open, it shows a button for every module, split around the neutral middle (the
/// notch, beside one). Closed, each side shows only its outermost module, or a live activity fills both sides:
/// a running timer's ring on the left and its countdown on the right.
///
/// The buttons are never inserted or removed. Hidden ones shrink to nothing, so as the island opens they grow out
/// from where they will sit and nothing has to be placed anew while the shape is changing size.
private struct IslandHeader: View {
    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
    let timer: TimerStore
    let expanded: Bool

    var body: some View {
        let live: IslandTab? = timer.isActive ? .timer : nil
        HStack(spacing: 0) {
            ear(.leading, live: live)

            // Beside a notch this is exactly the notch's width, which keeps content out from under it.
            Button(action: state.toggle) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: state.placement.neutralWidth)
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("island.neutral")
            .accessibilityLabel(expanded ? "Collapse Island" : "Expand Island")

            ear(.trailing, live: live)
        }
    }

    private func ear(_ side: HeaderSide, live: IslandTab?) -> some View {
        let outerFirst = state.modules.modules(on: side)
        let collapsedModule = state.modules.collapsed(on: side, live: live)
        // A live module that belongs to the other side shows its accessory here instead.
        let showsLiveAccessory = !expanded && collapsedModule != nil && !outerFirst.contains(collapsedModule!)
        let edge: HorizontalAlignment = side == .leading ? .leading : .trailing

        return HStack(spacing: 0) {
            ForEach(side == .leading ? outerFirst : outerFirst.reversed()) { module in
                let isVisible = expanded || (module == collapsedModule && !showsLiveAccessory)
                ModuleSlot(
                    identifier: "island.\(module.rawValue)",
                    label: spokenLabel(for: module),
                    isVisible: isVisible,
                    fillsEar: !expanded,
                    edge: edge,
                    isSelected: expanded && state.selectedTab == module,
                    isExpanded: expanded,
                    action: { state.open(module) }
                ) {
                    glyph(for: module)
                }
            }
            if side == .trailing {
                ModuleSlot(
                    identifier: "island.timer.remaining",
                    label: spokenLabel(for: .timer),
                    isVisible: showsLiveAccessory,
                    fillsEar: true,
                    edge: edge,
                    isSelected: false,
                    isExpanded: false,
                    action: { state.open(.timer) }
                ) {
                    // Text, not a glyph: it skips the glyph's inner padding, so up to 23:59:59 clears a notch.
                    TimerCountdownText(store: timer)
                        .padding(.trailing, -8)
                }
            }
        }
        .padding(.horizontal, DesignTokens.headerSlotInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: edge, vertical: .center))
    }

    @ViewBuilder private func glyph(for module: IslandTab) -> some View {
        switch module {
        case .clipboard: clipboardIcon
        case .timer: timerIcon
        case .spotify:
            HStack(spacing: 6) {
                // A floating capsule has room for the track while closed; beside a notch the icon stands alone.
                if !expanded, state.placement.notchWidth == nil, let title = spotify.nowPlaying?.title {
                    Text(title)
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 120, alignment: .trailing)
                        // Wider than its side, it runs on into the empty middle of the capsule.
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                spotifyIcon
            }
        }
    }

    private func spokenLabel(for module: IslandTab) -> String {
        switch module {
        case .clipboard: clipboardSpokenLabel
        case .timer: timerSpokenLabel
        case .spotify: spotifySpokenLabel
        }
    }

    // MARK: Clipboard

    private var clipboardNeedsAttention: Bool {
        clipboard.status == .needsPermission || clipboard.status == .denied
    }

    private var clipboardIcon: some View {
        Image(systemName: "doc.on.clipboard")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(iconTint(for: .clipboard, isLive: clipboard.status == .capturing))
            .frame(width: 16, height: 16)
            .overlay(alignment: .topTrailing) {
                if clipboardNeedsAttention {
                    Circle().fill(DesignTokens.warning).frame(width: 5, height: 5).offset(x: 2, y: -1)
                }
            }
    }

    private var clipboardSpokenLabel: String {
        if expanded { return "Clipboard" }
        if clipboardNeedsAttention { return "Clipboard, needs attention" }
        return clipboard.totalCount == 1 ? "Clipboard, 1 item" : "Clipboard, \(clipboard.totalCount) items"
    }

    // MARK: Timer

    @ViewBuilder private var timerIcon: some View {
        if case .finished = timer.phase {
            Image(systemName: "bell.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.timer)
                .frame(width: 16, height: 16)
        } else if timer.isActive {
            TimerRing(store: timer)
        } else {
            Image(systemName: "timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconTint(for: .timer, isLive: false))
                .frame(width: 16, height: 16)
        }
    }

    private var timerSpokenLabel: String {
        if expanded { return "Timer" }
        switch timer.phase {
        case .idle: return "Timer"
        case .running: return "Timer, \(TimerStore.format(timer.remaining(at: .now))) left"
        case .paused(let remaining): return "Timer, paused, \(TimerStore.format(remaining)) left"
        case .finished: return "Timer, done"
        }
    }

    // MARK: Spotify

    @ViewBuilder private var spotifyIcon: some View {
        if let nowPlaying = spotify.nowPlaying {
            PlaybackBars(isAnimating: nowPlaying.isPlaying)
                .foregroundStyle(nowPlaying.isPlaying ? DesignTokens.accent : iconTint(for: .spotify, isLive: true))
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconTint(for: .spotify, isLive: false))
                .frame(width: 16, height: 16)
        }
    }

    private var spotifySpokenLabel: String {
        if expanded { return "Spotify" }
        guard let nowPlaying = spotify.nowPlaying else { return "Spotify, nothing playing" }
        return "Spotify, \(nowPlaying.isPlaying ? "playing" : "paused") \(nowPlaying.title)"
    }

    /// Collapsed, an icon is bright while its module has something going on and dim otherwise.
    /// Expanded, brightness marks the selected module instead.
    private func iconTint(for tab: IslandTab, isLive: Bool) -> Color {
        if expanded { return state.selectedTab == tab ? DesignTokens.textPrimary : DesignTokens.textTertiary }
        return isLive ? DesignTokens.textPrimary : DesignTokens.glyph
    }
}

/// One module's button in the header. Open, it is one fixed-width slot that fills when selected. Closed, it is the
/// whole side of the island, with its glyph at the outer edge. Resting the pointer on it peeks at the module (the
/// state works that out from the pointer's position); clicking pins the island open on it.
private struct ModuleSlot<Glyph: View>: View {
    let identifier: String
    let label: String
    let isVisible: Bool
    /// Closed, the slot is the whole side of the island, so anywhere on it is a target.
    let fillsEar: Bool
    let edge: HorizontalAlignment
    let isSelected: Bool
    let isExpanded: Bool
    let action: () -> Void
    @ViewBuilder let glyph: Glyph
    @State private var isHovered = false

    var body: some View {
        // The slot is `headerSlotWidth` wide: a 28 pt capsule with 2 pt either side, so neighbours sit 4 pt apart.
        let capsuleInset = (DesignTokens.headerSlotWidth - 28) / 2
        Button(action: action) {
            glyph
                .padding(.horizontal, 6)
                // Anchored to the outer edge, so a glyph too wide for its slot spills inward, never off the island.
                .frame(minWidth: 28, minHeight: 24, alignment: Alignment(horizontal: edge, vertical: .center))
                .background(Capsule().fill(fill))
                .padding(.horizontal, capsuleInset)
                // Filling, it is exactly its side's width even when a long title overflows it.
                .frame(minWidth: fillsEar ? 0 : nil, maxWidth: fillsEar ? .infinity : nil, maxHeight: .infinity, alignment: Alignment(horizontal: edge, vertical: .center))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: isVisible ? nil : 0)
        // Hidden, it is cut to nothing. Shown, a track title may run past it into the capsule's empty middle.
        .clipShape(Rectangle().inset(by: isVisible ? -160 : 0))
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(isExpanded ? label : "")
    }

    private var fill: Color {
        guard isExpanded else { return .clear }
        if isSelected { return DesignTokens.surfaceStrong }
        return isHovered ? DesignTokens.surface : .clear
    }
}

// MARK: - Shape

private struct IslandBackground: View {
    let style: IslandPlacement.Style
    let radius: CGFloat
    let expanded: Bool

    var body: some View {
        Group {
            switch style {
            case .floating:
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                shape.fill(DesignTokens.background).overlay(shape.strokeBorder(DesignTokens.hairline))
            case .notch:
                // Drawn wider than the body by the flare, so the body's content width is unaffected.
                let shape = NotchShape(flare: DesignTokens.notchFlare, bottomRadius: radius)
                shape
                    .fill(DesignTokens.background)
                    // A hairline that fades in down the sides, so the panel has an edge against dark windows
                    // while the top stays seamless with the notch and the screen's edge.
                    .overlay(
                        shape
                            .stroke(
                                LinearGradient(
                                    stops: [.init(color: .clear, location: 0.25), .init(color: DesignTokens.hairline, location: 1)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                            .opacity(expanded ? 1 : 0)
                    )
                    .padding(.horizontal, -DesignTokens.notchFlare)
            }
        }
        .shadow(color: .black.opacity(expanded ? 0.4 : 0), radius: 14, y: 8)
    }
}

/// Flat along the top where it meets the screen edge, flaring outward into it, with rounded bottom corners.
struct NotchShape: Shape {
    var flare: CGFloat
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(bottomRadius, rect.height, (rect.width - 2 * flare) / 2)
        let left = rect.minX + flare
        let right = rect.maxX - flare
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + flare), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - radius), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
