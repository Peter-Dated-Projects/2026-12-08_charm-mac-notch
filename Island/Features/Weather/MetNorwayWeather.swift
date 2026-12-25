import Foundation
import OSLog

private let log = Logger(subsystem: "app.charm.Island", category: "weather")

/// Forecasts from MET Norway's Locationforecast 2.0 (api.met.no), free under CC BY 4.0.
///
/// Its terms (https://api.met.no/doc/TermsOfService) shape this file:
/// - **Identify yourself.** Every request carries a User-Agent with the app's name and the contact the user gave in
///   Settings → Weather when accepting the terms. Without one, `WeatherStore` asks for nothing.
/// - **Don't repeat a request before its `Expires`.** The last answer for each place is kept on disk with that
///   time, so not even a relaunch asks early. After it, the request carries `If-Modified-Since`.
/// - **Coordinates to at most 4 decimals.** They are sent with 2, about a kilometre, which is plenty for weather
///   and says less about where the user is.
final class MetNorwayWeather: WeatherProviding, @unchecked Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let endpoint = URL(string: "https://api.met.no/weatherapi/locationforecast/2.0/compact")!
    /// How long nothing is asked after the service says it is being asked too much.
    static let backOff: TimeInterval = 60 * 60
    /// What an answer with no `Expires` is good for.
    static let defaultLifetime: TimeInterval = 30 * 60

    private let version: String
    private let directory: URL
    private let transport: Transport
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    /// One place's last answer, as it is kept on disk.
    private struct Entry: Codable {
        var body: Data?
        var lastModified: String?
        var expires: Date
    }

    init(version: String, directory: URL, transport: Transport? = nil, now: @escaping @Sendable () -> Date = Date.init) {
        self.version = version
        self.directory = directory
        self.now = now
        self.transport = transport ?? { request in
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WeatherError.unreadable }
            return (data, http)
        }
        if let data = try? Data(contentsOf: Self.file(in: directory)), let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
    }

    static func defaultDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Island/Weather", isDirectory: true)
    }

    /// An email or web address fit for a header: trimmed, printable ASCII with no spaces, with a dot in it. Nil
    /// for anything else, so nothing the user types can add a line to a request.
    static func contact(_ text: String?) -> String? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard (5...200).contains(text.count), text.contains("."),
              text.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else { return nil }
        return text
    }

    func forecast(for place: WeatherPlace, contact: String) async throws -> WeatherForecast {
        guard let contact = Self.contact(contact) else { throw WeatherError.notConfigured }
        let userAgent = "CharmNotch/\(version) \(contact)"
        let key = Self.key(for: place)
        let cached = entry(key)
        if let cached, now() < cached.expires {
            // Still current, or still backing off: nothing is sent.
            guard let body = cached.body else { throw WeatherError.throttled }
            return try Self.parse(body, expires: cached.expires)
        }

        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "lat", value: Self.coordinate(place.latitude)), URLQueryItem(name: "lon", value: Self.coordinate(place.longitude))]
        var request = URLRequest(url: components.url!)
        // The cache here is ours: when to ask again is decided above, not by URLSession.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let cached, cached.body != nil, let lastModified = cached.lastModified {
            request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
        }

        let (data, response) = try await transport(request)
        let expires = response.value(forHTTPHeaderField: "Expires").flatMap(Self.httpDate) ?? now().addingTimeInterval(Self.defaultLifetime)
        switch response.statusCode {
        case 200, 203:
            // 203 is MET Norway's notice that this version of the product is on its way out.
            if response.statusCode == 203 { log.notice("api.met.no says locationforecast/2.0 is deprecated") }
            let forecast = try Self.parse(data, expires: expires)
            store(Entry(body: data, lastModified: response.value(forHTTPHeaderField: "Last-Modified"), expires: expires), for: key)
            return forecast
        case 304:
            guard let cached, let body = cached.body else { throw WeatherError.unreadable }
            store(Entry(body: body, lastModified: cached.lastModified, expires: expires), for: key)
            return try Self.parse(body, expires: expires)
        case 429:
            // Keep what there is, and ask nothing for a while.
            store(Entry(body: cached?.body, lastModified: cached?.lastModified, expires: now().addingTimeInterval(Self.backOff)), for: key)
            throw WeatherError.throttled
        case 403:
            throw WeatherError.refused
        default:
            throw WeatherError.badResponse(response.statusCode)
        }
    }

    // MARK: Requests

    /// Two decimals, with a point whatever the Mac's region.
    static func coordinate(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func key(for place: WeatherPlace) -> String {
        "\(coordinate(place.latitude)),\(coordinate(place.longitude))"
    }

    /// "Thu, 17 Dec 2026 13:07:21 GMT"
    static func httpDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }

    // MARK: The answer kept on disk

    private static func file(in directory: URL) -> URL {
        directory.appendingPathComponent("forecasts.json")
    }

    private func entry(_ key: String) -> Entry? {
        lock.withLock { entries[key] }
    }

    private func store(_ entry: Entry, for key: String) {
        let snapshot = lock.withLock {
            // Only the place on show matters: a place the user moved away from is not kept.
            entries = [key: entry]
            return entries
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(snapshot).write(to: Self.file(in: directory), options: .atomic)
        } catch {
            log.error("couldn't keep the forecast: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Reading the forecast

    /// The parts of the reply the island uses.
    private struct Reply: Decodable {
        struct Properties: Decodable {
            let timeseries: [Step]
        }

        struct Step: Decodable {
            let time: Date
            let data: StepData
        }

        struct StepData: Decodable {
            let instant: Instant
            let nextHour: Period?
            let nextSixHours: Period?
            let nextTwelveHours: Period?

            enum CodingKeys: String, CodingKey {
                case instant
                case nextHour = "next_1_hours"
                case nextSixHours = "next_6_hours"
                case nextTwelveHours = "next_12_hours"
            }
        }

        struct Instant: Decodable {
            let details: [String: Double]
        }

        struct Period: Decodable {
            struct Summary: Decodable {
                let symbol: String

                enum CodingKeys: String, CodingKey {
                    case symbol = "symbol_code"
                }
            }

            let summary: Summary?
        }

        let properties: Properties
    }

    static func parse(_ data: Data, expires: Date) throws -> WeatherForecast {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let reply = try? decoder.decode(Reply.self, from: data) else { throw WeatherError.unreadable }
        let readings = reply.properties.timeseries.compactMap { step -> WeatherReading? in
            guard let temperature = step.data.instant.details["air_temperature"] else { return nil }
            // The sky for the stretch this step covers: an hour early on, six further out.
            let symbol = (step.data.nextHour ?? step.data.nextSixHours ?? step.data.nextTwelveHours)?.summary?.symbol
            return WeatherReading(date: step.time, temperature: temperature, condition: symbol.flatMap(WeatherCondition.init(metNorwaySymbol:)),
                                  windSpeed: step.data.instant.details["wind_speed"])
        }
        guard !readings.isEmpty else { throw WeatherError.unreadable }
        return WeatherForecast(readings: readings.sorted { $0.date < $1.date }, expires: expires)
    }
}

extension WeatherCondition {
    /// MET Norway's `symbol_code`: "lightsnow", "partlycloudy_night", "heavyrainshowersandthunder_day", …
    init?(metNorwaySymbol code: String) {
        let parts = code.lowercased().split(separator: "_", maxSplits: 1)
        guard let name = parts.first.map(String.init) else { return nil }
        let kind: Kind
        if name.contains("thunder") {
            kind = .thunder
        } else if name.contains("sleet") {
            kind = .sleet
        } else if name.contains("snow") {
            kind = .snow
        } else if name.contains("rain") {
            kind = .rain
        } else {
            switch name {
            case "fog": kind = .fog
            case "cloudy": kind = .cloudy
            case "partlycloudy": kind = .partlyCloudy
            case "fair": kind = .fair
            case "clearsky": kind = .clear
            default: return nil
            }
        }
        let intensity: Intensity = name.hasPrefix("light") ? .light : name.hasPrefix("heavy") ? .heavy : .moderate
        self.init(kind: kind, intensity: intensity, isNight: parts.count > 1 && parts[1] == "night")
    }
}
