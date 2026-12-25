import AppKit
import SwiftUI

/// The Files pane: kept files, newest first, in a list.
struct FilesPane: View {
    let store: FilesStore
    var isDropTargeted = false

    var body: some View {
        ShelfPane(
            store: store,
            isDropTargeted: isDropTargeted,
            noun: ("file", "files"),
            identifier: "files",
            empty: ("tray.and.arrow.down", "Drop files here", "Drag files onto the island to keep them here, then drag them out whenever you need them.")
        ) {
            ShelfScroll {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(store.items) { item in
                        FileRow(item: item, onRemove: { store.remove(item) })
                    }
                }
            }
        }
    }
}

/// What a shelf pane shares, whatever it lays its items out in: a notice for errors, an empty state, and a footer
/// to add more or clear them all. Items arrive by being dropped anywhere on the island (`IslandRootView` takes the
/// drop); `isDropTargeted` outlines the pane while one is on its way.
struct ShelfPane<Content: View>: View {
    let store: FilesStore
    var isDropTargeted = false
    let noun: (one: String, many: String)
    /// Prefix for accessibility identifiers, such as "files".
    let identifier: String
    let empty: (symbol: String, title: String, message: String)
    @ViewBuilder let content: () -> Content
    @State private var isConfirmingClear = false

    private static var inset: CGFloat { DesignTokens.contentInset }

    var body: some View {
        VStack(spacing: 0) {
            if let errorMessage = store.errorMessage { notice(errorMessage) }
            if store.items.isEmpty {
                emptyState
            } else {
                content()
                footer
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous)
                    .strokeBorder(DesignTokens.textSecondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .background(RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous).fill(DesignTokens.surface))
                    .padding(.horizontal, Self.inset)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(DesignTokens.quick, value: isDropTargeted)
        .onAppear(perform: store.reload)
    }

    private var emptyState: some View {
        StatusMessage(
            symbol: empty.symbol,
            title: empty.title,
            message: empty.message,
            showsProgress: store.isAdding,
            primary: StatusAction(title: "Add \(noun.many.capitalizedFirst)…", identifier: "\(identifier).add", action: chooseFiles)
        )
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: DesignTokens.noticeGlyph, weight: .semibold))
                .foregroundStyle(DesignTokens.danger)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .font(.islandCaption)
                .foregroundStyle(DesignTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            IconButton(systemName: "xmark", label: "Dismiss", size: 20, glyphSize: 9, action: store.dismissError)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityIdentifier("\(identifier).notice.dismiss")
        }
        .padding(.leading, 10)
        .padding(.vertical, 6)
        .padding(.trailing, 4)
        .background(RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous).fill(DesignTokens.surface))
        .padding(.horizontal, Self.inset)
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            if isConfirmingClear {
                Text("Remove all \(store.items.count) \(store.items.count == 1 ? noun.one : noun.many)?")
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Cancel") { isConfirmingClear = false }
                    .buttonStyle(PillButtonStyle(kind: .quiet))
                    .accessibilityIdentifier("\(identifier).clear.cancel")
                Button("Remove All") {
                    isConfirmingClear = false
                    store.clearAll()
                }
                .buttonStyle(PillButtonStyle(kind: .destructive))
                .accessibilityIdentifier("\(identifier).clear.confirm")
            } else {
                Text(summary)
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textSecondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("\(identifier).summary")
                Spacer(minLength: 4)
                Button("Clear") { isConfirmingClear = true }
                    .buttonStyle(PillButtonStyle(kind: .quiet))
                    .accessibilityLabel("Remove all \(noun.many)")
                    .accessibilityIdentifier("\(identifier).clear")
                Button("Add…", action: chooseFiles)
                    .buttonStyle(PillButtonStyle(kind: .prominent))
                    .accessibilityLabel("Add \(noun.many)")
                    .accessibilityIdentifier("\(identifier).add")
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

    private var summary: String {
        if store.isAdding { return "Adding…" }
        let count = store.items.count == 1 ? "1 \(noun.one)" : "\(store.items.count) \(noun.many)"
        return "\(count) · \(ByteCountFormatter.string(fromByteCount: store.totalSize, countStyle: .file))"
    }

    /// The keyboard's way in, since dropping needs a pointer. Charm Notch is never the active app, so it steps
    /// forward for the open panel; the island closes behind it as it loses focus.
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = store.accepts.isEmpty
        if !store.accepts.isEmpty { panel.allowedContentTypes = store.accepts + (store.makesGIFsFromVideos ? [.movie] : []) }
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        Task { await store.add(urls) }
    }
}

