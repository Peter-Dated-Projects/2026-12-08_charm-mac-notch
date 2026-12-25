import SwiftUI

/// The Spotify app. Until an account is connected it is today's player and nothing else. Connected, the player is
/// the first of three pages, swiped like Files and GIFs: Listening, the Playlist that's playing, and the Queue with
/// the history beside it.
struct SpotifyAppView: View {
    let store: SpotifyStore
    let library: SpotifyLibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if library.isConnected {
            PanePager(
                titles: SpotifyLibraryStore.Page.allCases.map(\.title),
                selection: Binding(get: { library.page.rawValue }, set: { library.show(SpotifyLibraryStore.Page(rawValue: $0) ?? .listening) })
            ) { index in
                switch SpotifyLibraryStore.Page(rawValue: index) ?? .listening {
                case .listening: SpotifyTabView(store: store)
                case .playlist: SpotifyPlaylistPage(library: library)
                case .queue: SpotifyQueuePage(library: library)
                }
            }
            .overlay(alignment: .bottom) {
                if let notice = library.notice {
                    SpotifyNotice(text: notice.text, isWarning: notice.isWarning)
                        .padding(.bottom, DesignTokens.paneDotsHeight + 4)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? nil : DesignTokens.quick, value: library.notice?.text)
            .onAppear { library.show(library.page) }
            .onDisappear { library.hide() }
        } else {
            SpotifyTabView(store: store)
        }
    }
}

// MARK: Playlist

/// The list that's playing: its songs a page at a time, the one playing in green. The name opens the user's other
/// playlists, Liked Songs first.
struct SpotifyPlaylistPage: View {
    let library: SpotifyLibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if library.isPicking {
                SpotifyPicker(library: library)
            } else {
                header
                SpotifyLimitBanner(library: library)
                content
            }
        }
        .padding(.horizontal, DesignTokens.contentInset)
        .padding(.top, DesignTokens.SpotifyList.topPadding)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button(action: library.openPicker) {
                HStack(spacing: 8) {
                    SpotifyCover(source: library.source, size: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(library.source?.name ?? "Playing from")
                            .font(.islandLabel)
                            .foregroundStyle(DesignTokens.textPrimary)
                        Text(countText)
                            .font(.islandCaption)
                            .foregroundStyle(DesignTokens.textSecondary)
                    }
                    .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: DesignTokens.badgeGlyph, weight: .bold))
                        .foregroundStyle(DesignTokens.glyph)
                }
                .padding(.vertical, 2)
                .padding(.trailing, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .help("Choose another playlist")
            .accessibilityLabel("Playing from \(library.source?.name ?? "no list"). Choose another playlist")
            .accessibilityIdentifier("spotify.playlist.pick")
            Spacer(minLength: 8)
            if library.source != nil {
                Button { Task { await library.playList(shuffled: true) } } label: { Label("Shuffle", systemImage: "shuffle") }
                    .buttonStyle(PillButtonStyle(kind: .normal))
                    .accessibilityIdentifier("spotify.playlist.shuffle")
                Button { Task { await library.playList(shuffled: false) } } label: { Label("Play", systemImage: "play.fill") }
                    .buttonStyle(PillButtonStyle(kind: .prominent))
                    .accessibilityIdentifier("spotify.playlist.play")
            }
        }
        .frame(height: DesignTokens.SpotifyList.header)
    }

    private var countText: String {
        guard library.source != nil else { return "Choose a playlist" }
        return library.songCount == 1 ? "1 song" : "\(library.songCount.formatted()) songs"
    }

    @ViewBuilder private var content: some View {
        if let note = library.sourceNote {
            SpotifyListMessage(text: note)
        } else if library.songs.isEmpty {
            SpotifyListMessage(text: library.problem ?? (library.isLoadingSongs || !library.hasLoadedSource ? "Loading…" : "This list is empty."))
                .frame(height: library.isLoadingSongs ? 2 * DesignTokens.SpotifyList.row : DesignTokens.SpotifyList.message)
        } else {
            SpotifyList(count: library.songs.count, rows: DesignTokens.SpotifyList.visibleRows) {
                ForEach(Array(library.songs.enumerated()), id: \.offset) { index, song in
                    SpotifySongRow(song: song, number: index + 1, isPlaying: library.isPlaying(song), library: library, fromList: true)
                        .onAppear { if index >= library.songs.count - 10 { Task { await library.loadMoreSongs() } } }
                }
                if library.isLoadingSongs {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: DesignTokens.SpotifyList.row)
                }
            }
            if let problem = library.problem { SpotifyListMessage(text: problem) }
        }
    }
}

