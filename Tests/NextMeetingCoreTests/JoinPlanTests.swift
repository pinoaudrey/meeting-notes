import XCTest
@testable import NextMeetingCore

final class JoinPlanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(endingIn seconds: TimeInterval) -> CalendarEvent {
        CalendarEvent(eventIdentifier: "sync", title: "Sync", start: now.addingTimeInterval(-600), end: now.addingTimeInterval(seconds))
    }

    func testJoinRecordsWhenItStartsANewRecording() {
        XCTAssertEqual(JoinPlan.choose(for: event(endingIn: 600), now: now, isRecording: false, hasRecording: false), .joinAndRecord)
    }

    func testJoinOnlyJoinsWhileSomethingRecordsOrTheEventHasARecording() {
        XCTAssertEqual(JoinPlan.choose(for: event(endingIn: 600), now: now, isRecording: true, hasRecording: false), .joinOnly)
        XCTAssertEqual(JoinPlan.choose(for: event(endingIn: 600), now: now, isRecording: false, hasRecording: true), .joinOnly)
    }

    func testAMissingOrEndedEventOnlyJoins() {
        XCTAssertEqual(JoinPlan.choose(for: nil, now: now, isRecording: false, hasRecording: false), .joinOnly)
        XCTAssertEqual(JoinPlan.choose(for: event(endingIn: 0), now: now, isRecording: false, hasRecording: false), .joinOnly)
    }

    func testReminderActionsMapToTheirJoin() {
        let click = "default"
        XCTAssertEqual(ReminderJoinAction.records(click, defaultAction: click), true)
        XCTAssertEqual(ReminderJoinAction.records(ReminderJoinAction.joinAndRecord, defaultAction: click), true)
        XCTAssertEqual(ReminderJoinAction.records(ReminderJoinAction.joinOnly, defaultAction: click), false)
        XCTAssertNil(ReminderJoinAction.records("dismiss", defaultAction: click))
    }

    func testJoinOnlyWhenNoRecordingIsWanted() {
        XCTAssertEqual(
            JoinPlan.choose(for: event(endingIn: 600), now: now, isRecording: false, hasRecording: false, record: false),
            .joinOnly
        )
    }
}
