import SwiftUI
import UniformTypeIdentifiers

/// Every app's store, handed to the island in one piece.
struct IslandStores {
    let files: FilesStore
    let gifs: FilesStore
    let spotify: SpotifyStore
    let spotifyLibrary: SpotifyLibraryStore
    let timer: TimerStore
    let voice: VoiceNotesStore
    let weather: WeatherStore
    let calendar: CalendarStore
    let chat: ChatStore
    let theme: ThemeStore
}

/// The island itself: a header that is always visible, plus the selected tab's content when expanded.
///
/// The window around it never changes size. Opening, closing and changing tab only change the size of the shape
/// drawn here, so the whole transition is one SwiftUI animation with nothing to fall out of step.
struct IslandRootView: View {
    let state: IslandState
    let stores: IslandStores
    /// False for off-screen renders: `cacheDisplay` can't run the voice glow's shader and paints the island white
    /// instead, and a theme's motion is held on one frame so two renders of one state match.
    var isLive = true
    /// Opens Settings, on a page if one is named. It is in the island's right-click menu, which is the way in when
    /// the menu bar icon is turned off, and an app that needs setting up opens its own page with it.
    var openSettings: (SettingsPage?) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDropTargeted = false

    private var files: FilesStore { stores.files }
    private var gifs: FilesStore { stores.gifs }
    private var spotify: SpotifyStore { stores.spotify }
    private var timer: TimerStore { stores.timer }
    private var voice: VoiceNotesStore { stores.voice }
    /// With Files switched off, the island takes no drops.
    private var dropTypes: [UTType] { state.modules.all.contains(.files) ? FilesStore.droppableTypes : [] }

