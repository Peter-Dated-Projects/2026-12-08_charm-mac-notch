import XCTest
@testable import Island

/// Weather: reading a forecast, what the island shows of it, and the rules the live feed keeps to.
@MainActor
final class WeatherTests: XCTestCase {
    // MARK: The forecast service's reply

    /// A reply in MET Norway's shape, made by hand: three hourly steps, then one that covers six hours.
    private static let reply = Data("""
    {"type":"Feature","geometry":{"type":"Point","coordinates":[-79.38,43.65,90]},
     "properties":{"meta":{"updated_at":"2026-12-17T20:12:00Z","units":{"air_temperature":"celsius"}},
      "timeseries":[
       {"time":"2026-12-17T21:00:00Z","data":{"instant":{"details":{"air_temperature":-2.4,"wind_speed":3.1}},
         "next_1_hours":{"summary":{"symbol_code":"lightsnow"},"details":{"precipitation_amount":0.2}},
         "next_6_hours":{"summary":{"symbol_code":"snow"},"details":{"precipitation_amount":1.4}}}},
       {"time":"2026-12-17T20:00:00Z","data":{"instant":{"details":{"air_temperature":-2.0}},
         "next_1_hours":{"summary":{"symbol_code":"lightsnow"}}}},
       {"time":"2026-12-17T22:00:00Z","data":{"instant":{"details":{"air_temperature":-3.1}},
         "next_1_hours":{"summary":{"symbol_code":"partlycloudy_night"}}}},
       {"time":"2026-12-18T00:00:00Z","data":{"instant":{"details":{"air_temperature":-5.5}},
         "next_6_hours":{"summary":{"symbol_code":"clearsky_night"}}}},
       {"time":"2026-12-18T06:00:00Z","data":{"instant":{"details":{"relative_humidity":80.0}}}}
      ]}}
    """.utf8)

