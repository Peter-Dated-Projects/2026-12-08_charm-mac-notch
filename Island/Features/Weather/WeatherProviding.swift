import Foundation

/// Somewhere to show the weather for.
struct WeatherPlace: Codable, Equatable, Identifiable {
    /// "Toronto"
    var name: String
    /// "Ontario, Canada": what tells two places of one name apart.
    var region: String
    var latitude: Double
    var longitude: Double
    /// The place's own time zone, so its hours and days are its own. Nil falls back to this Mac's.
    var timeZone: String?

    var id: String { "\(latitude),\(longitude)" }

    var calendar: Calendar {
        var calendar = Calendar.current
        if let zone = timeZone.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
        return calendar
    }
}

/// What the sky is doing, as much as the island tells apart.
struct WeatherCondition: Equatable {
    enum Kind: Equatable {
        case clear, fair, partlyCloudy, cloudy, fog, rain, sleet, snow, thunder
    }

    enum Intensity: Equatable {
        case light, moderate, heavy
    }

    var kind: Kind
    var intensity: Intensity = .moderate
    var isNight = false

    /// "Light snow", "Partly cloudy".
    var title: String {
        switch kind {
        case .clear: "Clear"
        case .fair: "Mostly clear"
        case .partlyCloudy: "Partly cloudy"
        case .cloudy: "Cloudy"
        case .fog: "Fog"
        case .thunder: "Thunderstorm"
        case .rain: falling("rain")
        case .sleet: falling("sleet")
        case .snow: falling("snow")
        }
    }

    private func falling(_ what: String) -> String {
        switch intensity {
        case .light: "Light \(what)"
        case .moderate: what.capitalized
        case .heavy: "Heavy \(what)"
        }
    }

    /// The SF Symbol that draws it.
    var symbol: String {
        switch kind {
        case .clear, .fair: isNight ? "moon.stars" : "sun.max"
        case .partlyCloudy: isNight ? "cloud.moon" : "cloud.sun"
        case .cloudy: "cloud"
        case .fog: "cloud.fog"
        case .thunder: "cloud.bolt.rain"
        case .sleet: "cloud.sleet"
        case .snow: "cloud.snow"
        case .rain:
            switch intensity {
            case .light: "cloud.drizzle"
            case .moderate: "cloud.rain"
            case .heavy: "cloud.heavyrain"
            }
        }
    }
}

/// One step of a forecast: the temperature at `date`, in °C, and the sky from then until the next step.
struct WeatherReading: Equatable {
    let date: Date
    let temperature: Double
    let condition: WeatherCondition?
    /// The wind at `date`, in m/s: a 10-minute average, 10 m above the ground. MET Norway's compact forecast has no
    /// gusts (only its complete one does, and only for the Nordic region), so this is all there is.
    var windSpeed: Double? = nil
}

/// A forecast as its source gave it: readings in time order, hourly at first and further apart later on.
struct WeatherForecast: Equatable {
    let readings: [WeatherReading]
    /// When the source will have a newer one. It is not asked again before then.
    let expires: Date
}

enum WeatherError: LocalizedError, Equatable {
    /// This build has no contact to identify itself with, so it sends nothing.
    case notConfigured
    /// The source turned the request away. It does that to clients it can't identify.
    case refused
    /// Too many requests. Nothing more is sent for a while.
    case throttled
    case badResponse(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Weather isn't set up in this build."
        case .refused: "The weather service turned the request away."
        case .throttled: "The weather service is busy. Charm Notch will try again later."
        case .badResponse(let status): "The weather service answered with an error (\(status))."
        case .unreadable: "The forecast couldn't be read."
        }
    }
}

/// Where forecasts come from. The live one is `MetNorwayWeather`; tests and demos use `FakeWeather`.
protocol WeatherProviding: Sendable {
    /// `contact` is the user's email or web address, which MET Norway's terms ask every request to carry.
    func forecast(for place: WeatherPlace, contact: String) async throws -> WeatherForecast
}

/// Finds places by name.
protocol PlaceSearching: Sendable {
    func search(_ text: String) async throws -> [WeatherPlace]
}

// MARK: - What the island shows of a forecast

extension WeatherForecast {
    /// A day's lowest and highest temperature, and its sky around midday.
    struct Day: Equatable, Identifiable {
        let date: Date
        let low: Double
        let high: Double
        let condition: WeatherCondition?

        var id: Date { date }
    }

    /// The reading in force at `now`: the latest one that has begun, or the first if none has.
    func current(at now: Date) -> WeatherReading? {
        readings.last { $0.date <= now } ?? readings.first
    }

    /// The next few readings after `now`.
    func hours(after now: Date, count: Int = 6) -> [WeatherReading] {
        Array(readings.filter { $0.date > now }.prefix(count))
    }

    /// The rest of today: from the reading in force to the end of the place's day.
    func today(at now: Date, calendar: Calendar) -> Day? {
        guard let current = current(at: now) else { return nil }
        return day(calendar.startOfDay(for: now), readings: readings.filter { $0.date >= current.date }, calendar: calendar)
    }

