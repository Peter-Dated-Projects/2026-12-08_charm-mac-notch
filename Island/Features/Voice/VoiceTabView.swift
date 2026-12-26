import AppKit
import Carbon.HIToolbox
import SwiftUI
import VoiceGlowKit

/// The Voice module: record a note, and read and copy what was said.
///
/// While recording, the island stays open on this tab (`IslandState.holdsOpen`) and the glow rises along its
/// bottom edge with the voice (`VoiceInputGlow`, drawn by `IslandRootView` so it follows the island's shape).
struct VoiceTabView: View {
    let store: VoiceNotesStore
    @State private var recordHold: VoiceRecordHold?

    var body: some View {
        content.onDisappear { recordHold?.release() }
    }

    @ViewBuilder private var content: some View {
        switch store.model {
        case .missing:
            StatusMessage(
                symbol: "waveform",
                title: "Voice notes",
                message: "Speak and Charm Notch writes it down, on this Mac. The speech model is a one-time \(Self.downloadSize) download from Hugging Face.",
                primary: StatusAction(title: "Download Model", identifier: "voice.download", action: store.installModel)
            )
        case .downloading(let fraction):
            StatusMessage(
                symbol: "arrow.down.circle",
                title: "Downloading the speech model",
                message: "\(Int(fraction * 100))% of \(Self.downloadSize)",
                showsProgress: true,
                secondary: StatusAction(title: "Cancel", identifier: "voice.cancelDownload", action: store.cancelInstall)
            )
        case .failed(let message):
            StatusMessage(
                symbol: "exclamationmark.triangle.fill",
                title: "The download stopped",
                message: message,
                tint: DesignTokens.warning,
                primary: StatusAction(title: "Try Again", identifier: "voice.download", action: store.installModel)
            )
        case .ready:
            ready
        }
    }

    @ViewBuilder private var ready: some View {
        switch store.phase {
        case .recording(let since):
            RecordingView(store: store, since: since)
        case .transcribing:
            TranscribingView(store: store)
        case .starting:
            StatusMessage(symbol: "mic.fill", title: "Opening the microphone", message: "Speak once the timer starts.")
        case .idle:
            if store.problem == .microphoneDenied {
                StatusMessage(
                    symbol: "mic.slash.fill",
                    title: "Microphone access is off",
                    message: "Allow Charm Notch in System Settings › Privacy & Security › Microphone, then record again.",
                    tint: DesignTokens.warning,
                    primary: StatusAction(title: "Open Settings", identifier: "voice.openSettings", action: Self.openMicrophoneSettings),
                    secondary: StatusAction(title: "Not Now", identifier: "voice.dismiss", action: store.dismissProblem)
                )
            } else {
                NotesList(store: store, problem: problemText, record: record)
            }
        }
    }

    private var problemText: String? {
        switch store.problem {
        case .nothingHeard: "Nothing was heard. Check the microphone and try again."
        case .releasedEarly: "You let go before the microphone was open. Hold until the timer starts."
        case .transcriptionFailed(let message): message
        case .microphoneDenied, nil: nil
        }
    }

    private func record() {
        if let event = NSApp.currentEvent, event.type == .keyDown,
           [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)),
           let window = event.window ?? NSApp.keyWindow, window.isKeyWindow {
            guard !event.isARepeat else { return }
            recordHold?.release()
            recordHold = VoiceRecordHold(store: store, window: window, keyCode: event.keyCode)
        } else {
            Task { await store.record() }
        }
    }

    static let downloadSize = ByteCountFormatter.string(fromByteCount: CohereTranscriber.downloadSize, countStyle: .file)

    private static func openMicrophoneSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }
}

// MARK: - Recording and transcribing

