import SwiftUI

/// The timer module: a duration to set and start, then the countdown with pause and cancel.
struct TimerTabView: View {
    let store: TimerStore
    /// Dismissing a finished timer is the end of the matter, so the island closes too.
    var onDismiss: () -> Void = {}
    /// Typing needs keyboard focus, which the island takes only once pinned open.
    var requestKeyboard: () -> Void = {}
    /// True while a segment of the length is selected, so Escape can deselect it rather than close the island.
    var editingChanged: (Bool) -> Void = { _ in }
    @FocusState private var editing: DurationEditor.Segment?

    var body: some View {
        Group {
            if store.phase == .idle {
                setup
            } else {
                TimelineView(CountdownSchedule(store.phase)) { context in
                    countdown(at: context.date)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A click on empty space deselects the length. Controls take their own clicks first.
        .contentShape(Rectangle())
        .onTapGesture { editing = nil }
        .onChange(of: editing) { editingChanged(editing != nil) }
        .onDisappear { editingChanged(false) }
    }

    // MARK: Idle

    private var setup: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                CircleButton(systemName: "minus", label: "One minute less", size: 32) {
                    editing = nil
                    store.step(byMinutes: -1)
                }
                .disabled(store.length < 60)
                .accessibilityIdentifier("timer.decrease")
                DurationEditor(store: store, focus: $editing, requestKeyboard: requestKeyboard)
                CircleButton(systemName: "plus", label: "One minute more", size: 32) {
                    editing = nil
                    store.step(byMinutes: 1)
                }
                .disabled(store.length >= TimerStore.lengthRange.upperBound)
                .accessibilityIdentifier("timer.increase")
            }
            HStack(spacing: 6) {
                ForEach(TimerStore.presets, id: \.self) { minutes in
                    let isCurrent = store.length == TimeInterval(minutes * 60)
                    Button("\(minutes) min") {
                        editing = nil
                        store.length = TimeInterval(minutes * 60)
                    }
                    .buttonStyle(PillButtonStyle(kind: isCurrent ? .normal : .quiet))
                    .accessibilityIdentifier("timer.preset.\(minutes)")
                    .accessibilityAddTraits(isCurrent ? .isSelected : [])
                }
                Button("Start") {
                    editing = nil
                    store.start()
                }
                .buttonStyle(PillButtonStyle(kind: .prominent))
                .disabled(!store.canStart)
                .padding(.leading, 10)
                .accessibilityIdentifier("timer.start")
            }
        }
    }

    // MARK: Running, paused and finished

