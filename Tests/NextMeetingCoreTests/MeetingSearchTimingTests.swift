import Foundation
import XCTest
@testable import NextMeetingCore

/// Times search on a large made-up folder. Runs only with
/// MEASURE_SEARCH=1, because it writes about 30 MB of transcripts.
final class MeetingSearchTimingTests: XCTestCase {
    func testSearchOnFiveHundredHourLongMeetings() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MEASURE_SEARCH"] == "1", "Set MEASURE_SEARCH=1 to run.")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let words = ["launch", "pilot", "office", "metadata", "schedule", "review", "budget", "hiring", "roadmap", "design"]
        var meetings: [MeetingSummary] = []
        for index in 0..<500 {
            let start = Date(timeIntervalSince1970: 1_800_000_000 - Double(index) * 7200)
            let folder = try MeetingFolder.create(root: root, start: start, title: "Meeting \(index)")
            let record = MeetingRecord(title: "Meeting \(index)", start: start, kind: .call, status: .ready)
            try folder.writeRecord(record)
            var text = ""
            for turn in 0..<600 { text += "**Speaker \(turn % 4)** · 00:00\n\nWe talked about the \(words[(index + turn) % words.count]) plan in some detail today.\n\n" }
            if index == 250 { text += "The zanzibar budget line came up once.\n" }
            try folder.writeTranscriptMarkdown(text)
            meetings.append(MeetingSummary(folder: folder, record: record))
        }
        let index = MeetingSearchIndex()
        let clock = ContinuousClock()
        let first = clock.measure { index.update(meetings) }
        var found: Set<URL> = []
        let query = clock.measure { found = index.matches("zanzibar budget") }
        let again = clock.measure { index.update(meetings) }
        print("search timing: first index \(first), query \(query), unchanged update \(again)")
        XCTAssertEqual(found.count, 1)
    }
}
