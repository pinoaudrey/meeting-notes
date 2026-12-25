import Foundation
import XCTest
@testable import NextMeetingCore

final class MeetingLengthTests: XCTestCase {
    func testLengthReadsInMinutesAndHours() {
        XCTAssertEqual(MeetingLibrary.lengthText(0), "under a minute")
        XCTAssertEqual(MeetingLibrary.lengthText(25), "under a minute")
        XCTAssertEqual(MeetingLibrary.lengthText(45), "1 min")
        XCTAssertEqual(MeetingLibrary.lengthText(48 * 60), "48 min")
        XCTAssertEqual(MeetingLibrary.lengthText(3600), "1 hr")
        XCTAssertEqual(MeetingLibrary.lengthText(3900), "1 hr 5 min")
        XCTAssertEqual(MeetingLibrary.lengthText(-5), "under a minute")
    }
}

final class MeetingNotesTests: XCTestCase {
    func testParsesSectionsItemsAndTimestamps() throws {
        let markdown = """
        # Notes, 2026-12-16 13:00

        ## Summary

        Acme wants two teams live in February.
        SSO is the open risk.

        ## Decisions

        - Pilot starts with two teams [12:52]

        ## Action items

        - Sam, confirm the SSO metadata with Acme IT, due 2026-12-18 (Friday) [12:40]
        - Alex, send the pilot scope doc, due not said [1:02:03]
        - owner not said, book the kickoff, due not said

        ## Open questions

        None.
        """
        let notes = try XCTUnwrap(MeetingNotes.parse(markdown))
        XCTAssertEqual(notes.sections.map(\.title), ["Summary", "Decisions", "Action items", "Open questions"])
        XCTAssertEqual(notes.sections[0].body, "Acme wants two teams live in February.\nSSO is the open risk.")
        XCTAssertEqual(notes.sections[1].items, [MeetingNotes.Item(text: "Pilot starts with two teams", time: 772)])
        XCTAssertEqual(notes.sections[2].items.map(\.time), [760, 3723, nil])
        XCTAssertEqual(notes.sections[2].items[0].text, "Sam, confirm the SSO metadata with Acme IT, due 2026-12-18 (Friday)")
        XCTAssertEqual(notes.sections[3].body, "")
        XCTAssertEqual(notes.sections[3].items, [])
    }

    func testTextWithoutHeadingsIsNotParsed() {
        XCTAssertNil(MeetingNotes.parse("Just a paragraph of notes."))
    }

    func testOnlyRealTimestampsAreSplitOff() {
        XCTAssertEqual(MeetingNotes.item("Ship it [see doc]"), MeetingNotes.Item(text: "Ship it [see doc]", time: nil))
        XCTAssertEqual(MeetingNotes.item("Ship it [12:75]"), MeetingNotes.Item(text: "Ship it [12:75]", time: nil))
        XCTAssertEqual(MeetingNotes.item("Ship it [00:05]"), MeetingNotes.Item(text: "Ship it", time: 5))
    }
}

final class MeetingLibraryTests: XCTestCase {
    private var root: URL!
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let day = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func meeting(_ title: String, at start: Date, transcript: String = "", notes: String? = nil) throws -> MeetingSummary {
        let folder = try MeetingFolder.create(root: root, start: start, title: title, calendar: utc)
        let record = MeetingRecord(title: title, start: start, kind: .call, status: .ready)
        try folder.writeRecord(record)
        try folder.writeTranscriptMarkdown(transcript)
        if let notes { try Data(notes.utf8).write(to: folder.notesURL) }
        return MeetingSummary(folder: folder, record: record)
    }

    func testDaysGroupNewestFirst() throws {
        let morning = try meeting("Morning", at: day)
        let lunch = try meeting("Lunch", at: day.addingTimeInterval(4 * 3600))
        let before = try meeting("Before", at: day.addingTimeInterval(-24 * 3600))
        let days = MeetingLibrary.days([morning, before, lunch], calendar: utc)
        XCTAssertEqual(days.map { $0.meetings.map(\.title) }, [["Lunch", "Morning"], ["Before"]])
    }

    func testSearchMatchesEveryWordInTitleNotesOrTranscript() throws {
        let sync = try meeting("Acme sync", at: day, transcript: "We need the SSO metadata file.", notes: "## Summary\n\nPilot in February.")
        let standup = try meeting("Standup", at: day, transcript: "Nothing blocked today.")
        let index = MeetingSearchIndex()
        index.update([sync, standup])
        XCTAssertEqual(index.matches("sso"), [sync.id])
        XCTAssertEqual(index.matches("acme FEBRUARY"), [sync.id])
        XCTAssertEqual(index.matches("acme blocked"), [])
        XCTAssertEqual(index.matches("  "), [])
    }

    func testSearchSeesChangedNotesAndDropsDeletedMeetings() throws {
        let sync = try meeting("Sync", at: day, transcript: "hello")
        let index = MeetingSearchIndex()
        index.update([sync])
        XCTAssertEqual(index.matches("kickoff"), [])

        try Data("## Action items\n\n- Alex, book the kickoff, due not said".utf8).write(to: sync.folder.notesURL)
        index.update([sync])
        XCTAssertEqual(index.matches("kickoff"), [sync.id])

        index.update([])
        XCTAssertEqual(index.matches("hello"), [])
    }
}

final class TranscriptTurnTests: XCTestCase {
    func testOneSpeakerOnTwoTracksMakesTwoTurns() {
        let segments = [
            TranscriptSegment(start: 0, end: 1, track: .mic, speaker: "S1", text: "In the room."),
            TranscriptSegment(start: 1, end: 2, track: .system, speaker: "S1", text: "On the call."),
        ]
        XCTAssertEqual(TranscriptMarkdown.turns(from: segments).map(\.track), [.mic, .system])
    }

    func testANotesTimestampNamesTheTurnThatStartsInThatSecond() {
        let turns = [
            TranscriptMarkdown.Turn(speaker: "me", start: 0, track: .mic, text: "a"),
            TranscriptMarkdown.Turn(speaker: "S1", start: 240.0, track: .system, text: "b"),
            TranscriptMarkdown.Turn(speaker: "S2", start: 247.9, track: .system, text: "c"),
        ]
        XCTAssertEqual(TranscriptMarkdown.turnIndex(in: turns, at: 247), 2, "[04:07] is the 247.9 turn")
        XCTAssertEqual(TranscriptMarkdown.turnIndex(in: turns, at: 245), 1)
        XCTAssertNil(TranscriptMarkdown.turnIndex(in: [], at: 5))
    }

    func testTurnsKeepTheirTrackAndSplitOnTrackChange() {
        let segments = [
            TranscriptSegment(start: 0, end: 1, track: .mic, speaker: "me", text: "Hi."),
            TranscriptSegment(start: 1, end: 2, track: .mic, speaker: "me", text: "Ready?"),
            TranscriptSegment(start: 3, end: 4, track: .system, speaker: "S1", text: "Yes."),
        ]
        XCTAssertEqual(TranscriptMarkdown.turns(from: segments), [
            TranscriptMarkdown.Turn(speaker: "me", start: 0, track: .mic, text: "Hi. Ready?"),
            TranscriptMarkdown.Turn(speaker: "S1", start: 3, track: .system, text: "Yes."),
        ])
    }
}
