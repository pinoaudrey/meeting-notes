import Foundation
import XCTest
@testable import NextMeetingCore

final class EventFilterTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, start: Date, end: Date, title: String = "Event", calendarID: String = "a", isAllDay: Bool = false, declined: Bool = false, isFree: Bool = false, isCanceled: Bool = false) -> CalendarEvent {
        CalendarEvent(eventIdentifier: id, title: title, start: start, end: end, isAllDay: isAllDay, calendarID: calendarID, declined: declined, isFree: isFree, isCanceled: isCanceled)
    }

    func testRelevantDropsExcludedEventsAndSortsByStartEndTitle() {
        let early = now.addingTimeInterval(60)
        let late = now.addingTimeInterval(120)
        let a = event("a", start: early, end: late, title: "A")
        let b = event("b", start: early, end: late, title: "B")
        let short = event("short", start: early, end: early.addingTimeInterval(30))
        let later = event("later", start: late, end: late.addingTimeInterval(30))
        let events = [later, b, event("all", start: early, end: late, isAllDay: true),
                      event("declined", start: early, end: late, declined: true),
                      event("free", start: early, end: late, isFree: true),
                      event("canceled", start: early, end: late, isCanceled: true),
                      event("other", start: early, end: late, calendarID: "b"), a, short]
        XCTAssertEqual(EventFilter.relevant(events, includedCalendarIDs: ["a"]), [short, a, b, later])
        XCTAssertEqual(EventFilter.relevant([a, events[6]], includedCalendarIDs: nil).count, 2)
        XCTAssertEqual(EventFilter.relevant([a], includedCalendarIDs: []).count, 0)
    }

    func testFreeEventsCountOnlyForChosenCalendars() {
        let start = now.addingTimeInterval(60)
        let game = event("game", start: start, end: start.addingTimeInterval(7200), calendarID: "soccer", isFree: true)
        let hold = event("hold", start: start, end: start.addingTimeInterval(1800), calendarID: "work", isFree: true)
        let meeting = event("meeting", start: start, end: start.addingTimeInterval(1800), calendarID: "work")
        let allDayFree = event("allDay", start: start, end: start.addingTimeInterval(86_400), calendarID: "soccer", isAllDay: true, isFree: true)
        XCTAssertEqual(EventFilter.relevant([game, hold, meeting, allDayFree], includedCalendarIDs: nil), [meeting])
        XCTAssertEqual(
            EventFilter.relevant([game, hold, meeting, allDayFree], includedCalendarIDs: nil, freeEventCalendarIDs: ["soccer"]),
            [meeting, game]
        )
        XCTAssertEqual(
            EventFilter.relevant([game], includedCalendarIDs: ["work"], freeEventCalendarIDs: ["soccer"]),
            [],
            "a hidden calendar stays hidden"
        )
    }

    func testOnDayUsesOverlapBoundariesAndPreservesOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try XCTUnwrap(calendar.dateInterval(of: .day, for: now))
        let previous = event("previous", start: day.start.addingTimeInterval(-60), end: day.start)
        let startsAtEnd = event("end", start: day.end, end: day.end.addingTimeInterval(60))
        let crossesStart = event("start", start: day.start.addingTimeInterval(-60), end: day.start.addingTimeInterval(60))
        let crossesEnd = event("crossesEnd", start: day.end.addingTimeInterval(-60), end: day.end.addingTimeInterval(60))
        XCTAssertEqual(EventFilter.onDay(of: now, [crossesEnd, previous, startsAtEnd, crossesStart], calendar: calendar), [crossesEnd, crossesStart])
    }
}
