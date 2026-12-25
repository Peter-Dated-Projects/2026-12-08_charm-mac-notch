import AppKit
import SwiftUI

/// A video dropped on the GIFs shelf: the GIF it makes, playing, beside the size to fit and the frame rate. Every
/// change makes the GIF again, so what plays is what Add GIF keeps.
struct VideoGIFSetup: View {
    let draft: VideoGIFDraft
    let onCancel: () -> Void
    let onKeep: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var gif: VideoGIF? {
        if case .ready(let gif) = draft.state { gif } else { nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    preview
                    Text(result)
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.textSecondary)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 2)
                        .accessibilityIdentifier("gifs.video.result")
                }
                .frame(width: DesignTokens.videoGIFPreview.width)
                VStack(alignment: .leading, spacing: 2) {
                    heading("Quality")
                    ForEach(VideoGIFQuality.allCases) { quality in
                        QualityRow(quality: quality, isSelected: draft.quality == quality) { draft.quality = quality }
                    }
                    heading("Frame rate")
                        .padding(.top, 8)
                    HStack(spacing: 4) {
                        ForEach(VideoGIFEncoder.frameRates, id: \.self) { fps in
                            let isCurrent = draft.fps == fps
                            Button("\(fps) fps") { draft.fps = fps }
                                .buttonStyle(PillButtonStyle(kind: isCurrent ? .normal : .quiet))
                                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                                .accessibilityIdentifier("gifs.video.fps.\(fps)")
                        }
                    }
                }
            }
            .padding(.horizontal, DesignTokens.contentInset)
            .padding(.top, 6)
            .frame(maxHeight: .infinity, alignment: .top)
            footer
        }
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                .fill(DesignTokens.surface)
            switch draft.state {
            case .ready(let gif):
                AnimatedGIF(url: gif.url, animates: !reduceMotion)
            case .working:
                if let poster = draft.poster {
                    Image(decorative: poster, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .opacity(0.4)
                }
                ProgressView().controlSize(.small)
            case .failed(let message):
                Text(message)
                    .font(.islandCaption)
                    .foregroundStyle(DesignTokens.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(10)
            }
        }
        .frame(width: DesignTokens.videoGIFPreview.width, height: DesignTokens.videoGIFPreview.height)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel("Preview")
        .accessibilityValue(result)
    }

    /// "320 × 180 · 4 s · 482 KB", and when the GIF is only the start of the video, how much of it.
    private var result: String {
        switch draft.state {
        case .working: return "Making the GIF…"
        case .failed: return " "
        case .ready(let gif):
            let line = "\(gif.width) × \(gif.height) · \(Self.seconds(gif.seconds)) · \(ByteCountFormatter.string(fromByteCount: Int64(gif.bytes), countStyle: .file))"
            return gif.isShortened ? line + "\nThe first \(Self.seconds(gif.seconds)) of \(Self.seconds(gif.videoSeconds))" : line
        }
    }

    private static func seconds(_ value: Double) -> String {
        value < 10 && value.rounded() != value ? String(format: "%.1f s", value) : "\(Int(value.rounded())) s"
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.islandCaption.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(DesignTokens.textTertiary)
            .padding(.leading, 10)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text(draft.video.lastPathComponent)
                .font(.islandLabel)
                .foregroundStyle(DesignTokens.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Button("Cancel", action: onCancel)
                .buttonStyle(PillButtonStyle(kind: .quiet))
                .accessibilityIdentifier("gifs.video.cancel")
            Button("Add GIF", action: onKeep)
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .disabled(gif == nil)
                .opacity(gif == nil ? 0.5 : 1)
                .accessibilityIdentifier("gifs.video.add")
        }
        // The same footer as the shelf's, so the buttons stay where Clear and Add… were.
        .padding(.leading, DesignTokens.contentInset + 10)
        .padding(.trailing, DesignTokens.contentInset)
        .frame(height: 40)
        .overlay(alignment: .top) {
            Rectangle().fill(DesignTokens.hairline).frame(height: 1).padding(.horizontal, DesignTokens.contentInset)
        }
    }
}

/// One size to fit: its name, and the size it stays under.
private struct QualityRow: View {
    let quality: VideoGIFQuality
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(quality.title)
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textPrimary)
                Spacer(minLength: 6)
                Text(quality.limit)
                    .font(.islandCaption)
                    .foregroundStyle(DesignTokens.textSecondary)
                    .monospacedDigit()
            }
            .padding(.horizontal, 10)
            .frame(height: DesignTokens.videoGIFRow)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                    .fill(isSelected ? DesignTokens.surfaceStrong : isHovered ? DesignTokens.surface : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
        .accessibilityLabel("\(quality.title), \(quality.limit.lowercased())")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("gifs.video.quality.\(quality.rawValue)")
    }
}

/// A GIF playing in an image view, which AppKit animates on its own. Held on its first frame with Reduce Motion.
private struct AnimatedGIF: NSViewRepresentable {
    let url: URL
    let animates: Bool

    final class Coordinator {
        var url: URL?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            view.image = NSImage(contentsOf: url)
        }
        view.animates = animates
    }
}
