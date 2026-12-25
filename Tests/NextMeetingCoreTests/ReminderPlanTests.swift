import Foundation
import XCTest
@testable import NextMeetingCore

final class ReminderPlanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, start: TimeInterval, title: String = "Meeting", url: URL? = nil) -> CalendarEvent {
        CalendarEvent(eventIdentifier: id, title: title, start: now.addingTimeInterval(start), end: now.addingTimeInterval(start + 600), url: url)
    }

    func testRemindersUseStrictFireDateAndInclusiveHorizonAndSort() {
        let past = event("past", start: 59)
        let exactNow = event("now", start: 60)
        let later = event("later", start: 600)
        let soon = event("soon", start: 61, title: String(repeating: "A", count: 61), url: URL(string: "https://meet.google.com/abc"))
        let atHorizon = event("horizon", start: 3_600)
        let beyond = event("beyond", start: 3_601)
        let reminders = ReminderPlan.reminders(for: [later, beyond, past, atHorizon, exactNow, soon], now: now, horizon: 3_600)
        XCTAssertEqual(reminders.map(\.eventID), [soon.id, later.id, atHorizon.id])
        XCTAssertEqual(reminders.first?.fireDate, now.addingTimeInterval(1))
        XCTAssertEqual(reminders.first?.title, String(repeating: "A", count: 59) + "…")
        XCTAssertEqual(reminders.first?.start, soon.start)
        XCTAssertEqual(reminders.first?.end, soon.end)
        XCTAssertEqual(reminders.first?.joinURL, soon.url)
    }

    func testCustomLeadTimeAndPublicInitializer() {
        let meeting = event("custom", start: 120)
        let reminder = ReminderPlan.reminders(for: [meeting], now: now, leadTime: 30, horizon: 120).first
        XCTAssertEqual(reminder, Reminder(eventID: meeting.id, fireDate: now.addingTimeInterval(90), title: "Meeting", start: meeting.start, end: meeting.end, joinURL: nil))
    }
}
