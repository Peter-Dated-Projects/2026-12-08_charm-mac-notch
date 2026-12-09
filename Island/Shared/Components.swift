import SwiftUI

/// Small square icon button with a hover highlight and a spoken label.
struct IconButton: View {
    let systemName: String
    let label: String
    var tint: Color = DesignTokens.textSecondary
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? DesignTokens.textPrimary : tint)
                .frame(width: 22, height: 22)
                .background(Circle().fill(isHovered ? DesignTokens.surfaceStrong : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Compact text button used for inline actions.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case normal, prominent, destructive }
    var kind: Kind = .normal

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Capsule().fill(kind == .prominent ? DesignTokens.textPrimary : DesignTokens.surfaceStrong))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Capsule())
    }

    private var foreground: Color {
        switch kind {
        case .normal: DesignTokens.textPrimary
        case .prominent: .black
        case .destructive: DesignTokens.danger
        }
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
    var tint: Color = DesignTokens.textSecondary
    var showsProgress = false
    var primary: StatusAction?
    var secondary: StatusAction?

    var body: some View {
        VStack(spacing: 8) {
            if showsProgress {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DesignTokens.textPrimary)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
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
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Four-bar playback indicator. Animates only while playing and only when motion is allowed.
struct PlaybackBars: View {
    let isAnimating: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let restingHeights: [CGFloat] = [6, 11, 8, 4]

    var body: some View {
        let moves = isAnimating && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moves)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule().frame(
                        width: 2.5,
                        height: moves ? 4 + 9 * abs(sin(time * 3.1 + Double(index) * 1.3)) : Self.restingHeights[index]
                    )
                }
            }
            .frame(width: 16, height: 14)
        }
        .accessibilityHidden(true)
    }
}
