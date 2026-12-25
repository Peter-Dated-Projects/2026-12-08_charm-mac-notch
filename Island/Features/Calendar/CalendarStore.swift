import Foundation
import Observation

/// The Calendar app's state: whether calendars may be read, which ones are shown, and what is coming up.
@MainActor
@Observable
final class CalendarStore {
    static let daysRange = 1...3

    private(set) var access: CalendarAccess
    private(set) var calendars: [CalendarSource] = []
    /// Events in the days shown, in the calendars shown, in the order they start. All-day ones lead their day.
    private(set) var events: [CalendarEvent] = []
    /// Calendars the user has switched off, by identifier.
    private(set) var hidden: Set<String>
    private var storedDays: Int

    @ObservationIgnored private let provider: CalendarProviding
    @ObservationIgnored private let preferences: Preferences
    /// The time, which demos and tests hold still.
    @ObservationIgnored let now: () -> Date
    /// Whether Calendar is in the notch. Switched off, a change to the calendars reads nothing.
    @ObservationIgnored var isOn: () -> Bool = { true }

    init(provider: CalendarProviding, preferences: Preferences, now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.preferences = preferences
        self.now = now
        access = provider.access
        hidden = Set(preferences.calendarHidden)
        storedDays = preferences.calendarDays
        provider.onChange = { [weak self] in
            if let self, self.isOn() { self.reload() }
        }
    }

    /// How many days the list covers, today included.
    var daysShown: Int {
        get { min(max(storedDays, Self.daysRange.lowerBound), Self.daysRange.upperBound) }
        set {
            storedDays = min(max(newValue, Self.daysRange.lowerBound), Self.daysRange.upperBound)
            preferences.calendarDays = storedDays
            reload()
        }
    }

    /// Allow, in Settings → Calendar: the one place macOS is asked.
    func requestAccess() async {
        access = await provider.requestAccess()
        reload()
    }

    func isShown(_ calendar: CalendarSource) -> Bool { !hidden.contains(calendar.id) }

    func setShown(_ calendar: CalendarSource, _ shown: Bool) {
        if shown { hidden.remove(calendar.id) } else { hidden.insert(calendar.id) }
        preferences.calendarHidden = hidden.sorted()
        reload()
    }

    /// Reads the calendars again. Called at launch, when they change, and when the island opens.
    func reload() {
        access = provider.access
        guard access == .allowed else {
            calendars = []
            events = []
            return
        }
        calendars = provider.calendars()
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now())
        guard let end = calendar.date(byAdding: .day, value: daysShown, to: start) else { return }
        events = provider.events(from: start, to: end)
            .filter { !hidden.contains($0.calendarID) }
            .sorted { ($0.isAllDay ? 0 : 1, $0.start, $0.title) < ($1.isAllDay ? 0 : 1, $1.start, $1.title) }
    }

    // MARK: What the panel shows

    struct Day: Identifiable {
        let date: Date
        let events: [CalendarEvent]

        var id: Date { date }
    }

    /// Each day shown that still has something in it: for today, only what hasn't ended.
    var days: [Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now())
        return (0..<daysShown).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
            // An event belongs to every day it touches, so one that runs past midnight is listed on both.
            let inDay = events.filter { $0.start < next && $0.end > date && $0.end > now() }
            return inDay.isEmpty ? nil : Day(date: date, events: inDay)
        }
    }

    /// What is left of today, for the date tile's count and the closed island.
    var remainingToday: [CalendarEvent] {
        days.first { Calendar.current.isDate($0.date, inSameDayAs: now()) }?.events ?? []
    }

    /// The timed event that is on now, or else the next one to start.
    var next: CalendarEvent? {
        events.filter { !$0.isAllDay && $0.end > now() }.min { $0.start < $1.start }
    }

    func source(of event: CalendarEvent) -> CalendarSource? {
        calendars.first { $0.id == event.calendarID }
    }

    /// "now", "in 42 min", "in 3 h": how long until `event` starts. Nil for all-day events and ones over a day off.
    func countdown(to event: CalendarEvent) -> String? {
        guard !event.isAllDay else { return nil }
        let minutes = Int((event.start.timeIntervalSince(now()) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        return minutes < 24 * 60 ? "in \(minutes / 60) h" : nil
    }

    /// "Today", "Tomorrow", or the weekday.
    func title(for day: Date) -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now())
        if calendar.isDate(day, inSameDayAs: today) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: today), calendar.isDate(day, inSameDayAs: tomorrow) { return "Tomorrow" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    /// "4:15 – 5:00 PM", or "All day".
    func time(of event: CalendarEvent) -> String {
        event.isAllDay ? "All day" : (event.start..<event.end).formatted(.interval.hour().minute())
    }
}
