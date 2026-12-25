import SwiftUI

/// What the settings window says about each app, beside its name.
extension IslandTab {
    var symbol: String {
        switch self {
        case .files: "tray"
        case .timer: "timer"
        case .voice: "mic"
        case .spotify: "music.note"
        case .weather: "cloud.sun"
        case .calendar: "calendar"
        case .chat: "bubble.left"
        }
    }

    /// One line on what the app is for.
    var blurb: String {
        switch self {
        case .files: "A shelf for files and GIFs"
        case .timer: "A countdown that lives in the notch"
        case .voice: "Voice notes, transcribed on your Mac"
        case .spotify: "Playback, your playlist and queue, and the bars that move with the music"
        case .weather: "Now, the next hours and the week ahead"
        case .calendar: "What's coming up in the next one to three days"
        case .chat: "Ask Claude, with your own API key"
        }
    }
}

/// A page's frame: its title, one line under it, then its cards.
struct SettingsPageLayout<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 4)
            content
        }
    }
}

/// A rounded group of rows, with a line between each two.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle().fill(DesignTokens.Settings.line).frame(height: 1)
                    }
                    row
                }
            }
        }
        .padding(.horizontal, DesignTokens.Settings.cardInset)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Settings.cardRadius, style: .continuous).fill(DesignTokens.Settings.card))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Settings.cardRadius, style: .continuous).strokeBorder(DesignTokens.Settings.line))
    }
}

/// One setting: what it is on the left, with a line of explanation under it if it needs one, and its control on
/// the right. The control carries the title as its own label, so it is read out with it.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, DesignTokens.Settings.rowInset)
        .frame(minHeight: 42)
    }
}

extension SettingsRow where Control == SettingsSwitch {
    /// A row that is a switch.
    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.init(title: title, detail: detail) { SettingsSwitch(title: title, isOn: isOn) }
    }
}

/// A switch that is read out with its row's title, without showing it twice.
struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
    }
}

/// Explanation that belongs to no single row: inside a card it is a row of text, outside one a line under it.
struct SettingsNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, DesignTokens.Settings.rowInset)
    }
}

/// An app's symbol on a rounded tile.
struct AppIconTile: View {
    let module: IslandTab

    var body: some View {
        Image(systemName: module.symbol)
            .font(.system(size: 14, weight: .medium))
            .frame(width: DesignTokens.Settings.iconTile, height: DesignTokens.Settings.iconTile)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DesignTokens.Settings.field))
            .accessibilityHidden(true)
    }
}
