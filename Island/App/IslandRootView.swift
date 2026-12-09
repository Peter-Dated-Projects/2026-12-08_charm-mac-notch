import SwiftUI

/// The island itself: a header that is always visible, plus the selected tab's content when expanded.
/// The same header serves both states, so the two hit targets become the two tabs without moving.
struct IslandRootView: View {
    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let placement = state.placement
        let expanded = state.isPresentedExpanded
        let size = expanded ? placement.expanded.size : placement.collapsed.size

        ZStack(alignment: .top) {
            if expanded {
                // A click on the window's transparent shadow margin still counts as a click outside.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { state.collapse() }
                    .accessibilityHidden(true)
            }

            VStack(spacing: 0) {
                IslandHeader(state: state, clipboard: clipboard, spotify: spotify, expanded: expanded, width: size.width)
                    .frame(height: placement.collapsed.height)
                if expanded {
                    Group {
                        switch state.selectedTab {
                        case .clipboard: ClipboardTabView(store: clipboard)
                        case .spotify: SpotifyTabView(store: spotify)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .clipped()
            .background(IslandBackground(style: placement.style, expanded: expanded))
            .animation(reduceMotion ? nil : DesignTokens.transition, value: expanded)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("island.root")
        .accessibilityLabel("Island")
        .accessibilityValue(state.isExpanded ? "expanded" : "collapsed")
    }
}

// MARK: - Header

private struct IslandHeader: View {
    let state: IslandState
    let clipboard: ClipboardStore
    let spotify: SpotifyStore
    let expanded: Bool
    /// Width of the island body the header spans.
    let width: CGFloat

    var body: some View {
        let notchWidth = state.placement.notchWidth
        let wrapsNotch = notchWidth != nil
        let edgePadding: CGFloat = wrapsNotch ? 4 : 6
        // Beside a notch both areas get the same fixed width, so the gap between them lines up with the notch.
        // Floating, they take their natural size and the neutral area gets whatever is left.
        let earWidth = notchWidth.map { max(0, (width - $0) / 2 - edgePadding) }

        HStack(spacing: 0) {
            HeaderTarget(
                identifier: "island.clipboard",
                label: clipboardSpokenLabel,
                isSelected: expanded && state.selectedTab == .clipboard,
                width: earWidth,
                action: { state.open(.clipboard) },
                onHover: { state.pointerOver(.clipboard) }
            ) {
                clipboardLabel
            }
            .layoutPriority(1)

            // The neutral area. Beside a notch it is exactly the notch's width, keeping content out from under it.
            Button(action: state.toggle) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: notchWidth)
            .frame(maxWidth: wrapsNotch ? nil : .infinity, maxHeight: .infinity)
            .onHover { if $0 { state.pointerOver(nil) } }
            .accessibilityIdentifier("island.neutral")
            .accessibilityLabel(expanded ? "Collapse Island" : "Expand Island")

            HeaderTarget(
                identifier: "island.spotify",
                label: spotifySpokenLabel,
                isSelected: expanded && state.selectedTab == .spotify,
                width: earWidth,
                action: { state.open(.spotify) },
                onHover: { state.pointerOver(.spotify) }
            ) {
                spotifyLabel(compact: wrapsNotch)
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, edgePadding)
    }

    // MARK: Clipboard

    @ViewBuilder private var clipboardLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 13, weight: .semibold))
            if expanded {
                Text(IslandTab.clipboard.title).font(.system(size: 12, weight: .semibold))
            } else if clipboard.status == .needsPermission || clipboard.status == .denied {
                Circle().fill(DesignTokens.warning).frame(width: 6, height: 6)
            } else if clipboard.totalCount > 0 {
                Text("\(clipboard.totalCount)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(tint(for: .clipboard))
    }

    private var clipboardSpokenLabel: String {
        if expanded { return "Clipboard" }
        switch clipboard.status {
        case .needsPermission, .denied: return "Clipboard, needs attention"
        default: return clipboard.totalCount == 1 ? "Clipboard, 1 item" : "Clipboard, \(clipboard.totalCount) items"
        }
    }

    // MARK: Spotify

    @ViewBuilder private func spotifyLabel(compact: Bool) -> some View {
        HStack(spacing: 6) {
            if expanded {
                Image(systemName: "music.note").font(.system(size: 12, weight: .semibold))
                Text(IslandTab.spotify.title).font(.system(size: 12, weight: .semibold))
            } else if let nowPlaying = spotify.nowPlaying {
                PlaybackBars(isAnimating: nowPlaying.isPlaying)
                    .foregroundStyle(DesignTokens.accent)
                let title = Text(nowPlaying.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if compact {
                    // Beside a notch the area has a fixed width, so the title takes what is left of it.
                    title
                } else {
                    // Floating: as wide as the title needs, up to a cap, so the summary hugs the capsule's edge.
                    title.frame(maxWidth: 150).fixedSize(horizontal: true, vertical: false)
                }
            } else {
                Image(systemName: "music.note").font(.system(size: 12, weight: .semibold))
                if !compact {
                    Text(IslandTab.spotify.title).font(.system(size: 12, weight: .medium))
                }
            }
        }
        .foregroundStyle(expanded || spotify.nowPlaying != nil ? tint(for: .spotify) : DesignTokens.textTertiary)
    }

    private var spotifySpokenLabel: String {
        if expanded { return "Spotify" }
        guard let nowPlaying = spotify.nowPlaying else { return "Spotify, nothing playing" }
        return "Spotify, \(nowPlaying.isPlaying ? "playing" : "paused") \(nowPlaying.title)"
    }

    private func tint(for tab: IslandTab) -> Color {
        !expanded || state.selectedTab == tab ? DesignTokens.textPrimary : DesignTokens.textSecondary
    }
}

/// One of the two header hit targets. Hovering highlights it and tells the state which tab a peek should show;
/// clicking pins the island open. Whether the pointer is on the island at all is tracked by the panel.
private struct HeaderTarget<Label: View>: View {
    let identifier: String
    let label: String
    let isSelected: Bool
    /// Fixed width, or nil to fit the content.
    let width: CGFloat?
    let action: () -> Void
    let onHover: () -> Void
    @ViewBuilder let content: Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, 10)
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background(
                    Capsule()
                        .fill(isSelected ? DesignTokens.surfaceStrong : (isHovered ? DesignTokens.surface : .clear))
                        .padding(.vertical, 4)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
            if hovering { onHover() }
        }
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Shape

private struct IslandBackground: View {
    let style: IslandPlacement.Style
    let expanded: Bool

    var body: some View {
        Group {
            switch style {
            case .floating:
                let shape = RoundedRectangle(
                    cornerRadius: expanded ? DesignTokens.expandedRadius : DesignTokens.floatingCollapsedRadius,
                    style: .continuous
                )
                shape.fill(DesignTokens.background).overlay(shape.strokeBorder(DesignTokens.hairline))
            case .notch:
                // Drawn wider than the body by the flare, so the body's content width is unaffected.
                NotchShape(
                    flare: DesignTokens.notchFlare,
                    bottomRadius: expanded ? DesignTokens.expandedRadius : DesignTokens.notchCollapsedRadius
                )
                .fill(DesignTokens.background)
                .padding(.horizontal, -DesignTokens.notchFlare)
            }
        }
        .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 12, y: 6)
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