/// The user's playlists, to play another one. Liked Songs first; the filter narrows them by name.
private struct SpotifyPicker: View {
    let library: SpotifyLibraryStore

    var body: some View {
        HStack(spacing: 6) {
            IconButton(systemName: "chevron.left", label: "Back to the playlist", tint: DesignTokens.textPrimary, action: library.closePicker)
                .accessibilityIdentifier("spotify.picker.back")
            Text("Your playlists")
                .font(.islandLabel)
                .foregroundStyle(DesignTokens.textPrimary)
            Spacer()
        }
        .frame(height: DesignTokens.SpotifyList.header)
        TextField("Filter playlists", text: Binding(get: { library.filter }, set: { library.filter = $0 }))
            .textFieldStyle(.plain)
            .font(.islandFootnote)
            .foregroundStyle(DesignTokens.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: DesignTokens.SpotifyList.filter - 4)
            .background(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous).fill(DesignTokens.surface))
            .padding(.bottom, 4)
            .accessibilityIdentifier("spotify.picker.filter")
        let sources = library.pickerSources
        if sources.isEmpty {
            SpotifyListMessage(text: library.filter.isEmpty ? "Loading your playlists…" : "No playlist matches “\(library.filter)”.")
        } else {
            SpotifyList(count: sources.count, rows: DesignTokens.SpotifyList.pickerRows) {
                ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                    SpotifyPickerRow(source: source, isPlaying: source == library.source, library: library)
                        .onAppear { if index == sources.count - 1 { Task { await library.loadMorePlaylists() } } }
                }
            }
        }
    }
}

private struct SpotifyPickerRow: View {
    let source: SpotifySource
    let isPlaying: Bool
    let library: SpotifyLibraryStore
    @State private var isHovered = false

    private var playlist: SpotifyPlaylist? { if case .playlist(let playlist) = source { playlist } else { nil } }

    var body: some View {
        Button { Task { await library.choose(source) } } label: {
            HStack(spacing: 9) {
                SpotifyCover(source: source, size: DesignTokens.SpotifyList.artwork)
                VStack(alignment: .leading, spacing: 1) {
                    Text(source.name)
                        .font(.islandFootnote.weight(.medium))
                        .foregroundStyle(isPlaying ? DesignTokens.accent : DesignTokens.textPrimary)
                    Text(detail)
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                if playlist?.isSpotifys == true {
                    Image(systemName: "lock.fill")
                        .font(.system(size: DesignTokens.badgeGlyph))
                        .foregroundStyle(DesignTokens.glyph)
                        .help("Spotify doesn't share this playlist's songs with apps. It can still be played.")
                }
            }
            .padding(.horizontal, 6)
            .frame(height: DesignTokens.SpotifyList.row)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous).fill(isHovered ? DesignTokens.surface : .clear))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("Play \(source.name)")
        .accessibilityIdentifier("spotify.picker.row")
    }

    private var detail: String {
        switch source {
        case .liked: "Your Liked Songs"
        case .playlist(let playlist):
            playlist.isSpotifys ? "By Spotify" : "\(playlist.songCount.formatted()) songs · \(playlist.owner)"
        case .album: "Album"
        }
    }
}

// MARK: Queue

