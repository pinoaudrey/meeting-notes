import Foundation
import XCTest
@testable import NextMeetingCore

final class MeetingSummaryTests: XCTestCase {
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

    @discardableResult
    private func save(_ title: String, at start: Date, status: MeetingStatus, event: String? = nil) throws -> MeetingFolder {
        let folder = try MeetingFolder.create(root: root, start: start, title: title, calendar: utc)
        try folder.writeRecord(MeetingRecord(title: title, start: start, kind: .call, calendarEventID: event, status: status))
        return folder
    }

    private func summary(_ status: MeetingStatus, at start: Date? = nil, event: String? = nil) -> MeetingSummary {
        MeetingSummary(
            folder: MeetingFolder(url: URL(fileURLWithPath: "/tmp/\(UUID().uuidString)")),
            record: MeetingRecord(title: "", start: start ?? day, kind: .call, calendarEventID: event, status: status)
        )
    }

    func testPanelListsTodayAndOlderMeetingsThatStillWait() throws {
        try save("Morning", at: day, status: .ready)
        try save("Lunch", at: day.addingTimeInterval(4 * 3600), status: .needsPeople)
        try save("Yesterday done", at: day.addingTimeInterval(-24 * 3600), status: .ready)
        try save("Yesterday unnamed", at: day.addingTimeInterval(-20 * 3600), status: .needsPeople)
        let list = MeetingSummary.panelList(from: MeetingIndex().all(in: root), day: day, calendar: utc)
        XCTAssertEqual(list.map(\.title), ["Lunch", "Morning", "Yesterday unnamed"])
    }

    func testIndexRereadsOnlyChangedRecordsAndDropsDeletedOnes() throws {
        let folder = try save("Sync", at: day, status: .transcribing)
        try save("Other", at: day, status: .ready)
        var reads = 0
        let index = MeetingIndex { reads += 1; return try $0.readRecord() }
        XCTAssertEqual(index.all(in: root).map(\.record.status).sorted { $0.rawValue < $1.rawValue }, [.ready, .transcribing])
        XCTAssertEqual(reads, 2)
        _ = index.all(in: root)
        XCTAssertEqual(reads, 2, "unchanged files are not decoded again")

        var record = try folder.readRecord()
        record.status = .ready
        try folder.writeRecord(record)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: folder.recordURL.path)
        XCTAssertEqual(index.all(in: root).map(\.record.status), [.ready, .ready])
        XCTAssertEqual(reads, 3, "only the changed file is decoded")

        try FileManager.default.removeItem(at: folder.url)
        XCTAssertEqual(index.all(in: root).map(\.title), ["Other"])
        XCTAssertEqual(MeetingIndex().all(in: root.appendingPathComponent("missing")), [])
    }

    func testRunningTranscriptionShowsAsTranscribingAndACutOffOneAsFailed() {
        let meeting = summary(.recording)
        XCTAssertEqual(MeetingSummary.status(of: meeting, transcribing: [meeting.id]), .transcribing)
        XCTAssertEqual(MeetingSummary.status(of: meeting, transcribing: []), .recording)
        let cutOff = summary(.transcribing)
        XCTAssertEqual(MeetingSummary.status(of: cutOff, transcribing: []), .failed)
        XCTAssertEqual(MeetingSummary.status(of: cutOff, transcribing: [cutOff.id]), .transcribing)
    }

    func testRecordingOfAnEventMatchesTheOccurrenceByTime() {
        let event = CalendarEvent(eventIdentifier: "standup", title: "Standup", start: day, end: day.addingTimeInterval(900))
        let yesterday = summary(.ready, at: day.addingTimeInterval(-24 * 3600), event: "standup")
        let early = summary(.ready, at: day.addingTimeInterval(-45 * 60), event: "standup")
        let other = summary(.ready, at: day, event: "planning")
        XCTAssertNil(MeetingSummary.recording(of: event, in: [yesterday, other], calendar: utc))
        XCTAssertEqual(MeetingSummary.recording(of: event, in: [yesterday, early, other], calendar: utc)?.id, early.id)
    }
}