    private func countdown(at date: Date) -> some View {
        let phase = store.phase
        let isFinished = if case .finished = phase { true } else { false }
        let isPaused = if case .paused = phase { true } else { false }

        return HStack(spacing: 0) {
            Group {
                if isFinished {
                    CircleButton(systemName: "arrow.counterclockwise", label: "Restart timer", action: store.restart)
                        .accessibilityIdentifier("timer.restart")
                } else if isPaused {
                    CircleButton(systemName: "play.fill", label: "Resume", action: store.resume)
                        .accessibilityIdentifier("timer.resume")
                } else {
                    CircleButton(systemName: "pause.fill", label: "Pause", action: store.pause)
                        .accessibilityIdentifier("timer.pause")
                }
            }

            VStack(spacing: 0) {
                caption(for: phase)
                Text(isFinished ? "Done" : TimerStore.format(store.remaining(at: date)))
                    .font(.islandDisplay)
                    .foregroundStyle(isPaused ? DesignTokens.textSecondary : DesignTokens.textPrimary)
                    .contentTransition(.numericText(countsDown: true))
                    .accessibilityLabel(isFinished ? "Timer done" : "Time left")
                    .accessibilityValue(isFinished ? "" : TimerStore.format(store.remaining(at: date)))
                    .accessibilityIdentifier("timer.remaining")
                Text("Timer")
                    .font(.islandLabel)
                    .foregroundStyle(DesignTokens.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .animation(DesignTokens.quick, value: store.remaining(at: date))

            CircleButton(systemName: "xmark", label: isFinished ? "Dismiss timer" : "Cancel timer", kind: .destructive) {
                store.cancel()
                if isFinished { onDismiss() }
            }
                .accessibilityIdentifier(isFinished ? "timer.dismiss" : "timer.cancel")
        }
    }

    /// Above the countdown: when it will ring, or that it is paused, or when it rang.
    @ViewBuilder private func caption(for phase: TimerStore.Phase) -> some View {
        Group {
            switch phase {
            case .running(let end):
                Label(end.formatted(date: .omitted, time: .shortened), systemImage: "bell.fill")
                    .accessibilityLabel("Rings at \(end.formatted(date: .omitted, time: .shortened))")
            case .finished(let at):
                Label(at.formatted(date: .omitted, time: .shortened), systemImage: "bell.fill")
                    .foregroundStyle(DesignTokens.timer)
                    .accessibilityLabel("Rang at \(at.formatted(date: .omitted, time: .shortened))")
            case .paused:
                Label("Paused", systemImage: "pause.fill")
            case .idle:
                EmptyView()
            }
        }
        .font(.islandCaption)
        .foregroundStyle(DesignTokens.textTertiary)
        .labelStyle(CaptionLabelStyle())
        .accessibilityIdentifier("timer.caption")
    }
}

/// The idle timer's length as two segments, hours and minutes, edited the way a Mac's date fields are.
///
/// Click a segment to select it: its digits turn the timer's colour, which is the only cursor there is. Digits fill
/// it and move on from hours to minutes by themselves; up and down arrows step it; left, right and Tab switch
/// segment; Return starts; Escape, or a click anywhere else, deselects. Scrolling over a segment, with a wheel or a
/// trackpad, also steps it, no click needed.
private struct DurationEditor: View {
    enum Segment: Hashable {
        case hours
        case minutes

        var maximum: Int { self == .hours ? 23 : 59 }
        var other: Segment { self == .hours ? .minutes : .hours }
        var name: String { self == .hours ? "Hours" : "Minutes" }
    }

    let store: TimerStore
    /// Which segment is selected. Owned by the timer view, so a click elsewhere in it can deselect.
    var focus: FocusState<Segment?>.Binding
    let requestKeyboard: () -> Void
    /// Digits typed into the selected segment so far, cleared whenever the selection moves.
    @State private var typed = ""

    var body: some View {
        let parts = store.lengthParts
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            segment(.hours, text: "\(parts.hours)", value: parts.hours)
            unit("hr")
                .padding(.trailing, 8)
            segment(.minutes, text: String(format: "%02d", parts.minutes), value: parts.minutes)
            unit("min")
        }
        .font(.islandDisplay)
        .frame(minWidth: 150)
        .onChange(of: focus.wrappedValue) { typed = "" }
    }

    /// The unit after a segment, so `0 hr 05 min` can't be read as five seconds.
    private func unit(_ text: String) -> some View {
        Text(text)
            .font(.islandLabel)
            .foregroundStyle(DesignTokens.textTertiary)
            .padding(.leading, 3)
            .accessibilityHidden(true)
    }

    private func segment(_ segment: Segment, text: String, value: Int) -> some View {
        SegmentView(text: text, isSelected: focus.wrappedValue == segment, onScroll: { set(segment, to: value + $0) })
            .focusable()
            .focusEffectDisabled()
            .focused(focus, equals: segment)
            .onTapGesture {
                requestKeyboard()
                focus.wrappedValue = segment
            }
            .onKeyPress(phases: .down) { press in handle(press, in: segment, value: value) }
            // VoiceOver and UI automation see an ordinary stepper with the segment's number as its value.
            .accessibilityRepresentation {
                Stepper(value: Binding(get: { value }, set: { set(segment, to: $0) }), in: 0...segment.maximum) {
                    Text(segment.name)
                }
                .accessibilityValue("\(value)")
            }
            .accessibilityIdentifier(segment == .hours ? "timer.hours" : "timer.minutes")
    }

    private func handle(_ press: KeyPress, in segment: Segment, value: Int) -> KeyPress.Result {
        if let digit = press.characters.first?.wholeNumberValue, press.characters.count == 1, press.characters.first!.isASCII {
            let entry = TimerStore.enter(digit, after: typed, maximum: segment.maximum)
            set(segment, to: entry.value)
            typed = entry.isComplete ? "" : entry.typed
            if entry.isComplete, segment == .hours { focus.wrappedValue = .minutes }
            return .handled
        }
        switch press.key {
        case .upArrow: set(segment, to: value + 1)
        case .downArrow: set(segment, to: value - 1)
        case .leftArrow, .rightArrow, .tab: focus.wrappedValue = segment.other
        case .delete, .deleteForward: set(segment, to: 0); typed = ""
        case .escape: focus.wrappedValue = nil
        case .return:
            focus.wrappedValue = nil
            store.start()
        default:
            if press.characters == ":" { focus.wrappedValue = .minutes; return .handled }
            return .ignored
        }
        return .handled
    }

    private func set(_ segment: Segment, to value: Int) {
        let clamped = min(max(value, 0), segment.maximum)
        let parts = store.lengthParts
        if segment == .hours {
            store.setLength(hours: clamped, minutes: parts.minutes)
        } else {
            store.setLength(hours: parts.hours, minutes: clamped)
        }
    }
}

/// One segment: selected, its digits turn the timer's colour on the island's selection fill; under the pointer it
/// gets a faint fill, so it reads as something to click.
private struct SegmentView: View {
    let text: String
    let isSelected: Bool
    /// Called with +1 or -1 for each step of scrolling over the segment.
    let onScroll: (Int) -> Void
    @State private var isHovered = false

