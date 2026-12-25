import SwiftUI

/// The Weather app: what it is doing now, then the next hours or the week ahead.
struct WeatherTabView: View {
    @Bindable var store: WeatherStore
    /// False holds the backdrop on one frame: a closed island, Reduce Motion, off-screen renders.
    var isAnimating = true
    /// Opens Settings on Weather's page, where the city is chosen.
    let openSettings: () -> Void

    var body: some View {
        if !store.isConfigured {
            StatusMessage(
                symbol: "cloud.sun",
                title: "Weather isn't set up yet",
                message: "The forecast service asks for your email or website first. Add it in Settings.",
                primary: settingsAction
            )
        } else if let place = store.place {
            if let current = store.current {
                forecast(place: place, current: current)
            } else if case .failed(let message) = store.status {
                StatusMessage(
                    symbol: "exclamationmark.triangle.fill",
                    title: "No forecast for \(place.name)",
                    message: message,
                    tint: DesignTokens.warning,
                    primary: StatusAction(title: "Try Again", identifier: "weather.retry") { Task { await store.retry() } }
                )
            } else {
                StatusMessage(symbol: "cloud.sun", title: "Getting the forecast", message: place.name, showsProgress: true)
            }
        } else {
            StatusMessage(
                symbol: "mappin.and.ellipse",
                title: "Pick a city",
                message: "Choose where to show the weather for.",
                primary: settingsAction
            )
        }
    }

    private var settingsAction: StatusAction {
        StatusAction(title: "Open Settings", identifier: "weather.settings", action: openSettings)
    }

    private func forecast(place: WeatherPlace, current: WeatherReading) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(store.temperature(current.temperature))
                    .font(.islandDisplay)
                    .foregroundStyle(DesignTokens.weatherTemperature(current.temperature))
                    .fixedSize()
                VStack(alignment: .leading, spacing: 1) {
                    Text([place.name, current.condition?.title].compactMap { $0 }.joined(separator: " · "))
                        .font(.islandTitle)
                        .foregroundStyle(DesignTokens.textPrimary)
                    if let outlook = store.outlook {
                        Text(outlook)
                            .font(.islandFootnote)
                            .foregroundStyle(DesignTokens.textSecondary)
                    }
                    if let today = store.today {
                        Text("High \(temperature(today.high)) · Low \(temperature(today.low))")
                            .font(.islandCaption)
                            .foregroundStyle(DesignTokens.textTertiary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: current.condition?.symbol ?? "cloud")
                    .font(.system(size: DesignTokens.weatherGlyph, weight: .light))
                    .symbolRenderingMode(.multicolor)
                    .foregroundStyle(DesignTokens.textPrimary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, DesignTokens.contentInset + 10)
            .frame(height: DesignTokens.weatherSummaryHeight)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("weather.now")

            Rectangle()
                .fill(DesignTokens.hairline)
                .frame(height: 1)
                .padding(.horizontal, DesignTokens.contentInset)

            PanePager(titles: ["Today", "Week"], selection: $store.pane) { index in
                if index == 0 {
                    WeatherHours(store: store)
                } else {
                    WeatherWeek(store: store)
                }
            }
        }
        // Under the pages, so it stays put while they slide.
        .background(alignment: .topTrailing) {
            if let scene = store.scene { WeatherBackdrop(scene: scene, isAnimating: isAnimating) }
        }
    }

    /// A temperature in its colour on the cold-to-warm scale, to sit inside a line of text.
    private func temperature(_ celsius: Double) -> Text {
        Text(store.temperature(celsius)).foregroundStyle(DesignTokens.weatherTemperature(celsius))
    }
}

/// The next six readings: the hour, the sky, the temperature.
private struct WeatherHours: View {
    let store: WeatherStore