/// What played, on the left, newest first; what's next, on the right, in order.
struct SpotifyQueuePage: View {
    let library: SpotifyLibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SpotifyLimitBanner(library: library)
            HStack(alignment: .top, spacing: 8) {
                column(title: "History", detail: "last 50") {
                    if library.history.isEmpty {
                        SpotifyListMessage(text: library.hasLoadedQueue ? "Nothing played lately." : "Loading…")
                    } else {
                        SpotifyList(count: library.history.count, rows: DesignTokens.SpotifyList.visibleRows) {
                            ForEach(library.history) { play in
                                SpotifySongRow(song: play.song, detail: Self.ago(play.playedAt), compact: true, isPlaying: false, library: library, fromList: false)
                            }
                        }
                    }
                }
                Rectangle()
                    .fill(DesignTokens.hairline)
                    .frame(width: 1)
                    .padding(.vertical, 6)
                column(title: "Up next", detail: library.source.map { "from \($0.name)" } ?? "") {
                    if library.upNext.isEmpty {
                        SpotifyListMessage(text: library.hasLoadedQueue ? "Nothing queued. Spotify chooses what plays after this song." : "Loading…")
                    } else {
                        SpotifyList(count: library.upNext.count, rows: DesignTokens.SpotifyList.visibleRows) {
                            ForEach(Array(library.upNext.enumerated()), id: \.offset) { _, song in
                                SpotifySongRow(song: song, compact: true, isPlaying: false, library: library, fromList: false)
                            }
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let problem = library.problem {
                SpotifyListMessage(text: problem)
            }
        }
        .padding(.horizontal, DesignTokens.contentInset)
        .padding(.top, DesignTokens.SpotifyList.topPadding)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func column<Content: View>(title: String, detail: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(.islandCaption.weight(.semibold))
                    .foregroundStyle(DesignTokens.textSecondary)
                Spacer(minLength: 6)
                Text(detail)
                    .font(.islandCaption)
                    .foregroundStyle(DesignTokens.textTertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(height: DesignTokens.SpotifyList.section)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    /// "now", "4m", "2h", "3d".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        return "\(minutes / (60 * 24))d"
    }
}

// MARK: Pieces

/// A list that is exactly as tall as its rows, up to `rows` of them, and scrolls past that.
private struct SpotifyList<Content: View>: View {
    let count: Int
    let rows: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        let scrolls = count > rows
        ScrollView {
            LazyVStack(spacing: 0) { content() }
        }
        .scrollIndicators(.never)
        .scrollDisabled(!scrolls)
        .frame(height: CGFloat(min(count, rows)) * DesignTokens.SpotifyList.row)
        .mask(
            LinearGradient(
                stops: [.init(color: .black, location: 0), .init(color: .black, location: scrolls ? 0.88 : 1), .init(color: scrolls ? .clear : .black, location: 1)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

/// One song, anywhere. Clicking plays it; the + beside it, the right-click menu and an accessibility action all add
/// it to the queue. The + takes the place of its length (or how long ago it played) while the pointer or keyboard
/// focus is on the row.
struct SpotifySongRow: View {
    private enum Control { case play, add }

    let song: SpotifySong
    var number: Int? = nil
    /// What sits at the trailing edge; the song's length when nil.
    var detail: String? = nil
    var compact = false
    let isPlaying: Bool
    let library: SpotifyLibraryStore
    /// Played inside the list on show, so what follows comes from it. Otherwise played on its own.
    let fromList: Bool
    @State private var isHovered = false
    @FocusState private var focus: Control?

    private var showsActions: Bool { isHovered || focus != nil }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: play) {
                HStack(spacing: compact ? 8 : 9) {
                    if let number {
                        Group {
                            if isPlaying {
                                Image(systemName: "waveform")
                                    .font(.system(size: DesignTokens.noticeGlyph, weight: .bold))
                                    .foregroundStyle(DesignTokens.accent)
                            } else {
                                Text("\(number)")
                                    .font(.islandCaption)
                                    .monospacedDigit()
                                    .foregroundStyle(DesignTokens.textTertiary)
                            }
                        }
                        .frame(width: DesignTokens.SpotifyList.number, alignment: .trailing)
                    }
                    SpotifyThumbnail(url: song.artworkURL, size: compact ? DesignTokens.SpotifyList.compactArtwork : DesignTokens.SpotifyList.artwork)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(song.title)
                            .font(.islandFootnote.weight(.medium))
                            .foregroundStyle(isPlaying ? DesignTokens.accent : DesignTokens.textPrimary)
                        Text(song.artist ?? " ")
                            .font(.islandCaption)
                            .foregroundStyle(DesignTokens.textSecondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focus, equals: .play)
            .accessibilityLabel("Play \(song.title)\(song.artist.map { " by \($0)" } ?? "")")
            .accessibilityAction(named: "Add to queue", add)
            .accessibilityIdentifier("spotify.song")

            ZStack(alignment: .trailing) {
                Text(detail ?? song.duration.map(SpotifyPlayerView.clock) ?? "")
                    .font(.islandCaption)
                    .monospacedDigit()
                    .foregroundStyle(DesignTokens.textTertiary)
                    .padding(.trailing, 4)
                    .opacity(showsActions ? 0 : 1)
                IconButton(systemName: "plus", label: "Add to queue", tint: DesignTokens.textSecondary, action: add)
                    .focused($focus, equals: .add)
                    .opacity(showsActions ? 1 : 0)
                    .accessibilityIdentifier("spotify.song.add")
            }
        }
        .padding(.leading, compact ? 4 : 6)
        .padding(.trailing, 2)
        .frame(height: DesignTokens.SpotifyList.row)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                .fill(isHovered ? DesignTokens.surface : .clear)
        )
        .onHover { isHovered = $0 }
        .contextMenu {
            if !isPlaying { Button("Play", action: play) }
            Button("Add to Queue", action: add)
        }
        .animation(DesignTokens.quick, value: showsActions)
    }

    private func play() { Task { await library.play(song, fromList: fromList) } }
    private func add() { Task { await library.addToQueue(song) } }
}

/// A row's cover. Any failure to load leaves the placeholder.
struct SpotifyThumbnail: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    DesignTokens.surface
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.4, weight: .medium))
                        .foregroundStyle(DesignTokens.glyph)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.rowRadius / 2, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// A list's cover: Liked Songs' heart, or the playlist's own image.
private struct SpotifyCover: View {
    let source: SpotifySource?
    let size: CGFloat

    var body: some View {
        switch source {
        case .liked:
            Image(systemName: "heart.fill")
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(DesignTokens.onAccent)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: DesignTokens.rowRadius / 2, style: .continuous).fill(DesignTokens.accent))
                .accessibilityHidden(true)
        case .playlist(let playlist):
            SpotifyThumbnail(url: playlist.artworkURL, size: size)
        case .album, nil:
            SpotifyThumbnail(url: nil, size: size)
        }
    }
}

/// One line where a list would be: loading, empty, or why there's nothing to show.
private struct SpotifyListMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.islandCaption)
            .foregroundStyle(DesignTokens.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .lineLimit(3)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: DesignTokens.SpotifyList.message, maxHeight: DesignTokens.SpotifyList.message, alignment: .leading)
    }
}

/// Spotify's quota for the user's developer app is used up: what was loaded stays, and nothing is asked until then.
private struct SpotifyLimitBanner: View {
    let library: SpotifyLibraryStore

    var body: some View {
        if library.isLimited, let until = library.limitedUntil {
            Label("Spotify's limit for your app is used up until \(until.formatted(date: .omitted, time: .shortened)).", systemImage: "exclamationmark.triangle.fill")
                .font(.islandCaption)
                .foregroundStyle(DesignTokens.warning)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: DesignTokens.SpotifyList.banner - 4)
                .background(RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous).fill(DesignTokens.warning.opacity(0.12)))
                .padding(.bottom, 4)
        }
    }
}

/// "Added … to the queue", briefly, above the page dots.
private struct SpotifyNotice: View {
    let text: String
    let isWarning: Bool

    var body: some View {
        Text(text)
            .font(.islandCaption.weight(.medium))
            .foregroundStyle(isWarning ? DesignTokens.warning : DesignTokens.textPrimary)
            .lineLimit(1)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(DesignTokens.background).overlay(Capsule().strokeBorder(DesignTokens.surfaceStrong)))
            .accessibilityAddTraits(.updatesFrequently)
    }
}
