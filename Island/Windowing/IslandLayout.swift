import CoreGraphics

/// Tunable sizes for the island, in points. Sizes are targets; `IslandPlacement` clamps them to the display.
struct IslandMetrics: Equatable {
    var collapsedSize = CGSize(width: 280, height: 44)
    var expandedSize = CGSize(width: 420, height: 300)
    /// Gap between the menu-bar edge and a floating capsule. User-configurable.
    var topInset: CGFloat = 6
    /// Minimum distance kept from the screen edges.
    var screenMargin: CGFloat = 8
    /// Width of each content area beside a physical notch.
    var notchEarWidth: CGFloat = 110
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
    var expanded: CGRect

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

        if let notch = display.notch {
            // Flush with the top of the screen and centred on the notch itself, which need not be the screen centre.
            let top = display.frame.maxY
            let collapsedWidth = min(notch.width + 2 * metrics.notchEarWidth, maxWidth)
            let expandedWidth = min(max(metrics.expandedSize.width, collapsedWidth), maxWidth)
            let expandedHeight = max(notch.height, min(notch.height + metrics.expandedSize.height, top - lowestY))
            return IslandPlacement(
                style: .notch(width: notch.width, height: notch.height),
                collapsed: rect(centerX: notch.midX, top: top, width: collapsedWidth, height: notch.height),
                expanded: rect(centerX: notch.midX, top: top, width: expandedWidth, height: expandedHeight)
            )
        }

        let top = display.visibleFrame.maxY - metrics.topInset
        let collapsedHeight = metrics.collapsedSize.height
        let expandedHeight = max(collapsedHeight, min(metrics.expandedSize.height, top - lowestY))
        return IslandPlacement(
            style: .floating,
            collapsed: rect(centerX: display.frame.midX, top: top, width: min(metrics.collapsedSize.width, maxWidth), height: collapsedHeight),
            expanded: rect(centerX: display.frame.midX, top: top, width: min(metrics.expandedSize.width, maxWidth), height: expandedHeight)
        )
    }

    /// Frame of the panel window: the island body plus room for the notch flare (collapsed) or the shadow (expanded).
    /// Both states share the same top edge and horizontal centre, so the island never appears to move.
    func windowFrame(expanded isExpanded: Bool) -> CGRect {
        let body = isExpanded ? expanded : collapsed
        let side: CGFloat = isExpanded ? DesignTokens.shadowPadding : (style == .floating ? 0 : DesignTokens.notchFlare)
        let bottom: CGFloat = isExpanded ? DesignTokens.shadowPadding : 0
        return CGRect(x: body.minX - side, y: body.minY - bottom, width: body.width + 2 * side, height: body.height + bottom)
    }
}