/// Recording: how long so far, the model's state, the words as they're heard, Stop and Discard.
private struct RecordingView: View {
    let store: VoiceNotesStore
    let since: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(DesignTokens.recording)
                    .symbolEffect(.pulse)
                    .accessibilityHidden(true)
                VoiceElapsedText(since: since)
                if store.isHandsFree {
                    // It takes the model badge's place: there isn't room for both, and this is the one to see.
                    Text("Hands-free")
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(DesignTokens.recording.opacity(0.22)))
                        .fixedSize()
                        .help("Press the push-to-talk shortcut again to stop")
                        .accessibilityLabel("Hands-free recording")
                        .accessibilityHint("Press the push-to-talk shortcut again to stop")
                        .accessibilityIdentifier("voice.handsFree")
                }
                Spacer(minLength: 8)
                if !store.isHandsFree { ModelBadge(store: store) }
                IconButton(systemName: "xmark", label: "Discard Recording", size: 28) { store.discard() }
                    .accessibilityIdentifier("voice.discard")
                Button { Task { await store.stop() } } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityLabel("Stop and Transcribe")
                .accessibilityIdentifier("voice.stop")
            }
            LiveTranscript(text: store.liveText, placeholder: placeholder)
        }
        .padding(.horizontal, DesignTokens.contentInset + 10)
        .padding(.top, 6)
        // Clear of the glow rising along the bottom edge.
        .padding(.bottom, 34)
    }

    private var placeholder: String {
        if case .loading = store.runtime { return "Loading the speech model. Your words appear here once it's ready; nothing you say is lost." }
        return store.isHandsFree ? "Listening… Press the shortcut again to stop." : "Listening…"
    }
}

/// The end of a recording being written out: progress, and the words appearing as the model writes them.
private struct TranscribingView: View {
    let store: VoiceNotesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                Text(stage)
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textSecondary)
                Spacer(minLength: 8)
                ModelBadge(store: store)
            }
            .frame(height: 24)
            ProgressBar(fraction: isLoading ? nil : store.progress)
            LiveTranscript(text: store.liveText, placeholder: isLoading ? "The first load compiles the model for this Mac's Neural Engine and takes about half a minute. After that it's quick." : "")
        }
        .padding(.horizontal, DesignTokens.contentInset + 10)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Transcribing")
    }

    private var isLoading: Bool {
        if case .loading = store.runtime { return true }
        return false
    }

    private var stage: String {
        if isLoading { return "Loading the speech model" }
        return (store.progress ?? 0) < 0.2 ? "Reading the audio" : "Writing it down"
    }
}

/// The words so far, newest at the bottom, scrolled to stay in view as they grow.
private struct LiveTranscript: View {
    let text: String
    let placeholder: String

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? placeholder : text)
                .font(.islandBody)
                .foregroundStyle(text.isEmpty ? DesignTokens.textTertiary : DesignTokens.textPrimary)
                .lineSpacing(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentTransition(.opacity)
                .animation(DesignTokens.quick, value: text)
        }
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .scrollIndicators(.never)
        .accessibilityLabel(text.isEmpty ? placeholder : text)
        .accessibilityIdentifier("voice.live")
    }
}

/// A thin bar: filled to `fraction`, or a sliding segment while there's no telling how far along it is.
private struct ProgressBar: View {
    let fraction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.surfaceStrong)
                if let fraction {
                    Capsule()
                        .fill(DesignTokens.textPrimary)
                        .frame(width: max(3, geometry.size.width * fraction))
                        .animation(DesignTokens.quick, value: fraction)
                } else {
                    // Held still (Reduce Motion), the segment sits halfway along.
                    FrameCanvas(isAnimating: !reduceMotion, heldDate: Date(timeIntervalSinceReferenceDate: 0.7)) { context, size, date in
                        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        let width = size.width * 0.3
                        context.clip(to: Capsule().path(in: CGRect(origin: .zero, size: size)))
                        context.fill(Capsule().path(in: CGRect(x: size.width * 1.3 * phase - width, y: 0, width: width, height: size.height)),
                                     with: .color(DesignTokens.textSecondary))
                    }
                }
            }
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "Loading")
    }
}

/// Minutes and seconds since recording began, ticking once a second.
struct VoiceElapsedText: View {
    let since: Date
    var font: Font = .islandTitle
    /// The header passes its own red; in the panel the theme's is used.
    var color = DesignTokens.recording

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            Text(Duration.seconds(max(0, context.date.timeIntervalSince(since))).formatted(.time(pattern: .minuteSecond)))
                .font(font.monospacedDigit())
                .foregroundStyle(color)
                .fixedSize()
        }
        .accessibilityLabel("Recording")
    }
}

// MARK: - Model status

