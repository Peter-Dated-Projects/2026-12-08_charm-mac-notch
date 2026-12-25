import CoreGraphics

/// Tunable sizes for the island, in points. Sizes are targets; `IslandPlacement` clamps them to the display.
struct IslandMetrics: Equatable {
    /// The floating capsule. Beside a notch the collapsed size comes from the notch instead.
    var collapsedSize = CGSize(width: 280, height: 44)
    var expandedWidth: CGFloat = 420
    /// Height of each tab's content, below the header. The island morphs between them.
    var contentHeights: [IslandTab: CGFloat] = [.files: 304, .timer: 112, .voice: 220, .spotify: 150, .weather: 232, .calendar: 196, .chat: 256]
    /// Gap between the menu-bar edge and a floating capsule. User-configurable.
    var topInset: CGFloat = 6
    /// Minimum distance kept from the screen edges.
    var screenMargin: CGFloat = 8
    /// Width of each icon area beside a physical notch while collapsed.
    var notchEarWidth: CGFloat = 64
    /// Width of the middle of a floating capsule's header that belongs to neither tab.
    var floatingNeutralWidth: CGFloat = 56
    /// The most module buttons one side of the header holds: half of the six the dock allows.
    var slotsPerSide = 3
    /// Room between the header and a tab's content, where the header's black fades into a coloured panel.
    /// A black panel needs none.
    var bodyTopInset: CGFloat = 0
}

/// The two halves of the header, either side of the neutral middle.
enum HeaderSide: Equatable {
    case leading
    case trailing
}

/// Where the island sits on a display, in both states. Pure geometry: no AppKit, so every display shape is unit-testable.
struct IslandPlacement: Equatable {
    enum Style: Equatable {
        /// A capsule hanging just below the menu bar.
        case floating
        /// Fused to the top edge, wrapping a physical notch of the given size.
        case notch(width: CGFloat, height: CGFloat)
    }

    var style: Style
    var collapsed: CGRect
    /// The largest the island gets: the tallest tab. The window is sized for this and never changes.
    var expanded: CGRect
    /// Width in the middle of the header that belongs to neither tab: the notch, or a gap in a floating capsule.
    var neutralWidth: CGFloat
    /// Room between the header and a tab's content: see `IslandMetrics.bodyTopInset`.
    var bodyTopInset: CGFloat
    /// Expanded height per tab, header included. Never more than `expanded.height`.
    private var heights: [IslandTab: CGFloat]

    /// Width to keep clear in the middle of the header, when there is a notch to wrap.
    var notchWidth: CGFloat? {
        if case .notch(let width, _) = style { return width }
        return nil
    }

    static func compute(for display: DisplayGeometry, metrics: IslandMetrics = IslandMetrics()) -> IslandPlacement {
        let maxWidth = max(0, display.frame.width - 2 * metrics.screenMargin)
        let lowestY = display.visibleFrame.minY + metrics.screenMargin

        func rect(centerX: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
            let minX = display.frame.minX + metrics.screenMargin
            let x = min(max(centerX - width / 2, minX), minX + maxWidth - width)
            return CGRect(x: x, y: top - height, width: width, height: height)
        }

        // The header is the collapsed island, so every expanded height is that plus the tab's content.
        func placement(style: Style, centerX: CGFloat, top: CGFloat, collapsedSize: CGSize, neutralWidth: CGFloat) -> IslandPlacement {
            let collapsedWidth = min(collapsedSize.width, maxWidth)
            // Wide enough for a full side of buttons either side of the middle, however wide the notch is.
            let side = DesignTokens.headerSlotInset + CGFloat(metrics.slotsPerSide) * DesignTokens.headerSlotWidth
            let expandedWidth = min(max(metrics.expandedWidth, collapsedWidth, neutralWidth + 2 * side), maxWidth)
            let heights = metrics.contentHeights.mapValues {
                max(collapsedSize.height, min(collapsedSize.height + metrics.bodyTopInset + $0, top - lowestY))
            }
            return IslandPlacement(
                style: style,
                collapsed: rect(centerX: centerX, top: top, width: collapsedWidth, height: collapsedSize.height),
                expanded: rect(centerX: centerX, top: top, width: expandedWidth, height: heights.values.max() ?? collapsedSize.height),
                neutralWidth: neutralWidth,
                bodyTopInset: metrics.bodyTopInset,
                heights: heights
            )
        }

        if let notch = display.notch {
            // Flush with the top of the screen and centred on the notch itself, which need not be the screen centre.
            return placement(
                style: .notch(width: notch.width, height: notch.height),
                centerX: notch.midX,
                top: display.frame.maxY,
                collapsedSize: CGSize(width: notch.width + 2 * metrics.notchEarWidth, height: notch.height),
                neutralWidth: notch.width
            )
        }
        return placement(
            style: .floating,
            centerX: display.frame.midX,
            top: display.visibleFrame.maxY - metrics.topInset,
            collapsedSize: metrics.collapsedSize,
            neutralWidth: metrics.floatingNeutralWidth
        )
    }

    /// The island's body when showing `tab` expanded. Every tab shares the width, top edge and centre.
    func expanded(_ tab: IslandTab) -> CGRect {
        let height = heights[tab] ?? expanded.height
        return CGRect(x: expanded.minX, y: expanded.maxY - height, width: expanded.width, height: height)
    }

    /// Height of `tab`'s content: its expanded body, less the header and the room kept above the content.
    func contentHeight(_ tab: IslandTab) -> CGFloat {
        max(0, expanded(tab).height - collapsed.height - bodyTopInset)
    }

    /// The island's body in the given state.
    func body(expanded isExpanded: Bool, tab: IslandTab) -> CGRect {
        isExpanded ? expanded(tab) : collapsed
    }

    /// Which side of the header a screen point is over within `body`, or nil for the neutral middle and for
    /// anything below the header.
    func headerSide(at point: CGPoint, in body: CGRect) -> HeaderSide? {
        guard body.contains(point), point.y >= body.maxY - collapsed.height else { return nil }
        if point.x < body.midX - neutralWidth / 2 { return .leading }
        if point.x > body.midX + neutralWidth / 2 { return .trailing }
        return nil
    }

    /// The header slot a screen point is over: its side, and how many slots in from the island's outer edge.
    /// Slots are a fixed width, so the index may be past the last module; the margin outside the first slot
    /// counts as the first. The header view lays its module buttons out from the same numbers.
    func headerSlot(at point: CGPoint, in body: CGRect) -> (side: HeaderSide, index: Int)? {
        guard let side = headerSide(at: point, in: body) else { return nil }
        let fromEdge = side == .leading ? point.x - body.minX : body.maxX - point.x
        let index = Int((fromEdge - DesignTokens.headerSlotInset) / DesignTokens.headerSlotWidth)
        return (side, max(0, index))
    }

    /// Frame of the panel window: the largest body plus room for its shadow. It is the same in every state,
    /// so opening and closing never resize or move a window; only the shape drawn inside it changes.
    var windowFrame: CGRect {
        let padding = DesignTokens.shadowPadding
        return CGRect(x: expanded.minX - padding, y: expanded.minY - padding, width: expanded.width + 2 * padding, height: expanded.height + padding)
    }
}
