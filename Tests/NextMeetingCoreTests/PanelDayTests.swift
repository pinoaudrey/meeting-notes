import Foundation
import XCTest
@testable import NextMeetingCore

final class PanelDayTests: XCTestCase {
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let day = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC

    private func event(_ id: String, hour: Double) -> CalendarEvent {
        let start = day.addingTimeInterval(hour * 3600)
        return CalendarEvent(eventIdentifier: id, title: id, start: start, end: start.addingTimeInterval(1800))
    }

    private func recording(_ title: String, hour: Double, event: String? = nil, status: MeetingStatus = .ready) -> MeetingSummary {
        MeetingSummary(
            folder: MeetingFolder(url: URL(fileURLWithPath: "/tmp/\(title)")),
            record: MeetingRecord(title: title, start: day.addingTimeInterval(hour * 3600), kind: .call, calendarEventID: event, status: status)
        )
    }

    func testARecordingJoinsItsEventsRowAndOthersGetTheirOwnInTimeOrder() {
        let standup = event("standup", hour: 1)
        let sync = event("sync", hour: 3)
        let standupRecording = recording("Standup", hour: 1, event: "standup")
        let voiceNote = recording("Voice note", hour: 2)
        let rows = PanelDay.rows(events: [sync, standup], meetings: [voiceNote, standupRecording], calendar: utc)
        XCTAssertEqual(rows, [
            .event(standup, recording: standupRecording),
            .recording(voiceNote),
            .event(sync, recording: nil),
        ])
    }

    func testAnEarlierDaysWaitingMeetingAndAnUnlistedEventsRecordingStayListed() {
        let yesterday = recording("Yesterday", hour: -20, event: "standup", status: .needsPeople)
        let unlisted = recording("Hidden calendar", hour: 2, event: "elsewhere")
        let rows = PanelDay.rows(events: [event("standup", hour: 1)], meetings: [unlisted, yesterday], calendar: utc)
        XCTAssertEqual(rows.map(\.id), [
            "recording-/tmp/Yesterday",
            "event-\(event("standup", hour: 1).id)",
            "recording-/tmp/Hidden calendar",
        ], "yesterday's recording of a recurring event does not join today's occurrence")
        XCTAssertNil(rows[1].recording)
    }

    func testRowsThatStartTogetherKeepEventsBeforeRecordings() {
        let sync = event("sync", hour: 1)
        let note = recording("Note", hour: 1)
        XCTAssertEqual(PanelDay.rows(events: [sync], meetings: [note], calendar: utc), [.event(sync, recording: nil), .recording(note)])
    }

    func testServiceNamesForMeetingLinks() {
        let names = [
            "https://meet.google.com/abc-defg-hij",
            "https://example.zoom.us/j/123",
            "https://teams.microsoft.com/l/meetup-join/x",
            "https://acme.webex.com/meet/x",
            "https://example.com/call",
        ].map { MeetingLink.serviceName(for: URL(string: $0)!) }
        XCTAssertEqual(names, ["Google Meet", "Zoom", "Teams", "Webex", "Video call"])
    }

    func testEveryStatusHasItsOwnWord() {
        let statuses: [MeetingStatus] = [.recording, .transcribing, .needsPeople, .failed, .ready, .notesDone]
        XCTAssertEqual(Set(statuses.map(\.word)).count, statuses.count)
        XCTAssertEqual(MeetingStatus.needsPeople.word, "Mark who was there")
    }
}
