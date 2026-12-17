import Foundation

/// A `charmnotch://` URL, as sent by the Raycast extension or anything else on the Mac.
///
/// Any app or web page can open these, so every route is harmless on its own: nothing adds, opens or removes
/// kept files, and nothing launches Spotify. Unknown or malformed URLs parse to nil and are ignored.
enum DeepLink: Equatable {
    static let scheme = "charmnotch"

    case show
    case hide
    case settings
    /// Opens on `tab`, or on the live or last-used module when nil, without taking keyboard focus.
    case open(IslandTab?)
    /// Starts a run of `duration` seconds, or of the remembered length when nil.
    case startTimer(TimeInterval?)
    case pauseTimer
    case resumeTimer
    case cancelTimer
    /// Only play/pause, next and previous. They do nothing unless Spotify is already running.
    case spotify(SpotifyCommand)

    /// `charmnotch://timer/start?minutes=25`, `charmnotch://open/files`, `charmnotch://spotify/next`, …
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased()
        else { return nil }
        let path = components.path.split(separator: "/").map { $0.lowercased() }
        guard path.count <= 1 else { return nil }
        let action = path.first

        switch (host, action) {
        case ("show", nil): self = .show
        case ("hide", nil): self = .hide
        case ("settings", nil): self = .settings
        case ("open", nil): self = .open(nil)
        case ("open", let tab?):
            guard let tab = IslandTab(rawValue: tab) else { return nil }
            self = .open(tab)
        case ("timer", "start"):
            let minutes = components.queryItems?.first { $0.name == "minutes" }?.value
            guard let minutes else { self = .startTimer(nil); return }
            // Whole minutes, 1 minute to 23 h 59 min: the same range the timer's own editor allows.
            guard let value = Int(minutes.trimmingCharacters(in: .whitespaces)),
                  (1...Int(TimerStore.lengthRange.upperBound / 60)).contains(value)
            else { return nil }
            self = .startTimer(TimeInterval(value * 60))
        case ("timer", "pause"): self = .pauseTimer
        case ("timer", "resume"): self = .resumeTimer
        case ("timer", "cancel"): self = .cancelTimer
        case ("spotify", "playpause"): self = .spotify(.playPause)
        case ("spotify", "next"): self = .spotify(.next)
        case ("spotify", "previous"): self = .spotify(.previous)
        default: return nil
        }
    }
}
