import Observation
import SwiftUI

/// A page of the settings window.
enum SettingsPage: Hashable {
    /// Which apps are in the notch, and in what order.
    case apps
    /// The island's theme.
    case appearance
    case general
    /// One app's own settings.
    case app(IslandTab)
}

/// Which page the settings window shows. It lives outside the view so the island can open Settings on a page.
@MainActor
@Observable
final class SettingsNavigation {
    var page: SettingsPage = .apps
}

/// The settings window: a sidebar of pages and, beside it, the page on show.
///
/// It follows macOS light and dark. The island's theme never reaches it.
struct SettingsView: View {
    let environment: AppEnvironment
    let navigation: SettingsNavigation

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(apps: environment.apps, navigation: navigation)
            ScrollView {
                page
                    .padding(DesignTokens.Settings.pagePadding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(DesignTokens.Settings.background)
        }
        .frame(minWidth: DesignTokens.Settings.minimumSize.width, minHeight: DesignTokens.Settings.minimumSize.height)
        // The sidebar runs up under the window's buttons; there is no title bar to keep clear of.
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder private var page: some View {
        switch navigation.page {
        case .apps: AppsPage(apps: environment.apps)
        case .appearance: AppearancePage(theme: environment.theme)
        case .general: GeneralPage(environment: environment)
        case .app(let module): AppPage(module: module, environment: environment)
        }
    }
}

/// The pages, down the window's left side: the three about Charm Notch as a whole, then one for each app in the
/// dock's order. An app that is switched off is listed dimmed.
private struct SettingsSidebar: View {
    let apps: ModuleSettings
    let navigation: SettingsNavigation

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            item(.apps, title: "Apps", symbol: "square.grid.2x2")
            item(.appearance, title: "Appearance", symbol: "circle.lefthalf.filled")
            item(.general, title: "General", symbol: "gearshape")
            Text("Apps")
                .font(.caption.weight(.medium))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
                .padding(.horizontal, DesignTokens.Settings.rowInset)
                .padding(.top, 14)
                .padding(.bottom, 4)
                .accessibilityAddTraits(.isHeader)
            ForEach(apps.order) { module in
                item(.app(module), title: module.title, symbol: module.symbol, isDimmed: !apps.isOn(module))
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, DesignTokens.Settings.sidebarTop)
        .padding(.bottom, 12)
        .frame(width: DesignTokens.Settings.sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(DesignTokens.Settings.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(DesignTokens.Settings.line).frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
    }

    private func item(_ page: SettingsPage, title: String, symbol: String, isDimmed: Bool = false) -> some View {
        SidebarItem(title: title, symbol: symbol, isSelected: navigation.page == page, isDimmed: isDimmed) {
            navigation.page = page
        }
    }
}

private struct SidebarItem: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    let isDimmed: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol).frame(width: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, DesignTokens.Settings.rowInset)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Settings.itemRadius, style: .continuous)
                    .fill(isSelected ? DesignTokens.Settings.selection : isHovered ? DesignTokens.Settings.field : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isDimmed && !isSelected ? .secondary : .primary)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isDimmed ? "Off" : "")
    }
}
