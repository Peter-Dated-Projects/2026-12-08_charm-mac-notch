import AppKit
import SwiftUI

struct ClipboardTabView: View {
    @Bindable var store: ClipboardStore
    @State private var isConfirmingClear = false

    /// Where macOS lists per-app clipboard access. Named in the copy because Island cannot deep-link to it.
    private static let settingsPath = "System Settings → Privacy & Security → Paste from Other Apps"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.status == .onboarding && store.totalCount == 0 {
                onboarding
            } else {
                searchField
                statusBar
                if let explanation = permissionExplanation {
                    Text(explanation)
                        .font(.system(size: 11))
                        .foregroundStyle(DesignTokens.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let errorMessage = store.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(DesignTokens.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if store.isEmpty { emptyState } else { list }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .task(id: store.query) { await store.reload() }
    }

    // MARK: Onboarding

    private var onboarding: some View {
        StatusMessage(
            symbol: "doc.on.clipboard",
            title: "Keep a clipboard history",
            message: "Island can remember the text and links you copy so you can find and reuse them. "
                + "History stays on this Mac and is never sent anywhere. "
                + "macOS will ask you to let Island read the clipboard; choose Always Allow for automatic history.",
            primary: StatusAction(title: "Turn On Clipboard History", identifier: "clipboard.enable") {
                store.enableCapture()
            }
        )
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.textTertiary)
                .accessibilityHidden(true)
            TextField("Search clipboard", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(DesignTokens.textPrimary)
                .accessibilityIdentifier("clipboard.search")
            if !store.query.isEmpty {
                IconButton(systemName: "xmark.circle.fill", label: "Clear search") { store.query = "" }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DesignTokens.surface))
    }

    // MARK: Status bar

    private var statusBar: some View {
        HStack(spacing: 6) {
            if isConfirmingClear {
                Text("Delete all \(store.totalCount) entries, including pinned?")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DesignTokens.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Cancel") { isConfirmingClear = false }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityIdentifier("clipboard.clear.cancel")
                Button("Delete All") {
                    isConfirmingClear = false
                    Task { await store.clearAll() }
                }
                .buttonStyle(PillButtonStyle(kind: .destructive))
                .accessibilityIdentifier("clipboard.clear.confirm")
            } else {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(statusTitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DesignTokens.textSecondary)
                    .accessibilityIdentifier("clipboard.status")
                Spacer(minLength: 4)
                statusAction
                if store.totalCount > 0 {
                    Button("Clear") { isConfirmingClear = true }
                        .buttonStyle(PillButtonStyle())
                        .accessibilityLabel("Clear history")
                        .accessibilityIdentifier("clipboard.clear")
                }
            }
        }
        .frame(height: 24)
    }

    @ViewBuilder private var statusAction: some View {
        switch store.status {
        case .capturing:
            Button("Pause") { store.pauseCapture() }
                .buttonStyle(PillButtonStyle())
                .accessibilityLabel("Pause capture")
                .accessibilityIdentifier("clipboard.pause")
        case .paused, .onboarding:
            Button("Resume") { store.enableCapture() }
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .accessibilityLabel("Resume capture")
                .accessibilityIdentifier("clipboard.resume")
        case .needsPermission:
            Button("Try Again") { store.retryPermission() }
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .accessibilityIdentifier("clipboard.retry")
        case .denied:
            Button("Open Settings") { Self.openPrivacySettings() }
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .accessibilityIdentifier("clipboard.settings")
        }
    }

    private var statusTitle: String {
        switch store.status {
        case .capturing: "Capturing"
        case .paused, .onboarding: "Capture paused"
        case .needsPermission: "Permission needed"
        case .denied: "Access denied"
        }
    }

    private var statusColor: Color {
        switch store.status {
        case .capturing: DesignTokens.accent
        case .paused, .onboarding: DesignTokens.textTertiary
        case .needsPermission, .denied: DesignTokens.warning
        }
    }

    private var permissionExplanation: String? {
        switch store.status {
        case .needsPermission:
            "macOS asked whether Island may read the clipboard and it wasn't allowed. Try again, or choose "
                + "Always Allow for Island in \(Self.settingsPath)."
        case .denied:
            "Island is set to Always Deny in \(Self.settingsPath). Nothing is being captured until you change it."
        default:
            nil
        }
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if !store.pinned.isEmpty {
                    sectionHeader("Pinned")
                    ForEach(store.pinned) { row(for: $0) }
                }
                if !store.recent.isEmpty {
                    sectionHeader("Recent")
                    ForEach(store.recent) { row(for: $0) }
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(DesignTokens.textTertiary)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(for item: ClipboardItem) -> some View {
        ClipboardRow(
            item: item,
            isCopied: store.copiedItemID == item.id,
            onCopy: { store.copy(item) },
            onTogglePin: { Task { await store.togglePin(item) } },
            onDelete: { Task { await store.delete(item) } }
        )
    }

    @ViewBuilder private var emptyState: some View {
        if !store.query.trimmingCharacters(in: .whitespaces).isEmpty {
            StatusMessage(symbol: "magnifyingglass", title: "No matches", message: "Nothing in your history contains “\(store.query)”.")
        } else {
            switch store.status {
            case .capturing:
                StatusMessage(symbol: "tray", title: "Nothing copied yet", message: "Copy some text or a link and it will appear here.")
            case .paused, .onboarding:
                StatusMessage(symbol: "pause.circle", title: "Capture is paused", message: "Resume to start saving what you copy.")
            case .needsPermission:
                StatusMessage(symbol: "hand.raised", title: "Island needs permission", message: "Allow the clipboard prompt to start building a history.", tint: DesignTokens.warning)
            case .denied:
                StatusMessage(symbol: "hand.raised.slash", title: "Clipboard access is off", message: "Change Island to Always Allow to keep a history.", tint: DesignTokens.warning)
            }
        }
    }

    private static func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// One history entry. Clicking the row copies it; the trailing buttons pin and delete.
private struct ClipboardRow: View {
    let item: ClipboardItem
    let isCopied: Bool
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onCopy) {
                HStack(spacing: 8) {
                    Image(systemName: item.contentType == .url ? "link" : "text.alignleft")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.contentType == .url ? DesignTokens.link : DesignTokens.textSecondary)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                    Text(item.preview)
                        .font(.system(size: 12.5))
                        .foregroundStyle(DesignTokens.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                    if isCopied {
                        Label("Copied", systemImage: "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.accent)
                            .accessibilityIdentifier("clipboard.copied")
                    } else {
                        Text(item.timeLabel(now: .now))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(DesignTokens.textTertiary)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Copy \(item.contentType == .url ? "link" : "text"): \(item.preview)")
            .accessibilityIdentifier("clipboard.row")

            IconButton(
                systemName: item.isPinned ? "pin.fill" : "pin",
                label: item.isPinned ? "Unpin" : "Pin",
                tint: item.isPinned ? DesignTokens.textPrimary : DesignTokens.textSecondary,
                action: onTogglePin
            )
            .accessibilityIdentifier(item.isPinned ? "clipboard.unpin" : "clipboard.pin")
            IconButton(systemName: "trash", label: "Delete", action: onDelete)
                .accessibilityIdentifier("clipboard.delete")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isHovered ? DesignTokens.surface : .clear))
        .onHover { isHovered = $0 }
    }
}
