import SwiftUI

/// Settings → Appearance: the island's theme, and whether its light or dark version is on show.
///
/// Only the island is themed. This window follows macOS.
struct AppearancePage: View {
    let theme: ThemeStore

    var body: some View {
        SettingsPageLayout(
            title: "Appearance",
            subtitle: "The header stays black in every theme, so the island always joins the notch. The theme starts below it."
        ) {
            SettingsCard {
                SettingsRow(title: "Mode", detail: "Every theme has a light and a dark version. System follows macOS.") {
                    Picker("Mode", selection: Binding(get: { theme.mode }, set: theme.setMode)) {
                        ForEach(ThemeStore.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }
            SettingsCard {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: DesignTokens.Settings.themeChip.width), spacing: 12)], spacing: 14) {
                    ForEach(IslandTheme.all) { item in
                        ThemeChip(theme: item, isDark: theme.isDark, isSelected: item.id == theme.theme.id) { theme.select(item) }
                    }
                }
                .padding(.vertical, DesignTokens.Settings.cardInset)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Theme")
            }
        }
    }
}

/// One theme as the notch alone: black at the top, turning into the theme. Held still, so that many of them don't
/// all move at once.
private struct ThemeChip: View {
    let theme: IslandTheme
    let isDark: Bool
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 12, bottomTrailingRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 5) {
                ThemeBackdrop(variant: theme.variant(dark: isDark), meltHeight: DesignTokens.Settings.themeChipMelt, isAnimating: false)
                    .padding(.top, DesignTokens.Settings.themeChipHeader)
                    .frame(height: DesignTokens.Settings.themeChip.height)
                    .frame(maxWidth: .infinity)
                    .background(DesignTokens.Chrome.background)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(DesignTokens.Settings.line))
                    .padding(3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .opacity(isSelected ? 1 : 0)
                    )
                Text(theme.name)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
