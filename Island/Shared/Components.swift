import SwiftUI

/// Round glyph button. It brightens and fills on hover and dips when pressed.
struct IconButton: View {
    let systemName: String
    let label: String
    var tint: Color = DesignTokens.textSecondary
    var size: CGFloat = 24
    var glyphSize: CGFloat = 11
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: glyphSize, weight: .semibold))
                .foregroundStyle(isHovered ? DesignTokens.textPrimary : tint)
                .frame(width: size, height: size)
                .background(Circle().fill(isHovered ? DesignTokens.surfaceStrong : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Gives any custom-drawn button the same press: a small dip, back on release.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(DesignTokens.quick, value: configuration.isPressed)
    }
}

/// The island's one text button, in four weights of emphasis.
struct PillButtonStyle: ButtonStyle {
    enum Kind {
        /// No fill until hovered. For secondary actions that sit beside content.
        case quiet
        case normal
        /// The one action a state is asking for.
        case prominent
        case destructive
    }

    var kind: Kind = .normal
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        PillBody(kind: kind, tint: tint, configuration: configuration)
    }

    private struct PillBody: View {
        let kind: Kind
        let tint: Color?
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.islandLabel)
                .foregroundStyle(tint ?? foreground)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .onHover { isHovered = $0 }
                .animation(DesignTokens.quick, value: isHovered)
                .animation(DesignTokens.quick, value: configuration.isPressed)
        }

        private var foreground: Color {
            switch kind {
            case .quiet: isHovered ? DesignTokens.textPrimary : DesignTokens.textSecondary
            case .normal: DesignTokens.textPrimary
            case .prominent: DesignTokens.background
            case .destructive: DesignTokens.danger
            }
        }

        private var fill: Color {
            switch kind {
            case .quiet: isHovered ? DesignTokens.surfaceStrong : .clear
            case .normal, .destructive: isHovered ? DesignTokens.surfaceStrong : DesignTokens.surface
            case .prominent: DesignTokens.ink.opacity(isHovered ? 1 : 0.9)
            }
        }
    }
}

/// A thin track with no resting thumb, the way media players draw one. It thickens and shows its thumb under
/// the pointer, and a press anywhere on it scrubs. `onEditingChanged` brackets a drag, so a caller can show a
/// draft while dragging and commit once on release. Keyboard and VoiceOver changes arrive with no bracket.
struct SlimSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var onEditingChanged: (Bool) -> Void = { _ in }
    @State private var isHovered = false
    @State private var isDragging = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? min(1, max(0, (value - range.lowerBound) / span)) : 0
        let isActive = isEnabled && (isHovered || isDragging)
        let thumb: CGFloat = 10

        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.surfaceStrong)
                Capsule()
                    .fill(isActive ? DesignTokens.textPrimary : DesignTokens.textSecondary)
                    .frame(width: width * fraction)
            }
            .frame(height: isActive ? 5 : 3)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .leading) {
                Circle()
                    .fill(DesignTokens.ink)
                    .frame(width: thumb, height: thumb)
                    .offset(x: min(width - thumb, max(0, width * fraction - thumb / 2)))
                    .opacity(isActive ? 1 : 0)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if !isDragging {
                            isDragging = true
                            onEditingChanged(true)
                        }
                        value = range.lowerBound + span * min(1, max(0, drag.location.x / max(width, 1)))
                    }
                    .onEnded { _ in
                        isDragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 16)
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isActive)
        // Assistive technology and UI automation see an ordinary slider.
        .accessibilityRepresentation { Slider(value: $value, in: range) }
    }
}

/// A band of light that crosses a row once, left to right, to say "this is new". With Reduce Motion it stays away.
private struct LightSweep: ViewModifier {
    let isOn: Bool
    @State private var hasCrossed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if isOn, !reduceMotion {
                GeometryReader { proxy in
                    let band = proxy.size.width * 0.4
                    LinearGradient(colors: [.clear, DesignTokens.ink.opacity(0.2), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: band)
                        .offset(x: hasCrossed ? proxy.size.width : -band)
                }
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .onAppear { withAnimation(DesignTokens.sweep) { hasCrossed = true } }
            }
        }
    }
}

extension View {
    func lightSweep(_ isOn: Bool) -> some View {
        modifier(LightSweep(isOn: isOn))
    }
}

/// One action offered by a `StatusMessage`.
struct StatusAction {
    let title: String
    let identifier: String
    let action: () -> Void
}

/// Full-area message for empty, pending and error states, so no state renders as a blank panel.
struct StatusMessage: View {
    let symbol: String
    let title: String
    let message: String
    var tint: Color = DesignTokens.textTertiary
    var showsProgress = false
    var primary: StatusAction?
    var secondary: StatusAction?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if showsProgress {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 22)
            Text(title)
                .font(.islandTitle)
                .foregroundStyle(DesignTokens.textPrimary)
                .padding(.top, 8)
            Text(message)
                .font(.islandFootnote)
                .foregroundStyle(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 300)
                .padding(.top, 4)
            if primary != nil || secondary != nil {
                HStack(spacing: 8) {
                    if let secondary {
                        Button(secondary.title, action: secondary.action)
                            .buttonStyle(PillButtonStyle())
                            .accessibilityIdentifier(secondary.identifier)
                    }
                    if let primary {
                        Button(primary.title, action: primary.action)
                            .buttonStyle(PillButtonStyle(kind: .prominent))
                            .accessibilityIdentifier(primary.identifier)
                    }
                }
                .padding(.top, 12)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// A large round button for a module's main controls, such as the timer's pause and cancel.
struct CircleButton: View {
    enum Kind {
        case neutral
        case destructive
    }

    let systemName: String
    let label: String
    var kind: Kind = .neutral
    var size: CGFloat = 48
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(kind == .destructive ? DesignTokens.danger : DesignTokens.textPrimary)
                .frame(width: size, height: size)
                .background(Circle().fill(fill))
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
        .accessibilityLabel(label)
        .help(label)
    }

    private var fill: Color {
        switch kind {
        case .neutral: isHovered ? DesignTokens.ink.opacity(0.2) : DesignTokens.surfaceStrong
        case .destructive: DesignTokens.danger.opacity(isHovered ? 0.3 : 0.2)
        }
    }
}
