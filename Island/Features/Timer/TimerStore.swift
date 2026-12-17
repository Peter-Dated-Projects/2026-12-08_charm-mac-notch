import Foundation
import Observation

/// A countdown timer. Times are kept as dates, not ticks, so the countdown stays right across sleep and however
/// often the views redraw.
@MainActor
@Observable
final class TimerStore {
    enum Phase: Equatable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
        case finished(at: Date)
    }

    /// Up to 23 hours 59 minutes. Zero is allowed while the user is part-way through typing a length; it just
    /// can't be started.
    nonisolated static let lengthRange: ClosedRange<TimeInterval> = 0...(23 * 3600 + 59 * 60)
    /// Preset lengths, in minutes.
    static let presets = [1, 5, 10, 25]

    private(set) var phase: Phase = .idle
    /// The length of the current run, which progress is measured against.
    private(set) var duration: TimeInterval = 0
    /// What the idle timer is set to, in whole seconds within `lengthRange`. Remembered between launches.
    var length: TimeInterval {
        get { storedLength }
        set {
            storedLength = Self.clamp(newValue)
            preferences.timerLength = storedLength
        }
    }

    // A `didSet` that clamps by assigning to the property again recurses forever under @Observable.
    private var storedLength: TimeInterval

    /// Called once when a run reaches zero.
    @ObservationIgnored var onFinish: () -> Void = {}
    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var finishTask: Task<Void, Never>?

    init(preferences: Preferences, now: @escaping () -> Date = Date.init) {
        self.preferences = preferences
        self.now = now
        storedLength = Self.clamp(preferences.timerLength)
    }

    private static func clamp(_ length: TimeInterval) -> TimeInterval {
        min(max(length.rounded(), lengthRange.lowerBound), lengthRange.upperBound)
    }

    /// True from start until the user dismisses the finished timer: the island shows it as a live activity.
    var isActive: Bool { phase != .idle }

    /// Running or paused: there is time left to show.
    var isCounting: Bool {
        switch phase {
        case .running, .paused: true
        case .idle, .finished: false
        }
    }

    // MARK: Intents

    var canStart: Bool { length >= 1 }

    /// Starts a run of `length`.
    func start() {
        guard canStart else { return }
        start(duration: length)
    }

    /// The length's whole hours and its remaining minutes, as the editor shows them.
    var lengthParts: (hours: Int, minutes: Int) {
        (Int(length) / 3600, Int(length) % 3600 / 60)
    }

    func setLength(hours: Int, minutes: Int) {
        length = TimeInterval(hours * 3600 + minutes * 60)
    }

    /// Starts a run of `duration`. `remaining` starts it part-way through, for demo data.
    func start(duration: TimeInterval, remaining: TimeInterval? = nil) {
        self.duration = duration
        run(for: remaining ?? duration)
    }

    func pause() {
        guard case .running(let end) = phase else { return }
        finishTask?.cancel()
        phase = .paused(remaining: max(0, end.timeIntervalSince(now())))
    }

    func resume() {
        guard case .paused(let remaining) = phase else { return }
        run(for: remaining)
    }

    /// Stops a run, or dismisses a finished one.
    func cancel() {
        finishTask?.cancel()
        phase = .idle
    }

    /// Runs the last duration again, from a finished timer.
    func restart() {
        start(duration: duration)
    }

    /// Changes the length by whole minutes.
    func step(byMinutes delta: Int) {
        length += TimeInterval(delta * 60)
    }

    /// Typing into a two-digit segment, the way a Mac's date fields work: each digit is appended to what was
    /// typed so far, a digit that would go past `maximum` starts over, and the segment is complete once no further
    /// digit could fit. `2` into hours waits for a second digit; `7` into minutes is complete at once.
    static func enter(_ digit: Int, after typed: String, maximum: Int) -> (typed: String, value: Int, isComplete: Bool) {
        var text = typed + String(digit)
        if Int(text)! > maximum { text = String(digit) }
        let value = Int(text)!
        return (text, value, text.count >= 2 || value * 10 > maximum)
    }

    // MARK: Reading

    /// Time left at `date`. Idle, it is the duration the timer is set to.
    func remaining(at date: Date) -> TimeInterval {
        switch phase {
        case .idle: length
        case .running(let end): max(0, end.timeIntervalSince(date))
        case .paused(let remaining): remaining
        case .finished: 0
        }
    }

    /// The fraction of the run still to go, from 1 at the start to 0 at the end.
    func progress(at date: Date) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, remaining(at: date) / duration)
    }

    /// `13:12`, or `1:29:59` from an hour up: rounded up, so it reads 0:00 only once the time is up.
    static func format(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.up))
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: Private

    private func run(for remaining: TimeInterval) {
        finishTask?.cancel()
        phase = .running(end: now().addingTimeInterval(remaining))
        finishTask = Task { [weak self] in
            // Sleeps until the end and checks again, so a sleep cut short or stretched by the Mac sleeping
            // cannot finish the timer early or late.
            while !Task.isCancelled {
                guard let left = self?.secondsLeft() else { return }
                if left <= 0 {
                    self?.finish()
                    return
                }
                try? await Task.sleep(for: .seconds(left))
            }
        }
    }

    private func secondsLeft() -> TimeInterval? {
        guard case .running(let end) = phase else { return nil }
        return end.timeIntervalSince(now())
    }

    private func finish() {
        phase = .finished(at: now())
        onFinish()
    }
}
