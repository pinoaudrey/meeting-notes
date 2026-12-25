import Foundation
import XCTest
@testable import NextMeetingCore

final class LabelUrgencyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func upcoming(startingIn seconds: TimeInterval) -> Focus {
        .upcoming(CalendarEvent(eventIdentifier: "e", title: "Standup", start: now.addingTimeInterval(seconds), end: now.addingTimeInterval(seconds + 1_800)))
    }

    func testTiersIncludeEachBoundary() {
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 3_601), now: now), .calm)
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 3_600), now: now), .withinHour)
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 1_801), now: now), .withinHour)
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 1_800), now: now), .withinHalfHour)
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 601), now: now), .withinHalfHour)
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 600), now: now), .withinTenMinutes)
        XCTAssertEqual(LabelUrgency.of(upcoming(startingIn: 1), now: now), .withinTenMinutes)
    }

    func testInProgressAndIdleStayCalm() {
        let current = CalendarEvent(eventIdentifier: "c", title: "Standup", start: now.addingTimeInterval(-60), end: now.addingTimeInterval(120))
        XCTAssertEqual(LabelUrgency.of(.inProgress(current), now: now), .calm)
        XCTAssertEqual(LabelUrgency.of(nil, now: now), .calm)
    }
}