    var body: some View {
        let placement = state.placement
        let expanded = state.isExpanded
        let tab = state.selectedTab
        let size = placement.body(expanded: expanded, tab: tab).size
        let headerHeight = placement.collapsed.height
        let theme = stores.theme
        let radius = cornerRadius(expanded: expanded)
        let motion = reduceMotion ? nil : (expanded ? DesignTokens.open : DesignTokens.close)

        ZStack(alignment: .top) {
            if expanded {
                // The shadow around the island belongs to the window, so a click on it still counts as outside.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { state.collapse() }
                    .accessibilityHidden(true)
            }

            VStack(spacing: 0) {
                IslandHeader(state: state, stores: stores, expanded: expanded)
                    .frame(height: headerHeight)
                // One slot, anchored at its top, so a tab that is fading out stays exactly where it was.
                ZStack(alignment: .top) {
                    if expanded {
                        Group {
                            switch tab {
                            case .files:
                                PanePager(
                                    titles: Self.filesPanes,
                                    selection: Binding(get: { state.panes[.files] ?? 0 }, set: { state.panes[.files] = $0 }),
                                    dropTypes: FilesStore.droppableTypes,
                                    onDrop: { dropTarget.receive($0) }
                                ) { pane in
                                    if pane == Self.gifsPane {
                                        GIFsPane(store: gifs, isDropTargeted: isDropTargeted, isActive: state.panes[.files] == Self.gifsPane)
                                    } else {
                                        FilesPane(store: files, isDropTargeted: isDropTargeted)
                                    }
                                }
                            case .timer:
                                TimerTabView(store: timer, onDismiss: state.collapse, requestKeyboard: state.pin) { editing in
                                    state.contentTakesEscape = editing
                                }
                            case .voice: VoiceTabView(store: voice)
                            case .spotify: SpotifyAppView(store: spotify, library: stores.spotifyLibrary)
                            case .weather:
                                WeatherTabView(
                                    store: stores.weather,
                                    isAnimating: isLive && !reduceMotion,
                                    openSettings: { openSettings(.app(.weather)) }
                                )
                            case .calendar:
                                CalendarTabView(store: stores.calendar, tile: theme.variant.tile, isAnimating: isLive && !reduceMotion) {
                                    openSettings(.app(.calendar))
                                }
                            case .chat:
                                ChatTabView(store: stores.chat) { openSettings(.app(.chat)) }
                            }
                        }
                        // Laid out at its final size from the first frame, so nothing reflows while the shape grows.
                        .frame(width: placement.expanded.width, height: placement.contentHeight(tab))
                        // Below where the header's black has finished fading into the theme.
                        .padding(.top, placement.bodyTopInset)
                        // Controls macOS draws follow the theme's light or dark, as the island's own colours do.
                        .environment(\.colorScheme, theme.isDark ? .dark : .light)
                        // A new theme rebuilds the content, so nothing keeps a colour it worked out under the old one.
                        .id("\(tab.rawValue).\(theme.theme.id).\(theme.isDark)")
                        .transition(reduceMotion ? .identity : Self.contentTransition)
                    }
                }
                .frame(width: placement.expanded.width, height: max(0, size.height - headerHeight), alignment: .top)
                // The theme fills whatever is on show of the body, so it grows and shrinks with the island.
                .background {
                    ThemeBackdrop(variant: theme.variant, meltHeight: placement.bodyTopInset, isAnimating: isLive && expanded && !reduceMotion)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .overlay {
                if expanded, tab == .timer, timer.isCounting {
                    TimerOutline(store: timer, style: placement.style, cornerRadius: radius)
                        .transition(.opacity)
                }
                if isLive, expanded, tab == .voice, voice.isRecording {
                    VoiceInputGlow(recorder: voice.recorder, cornerRadius: radius)
                        .transition(.opacity)
                }
            }
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: placement.style == .floating ? radius : 0,
                    bottomLeadingRadius: radius,
                    bottomTrailingRadius: radius,
                    topTrailingRadius: placement.style == .floating ? radius : 0,
                    style: .continuous
                )
            )
            // Files dropped anywhere on the island are kept, in the pane on show. Only the island's own shape is a
            // target: the rest of the window is transparent, and drags pass through it to whatever is underneath.
            .onDrop(of: dropTypes, isTargeted: $isDropTargeted) { providers in
                dropTarget.receive(providers)
                return true
            }
            .onChange(of: isDropTargeted) { _, targeted in
                if targeted { state.peek(.files) }
            }
            .background(IslandBackground(style: placement.style, radius: radius, expanded: expanded))
            .contextMenu {
                Button("Settings…") { openSettings(nil) }
                Divider()
                Button("Quit Charm Notch") { NSApp.terminate(nil) }
            }
            .animation(motion, value: expanded)
            .animation(motion, value: tab)
            // Spotify's pages and Weather's panes change the island's height while it stays open.
            .animation(reduceMotion ? nil : DesignTokens.open, value: placement.contentHeight(.spotify))
            .animation(reduceMotion ? nil : DesignTokens.open, value: placement.contentHeight(.weather))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("island.root")
        .accessibilityLabel("Charm Notch")
        .accessibilityValue(expanded ? "expanded" : "collapsed")
    }

    /// The Files module's panes, in order.
    private static let filesPanes = ["Files", "GIFs"]
    private static let gifsPane = 1

    /// Where a drop goes: the GIFs pane if it's the one on show, otherwise Files.
    private var dropTarget: FilesStore {
        state.panes[.files] == Self.gifsPane ? gifs : files
    }

    /// The outgoing tab is gone before the incoming one arrives, so two screens of text are never read through
    /// each other.
    private static let contentTransition = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.12).delay(0.03)),
        removal: .opacity.animation(.easeIn(duration: 0.05))
    )

    private func cornerRadius(expanded: Bool) -> CGFloat {
        if expanded { return DesignTokens.expandedRadius }
        return state.placement.style == .floating ? DesignTokens.floatingCollapsedRadius : DesignTokens.notchCollapsedRadius
    }
}

// MARK: - Header

/// The header is the module dock. Open, it shows a button for every module, split around the neutral middle (the
/// notch, beside one). Closed, each side shows only its outermost module, or a live activity fills both sides:
/// a running timer's ring on the left and its countdown on the right.
///
/// The buttons are never inserted or removed. Hidden ones shrink to nothing, so as the island opens they grow out
/// from where they will sit and nothing has to be placed anew while the shape is changing size.
private struct IslandHeader: View {
    let state: IslandState
    let stores: IslandStores
    let expanded: Bool

    private var files: FilesStore { stores.files }
    private var gifs: FilesStore { stores.gifs }
    private var spotify: SpotifyStore { stores.spotify }
    private var timer: TimerStore { stores.timer }
    private var voice: VoiceNotesStore { stores.voice }
    private var weather: WeatherStore { stores.weather }

