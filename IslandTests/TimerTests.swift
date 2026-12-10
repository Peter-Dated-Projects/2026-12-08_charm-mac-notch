import XCTest
@testable import Island

@MainActor
final class TimerTests: XCTestCase {
    /// A clock the test moves by hand.
    private var clock = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func makeStore() -> TimerStore {
        TimerStore(preferences: TestSupport.preferences(for: self), now: { [unowned self] in self.clock })
    }

    func testStartsIdleAtTheRememberedLength() {
        let preferences = TestSupport.preferences(for: self)
        XCTAssertEqual(TimerStore(preferences: preferences).length, 5 * 60, "five minutes the first time")
        preferences.timerLength = 25 * 60
        let store = TimerStore(preferences: preferences)
        XCTAssertEqual(store.phase, .idle)
        XCTAssertFalse(store.isActive)
        XCTAssertEqual(store.remaining(at: .now), 25 * 60)
    }

    func testLengthIsClampedAndRemembered() {
        let preferences = TestSupport.preferences(for: self)
        let store = TimerStore(preferences: preferences)
        store.length = -5
        XCTAssertEqual(store.length, 0)
        XCTAssertFalse(store.canStart, "a zero length can be typed on the way to another, but not started")
        store.start()
        XCTAssertEqual(store.phase, .idle)

        store.setLength(hours: 1, minutes: 59)
        store.step(byMinutes: 1)
        XCTAssertEqual(store.lengthParts.hours, 2)
        XCTAssertEqual(store.lengthParts.minutes, 0)
        store.length = 30 * 3600
        XCTAssertEqual(store.length, 23 * 3600 + 59 * 60, "under a day")
        store.length = 90.4
        XCTAssertEqual(store.length, 90, "whole seconds")
        XCTAssertEqual(preferences.timerLength, 90)
    }

    func testTypingIntoASegmentWorksLikeAMacDateField() {
        // Hours: a 1 or 2 waits for a second digit; 2 then 5 would be 25, so the 5 starts over and is complete.
        var entry = TimerStore.enter(1, after: "", maximum: 23)
        XCTAssertEqual(entry.value, 1)
        XCTAssertFalse(entry.isComplete)
        entry = TimerStore.enter(2, after: entry.typed, maximum: 23)
        XCTAssertEqual(entry.value, 12)
        XCTAssertTrue(entry.isComplete)
        entry = TimerStore.enter(5, after: "2", maximum: 23)
        XCTAssertEqual(entry.value, 5)
        XCTAssertTrue(entry.isComplete)

        // Minutes: a 7 can't be followed by anything under 60, so it completes at once.
        entry = TimerStore.enter(7, after: "", maximum: 59)
        XCTAssertEqual(entry.value, 7)
        XCTAssertTrue(entry.isComplete)
        // 3 then 0 is thirty; 6 then 5 would be 65, so the 5 starts over.
        XCTAssertEqual(TimerStore.enter(0, after: "3", maximum: 59).value, 30)
        entry = TimerStore.enter(5, after: "6", maximum: 59)
        XCTAssertEqual(entry.value, 5)
        XCTAssertEqual(entry.typed, "5")
    }

    func testCountsDownFromTheClock() {
        let store = makeStore()
        store.length = 15 * 60
        store.start()
        XCTAssertEqual(store.phase, .running(end: clock.addingTimeInterval(900)))
        XCTAssertTrue(store.isActive)

        let later = clock.addingTimeInterval(108)
        XCTAssertEqual(store.remaining(at: later), 792)
        XCTAssertEqual(TimerStore.format(store.remaining(at: later)), "13:12")
        XCTAssertEqual(store.progress(at: later), 792.0 / 900, accuracy: 0.0001)
    }

    func testPauseHoldsTheTimeLeftAndResumeCarriesOn() {
        let store = makeStore()
        store.start(duration: 600)
        clock += 100
        store.pause()
        XCTAssertEqual(store.phase, .paused(remaining: 500))

        clock += 3600
        XCTAssertEqual(store.remaining(at: clock), 500, "a paused timer does not count down")
        store.resume()
        XCTAssertEqual(store.phase, .running(end: clock.addingTimeInterval(500)))
        XCTAssertEqual(store.progress(at: clock), 500.0 / 600, accuracy: 0.0001, "progress is still measured against the whole run")
    }

    func testCancelReturnsToIdle() {
        let store = makeStore()
        store.start()
        store.cancel()
        XCTAssertEqual(store.phase, .idle)
        XCTAssertFalse(store.isActive)
    }

    func testFinishesOnceWhenTheTimeIsUp() async {
        let store = TimerStore(preferences: TestSupport.preferences(for: self))
        var finishes = 0
        store.onFinish = { finishes += 1 }
        store.start(duration: 0.05)

        await TestSupport.waitUntil { finishes > 0 }
        guard case .finished = store.phase else { return XCTFail("expected finished, got \(store.phase)") }
        XCTAssertTrue(store.isActive, "a finished timer stays on the island until dismissed")
        XCTAssertFalse(store.isCounting)
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(finishes, 1)

        store.restart()
        XCTAssertTrue(store.isCounting, "restart runs the same duration again")
        store.cancel()
    }

    func testAPausedOrCancelledTimerNeverFinishes() async {
        let store = TimerStore(preferences: TestSupport.preferences(for: self))
        var finished = false
        store.onFinish = { finished = true }
        store.start(duration: 0.05)
        store.pause()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(finished)

        store.resume()
        store.cancel()
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(finished)
        XCTAssertEqual(store.phase, .idle)
    }

    func testFormatRoundsUpSoZeroMeansDone() {
        XCTAssertEqual(TimerStore.format(0), "0:00")
        XCTAssertEqual(TimerStore.format(0.2), "0:01")
        XCTAssertEqual(TimerStore.format(59.5), "1:00")
        XCTAssertEqual(TimerStore.format(59 * 60 + 59), "59:59")
        XCTAssertEqual(TimerStore.format(3600), "1:00:00", "hours show from an hour up")
        XCTAssertEqual(TimerStore.format(5399.5), "1:30:00")
    }

    func testTheCountdownTicksOnTheSecondsBeforeTheEnd() {
        let end = Date(timeIntervalSinceReferenceDate: 1000)
        let schedule = CountdownSchedule(.running(end: end))
        let ticks = Array(schedule.entries(from: Date(timeIntervalSinceReferenceDate: 996.4), mode: .normal))
        XCTAssertEqual(ticks.map(\.timeIntervalSinceReferenceDate), [996, 997, 998, 999, 1000])
        XCTAssertEqual(Array(CountdownSchedule(.paused(remaining: 5)).entries(from: end, mode: .normal)).count, 1, "paused: no ticking")
    }
}
