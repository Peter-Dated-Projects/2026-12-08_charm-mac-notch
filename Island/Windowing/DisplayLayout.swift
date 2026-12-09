import AppKit

/// The facts about one display that island placement depends on. AppKit coordinates: origin bottom-left, points.
struct DisplayGeometry: Equatable {
    var frame: CGRect
    /// `frame` minus the menu bar and Dock.
    var visibleFrame: CGRect
    /// Height of the camera-housing band at the top; 0 on displays without a notch.
    var safeAreaTop: CGFloat = 0
    /// Widths of the unobscured strips either side of the notch (`NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`).
    var topLeftWidth: CGFloat = 0
    var topRightWidth: CGFloat = 0

    /// The physical notch, derived from the measured strips rather than assumed dimensions. Nil when there is none.
    var notch: CGRect? {
        guard safeAreaTop > 0, topLeftWidth > 0, topRightWidth > 0 else { return nil }
        let width = frame.width - topLeftWidth - topRightWidth
        guard width > 0 else { return nil }
        return CGRect(x: frame.minX + topLeftWidth, y: frame.maxY - safeAreaTop, width: width, height: safeAreaTop)
    }
}

/// Supplies real or simulated display geometry so positioning code never talks to `NSScreen` directly.
@MainActor
protocol DisplayLayoutProviding {
    /// Geometry of the display the island is anchored to, or nil when no display is attached.
    func currentGeometry() -> DisplayGeometry?
}

struct ScreenDisplayLayoutProvider: DisplayLayoutProviding {
    func currentGeometry() -> DisplayGeometry? {
        // screens.first is the primary display (the one holding the menu bar). NSScreen.main follows key focus instead.
        guard let screen = NSScreen.screens.first else { return nil }
        return DisplayGeometry(
            frame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaTop: screen.safeAreaInsets.top,
            topLeftWidth: screen.auxiliaryTopLeftArea?.width ?? 0,
            topRightWidth: screen.auxiliaryTopRightArea?.width ?? 0
        )
    }
}

/// Fixed display shapes for deterministic layout tests. They exercise the positioning maths; they are not proof of
/// correctness on physical hardware.
enum DisplayProfile: String, CaseIterable {
    case notchless
    case notched
    case external

    var geometry: DisplayGeometry {
        switch self {
        case .notchless:
            // 13-inch class panel with a 24 pt menu bar.
            DisplayGeometry(
                frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876)
            )
        case .notched:
            // 14-inch MacBook Pro class panel: 32 pt housing band and a 184 pt notch.
            DisplayGeometry(
                frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 950),
                safeAreaTop: 32,
                topLeftWidth: 664,
                topRightWidth: 664
            )
        case .external:
            // 1440p monitor arranged to the right of and below the built-in display, so its origin is not (0, 0).
            DisplayGeometry(
                frame: CGRect(x: 1512, y: -200, width: 2560, height: 1440),
                visibleFrame: CGRect(x: 1512, y: -200, width: 2560, height: 1415)
            )
        }
    }
}

struct SimulatedDisplayLayoutProvider: DisplayLayoutProviding {
    let profile: DisplayProfile
    /// When set, the simulated display is slid so its top centre matches this real frame. That keeps the island
    /// on screen and clickable on whatever Mac is running the simulation. Leave nil for fixed test geometry.
    var anchor: (@MainActor () -> CGRect?)?

    func currentGeometry() -> DisplayGeometry? {
        var geometry = profile.geometry
        if let anchorFrame = anchor?() {
            let dx = anchorFrame.midX - geometry.frame.midX
            let dy = anchorFrame.maxY - geometry.frame.maxY
            geometry.frame = geometry.frame.offsetBy(dx: dx, dy: dy)
            geometry.visibleFrame = geometry.visibleFrame.offsetBy(dx: dx, dy: dy)
        }
        return geometry
    }
}