    var body: some View {
        Text(text)
            .foregroundStyle(isSelected ? DesignTokens.timer : DesignTokens.textPrimary)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.fieldRadius, style: .continuous)
                    .fill(isSelected ? DesignTokens.surfaceStrong : (isHovered ? DesignTokens.surface : .clear))
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .background(ScrollWheelSteps(isActive: isHovered, onStep: onScroll))
            .animation(DesignTokens.quick, value: isHovered)
            .animation(DesignTokens.quick, value: isSelected)
    }
}

/// Turns scrolling into steps while `isActive` (the pointer is over the segment). SwiftUI has no scroll-wheel
/// event for a plain view, so this watches the app's own scroll events, only for as long as it is active.
private struct ScrollWheelSteps: View {
    let isActive: Bool
    let onStep: (Int) -> Void
    @State private var monitor: Any?
    @State private var accumulated: CGFloat = 0

    var body: some View {
        Color.clear
            .onChange(of: isActive, initial: true) { install(isActive) }
            .onDisappear { install(false) }
    }

    private func install(_ active: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        accumulated = 0
        guard active else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            // Up on the wheel or the trackpad counts up, whichever way the user has scrolling set.
            let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
            if event.hasPreciseScrollingDeltas {
                // A trackpad sends many small deltas: one step per 12 points of travel.
                accumulated += delta
                while abs(accumulated) >= 12 {
                    onStep(accumulated > 0 ? 1 : -1)
                    accumulated -= accumulated > 0 ? 12 : -12
                }
            } else if delta != 0 {
                onStep(delta > 0 ? 1 : -1)
            }
            return nil
        }
    }
}

private struct CaptionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 9, weight: .semibold))
            configuration.title
        }
    }
}

// MARK: - Live activity

/// Ticks on the whole seconds before a running timer's end, so the countdown changes exactly when its digits do.
/// It does not tick at all while paused or finished.
struct CountdownSchedule: TimelineSchedule {
    let end: Date?

    init(_ phase: TimerStore.Phase) {
        if case .running(let end) = phase { self.end = end } else { end = nil }
    }

    func entries(from startDate: Date, mode: Mode) -> AnyIterator<Date> {
        guard let end else { return AnyIterator([startDate].makeIterator()) }
        var date = end.addingTimeInterval(-end.timeIntervalSince(startDate).rounded(.up))
        return AnyIterator {
            guard date <= end else { return nil }
            defer { date += 1 }
            return date
        }
    }
}

/// The collapsed timer's ring: the time left, emptying clockwise.
struct TimerRing: View {
    let store: TimerStore
    var size: CGFloat = 16