    var body: some View {
        HStack(spacing: 0) {
            ForEach(store.hours, id: \.date) { reading in
                VStack(spacing: 6) {
                    Text(store.hour(reading.date))
                        .font(.islandCaption)
                        .foregroundStyle(DesignTokens.textTertiary)
                    Image(systemName: reading.condition?.symbol ?? "cloud")
                        .font(.system(size: DesignTokens.weatherHourGlyph, weight: .medium))
                        .symbolRenderingMode(.multicolor)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .frame(height: 18)
                    Text(store.temperature(reading.temperature))
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.weatherTemperature(reading.temperature))
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([store.hour(reading.date), store.temperature(reading.temperature), reading.condition?.title].compactMap { $0 }.joined(separator: ", "))
            }
        }
        .padding(.horizontal, DesignTokens.contentInset)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next hours")
    }
}

/// The days after today: each one's low and high as a stretch of one shared scale, so a warm day sits further
/// right than a cold one.
private struct WeatherWeek: View {
    let store: WeatherStore

    var body: some View {
        let days = store.days
        let coldest = days.map(\.low).min() ?? 0
        let warmest = max(days.map(\.high).max() ?? 1, coldest + 1)
        VStack(spacing: 0) {
            ForEach(days) { day in
                HStack(spacing: 8) {
                    Text(store.weekday(day.date))
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .frame(width: 34, alignment: .leading)
                    Image(systemName: day.condition?.symbol ?? "cloud")
                        .font(.system(size: DesignTokens.weatherHourGlyph - 2, weight: .medium))
                        .symbolRenderingMode(.multicolor)
                        .foregroundStyle(DesignTokens.textPrimary)
                        .frame(width: 20)
                    Text(store.temperature(day.low))
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.weatherTemperature(day.low))
                        .frame(width: 32, alignment: .trailing)
                    RangeBar(start: (day.low - coldest) / (warmest - coldest), end: (day.high - coldest) / (warmest - coldest),
                             low: day.low, high: day.high)
                    Text(store.temperature(day.high))
                        .font(.islandLabel)
                        .foregroundStyle(DesignTokens.weatherTemperature(day.high))
                        .frame(width: 32, alignment: .trailing)
                }
                .frame(maxHeight: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel([
                    day.date.formatted(Date.FormatStyle(timeZone: store.calendar.timeZone).weekday(.wide)),
                    "low \(store.temperature(day.low))", "high \(store.temperature(day.high))", day.condition?.title,
                ].compactMap { $0 }.joined(separator: ", "))
            }
        }
        .padding(.horizontal, DesignTokens.contentInset + 10)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next days")
    }
}

/// A stretch of a track for a day's low to high, placed on the week's range and coloured on the same cold-to-warm scale
/// as the numbers beside it.
private struct RangeBar: View {
    /// Where the stretch starts and ends, as shares of the track.
    let start: Double
    let end: Double
    /// The day's low and high in °C, for the colours.
    let low: Double
    let high: Double

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let length = max(4, (end - start) * width)
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.surfaceStrong)
                Capsule()
                    .fill(LinearGradient(colors: [low, (low + high) / 2, high].map(DesignTokens.weatherBar), startPoint: .leading, endPoint: .trailing))
                    .frame(width: length)
                    .offset(x: min(start * width, width - length))
            }
        }
        .frame(height: 4)
    }
}

/// Weather's mark in the header: the sky now, and beside it, while the island is closed, the temperature.
struct WeatherHeaderGlyph: View {
    let store: WeatherStore
    let showsTemperature: Bool
    /// The outer edge of the island is on this side, and the icon sits against it.
    let iconLeads: Bool
    let tint: Color

    var body: some View {
        let current = store.current
        HStack(spacing: 5) {
            if !iconLeads { temperature(current) }
            Image(systemName: current?.condition?.symbol ?? "cloud.sun")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16, height: 16)
            if iconLeads { temperature(current) }
        }
    }

    @ViewBuilder private func temperature(_ current: WeatherReading?) -> some View {
        if showsTemperature, let current {
            Text(store.temperature(current.temperature))
                .font(.islandLabel)
                .foregroundStyle(DesignTokens.Chrome.textPrimary)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }
}
