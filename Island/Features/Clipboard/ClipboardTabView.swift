import AppKit
import SwiftUI

/// Search on top, history in the middle, capture status and its controls in a footer.
struct ClipboardTabView: View {
    @Bindable var store: ClipboardStore
    @State private var isConfirmingClear = false

    /// Where macOS lists per-app clipboard access. Named in the copy because Island cannot deep-link to it.
    private static let settingsPath = "System Settings → Privacy & Security → Paste from Other Apps"
    private static let inset = DesignTokens.contentInset

    var body: some View {
        Group {
            if store.status == .onboarding && store.totalCount == 0 {
                onboarding
            } else {
                VStack(spacing: 0) {
                    searchField
                        .padding(.horizontal, Self.inset)
                        .padding(.top, 4)
                    notices
                    if store.isEmpty { emptyState } else { list }
                    footer
                }
            }
        }
        .task(id: store.query) { await store.reload() }
    }

    // MARK: Onboarding

    private var onboarding: some View {
        StatusMessage(
            symbol: "doc.on.clipboard",
            title: "Keep a clipboard history",
            message: "Island keeps the text and links you copy, on this Mac only. "
                + "When macOS asks, choose Always Allow so it can capture automatically.",
            primary: StatusAction(title: "Turn On Clipboard History", identifier: "clipboard.enable") {
                store.enableCapture()
            }
        )
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.glyph)
                .frame(width: 14)
                .accessibilityHidden(true)
            TextField("Search clipboard", text: $store.query)
                .textFieldStyle(.plain)
                .font(.islandBody)
                .foregroundStyle(DesignTokens.textPrimary)
                // The caret would otherwise take the system accent colour, the one colour here that isn't ours.
                .tint(DesignTokens.textPrimary)
                .accessibilityIdentifier("clipboard.search")
            if !store.query.isEmpty {
                IconButton(systemName: "xmark", label: "Clear search", size: 20, glyphSize: 9) { store.query = "" }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous).fill(DesignTokens.surface))
    }

    // MARK: Notices

    /// Why nothing is being captured, and any storage error. Shown above the history, which stays usable.
    @ViewBuilder private var notices: some View {
        if let explanation = permissionExplanation {
            notice(explanation, symbol: "hand.raised.fill", tint: DesignTokens.warning)
        }
        if let errorMessage = store.errorMessage {
            notice(errorMessage, symbol: "exclamationmark.triangle.fill", tint: DesignTokens.danger)
        }
    }

    private func notice(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(.islandCaption)
                .foregroundStyle(DesignTokens.textSecondary)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous).fill(DesignTokens.surface))
        .padding(.horizontal, Self.inset)
        .padding(.top, 8)
    }

    private var permissionExplanation: String? {
        switch store.status {
        case .needsPermission:
            "macOS asked whether Island may read the clipboard and it wasn't allowed. Try again, or choose "
                + "Always Allow for Island in \(Self.settingsPath)."
        case .denied:
            "Island is set to Always Deny in \(Self.settingsPath). Nothing is captured until you change it."
        default:
            nil
        }
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                // One list, so pinning a row moves it rather than destroying it in one list and creating it in
                // another. With two lists the moved row kept announcing its old pinned state to assistive technology.
                ForEach(store.pinned + store.recent) { item in
                    if item.id == store.pinned.first?.id { sectionHeader("Pinned") }
                    if item.id == store.recent.first?.id { sectionHeader("Recent") }
                    row(for: item)
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.bottom, 14)
        }
        .scrollIndicators(.never)
        // Entries dissolve into the footer instead of being cut by it, which also says there is more below.
        .mask(
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.islandMicro)
            .tracking(0.7)
            .foregroundStyle(DesignTokens.textTertiary)
            .padding(.leading, 10)
            .padding(.top, 10)
            .padding(.bottom, 3)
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

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 4) {
            if isConfirmingClear {
                Text("Delete all \(store.totalCount) entries, including pinned?")
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Cancel") { isConfirmingClear = false }
                    .buttonStyle(PillButtonStyle(kind: .quiet))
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
                    .padding(.trailing, 4)
                    .accessibilityHidden(true)
                Text(statusTitle)
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textSecondary)
                    .accessibilityIdentifier("clipboard.status")
                Spacer(minLength: 4)
                if store.totalCount > 0 {
                    Button("Clear") { isConfirmingClear = true }
                        .buttonStyle(PillButtonStyle(kind: .quiet))
                        .accessibilityLabel("Clear history")
                        .accessibilityIdentifier("clipboard.clear")
                }
                statusAction
            }
        }
        // The text sits on the content line; the buttons' own padding brings their edges to the surface line.
        .padding(.leading, Self.inset + 10)
        .padding(.trailing, Self.inset)
        .frame(height: 40)
        .overlay(alignment: .top) {
            Rectangle().fill(DesignTokens.hairline).frame(height: 1).padding(.horizontal, Self.inset)
        }
    }

    @ViewBuilder private var statusAction: some View {
        switch store.status {
        case .capturing:
            Button("Pause") { store.pauseCapture() }
                .buttonStyle(PillButtonStyle(kind: .quiet))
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
        case .paused, .onboarding: DesignTokens.glyph
        case .needsPermission, .denied: DesignTokens.warning
        }
    }

    private static func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// One history entry. Clicking the row copies it. Its age sits at the trailing edge until the pointer or