    var body: some View {
        TimelineView(CountdownSchedule(store.phase)) { context in
            let isPaused = if case .paused = store.phase { true } else { false }
            ZStack {
                Circle().stroke(DesignTokens.Chrome.timer.opacity(0.25), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: store.progress(at: context.date))
                    .stroke(DesignTokens.Chrome.timer, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: size - 2.5, height: size - 2.5)
            .frame(width: size, height: size)
            .opacity(isPaused ? 0.55 : 1)
        }
        .accessibilityHidden(true)
    }
}

/// The collapsed timer's countdown, in the timer's colour.
struct TimerCountdownText: View {
    let store: TimerStore

    var body: some View {
        TimelineView(CountdownSchedule(store.phase)) { context in
            let isPaused = if case .paused = store.phase { true } else { false }
            let text = if case .finished = store.phase { "Done" } else { TimerStore.format(store.remaining(at: context.date)) }
            Text(text)
                // From an hour up, h:mm:ss steps down to the caption size so even 23:59:59 clears a notch.
                .font((store.remaining(at: context.date) >= 3600 ? Font.islandCaption.weight(.semibold) : .islandTitle).monospacedDigit())
                .foregroundStyle(DesignTokens.Chrome.timer)
                .opacity(isPaused ? 0.55 : 1)
                .fixedSize()
        }
    }
}

/// The timer's progress drawn around the island's own edge while it is open on the timer: the time left, starting
/// at the top and emptying anticlockwise back to it.
struct TimerOutline: View {
    let store: TimerStore
    let style: IslandPlacement.Style
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let inset: CGFloat = 6
    private static let lineWidth: CGFloat = 4

    var body: some View {
        let isRunning = if case .running = store.phase { true } else { false }
        // About a point of stroke per redraw: 20 a second for a one-minute timer, about one a second for fifteen.
        // Paused or with reduced motion it holds still.
        let interval = max(1.0 / 20, store.duration / 1000)
        // Held still, it shows the moment this body was worked out: a paused timer's progress doesn't change.
        FrameCanvas(framesPerSecond: Float(1 / interval), isAnimating: isRunning && !reduceMotion, heldDate: Date()) {
            [store, style, cornerRadius] context, size, date in
            let path = OutlinePath(style: style, cornerRadius: cornerRadius, inset: Self.inset).path(in: CGRect(origin: .zero, size: size))
            let stroke = StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
            context.stroke(path, with: .color(Color.white.opacity(0.12)), style: stroke)
            context.stroke(path.trimmedPath(from: 0, to: store.progress(at: date)),
                           with: .color(DesignTokens.Chrome.timer.opacity(isRunning ? 1 : 0.55)), style: stroke)
        }
    }
}

/// The island's outline, inset, as one stroke that starts at the top and runs clockwise. Beside a notch the top is
/// the screen's edge, so it runs from the top of one side round the bottom to the top of the other.
private struct OutlinePath: Shape {
    let style: IslandPlacement.Style
    let cornerRadius: CGFloat
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: 0)
        let bottom = rect.maxY - inset
        let radius = max(0, min(cornerRadius - inset, box.width / 2, (bottom - rect.minY) / 2))
        var path = Path()
        switch style {
        case .floating:
            let top = rect.minY + inset
            path.move(to: CGPoint(x: box.midX, y: top))
            path.addArc(tangent1End: CGPoint(x: box.maxX, y: top), tangent2End: CGPoint(x: box.maxX, y: bottom), radius: radius)
            path.addArc(tangent1End: CGPoint(x: box.maxX, y: bottom), tangent2End: CGPoint(x: box.minX, y: bottom), radius: radius)
            path.addArc(tangent1End: CGPoint(x: box.minX, y: bottom), tangent2End: CGPoint(x: box.minX, y: top), radius: radius)
            path.addArc(tangent1End: CGPoint(x: box.minX, y: top), tangent2End: CGPoint(x: box.midX, y: top), radius: radius)
            path.addLine(to: CGPoint(x: box.midX, y: top))
        case .notch:
            path.move(to: CGPoint(x: box.maxX, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: box.maxX, y: bottom), tangent2End: CGPoint(x: box.minX, y: bottom), radius: radius)
            path.addArc(tangent1End: CGPoint(x: box.minX, y: bottom), tangent2End: CGPoint(x: box.minX, y: rect.minY), radius: radius)
            path.addLine(to: CGPoint(x: box.minX, y: rect.minY))
        }
        return path
    }
}
