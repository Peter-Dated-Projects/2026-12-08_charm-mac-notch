import Foundation
import Observation

/// The Weather app's state: the chosen place, its forecast, and the unit to show it in.
///
/// It asks for a forecast when the one in hand has run out, and at most about once an hour, at an uneven minute:
/// the source asks that traffic not pile up on the hour. With Weather switched off it asks nothing.
@MainActor
@Observable
final class WeatherStore {
    enum Status: Equatable {
        case idle
        case loading
        case failed(String)
    }

    private(set) var place: WeatherPlace?
    private(set) var forecast: WeatherForecast?
    private(set) var status = Status.idle
    var unit: TemperatureUnit {
        didSet { preferences.weatherUnit = unit.rawValue }
    }
    /// The pane on show: 0 Today, 1 Week. It lives here, not in `IslandState.panes`, because each pane is its own
    /// height, as Spotify's pages are.
    var pane = 0
    /// The user's email or web address for MET Norway, saved once they accept its terms. Nothing is asked without it.
    private(set) var contact: String?
    var isConfigured: Bool { contact != nil }

    @ObservationIgnored private let provider: WeatherProviding
    @ObservationIgnored private let preferences: Preferences
    /// The time, which demos and tests hold still so the same forecast always reads the same.
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt = Date.distantPast
    /// After a failure, how long before another try.
    @ObservationIgnored var retryInterval: TimeInterval = 5 * 60

    init(provider: WeatherProviding, preferences: Preferences, now: @escaping () -> Date = Date.init) {
        self.provider = provider
        self.preferences = preferences
        self.now = now
        contact = MetNorwayWeather.contact(preferences.weatherContact)
        place = preferences.weatherPlace
        unit = preferences.weatherUnit.flatMap(TemperatureUnit.init(rawValue:)) ?? .regional
    }

    /// The place's own calendar, so "today" and the hours are the place's.
    var calendar: Calendar { place?.calendar ?? .current }

    func setPlace(_ place: WeatherPlace?) {
        guard place != self.place else { return }
        self.place = place
        preferences.weatherPlace = place
        forecast = nil
        status = .idle
        lastAttempt = .distantPast
        if place != nil { Task { await refreshIfNeeded() } }
    }

    /// Saves the contact the user gave when accepting MET Norway's terms, and asks for a forecast with it. Nil
    /// removes it and Weather asks nothing again. False when `text` isn't an email or web address.
    @discardableResult
    func setContact(_ text: String?) -> Bool {
        let contact = text.flatMap(MetNorwayWeather.contact)
        guard text == nil || contact != nil else { return false }
        self.contact = contact
        preferences.weatherContact = contact
        status = .idle
        lastAttempt = .distantPast
        if contact == nil { forecast = nil } else { Task { await refreshIfNeeded() } }
        return true
    }

    /// Asks for a forecast if there is somewhere to ask about and the one in hand has run out.
    func refreshIfNeeded() async {
        guard contact != nil, let place, status != .loading else { return }
        if let forecast, now() < forecast.expires { return }
        guard now().timeIntervalSince(lastAttempt) >= retryInterval else { return }
        await load(place)
    }

    /// Try Again: asks now, whatever went wrong last time. The source's own "not before" still holds.
    func retry() async {
        guard contact != nil, let place, status != .loading else { return }
        await load(place)
    }

    private func load(_ place: WeatherPlace) async {
        guard let contact else { return }
        lastAttempt = now()
        status = .loading
        do {
            let forecast = try await provider.forecast(for: place, contact: contact)
            // The user may have picked somewhere else while this was on its way.
            guard place == self.place else { return }
            self.forecast = forecast
            status = .idle
        } catch {
            guard place == self.place else { return }
            status = .failed(error.localizedDescription)
        }
    }

    /// Weather is in the notch: keep its forecast current.
    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshIfNeeded()
                // About hourly, and never on the hour.
                try? await Task.sleep(for: .seconds(Double.random(in: 50 * 60...70 * 60)))
            }
        }
    }

    /// Weather was switched off: nothing more is asked.
    func stop() {
        loop?.cancel()
        loop = nil
    }

    var isRunning: Bool { loop != nil }

    // MARK: What the panel shows

    /// The Weather app's content height: today's row of hours needs less than the week or a message.
    var contentHeight: CGFloat {
        guard pane == 0, current != nil else { return DesignTokens.weatherHeight }
        return DesignTokens.weatherSummaryHeight + 1 + DesignTokens.weatherHoursHeight + DesignTokens.paneDotsHeight
    }

    var current: WeatherReading? { forecast?.current(at: now()) }

    var hours: [WeatherReading] { forecast?.hours(after: now()) ?? [] }

    var today: WeatherForecast.Day? { forecast?.today(at: now(), calendar: calendar) }

    var days: [WeatherForecast.Day] { forecast?.days(after: now(), calendar: calendar) ?? [] }

    /// Above this, in m/s (20 km/h), the island says it's windy and draws the wind.
    static let windyAbove = 20 / 3.6

    var isWindy: Bool { (current?.windSpeed ?? 0) > Self.windyAbove }

    /// What the backdrop draws: the sky now, and the wind if there is enough of it.
    var scene: WeatherScene? { current.map { WeatherScene(condition: $0.condition, windy: isWindy) } }

    /// "20 km/h", or "12 mph" for someone who reads °F.
    func wind(_ metresPerSecond: Double) -> String {
        unit == .fahrenheit ? "\(Int((metresPerSecond * 2.236_94).rounded())) mph" : "\(Int((metresPerSecond * 3.6).rounded())) km/h"
    }

    /// "Light snow until about 6 PM", that nothing changes for a while, or "Windy, 32 km/h wind".
    var outlook: String? {
        if isWindy, let speed = current?.windSpeed { return "Windy, \(wind(speed)) wind" }
        guard let forecast, let condition = current?.condition else { return nil }
        guard let change = forecast.nextChange(after: now()) else { return "\(condition.title) for the next 12 hours" }
        return "\(condition.title) until about \(hour(change))"
    }

    /// An hour of the place's day, the way this Mac writes hours: "6 PM" or "18".
    func hour(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    func weekday(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    func temperature(_ celsius: Double) -> String { unit.text(celsius) }
}
