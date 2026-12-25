import Foundation
import XCTest
@testable import NextMeetingCore

final class NextEventTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, start: TimeInterval, end: TimeInterval) -> CalendarEvent {
        CalendarEvent(eventIdentifier: id, title: id, start: now.addingTimeInterval(start), end: now.addingTimeInterval(end))
    }

    func testUpcomingHandoffAtBoundaryOverridesCurrent() {
        let current = event("current", start: -60, end: 600)
        let upcoming = event("upcoming", start: 300, end: 900)
        XCTAssertEqual(NextEvent.focus(in: [current, upcoming], now: now, lookahead: 0), .upcoming(upcoming))
        XCTAssertEqual(NextEvent.focus(in: [current, event("later", start: 301, end: 900)], now: now, lookahead: 300), .inProgress(current))
    }

    func testLookaheadBoundaryAndNoFocus() {
        let atLimit = event("limit", start: 600, end: 900)
        XCTAssertEqual(NextEvent.focus(in: [atLimit], now: now, lookahead: 600), .upcoming(atLimit))
        XCTAssertNil(NextEvent.focus(in: [atLimit], now: now, lookahead: 599))
        XCTAssertNil(NextEvent.focus(in: [], now: now, lookahead: 600))
    }

    func testBackToBackMeetingUsesNewCurrentAtStart() {
        let ended = event("ended", start: -600, end: 0)
        let started = event("started", start: 0, end: 600)
        XCTAssertEqual(NextEvent.focus(in: [ended, started], now: now, lookahead: 600), .inProgress(started))
    }

    func testCurrentUsesLatestStartThenEarliestEnd() {
        let old = event("old", start: -600, end: 900)
        let long = event("long", start: -300, end: 900)
        let short = event("short", start: -300, end: 300)
        XCTAssertEqual(NextEvent.focus(in: [old, long, short], now: now, lookahead: 600), .inProgress(short))
    }

    func testUpcomingUsesEarliestStartAndFirstInputOnTies() {
        let later = event("later", start: 300, end: 900)
        let first = event("first", start: 120, end: 900)
        let second = event("second", start: 120, end: 300)
        XCTAssertEqual(NextEvent.focus(in: [later, first, second], now: now, lookahead: 600), .upcoming(first))
        XCTAssertEqual(Focus.upcoming(first).event, first)
        XCTAssertEqual(Focus.inProgress(second).event, second)
    }

    func testMeetingInsideLongBlockTakesFocusWithinLookahead() {
        let block = event("block", start: -3_600, end: 10_800)
        let standup = event("standup", start: 1_800, end: 2_700)
        XCTAssertEqual(NextEvent.focus(in: [block, standup], now: now, lookahead: 7_200), .upcoming(standup))
        XCTAssertEqual(NextEvent.focus(in: [block, standup], now: now, lookahead: 1_799), .inProgress(block))
    }

    func testBackToBackMeetingWaitsForHandoff() {
        let current = event("current", start: -600, end: 1_800)
        let next = event("next", start: 1_800, end: 3_600)
        XCTAssertEqual(NextEvent.focus(in: [current, next], now: now, lookahead: 7_200), .inProgress(current))
    }
}
