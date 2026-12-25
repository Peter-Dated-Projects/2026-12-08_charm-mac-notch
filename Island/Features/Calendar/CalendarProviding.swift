import AppKit
import EventKit

/// One of the calendars on this Mac.
struct CalendarSource: Equatable, Identifiable {
    let id: String
    let title: String
    /// The account it belongs to, as macOS names it: "Google", "iCloud", "Subscribed".
    let account: String
    let color: RGB
}

struct CalendarEvent: Equatable, Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarID: String
    var location: String?
    /// A link the event carries, such as a video call.
    var url: URL?
}

/// Whether macOS lets Charm Notch read calendars.
enum CalendarAccess: Equatable {
    case notAsked
    case allowed
    case denied
}

/// The calendars on this Mac, read only. The live one is `EventKitCalendar`; tests and demos use `FakeCalendar`.
@MainActor
protocol CalendarProviding: AnyObject {
    var access: CalendarAccess { get }
    /// Asks macOS for access, which shows its prompt the first time. Called only from Allow in Settings → Calendar.
    func requestAccess() async -> CalendarAccess
    func calendars() -> [CalendarSource]
    func events(from start: Date, to end: Date) -> [CalendarEvent]
    /// Called when a calendar or an event changes, in Calendar or on a server.
    var onChange: () -> Void { get set }
}

/// macOS's own calendar database, through EventKit. Whatever accounts the user has added in System Settings →
/// Internet Accounts (Google, iCloud, Exchange) are in it, so Charm Notch signs in to nothing itself.
@MainActor
final class EventKitCalendar: CalendarProviding {
    var onChange: () -> Void = {}
    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        // Write-only access can't read events, which is all Charm Notch does.
        default: .denied
        }
    }

    func requestAccess() async -> CalendarAccess {
        _ = try? await store.requestFullAccessToEvents()
        // What the store read before it was allowed to is stale.
        store.reset()
        return access
    }

    func calendars() -> [CalendarSource] {
        guard access == .allowed else { return [] }
        return store.calendars(for: .event).map { calendar in
            CalendarSource(id: calendar.calendarIdentifier, title: calendar.title, account: calendar.source?.title ?? "", color: RGB(nsColor: calendar.color))
        }
        .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
    }

    // shortcut: read on the main thread, which is fine for the three days shown. Move it off if the range grows.
    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        guard access == .allowed else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).map { event in
            CalendarEvent(
                // A repeating event has one identifier for every occurrence, so the start tells them apart.
                id: "\(event.eventIdentifier ?? event.title ?? "")-\(event.startDate.timeIntervalSinceReferenceDate)",
                title: event.title ?? "Untitled",
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                calendarID: event.calendar.calendarIdentifier,
                location: event.location.flatMap { $0.isEmpty ? nil : $0 },
                url: event.url
            )
        }
    }
}

private extension RGB {
    init(nsColor color: NSColor?) {
        let srgb = color?.usingColorSpace(.sRGB) ?? .gray
        self.init(red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent)
    }
}

/// Made-up calendars and events around a moment that stands still, for tests, demos and screenshots.
@MainActor
final class FakeCalendar: CalendarProviding {
    var access: CalendarAccess
    var onChange: () -> Void = {}
    /// What `requestAccess` answers, as the user's choice in macOS's prompt would.
    var grantsOnRequest = true
    private(set) var requests = 0

    /// The same mid-afternoon the made-up weather starts from.
    static let now = FakeWeather.now

    init(access: CalendarAccess = .allowed) {
        self.access = access
    }

    func requestAccess() async -> CalendarAccess {
        requests += 1
        access = grantsOnRequest ? .allowed : .denied
        return access
    }

    static let work = CalendarSource(id: "work", title: "Work", account: "Google", color: RGB(0x4C8DFF))
    static let personal = CalendarSource(id: "personal", title: "Personal", account: "Google", color: RGB(0xB06CFF))
    static let family = CalendarSource(id: "family", title: "Family", account: "iCloud", color: RGB(0x35C98E))
    static let holidays = CalendarSource(id: "holidays", title: "Holidays", account: "Subscribed", color: RGB(0xFF9F43))

    func calendars() -> [CalendarSource] {
        access == .allowed ? [Self.work, Self.personal, Self.family, Self.holidays] : []
    }

    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        guard access == .allowed else { return [] }
        return Self.events.filter { $0.end > start && $0.start < end }
    }

    /// Minutes from `now`, for an event `length` minutes long.
    private static func event(_ title: String, in minutes: Double, length: Double, _ calendar: CalendarSource, location: String? = nil, url: String? = nil) -> CalendarEvent {
        let start = now.addingTimeInterval(minutes * 60)
        return CalendarEvent(id: title, title: title, start: start, end: start.addingTimeInterval(length * 60), isAllDay: false,
                             calendarID: calendar.id, location: location, url: url.flatMap(URL.init(string:)))
    }

    static let events: [CalendarEvent] = {
        let calendar = Calendar.current
        let dayAfter = calendar.startOfDay(for: now.addingTimeInterval(2 * 86_400))
        return [
            event("Stand-up", in: -390, length: 15, work),
            event("Design review", in: 42, length: 45, work, location: "Room 4A", url: "https://example.com/meet/design-review"),
            event("Launch check", in: 150, length: 30, work),
            event("Pick up the parcel", in: 18 * 60 + 15, length: 15, personal, location: "Post office"),
            event("Lunch with Sam", in: 21 * 60, length: 60, personal),
            CalendarEvent(id: "holiday", title: "Winter holiday begins", start: dayAfter, end: dayAfter.addingTimeInterval(86_400), isAllDay: true, calendarID: holidays.id),
            event("Family dinner", in: 50 * 60 + 30, length: 120, family),
        ]
    }()
}
