import Foundation
import XCTest
@testable import NextMeetingCore

final class SharedMicTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private let inPersonSegments = [
        TranscriptSegment(start: 0, end: 2, track: .mic, speaker: "S1", text: "Let's start."),
        TranscriptSegment(start: 2, end: 4, track: .mic, speaker: "S2", text: "Sure."),
        TranscriptSegment(start: 4, end: 6, track: .system, speaker: "others", text: "Ding."),
    ]

    private let callSegments = [
        TranscriptSegment(start: 0, end: 2, track: .mic, speaker: "me", text: "Hi Morgan."),
        TranscriptSegment(start: 2, end: 4, track: .mic, speaker: "me", text: "Sam is here too."),
        TranscriptSegment(start: 4, end: 6, track: .system, speaker: "S1", text: "Hi both."),
    ]

    func testAMeetingWithNoSettingSharesTheMicOnlyInPerson() throws {
        let json = #"{"id":"m","title":"T","start":"2027-01-15T08:00:00Z","kind":"in-person","attendees":[],"present":[],"speakers":{},"status":"ready"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let inPerson = try decoder.decode(MeetingRecord.self, from: Data(json.utf8))
        XCTAssertNil(inPerson.sharedMic, "an old meeting.json has no sharedMic key")
        XCTAssertTrue(inPerson.micIsShared)
        XCTAssertFalse(MeetingRecord(title: "Call", start: Date(), kind: .call).micIsShared)
        XCTAssertTrue(MeetingRecord(title: "Call", start: Date(), kind: .call, sharedMic: true).micIsShared)
        XCTAssertFalse(MeetingRecord(title: "Talk", start: Date(), kind: .inPerson, sharedMic: false).micIsShared)
    }

    func testASharedMicShowsAsOneRoomTurnAndKeepsTheCallSide() {
        let record = MeetingRecord(title: "Sync", start: Date(timeIntervalSince1970: 0), kind: .call, sharedMic: true)
        let markdown = TranscriptMarkdown.render(record: record, segments: callSegments, names: ["me": "Alex", "S1": "Morgan"])
        XCTAssertTrue(markdown.contains("**In the room** · 00:00\n\nHi Morgan. Sam is here too."), markdown)
        XCTAssertTrue(markdown.contains("**Morgan** · 00:04"), markdown)
        XCTAssertFalse(markdown.contains("**Alex**"), markdown)

        let solo = MeetingRecord(title: "Sync", start: Date(timeIntervalSince1970: 0), kind: .call)
        XCTAssertTrue(TranscriptMarkdown.render(record: solo, segments: callSegments, names: ["me": "Alex"]).contains("**Alex**"))
    }

    func testASharedMicLeavesOnlyTheCallSideToName() {
        XCTAssertEqual(MeetingReview.speakersToName(in: inPersonSegments, micIsShared: true), [])
        XCTAssertEqual(MeetingReview.speakersToName(in: inPersonSegments, micIsShared: false), ["S1", "S2"])
        XCTAssertEqual(MeetingReview.speakersToName(in: callSegments, micIsShared: true), ["S1"])
    }

    func testSharingTheMicReadiesAMeetingThatWaitedOnTheRoomAndRewritesTheTranscript() throws {
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: "Talk")
        try folder.writeRecord(MeetingRecord(
            title: "Talk", start: Date(timeIntervalSince1970: 0), kind: .inPerson,
            present: [Person.meID, "sam"], status: .needsPeople, sharedMic: false
        ))
        try folder.writeTranscript(inPersonSegments)
        try folder.writeSpeakerEmbeddings([:])

        var review = try MeetingReview(folder: folder, store: PeopleStore(root: root))
        try review.setMicShared(true)
        XCTAssertEqual(try folder.readRecord().status, .ready)
        XCTAssertEqual(try folder.readRecord().sharedMic, true)
        let shared = try String(contentsOf: folder.transcriptMarkdownURL, encoding: .utf8)
        XCTAssertTrue(shared.contains("**In the room** · 00:00\n\nLet's start. Sure."), shared)

        try review.setMicShared(false)
        XCTAssertEqual(try folder.readRecord().status, .ready, "turning it off later leaves naming optional")
        let split = try String(contentsOf: folder.transcriptMarkdownURL, encoding: .utf8)
        XCTAssertTrue(split.contains("**Speaker 1** · 00:00"), split)
        XCTAssertTrue(split.contains("**Speaker 2** · 00:02"), split)
    }

    func testAnInPersonMeetingStillAsksWhoWasThereOnASharedMic() throws {
        var record = MeetingRecord(title: "Talk", start: Date(timeIntervalSince1970: 0), kind: .inPerson)
        XCTAssertTrue(MeetingReview.waitsOnPeople(record, segments: inPersonSegments), "nobody marked present yet")
        record.present = [Person.meID, "sam"]
        XCTAssertFalse(MeetingReview.waitsOnPeople(record, segments: inPersonSegments))
        let call = MeetingRecord(title: "Sync", start: Date(timeIntervalSince1970: 0), kind: .call, sharedMic: true)
        XCTAssertTrue(MeetingReview.waitsOnPeople(call, segments: callSegments), "the call side's voice still needs a name")

        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: "Talk")
        try folder.writeRecord(MeetingRecord(title: "Talk", start: Date(timeIntervalSince1970: 0), kind: .inPerson, status: .needsPeople, sharedMic: false))
        try folder.writeTranscript(inPersonSegments)
        try folder.writeSpeakerEmbeddings([:])
        var review = try MeetingReview(folder: folder, store: PeopleStore(root: root))
        try review.setMicShared(true)
        XCTAssertEqual(try folder.readRecord().status, .needsPeople, "sharing the mic doesn't skip who was there")
    }

    func testAReviewSaveOnASharedMicKeepsTheHiddenVoicesNamed() throws {
        let store = PeopleStore(root: root)
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: "Talk")
        var record = MeetingRecord(id: "m1", title: "Talk", start: Date(timeIntervalSince1970: 0), kind: .inPerson, status: .ready)
        record.speakers = ["S1": "sam", "S2": nil]
        record.present = [Person.meID, "sam"]
        try folder.writeRecord(record)
        try folder.writeTranscript(Array(inPersonSegments.prefix(2)))
        try folder.writeSpeakerEmbeddings(["S1": [1, 0, 0]])
        _ = try store.update { people in
            people.append(Person(id: "sam", name: "Sam", voiceprints: [Voiceprint(meetingID: "m1", vector: [1, 0, 0])]))
        }

        var review = try MeetingReview(folder: folder, store: store)
        XCTAssertEqual(review.speakers, [], "an in-person mic is shared by default, so the sheet names no voice")
        try review.save(added: [], present: [Person.meID, "sam"], assignments: [:])
        XCTAssertEqual(try folder.readRecord().speakers["S1"], "sam")
        XCTAssertEqual(try folder.readSpeakerEmbeddings(), ["S1": [1, 0, 0]])
        XCTAssertEqual(try store.load().first { $0.id == "sam" }?.voiceprints.count, 1)

        var after = try MeetingReview(folder: folder, store: store)
        try after.setMicShared(false)
        let markdown = try String(contentsOf: folder.transcriptMarkdownURL, encoding: .utf8)
        XCTAssertTrue(markdown.contains("**Sam** · 00:00"), "turning the switch off brings the name back: \(markdown)")
    }

    func testAReviewSaveOnASharedMicNeverConfirmsAHiddenSuggestion() throws {
        let store = PeopleStore(root: root)
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: "Talk")
        var record = MeetingRecord(id: "m1", title: "Talk", start: Date(timeIntervalSince1970: 0), kind: .inPerson, status: .needsPeople)
        record.speakers = ["S1": "sam"]
        try folder.writeRecord(record)
        try folder.writeTranscript(Array(inPersonSegments.prefix(1)))
        try folder.writeSpeakerEmbeddings(["S1": [1, 0, 0]])
        _ = try store.update { people in
            people.append(Person(id: "sam", name: "Sam"))
            people.append(Person(id: "riley", name: "Riley"))
        }

        var review = try MeetingReview(folder: folder, store: store)
        try review.save(added: [], present: [Person.meID, "riley"], assignments: [:])
        let saved = try folder.readRecord()
        XCTAssertEqual(saved.present, [Person.meID, "riley"], "a guess never marks someone there")
        XCTAssertEqual(saved.speakers["S1"], "sam", "the guess stays as it was, for when the mic is not shared")
        XCTAssertEqual(try folder.readSpeakerEmbeddings(), ["S1": [1, 0, 0]])
        XCTAssertEqual(try store.load().first { $0.id == "sam" }?.voiceprints, [], "a guess never becomes a voiceprint")
    }

    func testAHiddenGuessKeepsNoVoiceprintFromAnotherVoiceOfTheSameMeeting() throws {
        let store = PeopleStore(root: root)
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: "Sync")
        var record = MeetingRecord(id: "m1", title: "Sync", start: Date(timeIntervalSince1970: 0), kind: .call, status: .ready, sharedMic: true)
        record.speakers = ["S1": "sam", "S2": "sam"]
        try folder.writeRecord(record)
        try folder.writeTranscript([
            TranscriptSegment(start: 0, end: 2, track: .mic, speaker: "S2", text: "Room."),
            TranscriptSegment(start: 2, end: 4, track: .system, speaker: "S1", text: "Call."),
        ])
        try folder.writeSpeakerEmbeddings(["S1": [0, 1, 0], "S2": [1, 0, 0]])
        _ = try store.update { people in
            people.append(Person(id: "sam", name: "Sam", voiceprints: [Voiceprint(meetingID: "m1", vector: [0, 1, 0])]))
            people.append(Person(id: "morgan", name: "Morgan"))
        }

        var review = try MeetingReview(folder: folder, store: store)
        XCTAssertEqual(review.speakers, ["S1"])
        try review.save(added: [], present: [Person.meID], assignments: ["S1": "morgan"])
        XCTAssertEqual(
            try store.load().first { $0.id == "sam" }?.voiceprints, [],
            "Sam's voiceprint came from S1, now Morgan; the hidden guess S2 keeps none, though Sam had one from this meeting"
        )
        XCTAssertEqual(try folder.readRecord().present, [Person.meID, "morgan"])
    }

    func testSharingTheMicKeepsANotesDoneMeetingNotesDone() throws {
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: "Talk")
        try folder.writeRecord(MeetingRecord(title: "Talk", start: Date(timeIntervalSince1970: 0), kind: .inPerson, status: .notesDone))
        try folder.writeTranscript(inPersonSegments)
        try folder.writeSpeakerEmbeddings([:])
        var review = try MeetingReview(folder: folder, store: PeopleStore(root: root))
        try review.setMicShared(false)
        XCTAssertEqual(try folder.readRecord().status, .notesDone)
    }
}
