import SwiftUI
import UniformTypeIdentifiers

/// A module's panes, side by side: swipe sideways with two fingers on a trackpad to move between them. Along the
/// bottom, the pane on show is a pill with its name and every other pane a dot. They are all buttons, so the
/// keyboard and a mouse without a trackpad reach every pane too.
///
/// Dragging something over a dot switches to that pane, so a drop can be aimed at it mid-drag. A drop on the dot
/// itself goes to `onDrop`, after the switch.
struct PanePager<Pane: View>: View {
    let titles: [String]
    @Binding var selection: Int
    /// The types a drag over a dot has to carry for the dot to switch panes.
    var dropTypes: [UTType] = []
    var onDrop: ([NSItemProvider]) -> Void = { _ in }
    @ViewBuilder let pane: (Int) -> Pane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(titles.indices, id: \.self) { index in
                        pane(index)
                            .containerRelativeFrame(.horizontal)
                            // Only the pane on show is read out; the others are off screen.
                            .accessibilityHidden(index != selection)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.never)
            .scrollPosition(id: Binding(get: { selection }, set: { if let index = $0 { selection = index } }))
            // The island rebuilds its content each time it opens. Without this the pager starts on the first pane
            // and then scrolls to the selected one inside the opening animation, so the first pane slid past.
            .defaultScrollAnchor(Self.anchor(for: selection, of: titles.count))

            HStack(spacing: 0) {
                ForEach(titles.indices, id: \.self) { index in
                    PaneDot(
                        title: titles[index],
                        isSelected: index == selection,
                        dropTypes: dropTypes,
                        onDrop: onDrop
                    ) { select(index) }
                }
            }
            .frame(height: DesignTokens.paneDotsHeight)
            .animation(reduceMotion ? nil : DesignTokens.close, value: selection)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Panes")
        }
    }

    /// The point of the content that lines up with the same point of the view when pane `index` is on show: pane i
    /// of n starts at i/(n-1) of the way along the scrollable width.
    static func anchor(for index: Int, of count: Int) -> UnitPoint {
        UnitPoint(x: count > 1 ? CGFloat(index) / CGFloat(count - 1) : 0, y: 0)
    }

    private func select(_ index: Int) {
        guard index != selection else { return }
        withAnimation(reduceMotion ? nil : DesignTokens.close) { selection = index }
    }
}

private struct PaneDot: View {
    let title: String
    let isSelected: Bool
    let dropTypes: [UTType]
    let onDrop: ([NSItemProvider]) -> Void
    let action: () -> Void
    @State private var isHovered = false
    @State private var isDropTargeted = false

    var body: some View {
        Button(action: action) {
            // One capsule that widens into a pill around the name, so moving between panes is one motion.
            Text(title)
                .font(.islandLabel)
                .foregroundStyle(DesignTokens.textPrimary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .opacity(isSelected ? 1 : 0)
                .frame(width: isSelected ? nil : 7, height: isSelected ? 18 : 7)
                .clipped()
                .background(Capsule().fill(fill))
                // A bigger target than the dot, so it can be hit, and hit mid-drag.
                .padding(.horizontal, 4)
                .frame(minWidth: DesignTokens.paneDotsHeight, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
        .onDrop(of: dropTypes, isTargeted: $isDropTargeted) { providers in
            action()
            onDrop(providers)
            return true
        }
        .onChange(of: isDropTargeted) { _, targeted in if targeted { action() } }
        .animation(DesignTokens.quick, value: isHovered)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("pane.\(title.lowercased())")
    }

    private var fill: Color {
        if isSelected { return DesignTokens.surfaceStrong }
        return isHovered ? DesignTokens.textTertiary : DesignTokens.glyph
    }
}
