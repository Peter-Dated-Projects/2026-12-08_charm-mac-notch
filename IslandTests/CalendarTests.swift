import XCTest
@testable import Island

/// Calendar: what is listed, which calendars and days, and that macOS is asked for access only from Settings.
@MainActor
final class CalendarTests: XCTestCase {
    private func store(_ provider: FakeCalendar? = nil, preferences: Preferences? = nil) -> CalendarStore {
        let store = CalendarStore(provider: provider ?? FakeCalendar(), preferences: preferences ?? TestSupport.preferences(for: self), now: { FakeCalendar.now })
        store.reload()
        return store
    }

    func testEventsAreListedByDayAndWhatHasEndedIsLeftOut() {
        let store = store()
        XCTAssertEqual(store.daysShown, 2, "today and tomorrow, until chosen otherwise")
        XCTAssertEqual(store.days.map { store.title(for: $0.date) }, ["Today", "Tomorrow"])
        XCTAssertEqual(store.days.map { $0.events.map(\.title) }, [["Design review", "Launch check"], ["Pick up the parcel", "Lunch with Sam"]],
                       "this morning's stand-up is over")
        XCTAssertEqual(store.remainingToday.count, 2)

        store.daysShown = 3
        XCTAssertEqual(store.days.count, 3)
        XCTAssertEqual(store.days[2].events.map(\.title), ["Winter holiday begins", "Family dinner"], "an all-day event leads its day")
        XCTAssertEqual(store.time(of: store.days[2].events[0]), "All day")

        store.daysShown = 1
        XCTAssertEqual(store.days.map { $0.events.count }, [2])
        store.daysShown = 9
        XCTAssertEqual(store.daysShown, 3, "three days is the most")
        store.daysShown = 0
        XCTAssertEqual(store.daysShown, 1)
    }

    func testTheNextEventCountsDown() {
        let store = store()
        let next = try! XCTUnwrap(store.next)
        XCTAssertEqual(next.title, "Design review")
        XCTAssertEqual(store.countdown(to: next), "in 42 min")
        XCTAssertEqual(store.source(of: next), FakeCalendar.work)

        let events = store.days.flatMap(\.events)
        XCTAssertEqual(store.countdown(to: events[1]), "in 2 h", "whole hours, rounded down")
        XCTAssertEqual(store.countdown(to: events[2]), "in 18 h")

        // Started, not yet over: it is on now, and still the one that counts.
        let later = CalendarStore(provider: FakeCalendar(), preferences: TestSupport.preferences(for: self), now: { FakeCalendar.now.addingTimeInterval(50 * 60) })
        later.reload()
        XCTAssertEqual(later.next?.title, "Design review")
        XCTAssertEqual(later.countdown(to: later.next!), "now")
    }

    func testCalendarsCanBeSwitchedOffAndTheChoicesAreKept() {
        let preferences = TestSupport.preferences(for: self)
        let store = store(preferences: preferences)
        XCTAssertEqual(store.calendars.map(\.title), ["Work", "Personal", "Family", "Holidays"])
        XCTAssertTrue(store.calendars.allSatisfy(store.isShown))

        store.setShown(FakeCalendar.work, false)
        XCTAssertEqual(store.days.first.map { store.title(for: $0.date) }, "Tomorrow", "nothing is left today without Work")
        XCTAssertEqual(store.next?.title, "Pick up the parcel")
        XCTAssertTrue(store.remainingToday.isEmpty)
        store.daysShown = 3

        let reopened = self.store(preferences: preferences)
        XCTAssertFalse(reopened.isShown(FakeCalendar.work))
        XCTAssertEqual(reopened.daysShown, 3)
        reopened.setShown(FakeCalendar.work, true)
        XCTAssertEqual(reopened.next?.title, "Design review")
    }

    func testMacOSIsAskedOnlyWhenAllowIsPressed() async throws {
        let environment = try TestSupport.environment(["--ui-testing"], for: self)
        let provider = try XCTUnwrap(environment.calendarProvider as? FakeCalendar)
        await environment.prepare()
        environment.state.open(.files)
        XCTAssertEqual(environment.calendar.access, .notAsked)
        XCTAssertFalse(environment.apps.isOn(.calendar), "an app that needs allowing first starts switched off")
        XCTAssertTrue(environment.calendar.days.isEmpty)

        // Switching it on and opening it still asks nothing: it shows where to allow it.
        TestSupport.show(.calendar, in: environment)
        environment.state.open(.calendar)
        environment.calendar.reload()
        XCTAssertEqual(provider.requests, 0)

        await environment.calendar.requestAccess()
        XCTAssertEqual(provider.requests, 1)
        XCTAssertEqual(environment.calendar.access, .allowed)
        XCTAssertFalse(environment.calendar.days.isEmpty, "events show as soon as it is allowed")
    }

    func testARefusalShowsNothingAndSaysSo() async {
        let provider = FakeCalendar(access: .notAsked)
        provider.grantsOnRequest = false
        let store = store(provider)
        await store.requestAccess()
        XCTAssertEqual(store.access, .denied)
        XCTAssertTrue(store.calendars.isEmpty)
        XCTAssertTrue(store.days.isEmpty)
        XCTAssertNil(store.next)
    }

    func testAChangeToTheCalendarsIsReadOnlyWhileCalendarIsInTheNotch() {
        let provider = FakeCalendar()
        let store = store(provider)
        store.setShown(FakeCalendar.personal, false)
        var isOn = false
        store.isOn = { isOn }
        provider.access = .denied
        provider.onChange()
        XCTAssertEqual(store.access, .allowed, "switched off, it reads nothing")
        isOn = true
        provider.onChange()
        XCTAssertEqual(store.access, .denied)
    }

    func testDemoLaunchesHaveCalendarsAndTheLinkOpensCalendar() async throws {
        let environment = try TestSupport.environment(["--demo-data"], for: self)
        XCTAssertTrue(environment.calendarProvider is FakeCalendar)
        await environment.prepare()
        TestSupport.show(.calendar, in: environment)
        XCTAssertEqual(environment.calendar.next?.title, "Design review")
        environment.handle(.open(.calendar))
        XCTAssertEqual(environment.state.selectedTab, .calendar)
    }
}