/// A pane's scrolling items. They dissolve into the footer instead of being cut by it, which also says there is
/// more below.
struct ShelfScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            content()
                .padding(.horizontal, DesignTokens.contentInset)
                .padding(.top, 4)
                .padding(.bottom, 14)
        }
        .scrollIndicators(.never)
        .mask(
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

extension String {
    /// "files" to "Files", leaving "GIFs" as it is.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// One kept file. Clicking opens it and dragging takes a copy out. Its size sits at the trailing edge until the
/// pointer or keyboard focus is on the row, when Show in Finder, Copy and Remove take that place.
///
/// SwiftUI drops a fully transparent view from the accessibility tree, so while the buttons are hidden the row
/// itself offers them as accessibility actions. Dragging is the one pointer-only gesture, and Copy stands in for it.
private struct FileRow: View {
    private enum Control { case open, reveal, copy, remove }

    let item: ShelfItem
    let onRemove: () -> Void
    @State private var isHovered = false
    @State private var isCopied = false
    @FocusState private var focus: Control?

    private var showsActions: Bool { (isHovered || focus != nil) && !isCopied }
    /// A linked original on a disk that has been unplugged.
    private var isMissing: Bool { item.isLinked && !FileManager.default.fileExists(atPath: item.url.path) }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable()
                        .frame(width: DesignTokens.fileIcon, height: DesignTokens.fileIcon)
                        .overlay(alignment: .bottomTrailing) {
                            if item.isLinked {
                                Image(systemName: "arrow.up.forward.square.fill")
                                    .font(.system(size: DesignTokens.badgeGlyph, weight: .bold))
                                    .foregroundStyle(DesignTokens.textPrimary, DesignTokens.background)
                                    .offset(x: 3, y: 3)
                            }
                        }
                        .accessibilityHidden(true)
                    Text(item.name)
                        .font(.islandBody)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .lineLimit(1)
                        // A file is recognised by both its start and its extension, so it loses the middle.
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .open)
            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
            .accessibilityLabel("Open \(item.name)")
            .accessibilityValue(item.isLinked ? (isMissing ? "Linked, disk not connected" : "Linked") : "")
            .accessibilityAction(named: "Show in Finder", reveal)
            .accessibilityAction(named: "Copy", copy)
            .accessibilityAction(named: "Remove", onRemove)
            .accessibilityIdentifier("files.row")

            ZStack(alignment: .trailing) {
                detail
                    .padding(.trailing, 6)
                    .opacity(showsActions ? 0 : 1)
                HStack(spacing: 0) {
                    IconButton(systemName: "magnifyingglass", label: "Show in Finder", action: reveal)
                        .focused($focus, equals: .reveal)
                        .accessibilityIdentifier("files.reveal")
                    IconButton(systemName: "doc.on.doc", label: "Copy", action: copy)
                        .focused($focus, equals: .copy)
                        .accessibilityIdentifier("files.copy")
                    IconButton(systemName: "xmark", label: "Remove", action: onRemove)
                        .focused($focus, equals: .remove)
                        .accessibilityIdentifier("files.remove")
                }
                .opacity(showsActions ? 1 : 0)
            }
        }
        .padding(.leading, 8)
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
        } else {
            Text(isMissing ? "Not connected" : item.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Folder")
                .font(.islandCaption)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.textTertiary)
        }
    }

    private func open() {
        NSWorkspace.shared.open(item.url)
    }

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    /// Puts the file itself on the clipboard, so it can be pasted into Finder, Mail or a chat.
    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item.url as NSURL])
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }
}