    var body: some View {
        let live: IslandTab? = voice.isRecording ? .voice : timer.isActive ? .timer : nil
        HStack(spacing: 0) {
            ear(.leading, live: live)

            // Beside a notch this is exactly the notch's width, which keeps content out from under it.
            Button(action: state.toggle) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: state.placement.neutralWidth)
            .frame(maxHeight: .infinity)
            .accessibilityIdentifier("island.neutral")
            .accessibilityLabel(expanded ? "Collapse Charm Notch" : "Expand Charm Notch")

            ear(.trailing, live: live)
        }
    }

    private func ear(_ side: HeaderSide, live: IslandTab?) -> some View {
        let outerFirst = state.modules.modules(on: side)
        let collapsedModule = state.modules.collapsed(on: side, live: live)
        // A live module that belongs to the other side shows its accessory here instead.
        let showsLiveAccessory = !expanded && collapsedModule != nil && !outerFirst.contains(collapsedModule!)
        let edge: HorizontalAlignment = side == .leading ? .leading : .trailing

        // The live modules that sit on the other side; one of them shows its accessory here, at the outer edge.
        let accessories = Self.liveModules.filter { !outerFirst.contains($0) }

        return HStack(spacing: 0) {
            if side == .leading {
                ForEach(accessories) { accessory($0, edge: edge, isVisible: showsLiveAccessory && live == $0) }
            }
            ForEach(side == .leading ? outerFirst : outerFirst.reversed()) { module in
                let isVisible = expanded || (module == collapsedModule && !showsLiveAccessory)
                ModuleSlot(
                    identifier: "island.\(module.rawValue)",
                    label: spokenLabel(for: module),
                    isVisible: isVisible,
                    fillsEar: !expanded,
                    edge: edge,
                    isSelected: expanded && state.selectedTab == module,
                    isExpanded: expanded,
                    action: { state.open(module) }
                ) {
                    glyph(for: module, on: side)
                }
            }
            if side == .trailing {
                ForEach(accessories) { accessory($0, edge: edge, isVisible: showsLiveAccessory && live == $0) }
            }
        }
        .padding(.horizontal, DesignTokens.headerSlotInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Alignment(horizontal: edge, vertical: .center))
    }

    /// The modules that can fill the collapsed island with a live activity.
    private static let liveModules: [IslandTab] = [.timer, .voice]

    /// A live activity's other half: a running timer's countdown, or how long a voice note has been recording.
    private func accessory(_ module: IslandTab, edge: HorizontalAlignment, isVisible: Bool) -> some View {
        ModuleSlot(
            identifier: module == .timer ? "island.timer.remaining" : "island.voice.elapsed",
            label: spokenLabel(for: module),
            isVisible: isVisible,
            fillsEar: true,
            edge: edge,
            isSelected: false,
            isExpanded: false,
            action: { state.open(module) }
        ) {
            // Text, not a glyph: it skips the glyph's inner padding, so up to 23:59:59 clears a notch.
            Group {
                if module == .timer {
                    TimerCountdownText(store: timer)
                } else if case .recording(let since) = voice.phase {
                    VoiceElapsedText(since: since, color: DesignTokens.Chrome.recording)
                }
            }
            .padding(edge == .leading ? .leading : .trailing, -8)
        }
    }

    @ViewBuilder private func glyph(for module: IslandTab, on side: HeaderSide) -> some View {
        switch module {
        case .files: filesIcon
        case .timer: timerIcon
        case .voice: voiceIcon
        case .spotify:
            HStack(spacing: 6) {
                // A floating capsule has room for the track while closed; beside a notch the icon stands alone.
                if !expanded, state.placement.notchWidth == nil, let title = spotify.nowPlaying?.title {
                    Text(title)
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.Chrome.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 120, alignment: .trailing)
                        // Wider than its side, it runs on into the empty middle of the capsule.
                        .fixedSize()
                        .accessibilityHidden(true)
                }
                spotifyIcon
            }
        case .weather:
            WeatherHeaderGlyph(store: weather, showsTemperature: !expanded, iconLeads: side == .leading,
                               tint: iconTint(for: .weather, isLive: weather.current != nil))
        case .calendar:
            CalendarHeaderGlyph(store: stores.calendar, tint: iconTint(for: .calendar, isLive: !stores.calendar.remainingToday.isEmpty))
        case .chat:
            ChatHeaderGlyph(store: stores.chat, tint: iconTint(for: .chat, isLive: stores.chat.isReplying))
        }
    }

    private func spokenLabel(for module: IslandTab) -> String {
        switch module {
        case .files: filesSpokenLabel
        case .timer: timerSpokenLabel
        case .voice: voiceSpokenLabel
        case .spotify: spotifySpokenLabel
        case .weather: weatherSpokenLabel
        case .calendar: calendarSpokenLabel
        case .chat: !expanded && stores.chat.isReplying ? "Chat, answering" : "Chat"
        }
    }

    private var calendarSpokenLabel: String {
        let calendar = stores.calendar
        guard !expanded, calendar.access == .allowed else { return "Calendar" }
        guard let next = calendar.next else { return "Calendar, nothing coming up" }
        return ["Calendar", next.title, calendar.countdown(to: next) ?? calendar.time(of: next)].joined(separator: ", ")
    }

    private var weatherSpokenLabel: String {
        guard !expanded, let current = weather.current, let place = weather.place else { return "Weather" }
        return ["Weather", weather.temperature(current.temperature), current.condition.map { "\($0.title) in \(place.name)" } ?? place.name]
            .joined(separator: ", ")
    }

    // MARK: Files

    private var filesIcon: some View {
        let isEmpty = files.items.isEmpty && gifs.items.isEmpty
        return Image(systemName: isEmpty ? "tray" : "tray.full")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(iconTint(for: .files, isLive: !isEmpty))
            .frame(width: 16, height: 16)
    }

    private var filesSpokenLabel: String {
        if expanded { return "Files" }
        let fileCount = files.items.count == 1 ? "1 file" : "\(files.items.count) files"
        let gifCount = gifs.items.count == 1 ? "1 GIF" : "\(gifs.items.count) GIFs"
        return "Files, \(fileCount), \(gifCount)"
    }

    // MARK: Timer

    @ViewBuilder private var timerIcon: some View {
        if case .finished = timer.phase {
            Image(systemName: "bell.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Chrome.timer)
                .frame(width: 16, height: 16)
        } else if timer.isActive {
            TimerRing(store: timer)
        } else {
            Image(systemName: "timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconTint(for: .timer, isLive: false))
                .frame(width: 16, height: 16)
        }
    }

    private var timerSpokenLabel: String {
        if expanded { return "Timer" }
        switch timer.phase {
        case .idle: return "Timer"
        case .running: return "Timer, \(TimerStore.format(timer.remaining(at: .now))) left"
        case .paused(let remaining): return "Timer, paused, \(TimerStore.format(remaining)) left"
        case .finished: return "Timer, done"
        }
    }

    // MARK: Voice

    private var voiceIcon: some View {
        let recording = voice.isRecording
        return Image(systemName: recording ? "mic.fill" : "mic")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(recording ? DesignTokens.Chrome.recording : iconTint(for: .voice, isLive: false))
            .frame(width: 16, height: 16)
    }

    private var voiceSpokenLabel: String {
        if expanded { return "Voice" }
        return voice.isRecording ? "Voice, recording" : "Voice"
    }

    // MARK: Spotify

    @ViewBuilder private var spotifyIcon: some View {
        if let nowPlaying = spotify.nowPlaying {
            SpectrumBars(spectrum: spotify.spectrum, isPlaying: nowPlaying.isPlaying)
                .foregroundStyle(iconTint(for: .spotify, isLive: true))
                // Wider than the 16 pt glyphs beside it. It takes the difference from the slot's own padding.
                .padding(.horizontal, (16 - DesignTokens.spectrumSize.width) / 2)
        } else {
            Image(systemName: "music.note")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconTint(for: .spotify, isLive: false))
                .frame(width: 16, height: 16)
        }
    }

    private var spotifySpokenLabel: String {
        if expanded { return "Spotify" }
        guard let nowPlaying = spotify.nowPlaying else { return "Spotify, nothing playing" }
        return "Spotify, \(nowPlaying.isPlaying ? "playing" : "paused") \(nowPlaying.title)"
    }

    /// Collapsed, an icon is bright while its module has something going on and dim otherwise.
    /// Expanded, brightness marks the selected module instead.
    private func iconTint(for tab: IslandTab, isLive: Bool) -> Color {
        if expanded { return state.selectedTab == tab ? DesignTokens.Chrome.textPrimary : DesignTokens.Chrome.textTertiary }
        return isLive ? DesignTokens.Chrome.textPrimary : DesignTokens.Chrome.glyph
    }
}

