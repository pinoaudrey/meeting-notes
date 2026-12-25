import Foundation
import XCTest
@testable import NextMeetingCore

final class LabelFormatTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDurationRoundsUpAndFormatsHours() {
        XCTAssertEqual(LabelFormat.duration(-1), "0m")
        XCTAssertEqual(LabelFormat.duration(0), "0m")
        XCTAssertEqual(LabelFormat.duration(61), "2m")
        XCTAssertEqual(LabelFormat.duration(3_599), "1h")
        XCTAssertEqual(LabelFormat.duration(3_600), "1h")
        XCTAssertEqual(LabelFormat.duration(3_660), "1h 1m")
        XCTAssertEqual(LabelFormat.duration(7_200), "2h")
    }

    func testShortTitleTrimsAndTruncatesOnlyBeyondLimit() {
        XCTAssertEqual(LabelFormat.shortTitle(" \n "), "Untitled")
        XCTAssertEqual(LabelFormat.shortTitle(" \n ", maxLength: 5), "Untitled")
        XCTAssertEqual(LabelFormat.shortTitle(" 12345 \n", maxLength: 5), "12345")
        XCTAssertEqual(LabelFormat.shortTitle("123456", maxLength: 5), "1234…")
        XCTAssertEqual(LabelFormat.shortTitle("abc  def", maxLength: 5), "abc…")
    }

    func testTitleForUpcomingAndInProgressInBothModes() {
        let upcoming = CalendarEvent(eventIdentifier: "up", title: "  Standup  ", start: now.addingTimeInterval(720), end: now.addingTimeInterval(1_800))
        let current = CalendarEvent(eventIdentifier: "current", title: "Standup", start: now.addingTimeInterval(-60), end: now.addingTimeInterval(1_080))
        XCTAssertEqual(LabelFormat.title(for: .upcoming(upcoming), now: now, compact: false), "Standup · 12m")
        XCTAssertEqual(LabelFormat.title(for: .upcoming(upcoming), now: now, compact: true), "12m")
        XCTAssertEqual(LabelFormat.title(for: .inProgress(current), now: now, compact: false), "Standup · 18m left")
        XCTAssertEqual(LabelFormat.title(for: .inProgress(current), now: now, compact: true), "18m left")
        XCTAssertEqual(LabelFormat.title(for: .upcoming(upcoming), now: now, compact: false, maxTitleLength: 5), "Stan… · 12m")
    }
}