/// The speech model's state in a word and a dot: not loaded (grey), loading (amber, pulsing, with the seconds so
/// far), loaded (green, with the memory it took), or failed (red).
private struct ModelBadge: View {
    let store: VoiceNotesStore

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "circle.fill")
                .font(.system(size: 6))
                .foregroundStyle(tint)
                .symbolEffect(.pulse, isActive: isLoading)
                .accessibilityHidden(true)
            Group {
                switch store.runtime {
                case .unloaded: Text("Model not loaded")
                case .loading(let since):
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        Text("Loading model · \(Int(context.date.timeIntervalSince(since))) s")
                    }
                case .loaded(let load): Text("Model loaded · \(ModelDetails.memory(load.memory))")
                case .failed: Text("Model didn't load")
                }
            }
            .font(.islandCaption.monospacedDigit())
            .foregroundStyle(DesignTokens.textTertiary)
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("voice.modelStatus")
    }

    private var isLoading: Bool {
        if case .loading = store.runtime { return true }
        return false
    }

    private var tint: Color {
        switch store.runtime {
        case .unloaded: DesignTokens.glyph
        case .loading: DesignTokens.warning
        case .loaded: DesignTokens.accent
        case .failed: DesignTokens.danger
        }
    }
}

/// What the model is and what it costs, with Load or Unload. Opened from the badge under the notes.
private struct ModelDetails: View {
    let store: VoiceNotesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Cohere Transcribe 2.0 Nano")
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textPrimary)
                Spacer(minLength: 8)
                switch store.runtime {
                case .loaded:
                    Button("Unload") { Task { await store.unloadModel() } }
                        .buttonStyle(PillButtonStyle(kind: .quiet))
                        .accessibilityIdentifier("voice.unload")
                case .unloaded, .failed:
                    Button("Load") { Task { await store.loadModel() } }
                        .buttonStyle(PillButtonStyle(kind: .quiet))
                        .accessibilityIdentifier("voice.load")
                case .loading:
                    EmptyView()
                }
            }
            Text(summary)
                .font(.islandCaption)
                .foregroundStyle(DesignTokens.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous).fill(DesignTokens.surface))
        .accessibilityElement(children: .contain)
    }

    private var summary: String {
        let disk = "\(VoiceTabView.downloadSize) on disk, runs on the Neural Engine."
        switch store.runtime {
        case .unloaded:
            return "Not in memory. It loads when you record. \(disk)"
        case .loading:
            return "Loading. The first load compiles it for this Mac and takes about half a minute; macOS keeps that, so later loads take a moment. \(disk)"
        case .loaded(let load):
            return "In memory, loaded in \(String(format: "%.1f", load.seconds)) s. It adds \(Self.memory(load.memory)) to Charm Notch; macOS's Neural Engine service holds the weights. \(disk)"
        case .failed(let message):
            return message
        }
    }

    static func memory(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}

// MARK: - Notes

/// The kept notes, newest first, with the model's state and Record beneath them.
private struct NotesList: View {
    let store: VoiceNotesStore
    let problem: String?
    let record: () -> Void
    @State private var showsDetails = false