/// One module's button in the header. Open, it is one fixed-width slot that fills when selected. Closed, it is the
/// whole side of the island, with its glyph at the outer edge. Resting the pointer on it peeks at the module (the
/// state works that out from the pointer's position); clicking pins the island open on it.
private struct ModuleSlot<Glyph: View>: View {
    let identifier: String
    let label: String
    let isVisible: Bool
    /// Closed, the slot is the whole side of the island, so anywhere on it is a target.
    let fillsEar: Bool
    let edge: HorizontalAlignment
    let isSelected: Bool
    let isExpanded: Bool
    let action: () -> Void
    @ViewBuilder let glyph: Glyph
    @State private var isHovered = false

    var body: some View {
        // The slot is `headerSlotWidth` wide: a 28 pt rounded rectangle with 2 pt either side, so neighbours sit 4 pt apart.
        let fillInset = (DesignTokens.headerSlotWidth - 28) / 2
        Button(action: action) {
            glyph
                .padding(.horizontal, 6)
                // Anchored to the outer edge, so a glyph too wide for its slot spills inward, never off the island.
                .frame(minWidth: 28, minHeight: 24, alignment: Alignment(horizontal: edge, vertical: .center))
                .background(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous).fill(fill))
                .padding(.horizontal, fillInset)
                // Filling, it is exactly its side's width even when a long title overflows it.
                .frame(minWidth: fillsEar ? 0 : nil, maxWidth: fillsEar ? .infinity : nil, maxHeight: .infinity, alignment: Alignment(horizontal: edge, vertical: .center))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: isVisible ? nil : 0)
        // Hidden, it is cut to nothing. Shown, a track title may run past it into the header's empty middle.
        .clipShape(Rectangle().inset(by: isVisible ? -160 : 0))
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(isExpanded ? label : "")
    }

    private var fill: Color {
        guard isExpanded else { return .clear }
        if isSelected { return DesignTokens.Chrome.surfaceStrong }
        return isHovered ? DesignTokens.Chrome.surface : .clear
    }
}

