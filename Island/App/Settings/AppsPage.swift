import SwiftUI

/// Settings → Apps: which apps are in the notch, and in what order. A change shows in the notch at once.
struct AppsPage: View {
    let apps: ModuleSettings

    var body: some View {
        SettingsPageLayout(
            title: "Apps",
            subtitle: "Up to \(ModuleSettings.maximum) apps live in the notch. \(apps.active.count) of \(ModuleSettings.maximum) slots are in use."
        ) {
            DockPreview(modules: apps.active)
            SettingsCard {
                ForEach(apps.order) { module in
                    AppRow(module: module, apps: apps)
                }
            }
            Text("Drag a row to reorder, or use the arrows. The first half of the apps that are on sits left of the notch.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// The notch as the choices leave it: the apps that are on, split around the middle, and the slots still free.
private struct DockPreview: View {
    let modules: [IslandTab]

    var body: some View {
        let arrangement = ModuleArrangement(modules)
        let perSide = ModuleSettings.maximum / 2
        HStack(spacing: 0) {
            side(arrangement.leading, free: perSide - arrangement.leading.count)
            Text("Notch")
                .font(.caption2.weight(.medium))
                .textCase(.uppercase)
                .foregroundStyle(DesignTokens.Chrome.textTertiary)
                .frame(width: 96)
            // Listed from the outer edge inward, so it is laid out back to front here.
            side(Array(arrangement.trailing.reversed()), free: perSide - arrangement.trailing.count, trailing: true)
        }
        .padding(.horizontal, 10)
        .frame(height: DesignTokens.Settings.dockHeight)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16, style: .continuous).fill(DesignTokens.Chrome.background)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In the notch: \(modules.map(\.title).joined(separator: ", "))")
    }

    private func side(_ shown: [IslandTab], free: Int, trailing: Bool = false) -> some View {
        HStack(spacing: 5) {
            if trailing { freeSlots(free) }
            ForEach(shown) { module in
                Image(systemName: module.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DesignTokens.Chrome.textPrimary)
                    .frame(width: DesignTokens.Settings.dockSlot.width, height: DesignTokens.Settings.dockSlot.height)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DesignTokens.Chrome.surfaceStrong))
            }
            if !trailing { freeSlots(free) }
        }
        .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
    }

    private func freeSlots(_ count: Int) -> some View {
        ForEach(0..<max(0, count), id: \.self) { _ in
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DesignTokens.Chrome.surfaceStrong)
                .frame(width: DesignTokens.Settings.dockSlot.width, height: DesignTokens.Settings.dockSlot.height)
        }
    }
}

/// One app: its switch, and its place in the order. It can be dragged onto another row to take that row's place;
/// the arrows do the same a step at a time, for the keyboard and for VoiceOver.
private struct AppRow: View {
    let module: IslandTab
    let apps: ModuleSettings
    @State private var isDropTarget = false

    var body: some View {
        let index = apps.order.firstIndex(of: module) ?? 0
        let isOn = apps.isOn(module)
        HStack(spacing: 12) {
            AppIconTile(module: module)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title)
                Text(module.blurb).font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { apps.move(module, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
                .accessibilityLabel("Move \(module.title) up")
            Button { apps.move(module, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(index == apps.order.count - 1)
                .accessibilityLabel("Move \(module.title) down")
            SettingsSwitch(title: "Show \(module.title) in the notch", isOn: Binding(get: { isOn }, set: { apps.setOn(module, $0) }))
                .disabled(!apps.canSet(module, on: !isOn))
                .help(apps.canSet(module, on: !isOn) ? "" : isOn ? "At least one app stays on." : "The notch is full. Switch another app off first.")
        }
        .controlSize(.small)
        .padding(.vertical, DesignTokens.Settings.rowInset)
        .contentShape(Rectangle())
        .background(isDropTarget ? DesignTokens.Settings.field : .clear)
        .draggable(module.rawValue)
        .dropDestination(for: String.self) { names, _ in
            guard let dragged = names.first.flatMap(IslandTab.init(rawValue:)) else { return false }
            apps.move(dragged, to: index)
            return true
        } isTargeted: { isDropTarget = $0 }
        .accessibilityElement(children: .contain)
    }
}
