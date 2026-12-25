import Foundation
import XCTest
@testable import NextMeetingCore

final class MeetingFolderTests: XCTestCase {
    private var root: URL!
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let start = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testSlugKeepsAsciiWordsAndCapsLength() {
        XCTAssertEqual(MeetingFolder.slug("Weekly Sync: Product / Eng"), "weekly-sync-product-eng")
        XCTAssertEqual(MeetingFolder.slug("Café résumé review"), "cafe-resume-review")
        XCTAssertEqual(MeetingFolder.slug("  "), "untitled")
        XCTAssertEqual(MeetingFolder.slug("🎉🎉"), "untitled")
        XCTAssertEqual(MeetingFolder.slug("alpha beta gamma", maxLength: 11), "alpha-beta")
        XCTAssertEqual(MeetingFolder.slug("supercalifragilistic", maxLength: 5), "super")
    }

    func testNameStartsWithDateAndTime() {
        XCTAssertEqual(MeetingFolder.name(start: start, title: "Weekly", calendar: utc), "2027-01-15-0800-weekly")
    }

    func testCreateAddsSuffixWhenNameIsTaken() throws {
        let first = try MeetingFolder.create(root: root, start: start, title: "Weekly", calendar: utc)
        let second = try MeetingFolder.create(root: root, start: start, title: "Weekly", calendar: utc)
        XCTAssertEqual(first.url.lastPathComponent, "2027-01-15-0800-weekly")
        XCTAssertEqual(second.url.lastPathComponent, "2027-01-15-0800-weekly-2")
    }

    func testCreateMakesOwnerOnlyFolders() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let folder = try MeetingFolder.create(root: root, start: start, title: "Weekly", calendar: utc)
        func mode(_ url: URL) throws -> Int {
            try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? -1
        }
        XCTAssertEqual(try mode(root), 0o700)
        XCTAssertEqual(try mode(folder.url), 0o700)
    }

    func testRecordRoundTripsAndKeepsNullSpeakers() throws {
        let folder = try MeetingFolder.create(root: root, start: start, title: "1:1", calendar: utc)
        let record = MeetingRecord(
            id: "m1", title: "1:1", start: start, end: start.addingTimeInterval(1800), kind: .call,
            calendarEventID: "e1", attendees: [Attendee(name: "Sam", email: "sam@example.com")],
            speakers: ["S1": nil, "S2": "p2"], status: .ready
        )
        try folder.writeRecord(record)
        XCTAssertEqual(try folder.readRecord(), record)

        let json = try String(contentsOf: folder.recordURL, encoding: .utf8)
        XCTAssertTrue(json.contains("\"S1\" : null"), json)
        XCTAssertTrue(json.contains("\"kind\" : \"call\""), json)
        XCTAssertTrue(json.contains("\"status\" : \"ready\""), json)
    }

    func testAllListsOnlyFoldersWithARecord() throws {
        let kept = try MeetingFolder.create(root: root, start: start, title: "kept", calendar: utc)
        try kept.writeRecord(MeetingRecord(title: "kept", start: start, kind: .note))
        _ = try MeetingFolder.create(root: root, start: start, title: "empty", calendar: utc)
        XCTAssertEqual(MeetingFolder.all(in: root).map(\.url.lastPathComponent), ["2027-01-15-0800-kept"])
    }

    func testOnlyAMeetingWithNotesRefusesATranscriptionAgain() {
        XCTAssertFalse(MeetingStatus.notesDone.canTranscribeAgain)
        for status in [MeetingStatus.recording, .transcribing, .needsPeople, .ready, .failed] {
            XCTAssertTrue(status.canTranscribeAgain, "\(status)")
        }
    }

    func testTranscriptRoundTrips() throws {
        let folder = try MeetingFolder.create(root: root, start: start, title: "t", calendar: utc)
        let segments = [TranscriptSegment(start: 1, end: 2, track: .mic, speaker: "me", text: "Hi.")]
        try folder.writeTranscript(segments)
        XCTAssertEqual(try folder.readTranscript(), segments)
    }

    func testSavedNotesMarkATranscribedMeetingDoneAndKeepNamesGivenMeanwhile() throws {
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 1_800_000_000), title: "Sync")
        var record = MeetingRecord(title: "Sync", start: Date(timeIntervalSince1970: 1_800_000_000), kind: .call, status: .needsPeople)
        record.present = [Person.meID, "sam"]
        try folder.writeRecord(record)
        try folder.saveNotes("## Summary\n\nOne.")
        XCTAssertEqual(try folder.readRecord().status, .notesDone)
        XCTAssertEqual(try folder.readRecord().present, [Person.meID, "sam"])

        try folder.saveNotes("## Summary\n\nTwo.")
        XCTAssertTrue(try String(contentsOf: folder.notesURL, encoding: .utf8).contains("Two."), "a second draft replaces the first")

        record.status = .transcribing
        try folder.writeRecord(record)
        try folder.saveNotes("## Summary\n\nThree.")
        XCTAssertEqual(try folder.readRecord().status, .transcribing, "a run in progress keeps its own status")
    }
}
