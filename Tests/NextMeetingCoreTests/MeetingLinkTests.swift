import Foundation
import XCTest
@testable import NextMeetingCore

final class MeetingLinkTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(url: URL? = nil, location: String? = nil, notes: String? = nil) -> CalendarEvent {
        CalendarEvent(eventIdentifier: "event", title: "Event", start: start, end: start.addingTimeInterval(600), url: url, location: location, notes: notes)
    }

    func testRecognizedHostsAndPaths() {
        let valid = [
            "https://meet.google.com/abc-defg-hij",
            "https://us02web.zoom.us/j/123",
            "http://zoom.us/my/room",
            "https://zoom.us/w/123",
            "https://teams.microsoft.com/l/meetup-join/abc",
            "https://teams.live.com/meet/abc",
            "https://company.webex.com/meet/name",
            "https://MEET.GOOGLE.COM/abc"
        ]
        for text in valid { XCTAssertTrue(MeetingLink.isMeetingURL(URL(string: text)!), text) }
    }

    func testRejectsLookalikesAndWrongSchemesOrPaths() {
        let invalid = [
            "https://meet.google.com/", "https://meet.google.com",
            "https://notzoom.us/j/123", "https://zoom.us.evil.com/j/123",
            "https://zoom.us/other/123", "https://teams.microsoft.com/meet/abc",
            "https://teams.live.com/l/meetup-join/abc", "https://webex.com/meet/abc",
            "ftp://meet.google.com/abc", "javascript://zoom.us/j/123"
        ]
        for text in invalid { XCTAssertFalse(MeetingLink.isMeetingURL(URL(string: text)!), text) }
    }

    func testFindsMeetInsideGoogleNotesAndRespectsFieldPriority() {
        let meet = URL(string: "https://meet.google.com/abc-defg-hij")!
        let zoom = URL(string: "https://us02web.zoom.us/j/123")!
        let notes = "Join with Google Meet <\(meet.absoluteString)> for this event"
        XCTAssertEqual(MeetingLink.find(in: event(notes: notes)), meet)
        XCTAssertEqual(MeetingLink.find(in: event(url: zoom, location: meet.absoluteString, notes: notes)), zoom)
        XCTAssertEqual(MeetingLink.find(in: event(url: URL(string: "https://example.com")!, location: zoom.absoluteString, notes: notes)), zoom)
        XCTAssertEqual(MeetingLink.find(in: event(url: URL(string: "https://example.com")!, notes: notes)), meet)
        XCTAssertNil(MeetingLink.find(in: event(notes: "No meeting link")))
    }
}
