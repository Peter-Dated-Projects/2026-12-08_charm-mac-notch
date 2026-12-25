import AppKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The GIFs pane: kept GIFs, newest first, in square cells, five to a row. Click one to copy it, or drag it out
/// into a message. Only tiles in the scroll viewport play previews. A dropped video shows its setup instead.
struct GIFsPane: View {
    let store: FilesStore
    var isDropTargeted = false
    var isActive = true
    @State private var visible: Set<ShelfItem.ID> = []

    var body: some View {
        if let draft = store.videoDraft {
            VideoGIFSetup(draft: draft, onCancel: store.discardVideoGIF, onKeep: { Task { await store.keepVideoGIF() } })
        } else {
            shelf
        }
    }

    private var shelf: some View {
        ShelfPane(
            store: store,
            isDropTargeted: isDropTargeted,
            noun: ("GIF", "GIFs"),
            identifier: "gifs",
            empty: ("photo.stack", "Drop GIFs here", "Drag GIFs onto the island to keep them, or a video to make one. Click one to copy it.")
        ) {
            ShelfScroll {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: DesignTokens.gifSpacing), count: DesignTokens.gifColumns),
                    spacing: DesignTokens.gifSpacing
                ) {
                    ForEach(store.items) { item in
                        GIFCell(item: item, isVisible: isActive && visible.contains(item.id), onRemove: { store.remove(item) })
                    }
                }
                .scrollTargetLayout()
            }
            // Observe the viewport as a whole. A lazy tile may leave layout without receiving a final callback.
            .onScrollTargetVisibilityChange(idType: ShelfItem.ID.self, threshold: 0.1) { ids in
                visible = Set(ids)
            }
        }
    }
}

/// One GIF, cropped to fill its square. Clicking copies it; dragging takes it out. Under the pointer it grows a
/// little inside its frame and dips when pressed. Remove sits in the corner while the pointer or keyboard focus is
/// on the cell, including on Remove itself, and Show in Finder and Remove are in its menu and its accessibility
/// actions too.
private struct GIFCell: View {
    private enum Control { case copy, remove }

    let item: ShelfItem
    let isVisible: Bool
    let onRemove: () -> Void
    @State private var isHovered = false
    @State private var isCopied = false
    @FocusState private var focus: Control?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsRemove: Bool { (isHovered || focus != nil) && !isCopied }
    private var isHighlighted: Bool { isHovered || focus == .copy }
    private var isPlaying: Bool { isVisible && !reduceMotion }

