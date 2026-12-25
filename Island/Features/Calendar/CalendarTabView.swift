import SwiftUI

/// The Calendar app: today's date on a tile, and beside it what is coming up in the next day to three.
struct CalendarTabView: View {
    let store: CalendarStore
    /// The theme's colours for the date tile.
    let tile: ThemeVariant
    var isAnimating = true
    /// Opens Settings on Calendar's page, where access is allowed.
    let openSettings: () -> Void
    @State private var detailed: String?

    var body: some View {
        switch store.access {
        case .notAsked:
            StatusMessage(
                symbol: "calendar",
                title: "See what's coming up",
                message: "Charm Notch can show events from the calendars on this Mac, Google ones included. Allow it in Settings.",
                primary: StatusAction(title: "Open Settings", identifier: "calendar.settings", action: openSettings)
            )
        case .denied:
            StatusMessage(
                symbol: "calendar.badge.exclamationmark",
                title: "Calendar access is off",
                message: "Allow Charm Notch in System Settings › Privacy & Security › Calendars.",
                tint: DesignTokens.warning,
                primary: StatusAction(title: "Open System Settings", identifier: "calendar.privacy", action: Self.openPrivacySettings)
            )
        case .allowed:
            HStack(spacing: 12) {
                DateTile(store: store, variant: tile, isAnimating: isAnimating)
                // The countdown to the next event counts down while the island is open.
                TimelineView(.everyMinute) { _ in
                    EventList(store: store, detailed: $detailed)
                }
            }
            .padding(.horizontal, DesignTokens.contentInset)
            .padding(.top, 4)
            .padding(.bottom, 12)
        }
    }

    static func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
    }
}

/// Today's date on a softly lit, slowly shifting tile in the theme's colours.
private struct DateTile: View {
    let store: CalendarStore
    let variant: ThemeVariant
    let isAnimating: Bool

    var body: some View {
        let today = store.now()
        let count = store.remainingToday.count
        VStack(alignment: .leading, spacing: 0) {
            Text(today.formatted(.dateTime.month(.abbreviated).day()))
                .font(.islandHeadline)
            Spacer(minLength: 0)
            Text(today.formatted(.dateTime.weekday(.wide)))
            Text(count == 0 ? "No events left" : count == 1 ? "1 event left" : "\(count) events left")
                .opacity(0.8)
        }
        .font(.islandLabel)
        .foregroundStyle(DesignTokens.tileInk)
        .shadow(color: DesignTokens.scrim, radius: 4, y: 1)
        .padding(14)
        .frame(width: DesignTokens.calendarTileWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .leading)
        .background(ThemeBackdrop(variant: variant, meltHeight: 0, isAnimating: isAnimating))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.tileRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.tileRadius, style: .continuous).strokeBorder(DesignTokens.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calendar.today")
    }
}

private struct EventList: View {
    let store: CalendarStore
    @Binding var detailed: String?

    var body: some View {
        let days = store.days
        if days.isEmpty {
            Text(store.daysShown == 1 ? "Nothing else today." : "Nothing in the next \(store.daysShown) days.")
                .font(.islandFootnote)
                .foregroundStyle(DesignTokens.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let next = store.next
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(days) { day in
                        Text(store.title(for: day.date))
                            .font(.islandCaption.weight(.semibold))
                            .textCase(.uppercase)
                            .foregroundStyle(DesignTokens.textTertiary)
                            .padding(.leading, 10)
                            .padding(.top, day.id == days.first?.id ? 0 : 8)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(day.events) { event in
                            EventRow(
                                store: store, event: event,
                                countdown: event.id == next?.id ? store.countdown(to: event) : nil,
                                isDetailed: detailed == event.id
                            ) {
                                withAnimation(DesignTokens.quick) { detailed = detailed == event.id ? nil : event.id }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }
}

/// One event: its calendar's colour, its name and time, and for the next one how long until it starts. Clicking
/// it shows where it is and which calendar it is from, with a button for its link if it has one.
private struct EventRow: View {
    let store: CalendarStore
    let event: CalendarEvent
    let countdown: String?
    let isDetailed: Bool
    let toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        let source = store.source(of: event)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Capsule()
                        .fill(source?.color.color ?? DesignTokens.textTertiary)
                        .frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(event.title)
                            .font(.islandBody)
                            .foregroundStyle(DesignTokens.textPrimary)
                            .lineLimit(1)
                        Text(store.time(of: event))
                            .font(.islandCaption.monospacedDigit())
                            .foregroundStyle(DesignTokens.textSecondary)
                    }
                    Spacer(minLength: 6)
                    if let countdown {
                        Text(countdown)
                            .font(.islandLabel)
                            .foregroundStyle(DesignTokens.textPrimary)
                            .fixedSize()
                    }
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([event.title, store.time(of: event), countdown, source.map { "\($0.title) calendar" }].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(isDetailed ? "Hides the details" : "Shows the details")
            .accessibilityIdentifier("calendar.event")

            if isDetailed {
                HStack(spacing: 8) {
                    Text([source?.title, source?.account, event.location].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.textSecondary)
                        .lineLimit(1)
                    if let url = event.url {
                        Button("Open Link") { NSWorkspace.shared.open(url) }
                            .buttonStyle(PillButtonStyle(kind: .prominent))
                            .accessibilityIdentifier("calendar.link")
                    }
                }
                .padding(.leading, 19)
                .padding(.bottom, 6)
                .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.rowRadius, style: .continuous)
                .fill(isHovered || isDetailed ? DesignTokens.surface : .clear)
        )
        .onHover { isHovered = $0 }
        .animation(DesignTokens.quick, value: isHovered)
    }
}

/// Calendar's mark in the header: a calendar page with today's date on it.
struct CalendarHeaderGlyph: View {
    let store: CalendarStore
    let tint: Color

    var body: some View {
        // Checked each minute, so the date turns over at midnight with the island closed.
        TimelineView(.everyMinute) { _ in
            Image(systemName: "\(Calendar.current.component(.day, from: store.now())).calendar")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16, height: 16)
        }
    }
}