/// keyboard focus is on the row, when the pin and delete buttons take that place.
///
/// SwiftUI drops a fully transparent view from the accessibility tree, so while the buttons are hidden the row
/// itself offers Pin and Delete as accessibility actions. Nothing is reachable by pointer only.
private struct ClipboardRow: View {
    private enum Control { case copy, pin, delete }

    let item: ClipboardItem
    let isCopied: Bool
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    @State private var isHovered = false
    @FocusState private var focus: Control?

    private var isLink: Bool { item.contentType == .url }
    private var showsActions: Bool { (isHovered || focus != nil) && !isCopied }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onCopy) {
                HStack(spacing: 10) {
                    Image(systemName: isLink ? "link" : "text.alignleft")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(DesignTokens.glyph)
                        .frame(width: 14)
                        .accessibilityHidden(true)
                    Text(item.preview)
                        .font(.islandBody)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .lineLimit(1)
                        // A link is recognised by both its host and its ending, so it loses the middle instead.
                        .truncationMode(isLink ? .middle : .tail)
                    Spacer(minLength: 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .copy)
            .accessibilityLabel("Copy \(isLink ? "link" : "text"): \(item.preview)")
            .accessibilityValue(item.isPinned ? "Pinned" : "")
            .accessibilityAction(named: item.isPinned ? "Unpin" : "Pin", onTogglePin)
            .accessibilityAction(named: "Delete", onDelete)
            .accessibilityIdentifier("clipboard.row")

            ZStack(alignment: .trailing) {
                detail
                    .padding(.trailing, 6)
                    .opacity(showsActions ? 0 : 1)
                HStack(spacing: 0) {
                    IconButton(
                        systemName: item.isPinned ? "pin.fill" : "pin",
                        label: item.isPinned ? "Unpin" : "Pin",
                        tint: item.isPinned ? DesignTokens.textPrimary : DesignTokens.textSecondary,
                        action: onTogglePin
                    )
                    .focused($focus, equals: .pin)
                    .accessibilityIdentifier(item.isPinned ? "clipboard.unpin" : "clipboard.pin")
                    IconButton(systemName: "trash", label: "Delete", action: onDelete)
                        .focused($focus, equals: .delete)
                        .accessibilityIdentifier("clipboard.delete")
                }
                .opacity(showsActions ? 1 : 0)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                .fill(isHovered || isCopied ? DesignTokens.surface : .clear)
        )
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: showsActions)
        .animation(DesignTokens.quick, value: isCopied)
    }

    @ViewBuilder private var detail: some View {
        if isCopied {
            Label("Copied", systemImage: "checkmark")
                .font(.islandLabel)
                .foregroundStyle(DesignTokens.accent)
                .accessibilityIdentifier("clipboard.copied")
        } else {
            Text(item.timeLabel(now: .now))
                .font(.islandCaption)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.textTertiary)
        }
    }
}
