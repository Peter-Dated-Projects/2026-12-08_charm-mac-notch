import SwiftUI

/// The island itself: a header that is always visible, plus the selected tab's content when expanded.
///
/// The window around it never changes size. Opening, closing and changing tab only change the size of the shape
/// drawn here, so the whole transition is one SwiftUI animation with nothing to fall out of step.
struct IslandRootView: View {
    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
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
                IslandHeader(state: state, clipboard: clipboard, spotify: spotify, expanded: expanded)
                    .frame(height: headerHeight)
                // One slot, anchored at its top, so a tab that is fading out stays exactly where it was.
                ZStack(alignment: .top) {
                    if expanded {
                        Group {
                            switch tab {
                            case .clipboard: ClipboardTabView(store: clipboard)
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

/// Two hit targets that become the two tabs, with a neutral gap between them where the notch is.
///
/// Each side keeps its icon a fixed distance from the island's outer edge in both states, and its title grows
/// inward from there. So as the island widens the icons ride its edges; nothing swaps position.
private struct IslandHeader: View {
    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
    let expanded: Bool

    var body: some View {
        HStack(spacing: 0) {
            HeaderTarget(
                identifier: "island.clipboard",
                label: clipboardSpokenLabel,
                isSelected: expanded && state.selectedTab == .clipboard,
                isExpanded: expanded,
                edge: .leading,
                action: { state.open(.clipboard) }
            ) {
                clipboardIcon
                title(expanded ? IslandTab.clipboard.title : nil, for: .clipboard, growsFrom: .leading)
            }

            // Beside a notch this is exactly the notch's width, which keeps content out from under it.
            Button(action: state.toggle) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: state.placement.neutralWidth)
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("island.neutral")
            .accessibilityLabel(expanded ? "Collapse Island" : "Expand Island")

            HeaderTarget(
                identifier: "island.spotify",
                label: spotifySpokenLabel,
                isSelected: expanded && state.selectedTab == .spotify,
                isExpanded: expanded,
                edge: .trailing,
                action: { state.open(.spotify) }
            ) {
                title(spotifyTitle, for: .spotify, growsFrom: .trailing)
                spotifyIcon
            }
        }
    }

    /// A tab's title. It is always part of the layout and opens by growing from its icon, rather than being
    /// inserted and removed, so it never has to be placed anew while the island is changing size.
    private func title(_ text: String?, for tab: IslandTab, growsFrom edge: HorizontalAlignment) -> some View {
        let isSelected = expanded && state.selectedTab == tab
        return Text(text ?? tab.title)
            .font(.islandLabel)
            .foregroundStyle(isSelected ? DesignTokens.textPrimary : (expanded ? DesignTokens.textTertiary : DesignTokens.textSecondary))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: 120)
            .fixedSize()
            .padding(edge == .leading ? .leading : .trailing, 6)
            .frame(width: text == nil ? 0 : nil, alignment: Alignment(horizontal: edge, vertical: .center))
            .clipped()
            .opacity(text == nil ? 0 : 1)
            .accessibilityHidden(true)
    }

    /// Expanded, the tab's name. Collapsed, a floating capsule has room for the track; beside a notch the
    /// icon stands alone.
    private var spotifyTitle: String? {
        if expanded { return IslandTab.spotify.title }
        return state.placement.notchWidth == nil ? spotify.nowPlaying?.title : nil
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
    /// Expanded, brightness marks the selected tab instead.
    private func iconTint(for tab: IslandTab, isLive: Bool) -> Color {
        if expanded { return state.selectedTab == tab ? DesignTokens.textPrimary : DesignTokens.textTertiary }
        return isLive ? DesignTokens.textPrimary : DesignTokens.glyph
    }
}

/// One of the two header hit targets. Resting the pointer on it peeks at its tab (the state works that out from
/// the pointer's position); clicking pins the island open on it.
private struct HeaderTarget<Label: View>: View {
    let identifier: String
    let label: String
    let isSelected: Bool
    let isExpanded: Bool
    /// The side of the island this target sits on. Its content hugs that edge.
    let edge: HorizontalAlignment
    let action: () -> Void
    @ViewBuilder let content: Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) { content }
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(fill))
                .padding(.horizontal, DesignTokens.contentInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: edge, vertical: .center))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