    func testAReplyIsReadIntoReadingsInTimeOrder() throws {
        let expires = Date(timeIntervalSince1970: 1_797_541_000)
        let forecast = try MetNorwayWeather.parse(Self.reply, expires: expires)
        XCTAssertEqual(forecast.expires, expires)
        XCTAssertEqual(forecast.readings.map(\.temperature), [-2.0, -2.4, -3.1, -5.5], "a step with no temperature is left out")
        XCTAssertEqual(forecast.readings.first?.date, ISO8601DateFormatter().date(from: "2026-12-17T20:00:00Z"))
        XCTAssertEqual(forecast.readings[1].condition, WeatherCondition(kind: .snow, intensity: .light), "the next hour's sky, when there is one")
        XCTAssertEqual(forecast.readings[2].condition, WeatherCondition(kind: .partlyCloudy, isNight: true))
        XCTAssertEqual(forecast.readings[3].condition, WeatherCondition(kind: .clear, isNight: true), "further out a step covers six hours")
        XCTAssertEqual(forecast.readings[1].windSpeed, 3.1, "the wind, when the step has it")
        XCTAssertNil(forecast.readings[0].windSpeed)

        XCTAssertThrowsError(try MetNorwayWeather.parse(Data("{}".utf8), expires: expires))
        XCTAssertThrowsError(try MetNorwayWeather.parse(Data(#"{"properties":{"timeseries":[]}}"#.utf8), expires: expires))
    }

    func testTheServicesSymbolsBecomeConditions() {
        let cases: [(String, WeatherCondition.Kind, WeatherCondition.Intensity, Bool)] = [
            ("clearsky_day", .clear, .moderate, false), ("clearsky_night", .clear, .moderate, true), ("fair_polartwilight", .fair, .moderate, false),
            ("partlycloudy_night", .partlyCloudy, .moderate, true), ("cloudy", .cloudy, .moderate, false), ("fog", .fog, .moderate, false),
            ("lightrain", .rain, .light, false), ("heavyrainshowers_day", .rain, .heavy, false), ("sleet", .sleet, .moderate, false),
            ("lightsnowshowers_night", .snow, .light, true), ("heavysnow", .snow, .heavy, false),
            ("rainandthunder", .thunder, .moderate, false), ("lightssnowshowersandthunder_day", .thunder, .light, false),
        ]
        for (code, kind, intensity, night) in cases {
            XCTAssertEqual(WeatherCondition(metNorwaySymbol: code), WeatherCondition(kind: kind, intensity: intensity, isNight: night), code)
        }
        XCTAssertNil(WeatherCondition(metNorwaySymbol: "something-new"), "an unknown symbol shows no sky rather than a wrong one")
        XCTAssertEqual(WeatherCondition(kind: .snow, intensity: .light).title, "Light snow")
        XCTAssertEqual(WeatherCondition(kind: .rain, intensity: .heavy).symbol, "cloud.heavyrain")
        XCTAssertEqual(WeatherCondition(kind: .clear, isNight: true).symbol, "moon.stars")
    }

    // MARK: The rules the live feed keeps to

    /// Stands in for the network: answers from a list, and remembers what it was asked.
    private final class Network: @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [(status: Int, headers: [String: String], body: Data)] = []
        private(set) var requests: [URLRequest] = []

        func answer(_ status: Int, headers: [String: String] = [:], body: Data = Data()) {
            lock.withLock { answers.append((status, headers, body)) }
        }

        func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
            try lock.withLock {
                requests.append(request)
                guard !answers.isEmpty else { throw URLError(.notConnectedToInternet) }
                let answer = answers.removeFirst()
                return (answer.body, HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: nil, headerFields: answer.headers)!)
            }
        }
    }

    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_797_539_400)
    }

    private static let contact = "example.com/contact"

    private func feed(network: Network, clock: Clock, directory: URL) -> MetNorwayWeather {
        MetNorwayWeather(version: "1.2", directory: directory, transport: { try network.send($0) }, now: { clock.now })
    }

    func testWithNoContactNothingIsSent() async {
        let network = Network()
        let feed = feed(network: network, clock: Clock(), directory: TestSupport.temporaryDirectory(for: self))
        // Not an address, or one that would add a line to the request.
        for contact in ["", "   ", "me", "me@example.com\r\nX-Evil: 1", "me @example.com", "mé@example.com"] {
            XCTAssertNil(MetNorwayWeather.contact(contact), contact)
            do {
                _ = try await feed.forecast(for: FakeWeather.place, contact: contact)
                XCTFail("it must not answer")
            } catch {
                XCTAssertEqual(error as? WeatherError, .notConfigured)
            }
        }
        XCTAssertEqual(network.requests.count, 0)
        XCTAssertEqual(MetNorwayWeather.contact("  me@example.com "), "me@example.com")
        XCTAssertEqual(MetNorwayWeather.contact("https://example.com/contact"), "https://example.com/contact")

        // The store asks for nothing until the user gives a contact, keeps the one they give, and stops on Remove.
        let preferences = TestSupport.preferences(for: self)
        let store = WeatherStore(provider: FakeWeather(), preferences: preferences, now: { FakeWeather.now })
        store.setPlace(FakeWeather.place)
        await store.refreshIfNeeded()
        XCTAssertFalse(store.isConfigured)
        XCTAssertNil(store.forecast)
        XCTAssertFalse(store.setContact("not an address"))
        XCTAssertNil(preferences.weatherContact)
        XCTAssertTrue(store.setContact(" me@example.com "))
        XCTAssertEqual(preferences.weatherContact, "me@example.com")
        await TestSupport.waitUntil { store.forecast != nil }
        XCTAssertNotNil(store.forecast, "a forecast as soon as there is a contact")
        XCTAssertEqual(WeatherStore(provider: FakeWeather(), preferences: preferences).contact, "me@example.com", "kept across launches")
        store.setContact(nil)
        XCTAssertFalse(store.isConfigured)
        XCTAssertNil(store.forecast)
        XCTAssertNil(preferences.weatherContact)
    }

    func testARequestSaysWhoIsAskingAndRoundsThePlace() async throws {
        let network = Network()
        network.answer(200, headers: ["Expires": "Thu, 17 Dec 2026 21:07:21 GMT", "Last-Modified": "Thu, 17 Dec 2026 20:36:11 GMT"], body: Self.reply)
        let feed = feed(network: network, clock: Clock(), directory: TestSupport.temporaryDirectory(for: self))
        let place = WeatherPlace(name: "Somewhere", region: "", latitude: 43.653226, longitude: -79.3831843)
        let forecast = try await feed.forecast(for: place, contact: Self.contact)

        let request = try XCTUnwrap(network.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=43.65&lon=-79.38")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "CharmNotch/1.2 example.com/contact")
        XCTAssertNil(request.value(forHTTPHeaderField: "If-Modified-Since"), "there is nothing to compare with yet")
        XCTAssertEqual(forecast.expires, MetNorwayWeather.httpDate("Thu, 17 Dec 2026 21:07:21 GMT"))
        XCTAssertEqual(forecast.readings.count, 4)
    }

    func testNothingIsAskedAgainBeforeItExpiresEvenAfterARelaunch() async throws {
        let network = Network(), clock = Clock(), directory = TestSupport.temporaryDirectory(for: self)
        network.answer(200, headers: ["Expires": "Thu, 17 Dec 2026 21:00:00 GMT", "Last-Modified": "Thu, 17 Dec 2026 20:00:00 GMT"], body: Self.reply)
        let first = try await feed(network: network, clock: clock, directory: directory).forecast(for: FakeWeather.place, contact: Self.contact)

        clock.now += 20 * 60  // 20:50, still before 21:00
        let relaunched = feed(network: network, clock: clock, directory: directory)
        let again = try await relaunched.forecast(for: FakeWeather.place, contact: Self.contact)
        XCTAssertEqual(again, first)
        XCTAssertEqual(network.requests.count, 1, "the answer on disk is still current")

        // Past its time: ask, and say what we already have.
        clock.now += 20 * 60
        network.answer(304, headers: ["Expires": "Thu, 17 Dec 2026 21:40:00 GMT"])
        let unchanged = try await relaunched.forecast(for: FakeWeather.place, contact: Self.contact)
        XCTAssertEqual(network.requests.count, 2)
        XCTAssertEqual(network.requests[1].value(forHTTPHeaderField: "If-Modified-Since"), "Thu, 17 Dec 2026 20:00:00 GMT")
        XCTAssertEqual(unchanged.readings, first.readings, "nothing new, so what was kept is shown")
        XCTAssertEqual(unchanged.expires, MetNorwayWeather.httpDate("Thu, 17 Dec 2026 21:40:00 GMT"))

        _ = try await relaunched.forecast(for: FakeWeather.place, contact: Self.contact)
        XCTAssertEqual(network.requests.count, 2, "and it is good until its new time")
    }

    func testBeingToldToSlowDownStopsRequestsForAnHour() async throws {
        let network = Network(), clock = Clock()
        let feed = feed(network: network, clock: clock, directory: TestSupport.temporaryDirectory(for: self))
        network.answer(429)
        for _ in 0..<3 {
            do {
                _ = try await feed.forecast(for: FakeWeather.place, contact: Self.contact)
                XCTFail("it must not answer")
            } catch {
                XCTAssertEqual(error as? WeatherError, .throttled)
            }
        }
        XCTAssertEqual(network.requests.count, 1, "asked once, told to slow down, asked nothing more")

        clock.now += MetNorwayWeather.backOff + 1
        network.answer(200, body: Self.reply)
        let forecast = try await feed.forecast(for: FakeWeather.place, contact: Self.contact)
        XCTAssertEqual(network.requests.count, 2)
        XCTAssertEqual(forecast.expires, clock.now.addingTimeInterval(MetNorwayWeather.defaultLifetime), "no Expires: good for half an hour")
    }

    func testARefusalAndABrokenAnswerAreErrorsThatSayWhatHappened() async {
        let network = Network()
        let feed = feed(network: network, clock: Clock(), directory: TestSupport.temporaryDirectory(for: self))
        for (status, body, expected) in [(403, Data(), WeatherError.refused), (500, Data(), .badResponse(500)), (200, Data("not json".utf8), .unreadable)] {
            network.answer(status, body: body)
            do {
                _ = try await feed.forecast(for: FakeWeather.place, contact: Self.contact)
                XCTFail("\(status) must not answer")
            } catch {
                XCTAssertEqual(error as? WeatherError, expected)
            }
        }
    }

    // MARK: What the island shows

    func testWhatIsShownOfAForecast() {
        let forecast = FakeWeather.forecast, now = FakeWeather.now
        let calendar = FakeWeather.place.calendar
        XCTAssertEqual(TemperatureUnit.celsius.text(forecast.current(at: now)!.temperature), "−2°")
        XCTAssertEqual(forecast.current(at: now)?.condition?.title, "Light snow")
        XCTAssertEqual(forecast.current(at: .distantPast), forecast.readings.first, "before the first reading, the first is the best there is")

        let hours = forecast.hours(after: now)
        XCTAssertEqual(hours.count, 6)
        XCTAssertEqual(hours.first?.date, now.addingTimeInterval(30 * 60), "the next full hour")

        let today = forecast.today(at: now, calendar: calendar)
        XCTAssertEqual(today.map { [$0.high, $0.low].map(TemperatureUnit.celsius.text) }, ["−2°", "−8°"], "from now to midnight in Toronto")

        let days = forecast.days(after: now, calendar: calendar)
        XCTAssertEqual(days.count, 5)
        XCTAssertEqual(days.first?.date, calendar.date(from: DateComponents(year: 2026, month: 12, day: 18)))
        XCTAssertTrue(days.allSatisfy { $0.low <= $0.high && $0.condition != nil })
        // Three hours of light snow, then cloud.
        XCTAssertEqual(forecast.nextChange(after: now), now.addingTimeInterval(2.5 * 3600))
    }

    func testTemperaturesAreWrittenWithARealMinusAndNeverMinusZero() {
        XCTAssertEqual(TemperatureUnit.celsius.text(-0.4), "0°")
        XCTAssertEqual(TemperatureUnit.celsius.text(-2.5), "−3°")
        XCTAssertEqual(TemperatureUnit.celsius.text(21.4), "21°")
        XCTAssertEqual(TemperatureUnit.fahrenheit.text(0), "32°")
        XCTAssertEqual(TemperatureUnit.fahrenheit.text(-40), "−40°")
    }

    // MARK: Colour and motion

    func testItIsWindyAbove20KilometresAnHourAndSaysHowWindy() async {
        func store(wind: Double) async -> WeatherStore {
            let store = WeatherStore(provider: FakeWeather(windSpeed: wind), preferences: TestSupport.preferences(for: self), now: { FakeWeather.now })
            store.setContact("me@example.com")
            store.setPlace(FakeWeather.place)
            await TestSupport.waitUntil { store.current != nil }
            return store
        }
        let calm = await store(wind: 20 / 3.6)
        XCTAssertFalse(calm.isWindy, "exactly 20 km/h isn't above it")
        XCTAssertEqual(calm.scene, WeatherScene(sky: .snow, windy: false))
        XCTAssertTrue(calm.outlook?.hasPrefix("Light snow") == true)

        let windy = await store(wind: 9)
        windy.unit = .celsius  // Not the Mac's own unit, which is °F on a US one.
        XCTAssertTrue(windy.isWindy)
        XCTAssertEqual(windy.scene, WeatherScene(sky: .snow, windy: true))
        XCTAssertEqual(windy.outlook, "Windy, 32 km/h wind")
        windy.unit = .fahrenheit
        XCTAssertEqual(windy.outlook, "Windy, 20 mph wind", "in the units of someone who reads °F")
    }

    func testEverySkyHasAScene() {
        let cases: [(WeatherCondition?, WeatherScene.Sky)] = [
            (WeatherCondition(kind: .clear), .sun), (WeatherCondition(kind: .fair, isNight: true), .moon),
            (WeatherCondition(kind: .partlyCloudy), .partlySun), (WeatherCondition(kind: .partlyCloudy, isNight: true), .partlyMoon),
            (WeatherCondition(kind: .cloudy), .cloudy), (WeatherCondition(kind: .fog), .fog),
            (WeatherCondition(kind: .rain, intensity: .light), .drizzle), (WeatherCondition(kind: .rain, intensity: .heavy), .rain),
            (WeatherCondition(kind: .thunder), .thunder), (WeatherCondition(kind: .sleet), .sleet),
            (WeatherCondition(kind: .snow, intensity: .light), .snow), (nil, .cloudy),
        ]
        for (condition, sky) in cases {
            XCTAssertEqual(WeatherScene(condition: condition, windy: false).sky, sky, condition?.title ?? "no sky")
        }
        // Every frame is a function of time alone: the same moment draws the same, and particles stay in the corner.
        for index in 0..<50 { XCTAssert((0..<1).contains(WeatherPainter.random(index, 3))) }
    }

    /// The moving backdrop draws into its own layer, a new frame for each moment, faded, and is never in the way of a
    /// click or the panel's focus.
    func testTheMovingBackdropDrawsFadedFramesAndStaysOutOfTheWay() throws {
        let size = DesignTokens.weatherBackdropSize
        let view = FrameCanvasView(size: size, framesPerSecond: 30) { context, size, date in
            WeatherPainter(scene: WeatherScene(sky: .sun), size: size, time: date.timeIntervalSinceReferenceDate).drawFaded(in: &context)
        }
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }

        XCTAssertNotNil(view.layer?.contents, "a frame as soon as it is in a window")
        func frame(at time: Double) throws -> CGImage {
            view.render(at: Date(timeIntervalSinceReferenceDate: time))
            return try XCTUnwrap(view.layer?.contents.map { $0 as! CGImage })
        }
        let later = try frame(at: 1001)
        let frame = try frame(at: 1000)
        XCTAssertNotEqual(later.dataProvider?.data as Data?, frame.dataProvider?.data as Data?, "the sun has moved on: not a cached frame")
        let scale = window.backingScaleFactor
        XCTAssertEqual(frame.width, Int(size.width * scale))
        XCTAssertEqual(frame.height, Int(size.height * scale))
        let pixels = try XCTUnwrap(frame.dataProvider?.data as Data?)
        func alpha(x: Int, y: Int) -> UInt8 { pixels[y * frame.bytesPerRow + x * 4 + 3] }
        XCTAssertEqual(alpha(x: 2, y: frame.height - 2), 0, "faded out by the bottom left")
        XCTAssertLessThan(alpha(x: frame.width - 4, y: 0), 8, "melted in from the header along the top")
        XCTAssertGreaterThan(alpha(x: frame.width - 20, y: frame.height / 4), 0, "the sun in the top right")
        if let directory = ProcessInfo.processInfo.environment["ISLAND_SNAPSHOT_DIR"], !directory.isEmpty {
            let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])
            try png?.write(to: URL(fileURLWithPath: directory).appendingPathComponent("weather-moving-frame.png"))
        }

        XCTAssertNil(view.hitTest(CGPoint(x: 10, y: 10)))
        XCTAssertFalse(view.needsPanelToBecomeKey)
        XCTAssertFalse(view.isAccessibilityElement())
    }

    func testTemperaturesHaveOneColourScaleThatReadsOnEveryTheme() {
        let midnight = ThemePalette(IslandTheme.midnight.dark)
        XCTAssertEqual(midnight.weather, ThemePalette.weatherBase, "on the island's black the colours are as drawn")
        XCTAssertEqual(midnight.weather(-25), midnight.weather[0], "colder than the scale keeps its coldest colour")
        XCTAssertEqual(midnight.weather(3), midnight.weather[1])
        XCTAssertEqual(midnight.weather(45), midnight.weather[3])
        let between = midnight.weather(8.5)
        XCTAssertEqual(between.blue, (midnight.weather[1].blue + midnight.weather[2].blue) / 2, accuracy: 0.0001, "halfway from 3° to 14°")

        for theme in IslandTheme.all {
            for variant in [theme.dark, theme.light] {
                let palette = ThemePalette(variant)
                for colour in palette.weather {
                    for ground in variant.grounds {
                        XCTAssertGreaterThanOrEqual(colour.contrast(with: ground), 4.5, "\(theme.name), \(variant.isDark ? "dark" : "light")")
                    }
                }
            }
        }
    }

    // MARK: The store

    func testTheStoreAsksOnlyWithAPlaceAndKeepsTheChoice() async {
        let preferences = TestSupport.preferences(for: self)
        let store = WeatherStore(provider: FakeWeather(), preferences: preferences, now: { FakeWeather.now })
        store.setContact("me@example.com")
        await store.refreshIfNeeded()
        XCTAssertNil(store.forecast, "nowhere to ask about")
        store.unit = .celsius  // Not the Mac's own unit, which is °F on a US one.

        store.setPlace(FakeWeather.place)
        await TestSupport.waitUntil { store.forecast != nil }
        XCTAssertEqual(store.current.map { store.temperature($0.temperature) }, "−2°")
        XCTAssertEqual(store.outlook, "Light snow until about \(store.hour(FakeWeather.now.addingTimeInterval(2.5 * 3600)))")
        XCTAssertEqual(store.hours.count, 6)
        XCTAssertEqual(store.days.count, 5)

        store.unit = .fahrenheit
        XCTAssertEqual(store.current.map { store.temperature($0.temperature) }, "28°")
        let reopened = WeatherStore(provider: FakeWeather(), preferences: preferences, now: { FakeWeather.now })
        XCTAssertEqual(reopened.place, FakeWeather.place)
        XCTAssertEqual(reopened.unit, .fahrenheit)

        store.setPlace(nil)
        XCTAssertNil(store.forecast)
        XCTAssertNil(Preferences(defaults: preferences.defaults).weatherPlace)
    }

    func testTodayIsShorterThanTheWeekAndTheIslandFollowsIt() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        let store = environment.weather
        XCTAssertEqual(store.contentHeight, DesignTokens.weatherHeight, "a message takes the full height")

        store.setPlace(FakeWeather.place)
        await TestSupport.waitUntil { store.current != nil }
        XCTAssertNotNil(store.current)
        XCTAssertLessThan(store.contentHeight, DesignTokens.weatherHeight)
        environment.panelController.reposition()
        XCTAssertEqual(environment.state.placement.contentHeight(.weather), store.contentHeight)

        store.pane = 1
        XCTAssertEqual(store.contentHeight, DesignTokens.weatherHeight)
        await TestSupport.waitUntil { environment.state.placement.contentHeight(.weather) == DesignTokens.weatherHeight }
        XCTAssertEqual(environment.state.placement.contentHeight(.weather), DesignTokens.weatherHeight, "switching pane re-places the island")
    }

    func testAFailureIsShownAndRetriedOnlyAfterAWhileOrWhenAsked() async {
        /// Fails until told otherwise, and counts how often it is asked.
        final class Flaky: WeatherProviding, @unchecked Sendable {
            var fails = true
            var asked = 0

            func forecast(for place: WeatherPlace, contact: String) async throws -> WeatherForecast {
                asked += 1
                if fails { throw WeatherError.badResponse(503) }
                return FakeWeather.forecast
            }
        }
        let provider = Flaky()
        let store = WeatherStore(provider: provider, preferences: TestSupport.preferences(for: self), now: { FakeWeather.now })
        store.setContact("me@example.com")
        store.setPlace(FakeWeather.place)
        await TestSupport.waitUntil { store.status != .idle && store.status != .loading }
        XCTAssertEqual(store.status, .failed(WeatherError.badResponse(503).localizedDescription))

        await store.refreshIfNeeded()
        XCTAssertEqual(provider.asked, 1, "not hammered: the next try waits")

        provider.fails = false
        await store.retry()
        XCTAssertEqual(provider.asked, 2)
        XCTAssertEqual(store.status, .idle)
        XCTAssertNotNil(store.forecast)

        await store.refreshIfNeeded()
        XCTAssertEqual(provider.asked, 2, "a forecast that hasn't run out isn't asked for again")
    }

    func testWithoutAContactWeatherAsksNothingAndStartsOff() async throws {
        let environment = try TestSupport.environment(["--ui-testing", "--demo-weather=not-set-up"], for: self)
        await environment.prepare()
        XCTAssertFalse(environment.weather.isConfigured)
        XCTAssertFalse(environment.apps.isOn(.weather), "an app that can't work yet isn't put in the notch")
        environment.weather.setPlace(FakeWeather.place)
        await environment.weather.refreshIfNeeded()
        XCTAssertNil(environment.weather.forecast)
    }

    func testTestLaunchesUseFakeWeatherAndSwitchingItOffStopsItAsking() async throws {
        let environment = try TestSupport.environment(["--demo-data"], for: self)
        XCTAssertTrue(environment.weatherProvider is FakeWeather)
        XCTAssertTrue(environment.placeSearch is FakePlaceSearch)
        XCTAssertTrue(environment.apps.isOn(.weather))
        await environment.prepare()
        XCTAssertEqual(environment.weather.place, FakeWeather.place)
        XCTAssertNotNil(environment.weather.forecast)

        environment.weather.start()
        XCTAssertTrue(environment.weather.isRunning)
        environment.apps.setOn(.weather, false)
        XCTAssertFalse(environment.weather.isRunning)

        let found = try await environment.placeSearch.search("to")
        XCTAssertEqual(found.map(\.name), ["Toronto", "Tokyo"])
    }
}