    var body: some View {
        Button(action: copy) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Color.clear
                        .overlay {
                            GIFTileArtwork(item: item, isPlaying: isPlaying)
                                .transaction { $0.animation = nil }
                        }
                        .scaleEffect(isHovered && !reduceMotion ? DesignTokens.hoverZoom : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .overlay {
                    if isCopied {
                        ZStack {
                            DesignTokens.scrim
                            Image(systemName: "checkmark")
                                .font(.system(size: DesignTokens.confirmGlyph, weight: .bold))
                                .foregroundStyle(DesignTokens.accent)
                        }
                        .transition(.opacity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                        .strokeBorder(isHighlighted ? DesignTokens.textSecondary : DesignTokens.hairline, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .focused($focus, equals: .copy)
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .overlay(alignment: .topTrailing) {
            IconButton(systemName: "xmark", label: "Remove", tint: DesignTokens.textPrimary, size: 18, glyphSize: 8, action: onRemove)
                .background(Circle().fill(DesignTokens.scrim))
                .focused($focus, equals: .remove)
                .padding(3)
                .opacity(showsRemove ? 1 : 0)
                .accessibilityIdentifier("gifs.remove")
        }
        .contextMenu {
            Button("Copy", action: copy)
            Button("Show in Finder", action: reveal)
            Divider()
            Button("Remove", action: onRemove)
        }
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: showsRemove)
        .animation(DesignTokens.quick, value: isHovered)
        .animation(DesignTokens.quick, value: isCopied)
        .help(item.name)
        .accessibilityLabel("Copy \(item.name)")
        .accessibilityValue(isCopied ? "Copied" : "")
        .accessibilityAction(named: "Show in Finder", reveal)
        .accessibilityAction(named: "Remove", onRemove)
        .accessibilityIdentifier("gifs.cell")
    }

    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    private func copy() {
        GIFClipboard.write(item.url, to: .general)
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            isCopied = false
        }
    }
}

enum GIFClipboard {
    /// Puts a GIF on `pasteboard` both as the file, which chat and mail apps attach and keep animated, and as GIF
    /// data, for apps that paste images rather than files. The app passes the clipboard; tests pass their own.
    static func write(_ url: URL, to pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        if let data = try? Data(contentsOf: url) {
            item.setData(data, forType: NSPasteboard.PasteboardType(UTType.gif.identifier))
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }
}

/// Keep the thumbnail displayed while the decoder is starting up. Only the active fallback loads an NSImage.
private struct GIFTileArtwork: View {
    let item: ShelfItem
    let isPlaying: Bool
    @State private var animation: NSImage?

    private var usesGIFPlayback: Bool { isPlaying && item.previewURL == nil }

    var body: some View {
        Group {
            if usesGIFPlayback, let animation, animation.size.width > 0, animation.size.height > 0 {
                // Never show the still underneath transparent frames.
                AnimatedImageView(image: animation)
                    .aspectRatio(animation.size.width / animation.size.height, contentMode: .fill)
            } else {
                GIFThumbnail(url: item.url)
                    .overlay {
                        if isPlaying, let preview = item.previewURL {
                            GIFLoopView(url: preview).id(preview)
                        }
                    }
            }
        }
        .task(id: usesGIFPlayback) {
            guard usesGIFPlayback else {
                animation = nil
                return
            }
            let url = item.url
            let image = await Task.detached(priority: .utility) { NSImage(contentsOf: url) }.value
            if !Task.isCancelled { animation = image }
        }
    }
}

/// Idle tiles decode only a downsampled first frame, off the main actor. Cache stills, not full animations.
private struct GIFThumbnail: View {
    let url: URL
    @State private var still: CGImage?

    var body: some View {
        Group {
            if let still {
                Image(decorative: still, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(DesignTokens.glyph)
            }
        }
        .task(id: url) {
            let image = await GIFThumbnailCache.image(for: url)
            if !Task.isCancelled { still = image }
        }
    }
}

@MainActor
private enum GIFThumbnailCache {
    private static let cache: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.countLimit = 96
        return cache
    }()

    static func image(for url: URL) async -> CGImage? {
        if let image = cache.object(forKey: url as NSURL) { return image }
        let image = await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: GIFVideoPreview.pixels,
            ] as CFDictionary)
        }.value
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
}

/// The native player and decoder live only while a tile is in the viewport.
private struct GIFLoopView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        view.playerLayer.isHidden = true
        view.playerLayer.player = view.player
        view.playerLayer.videoGravity = .resizeAspectFill
        view.layer?.addSublayer(view.playerLayer)
        view.readiness = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak view] _, _ in
            Task { @MainActor in
                guard let view else { return }
                view.playerLayer.isHidden = !view.playerLayer.isReadyForDisplay
            }
        }
        view.loop = AVPlayerLooper(player: view.player, templateItem: AVPlayerItem(url: url))
        view.player.isMuted = true
        view.player.play()
        return view
    }

    func updateNSView(_ view: PreviewView, context: Context) {}

    static func dismantleNSView(_ view: PreviewView, coordinator: ()) {
        view.readiness?.invalidate()
        view.player.pause()
        view.loop?.disableLooping()
        view.player.removeAllItems()
        view.playerLayer.player = nil
    }

    final class PreviewView: NSView {
        let player = AVQueuePlayer()
        let playerLayer = AVPlayerLayer()
        var loop: AVPlayerLooper?
        var readiness: NSKeyValueObservation?

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct AnimatedImageView: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> PassThroughImageView {
        let view = PassThroughImageView()
        view.imageScaling = .scaleAxesIndependently
        view.animates = true
        view.isEditable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = image
        return view
    }

    func updateNSView(_ view: PassThroughImageView, context: Context) {
        if view.image !== image { view.image = image }
    }
}

/// Leaves clicks and drags to the SwiftUI button around it.
final class PassThroughImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }
}