    /// The days after today, as many as the forecast covers, up to `count`.
    func days(after now: Date, calendar: Calendar, count: Int = 5) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (1...count).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: today).flatMap { day($0, readings: readings, calendar: calendar) }
        }
    }

    // shortcut: later days have a reading every 6 hours, so their high and low come from four readings. Read
    // air_temperature_max and _min from MET Norway's /complete if that proves too coarse.
    private func day(_ start: Date, readings: [WeatherReading], calendar: Calendar) -> Day? {
        let inDay = readings.filter { calendar.isDate($0.date, inSameDayAs: start) }
        guard let low = inDay.map(\.temperature).min(), let high = inDay.map(\.temperature).max() else { return nil }
        let noon = start.addingTimeInterval(12 * 3600)
        let midday = inDay.filter { $0.condition != nil }.min { abs($0.date.timeIntervalSince(noon)) < abs($1.date.timeIntervalSince(noon)) }
        return Day(date: start, low: low, high: high, condition: midday?.condition)
    }

    /// When the sky is next forecast to change from what it is doing now, within half a day.
    func nextChange(after now: Date) -> Date? {
        guard let current = current(at: now), let kind = current.condition?.kind else { return nil }
        let limit = now.addingTimeInterval(12 * 3600)
        return readings.first { $0.date > now && $0.date <= limit && $0.condition != nil && $0.condition?.kind != kind }?.date
    }
}

/// Celsius or Fahrenheit. Forecasts are kept in °C and turned into the user's unit when shown.
enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius
    case fahrenheit

    var id: Self { self }

    var title: String { self == .celsius ? "°C" : "°F" }

    /// What a Mac set up for this region uses.
    static var regional: TemperatureUnit { Locale.current.measurementSystem == .us ? .fahrenheit : .celsius }

    func value(_ celsius: Double) -> Double {
        self == .celsius ? celsius : celsius * 9 / 5 + 32
    }

    /// "−2°", with a real minus sign and never "−0°".
    func text(_ celsius: Double) -> String {
        let rounded = Int(value(celsius).rounded())
        return rounded < 0 ? "−\(-rounded)°" : "\(rounded)°"
    }
}

// MARK: - Fakes

/// A made-up forecast that is the same every time, for tests, demos and screenshots. It asks nothing of anyone.
struct FakeWeather: WeatherProviding {
    var failure: WeatherError?
    /// Every reading's wind, in m/s: a breeze by default, a gale for the windy demo.
    var windSpeed = 3.0

    /// The moment the made-up forecast starts from: mid-afternoon on a winter Thursday in Toronto.
    static let now = Date(timeIntervalSince1970: 1_797_539_400)  // 2026-12-17 20:30 UTC, 15:30 in Toronto
    static let place = WeatherPlace(name: "Toronto", region: "Ontario, Canada", latitude: 43.65, longitude: -79.38, timeZone: "America/Toronto")

    func forecast(for place: WeatherPlace, contact: String) async throws -> WeatherForecast {
        if let failure { throw failure }
        let readings = Self.forecast.readings.map { reading in
            var reading = reading
            reading.windSpeed = windSpeed
            return reading
        }
        return WeatherForecast(readings: readings, expires: Self.forecast.expires)
    }

    /// Snow easing off in the evening, a clear cold night, then a mixed week. Hourly for two days, then every six hours.
    static let forecast: WeatherForecast = {
        let start = now.addingTimeInterval(-30 * 60)
        let sky: [(until: Int, WeatherCondition)] = [
            (3, WeatherCondition(kind: .snow, intensity: .light)),
            (5, WeatherCondition(kind: .cloudy)),
            (15, WeatherCondition(kind: .clear, isNight: true)),
            (22, WeatherCondition(kind: .partlyCloudy)),
            (30, WeatherCondition(kind: .snow, intensity: .light)),
            (48, WeatherCondition(kind: .cloudy)),
        ]
        var readings: [WeatherReading] = []
        for hour in 0..<48 {
            // Coldest before dawn, warmest mid-afternoon; the reading in force at `now` is −2°.
            let temperature = -5.4 + 3.5 * cos(Double(hour + 1) / 24 * 2 * .pi) - Double(hour) / 40
            readings.append(WeatherReading(date: start.addingTimeInterval(Double(hour) * 3600), temperature: temperature,
                                           condition: sky.first { hour < $0.until }?.1))
        }
        let later: [WeatherCondition.Kind] = [.snow, .fair, .rain, .clear, .cloudy]
        for step in 0..<20 {
            let hour = 48 + step * 6
            let temperature = -3 + 4 * cos(Double(hour + 1) / 24 * 2 * .pi) + Double(step) / 5
            readings.append(WeatherReading(date: start.addingTimeInterval(Double(hour) * 3600), temperature: temperature,
                                           condition: WeatherCondition(kind: later[(step / 4) % later.count])))
        }
        return WeatherForecast(readings: readings, expires: now.addingTimeInterval(30 * 60))
    }()
}

/// A handful of cities, found by the start of their name.
struct FakePlaceSearch: PlaceSearching {
    static let places = [
        FakeWeather.place,
        WeatherPlace(name: "Amsterdam", region: "North Holland, Netherlands", latitude: 52.37, longitude: 4.9, timeZone: "Europe/Amsterdam"),
        WeatherPlace(name: "Tokyo", region: "Japan", latitude: 35.68, longitude: 139.69, timeZone: "Asia/Tokyo"),
        WeatherPlace(name: "Lisbon", region: "Portugal", latitude: 38.72, longitude: -9.14, timeZone: "Europe/Lisbon"),
    ]

    func search(_ text: String) async throws -> [WeatherPlace] {
        Self.places.filter { $0.name.lowercased().hasPrefix(text.trimmingCharacters(in: .whitespaces).lowercased()) }
    }
}
