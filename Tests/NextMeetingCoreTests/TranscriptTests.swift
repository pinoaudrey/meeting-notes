import Foundation
import XCTest
@testable import NextMeetingCore

final class SegmenterTests: XCTestCase {
    private func word(_ text: String, _ start: TimeInterval, _ end: TimeInterval) -> TimedWord {
        TimedWord(text: text, start: start, end: end)
    }

    func testPauseStartsANewSegment() {
        let segments = Segmenter.segments(
            from: [word("Hello", 0, 0.4), word("there.", 0.5, 0.9), word("Next", 2.0, 2.3)],
            track: .mic
        )
        XCTAssertEqual(segments.map(\.text), ["Hello there.", "Next"])
        XCTAssertEqual(segments.map(\.speaker), ["me", "me"])
        XCTAssertEqual(segments.first?.end, 0.9)
    }

    func testLongSpeechSplitsAtSentenceEndAfterSoftMax() {
        var words: [TimedWord] = []
        var time: TimeInterval = 0
        for index in 0..<60 {
            let text = index == 49 ? "end." : "w\(index)"
            words.append(word(text, time, time + 0.4))
            time += 0.5
        }
        let segments = Segmenter.segments(from: words, track: .system)
        XCTAssertEqual(segments.count, 2)
        XCTAssertTrue(segments[0].text.hasSuffix("end."))
        XCTAssertEqual(segments[1].speaker, "others")
    }

    func testHardMaxSplitsWithoutPunctuation() {
        let words = (0..<120).map { word("w", Double($0) * 0.5, Double($0) * 0.5 + 0.4) }
        let segments = Segmenter.segments(from: words, track: .mic)
        XCTAssertGreaterThan(segments.count, 1)
        XCTAssertTrue(segments.allSatisfy { $0.duration <= Segmenter.hardMaxDuration + 0.5 })
    }

    func testEmptyInputGivesNoSegments() {
        XCTAssertEqual(Segmenter.segments(from: [], track: .mic), [])
    }

    func testMergeOrdersByStartAndPutsMicFirstOnATie() {
        let mic = [TranscriptSegment(start: 5, end: 6, track: .mic, speaker: "me", text: "b")]
        let system = [
            TranscriptSegment(start: 1, end: 2, track: .system, speaker: "others", text: "a"),
            TranscriptSegment(start: 5, end: 6, track: .system, speaker: "others", text: "c"),
        ]
        XCTAssertEqual(Segmenter.merge([system, mic]).map(\.text), ["a", "b", "c"])
    }
}

final class EchoFilterTests: XCTestCase {
    /// One word every 0.4 s from `start`, the way the ASR times a sentence.
    private func words(_ text: String, from start: TimeInterval) -> [TimedWord] {
        text.split(separator: " ").enumerated().map { index, word in
            TimedWord(text: String(word), start: start + Double(index) * 0.4, end: start + Double(index) * 0.4 + 0.3)
        }
    }

    private func text(_ words: [TimedWord]) -> String {
        words.map(\.text).joined(separator: " ")
    }

    func testDropsMicCopyOfCallAudio() {
        let system = words("Can everyone see my screen?", from: 10)
        let mic = words("can everyone see my screen", from: 10.15) + words("Yes, I can.", from: 15)
        XCTAssertEqual(text(EchoFilter.removingEcho(mic: mic, system: system)), "Yes, I can.")
    }

    func testDropsAnEchoThatTheMicTrackSplitOrPartlyMissed() {
        let system = words("So is that right that we move the launch to March and the dose is ten", from: 0)
        var mic = words("So is that right that we move the launch to March and the dose is ten", from: 0.1)
        mic.remove(at: 9) // the mic track missed "to", so the segmenter would split here
        XCTAssertEqual(EchoFilter.removingEcho(mic: mic, system: system), [])
    }

    func testKeepsShortRepliesThatReuseWordsFromTheOtherSpeaker() {
        let system = words("So is that right that we move the launch to March and the dose is 10 mg yes or no do you agree", from: 0)
        let replies = ["Yes, that's right.", "No, not the launch.", "I agree.", "No, the dose is 10 mg.", "March is the right call."]
        let mic = replies.enumerated().flatMap { index, reply in words(reply, from: 4 + Double(index) * 3) }
        XCTAssertEqual(text(EchoFilter.removingEcho(mic: mic, system: system)), replies.joined(separator: " "))
    }

    func testKeepsTheSameWordsSaidAtAnotherTime() {
        let system = words("Sounds good to me", from: 10)
        let mic = words("Sounds good to me", from: 30)
        XCTAssertEqual(EchoFilter.removingEcho(mic: mic, system: system), mic)
    }

    func testKeepsATwoWordOverlap() {
        let system = words("thank you", from: 5)
        let mic = words("thank you", from: 5.1)
        XCTAssertEqual(EchoFilter.removingEcho(mic: mic, system: system), mic)
    }
}

final class TranscriptMarkdownTests: XCTestCase {
    func testRendersHeaderAndMergesConsecutiveTurns() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let record = MeetingRecord(
            title: "Roadmap", start: start, end: start.addingTimeInterval(1800), kind: .call,
            attendees: [Attendee(name: "Sam", email: nil), Attendee(name: nil, email: "riley@example.com")]
        )
        let segments = [
            TranscriptSegment(start: 0, end: 2, track: .mic, speaker: "me", text: "Hi."),
            TranscriptSegment(start: 3, end: 4, track: .mic, speaker: "me", text: "Ready?"),
            TranscriptSegment(start: 65, end: 66, track: .system, speaker: "S2", text: "Yes."),
        ]
        let markdown = TranscriptMarkdown.render(
            record: record, segments: segments, timeZone: TimeZone(identifier: "UTC")!
        )
        XCTAssertEqual(markdown, """
        # Roadmap

        - **When:** 2027-01-15 08:00 to 08:30
        - **Kind:** call
        - **Invited:** Sam, riley@example.com

        **Me** · 00:00

        Hi. Ready?

        **Speaker 2** · 01:05

        Yes.

        """)
    }

    func testUsesGivenNamesAndNotesEmptyTranscript() {
        XCTAssertEqual(TranscriptMarkdown.displayName("S1", names: ["S1": "Sam"]), "Sam")
        XCTAssertEqual(TranscriptMarkdown.displayName("others", names: [:]), "Others")
        let record = MeetingRecord(title: "", start: Date(timeIntervalSince1970: 0), kind: .note)
        let markdown = TranscriptMarkdown.render(record: record, segments: [], timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertTrue(markdown.hasPrefix("# Untitled"))
        XCTAssertTrue(markdown.contains("_No speech was recognized._"))
    }

    func testTimestampFormats() {
        XCTAssertEqual(TranscriptMarkdown.timestamp(0), "00:00")
        XCTAssertEqual(TranscriptMarkdown.timestamp(247.9), "04:07")
        XCTAssertEqual(TranscriptMarkdown.timestamp(3723), "1:02:03")
    }
}

final class SegmenterSpeakerTests: XCTestCase {
    func testSpeakerChangeStartsANewSegment() {
        let words = (0..<4).map { TimedWord(text: "w\($0)", start: Double($0) * 0.4, end: Double($0) * 0.4 + 0.3) }
        let segments = Segmenter.segments(from: words, track: .system, speakers: ["S1", "S1", "S2", "S2"])
        XCTAssertEqual(segments.map(\.speaker), ["S1", "S2"])
        XCTAssertEqual(segments.map(\.text), ["w0 w1", "w2 w3"])
    }
}