    var body: some View {
        VStack(spacing: 0) {
            if store.notes.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "mic")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(DesignTokens.textTertiary)
                        .frame(height: 22)
                        .accessibilityHidden(true)
                    Text("No voice notes yet")
                        .font(.islandTitle)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .padding(.top, 4)
                    Text("Record one and the words appear as you speak, ready to copy.")
                        .font(.islandFootnote)
                        .foregroundStyle(DesignTokens.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(store.notes) { note in
                            NoteRow(note: note, onCopy: { store.copy(note) }, onRemove: { store.remove(note) })
                                .lightSweep(store.isFresh(note))
                        }
                    }
                    .padding(.horizontal, DesignTokens.contentInset)
                    .padding(.top, 4)
                }
                .scrollIndicators(.never)
            }
            if showsDetails {
                ModelDetails(store: store)
                    .padding(.horizontal, DesignTokens.contentInset)
                    .padding(.top, 6)
                    .transition(.opacity)
            }
            HStack(spacing: 8) {
                if let problem {
                    Text(problem)
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.warning)
                        .lineLimit(1)
                } else {
                    Button { withAnimation(DesignTokens.quick) { showsDetails.toggle() } } label: {
                        ModelBadge(store: store)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(showsDetails ? "Hides the model's details" : "Shows the model's details")
                    .help("Speech model")
                }
                Spacer(minLength: 8)
                Button { store.autoCopiesNotes.toggle() } label: {
                    Label("Auto-copy", systemImage: store.autoCopiesNotes ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(PillButtonStyle(tint: store.autoCopiesNotes ? DesignTokens.accent : DesignTokens.textSecondary))
                .fixedSize()
                .help("Automatically copy finished voice notes to the clipboard")
                .accessibilityLabel("Auto-copy finished voice notes")
                .accessibilityValue(store.autoCopiesNotes ? "On" : "Off")
                .accessibilityIdentifier("voice.autoCopy")
                Button(action: record) {
                    Label("Record", systemImage: "mic.fill")
                }
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .keyboardShortcut(.return, modifiers: [])
                .help("Click to record, or hold Return and release to finish")
                .accessibilityHint("Hold Return to record, then release to finish")
                .accessibilityIdentifier("voice.record")
            }
            .padding(.horizontal, DesignTokens.contentInset + 10)
            .padding(.vertical, 10)
        }
    }
}

/// One note. Clicking copies its text. Its time sits at the trailing edge until the pointer or keyboard focus is
/// on the row, when Copy and Remove take that place; the row offers both as accessibility actions too.
private struct NoteRow: View {
    private enum Control { case copy, copyButton, remove }

    let note: VoiceNote
    let onCopy: () -> Bool
    let onRemove: () -> Void
    @State private var isHovered = false
    @State private var isCopied = false
    @FocusState private var focus: Control?

    private var showsActions: Bool { (isHovered || focus != nil) && !isCopied }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Button(action: copy) {
                Text(note.text)
                    .font(.islandBody)
                    .foregroundStyle(DesignTokens.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .copy)
            .accessibilityLabel(note.text)
            .accessibilityHint("Copies the note")
            .accessibilityAction(named: "Copy", copy)
            .accessibilityAction(named: "Remove", onRemove)
            .accessibilityIdentifier("voice.note")

            ZStack(alignment: .topTrailing) {
                Group {
                    if isCopied {
                        Label("Copied", systemImage: "checkmark")
                            .font(.islandLabel)
                            .foregroundStyle(DesignTokens.accent)
                    } else {
                        Text(note.date, format: .relative(presentation: .named))
                            .font(.islandCaption)
                            .foregroundStyle(DesignTokens.textTertiary)
                    }
                }
                .lineLimit(1)
                .padding(.top, 8)
                .padding(.trailing, 6)
                .opacity(showsActions ? 0 : 1)
                HStack(spacing: 0) {
                    IconButton(systemName: "doc.on.doc", label: "Copy", action: copy)
                        .focused($focus, equals: .copyButton)
                        .accessibilityIdentifier("voice.copy")
                    IconButton(systemName: "xmark", label: "Remove", action: onRemove)
                        .focused($focus, equals: .remove)
                        .accessibilityIdentifier("voice.remove")
                }
                .padding(.top, 4)
                .opacity(showsActions ? 1 : 0)
            }
            .frame(minWidth: 56, alignment: .topTrailing)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                .fill(isHovered || isCopied ? DesignTokens.surface : .clear)
        )
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: showsActions)
        .animation(DesignTokens.quick, value: isCopied)
    }

    private func copy() {
        guard onCopy() else { return }
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            isCopied = false
        }
    }
}

/// The voice glow along the island's bottom edge, broken into lit squares as in the Libraries.dev voice input.
/// VoiceGlowKit draws the glow; `voicePixels` (VoicePixels.metal) turns it into dithered cells.
struct VoiceInputGlow: View {
    let recorder: AudioRecording
    let cornerRadius: CGFloat

    var body: some View {
        let cell = DesignTokens.voicePixel
        VoiceGlow(levelProvider: { recorder.level }, theme: .dark, cornerRadius: cornerRadius) {
            Color.clear
        }
        .layerEffect(ShaderLibrary.voicePixels(.float(cell)), maxSampleOffset: CGSize(width: cell, height: cell))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