// MARK: - Shape

private struct IslandBackground: View {
    let style: IslandPlacement.Style
    let radius: CGFloat
    let expanded: Bool

    var body: some View {
        Group {
            switch style {
            case .floating:
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                shape.fill(DesignTokens.Chrome.background).overlay(shape.strokeBorder(DesignTokens.Chrome.hairline))
            case .notch:
                // Drawn wider than the body by the flare, so the body's content width is unaffected.
                let shape = NotchShape(flare: DesignTokens.notchFlare, bottomRadius: radius)
                shape
                    .fill(DesignTokens.Chrome.background)
                    // A hairline that fades in down the sides, so the panel has an edge against dark windows
                    // while the top stays seamless with the notch and the screen's edge.
                    .overlay(
                        shape
                            .stroke(
                                LinearGradient(
                                    stops: [.init(color: .clear, location: 0.25), .init(color: DesignTokens.Chrome.hairline, location: 1)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                            .opacity(expanded ? 1 : 0)
                    )
                    .padding(.horizontal, -DesignTokens.notchFlare)
            }
        }
        .shadow(color: .black.opacity(expanded ? 0.4 : 0), radius: 14, y: 8)
    }
}

/// Flat along the top where it meets the screen edge, flaring outward into it, with rounded bottom corners.
struct NotchShape: Shape {
    var flare: CGFloat
    var bottomRadius: CGFloat

    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(bottomRadius, rect.height, (rect.width - 2 * flare) / 2)
        let left = rect.minX + flare
        let right = rect.maxX - flare
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + flare), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - radius), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}
