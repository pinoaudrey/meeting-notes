import Foundation
import XCTest
@testable import NextMeetingCore

private func vp(_ vector: [Float], _ meeting: String = "m0") -> Voiceprint {
    Voiceprint(meetingID: meeting, vector: vector)
}

final class SpeakerTurnsTests: XCTestCase {
    private func word(_ start: TimeInterval) -> TimedWord {
        TimedWord(text: "w", start: start, end: start + 0.3)
    }

    func testNormalizedNamesSpeakersInOrderOfFirstSpeech() {
        let raw = [
            SpeakerTurn(speaker: "7", start: 5, end: 8),
            SpeakerTurn(speaker: "2", start: 0, end: 4),
            SpeakerTurn(speaker: "7", start: 9, end: 10),
        ]
        let result = SpeakerTurns.normalized(raw)
        XCTAssertEqual(result.turns.map(\.speaker), ["S1", "S2", "S2"])
        XCTAssertEqual(result.ids, ["2": "S1", "7": "S2"])
    }

    func testWordsTakeTheTurnAtTheirMiddleElseTheNearestTurn() {
        let turns = [SpeakerTurn(speaker: "S1", start: 0, end: 4), SpeakerTurn(speaker: "S2", start: 6, end: 9)]
        let words = [word(1), word(4.5), word(5.6), word(7), word(20)]
        XCTAssertEqual(SpeakerTurns.speakers(of: words, turns: turns, fallback: "others"), ["S1", "S1", "S2", "S2", "S2"])
    }

    func testNoTurnsGivesTheFallback() {
        XCTAssertEqual(SpeakerTurns.speakers(of: [word(1)], turns: [], fallback: "others"), ["others"])
    }
}

final class SpeakerMatchTests: XCTestCase {
    func testCosineDistance() {
        XCTAssertEqual(SpeakerMatch.cosineDistance([1, 0], [1, 0]), 0, accuracy: 1e-6)
        XCTAssertEqual(SpeakerMatch.cosineDistance([1, 0], [0, 1]), 1, accuracy: 1e-6)
        XCTAssertEqual(SpeakerMatch.cosineDistance([1, 0], [1, 0, 0]), 2)
        XCTAssertEqual(SpeakerMatch.cosineDistance([0, 0], [1, 0]), 2)
    }

    func testSuggestsOnlyCloseVoicesAndEachPersonOnce() {
        let sam = Person(id: "sam", name: "Sam", voiceprints: [vp([1, 0, 0]), vp([0.9, 0.1, 0], "m1")])
        let riley = Person(id: "riley", name: "Riley", voiceprints: [vp([0, 1, 0])])
        let speakers: [String: [Float]] = [
            "S1": [0.95, 0.05, 0],   // Sam
            "S2": [0.9, 0.2, 0],     // also near Sam, but S1 is closer
            "S3": [0, 0, 1],         // nobody
            "S4": [0.1, 1, 0],       // Riley
        ]
        XCTAssertEqual(SpeakerMatch.suggestions(for: speakers, among: [sam, riley]), ["S1": "sam", "S4": "riley"])
    }
}

final class PeopleTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testVoiceprintsKeepTheNewestFiveAndOnePerMeeting() {
        var person = Person(name: "Sam")
        for value in 1...7 { person.addVoiceprint([Float(value)], from: "m\(value)") }
        person.addVoiceprint([], from: "m9")
        XCTAssertEqual(person.voiceprints.map(\.vector), [[3], [4], [5], [6], [7]])
        person.addVoiceprint([70], from: "m7")
        XCTAssertEqual(person.voiceprints.map(\.vector), [[3], [4], [5], [6], [70]])
    }

    func testLoadAddsMeAndUpdateRoundTripsOwnerOnly() throws {
        let store = PeopleStore(root: root)
        XCTAssertEqual(try store.load(meName: "Alex").map(\.id), [Person.meID])
        let saved = try store.update(meName: "Alex") { $0.append(Person(id: "sam", name: "Sam", email: "sam@example.com")) }
        XCTAssertEqual(saved.map(\.id), [Person.meID, "sam"])
        XCTAssertEqual(try store.load(meName: "ignored"), saved)
        let mode = try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)
    }

    func testConcurrentUpdatesKeepEveryChange() throws {
        let store = PeopleStore(root: root)
        DispatchQueue.concurrentPerform(iterations: 60) { index in
            _ = try? store.update(meName: "Alex") { $0.append(Person(id: "p\(index)", name: "P\(index)")) }
        }
        XCTAssertEqual(try store.load(meName: "Alex").count, 61)
    }

    func testAnUnreadableFileIsNeverOverwritten() throws {
        let store = PeopleStore(root: root)
        try MeetingFolder.prepareRoot(root)
        try Data("not json".utf8).write(to: store.url)
        XCTAssertThrowsError(try store.update { $0.append(Person(name: "Sam")) })
        XCTAssertEqual(try String(contentsOf: store.url, encoding: .utf8), "not json")
    }

    func testAttendeeMatchesByEmailThenName() {
        let people = [Person(id: "a", name: "Sam Smith", email: "SAM@example.com"), Person(id: "b", name: "Riley")]
        XCTAssertEqual(people.match(Attendee(name: "J. Smith", email: "sam@example.com"))?.id, "a")
        XCTAssertEqual(people.match(Attendee(name: "riley", email: nil))?.id, "b")
        XCTAssertNil(people.match(Attendee(name: "Samar", email: nil)))
    }
}

final class MeetingReviewTests: XCTestCase {
    private var root: URL!
    private var store: PeopleStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = PeopleStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func meeting(_ title: String, id: String) throws -> MeetingFolder {
        let folder = try MeetingFolder.create(root: root, start: Date(timeIntervalSince1970: 0), title: title)
        try folder.writeRecord(MeetingRecord(
            id: id, title: title, start: Date(timeIntervalSince1970: 0), kind: .call,
            attendees: [Attendee(name: "Sam", email: "sam@example.com")], status: .needsPeople
        ))
        try folder.writeTranscript([
            TranscriptSegment(start: 0, end: 2, track: .mic, speaker: "me", text: "Hi."),
            TranscriptSegment(start: 2, end: 9, track: .system, speaker: "S1", text: "Long answer here."),
            TranscriptSegment(start: 9, end: 10, track: .system, speaker: "S2", text: "Short."),
            TranscriptSegment(start: 10, end: 11, track: .system, speaker: "S1", text: "Again."),
        ])
        try folder.writeSpeakerEmbeddings(["S1": [1, 0], "S2": [0, 1]])
        return folder
    }

    func testSaveNamesSpeakersLearnsVoicesAndMarksReady() throws {
        let folder = try meeting("Sync", id: "m1")
        var review = try MeetingReview(folder: folder, store: store)
        XCTAssertEqual(review.speakers, ["S1", "S2"])
        XCTAssertEqual(review.samples(of: "S1", count: 1).map(\.text), ["Long answer here."])

        let sam = Person(id: "sam", name: "Sam", email: "sam@example.com")
        try review.save(added: [sam], present: ["sam"], assignments: ["S1": "sam", "S2": nil])

        let record = try folder.readRecord()
        XCTAssertEqual(record.status, .ready)
        XCTAssertEqual(record.present, [Person.meID, "sam"])
        XCTAssertEqual(record.speakers, ["S1": "sam", "S2": nil])
        XCTAssertEqual(try store.load().first { $0.id == "sam" }?.voiceprints, [vp([1, 0], "m1")])
        XCTAssertEqual(try folder.readSpeakerEmbeddings(), ["S1": [1, 0]], "an unnamed voice's embedding is deleted")

        let markdown = try String(contentsOf: folder.transcriptMarkdownURL, encoding: .utf8)
        XCTAssertTrue(markdown.contains("**Sam** · 00:02"), markdown)
        XCTAssertTrue(markdown.contains("**Speaker 2** · 00:09"), markdown)
        XCTAssertTrue(markdown.contains(", Sam"), markdown)
    }

    func testReviewingAMeetingWithNotesKeepsItNotesDone() throws {
        let folder = try meeting("Sync", id: "m1")
        var record = try folder.readRecord()
        record.status = .notesDone
        try folder.writeRecord(record)
        var review = try MeetingReview(folder: folder, store: store)
        try review.save(added: [], present: [], assignments: ["S1": nil, "S2": nil])
        XCTAssertEqual(try folder.readRecord().status, .notesDone)
    }

    func testTwoReviewsFromStaleCopiesKeepBothChanges() throws {
        var first = try MeetingReview(folder: try meeting("A", id: "a"), store: store)
        var second = try MeetingReview(folder: try meeting("B", id: "b"), store: store)
        try first.save(added: [Person(id: "morgan", name: "Morgan")], present: ["morgan"], assignments: ["S1": "morgan"])
        try second.save(added: [Person(id: "bob", name: "Bob")], present: ["bob"], assignments: ["S1": "bob"])
        XCTAssertEqual(Set(try store.load().map(\.id)), [Person.meID, "morgan", "bob"])
    }

    func testSaveKeepsMyVoiceprintFromTheCallMic() throws {
        let folder = try meeting("Sync", id: "m1")
        try store.update { people in
            people[0].addVoiceprint([0, 0, 1], from: Person.micSource("m1"))
        }
        var review = try MeetingReview(folder: folder, store: store)
        try review.save(added: [], present: [], assignments: ["S1": nil, "S2": nil])
        XCTAssertEqual(try store.load().me?.voiceprints, [vp([0, 0, 1], Person.micSource("m1"))])
    }

    func testTwoSheetsAddingTheSameNewPersonSaveOnePerson() throws {
        var first = try MeetingReview(folder: try meeting("A", id: "a"), store: store)
        var second = try MeetingReview(folder: try meeting("B", id: "b"), store: store)
        let morganA = Person(name: "Morgan", email: "morgan@example.com")
        let morganB = Person(name: "Morgan", email: "MORGAN@example.com")
        try first.save(added: [morganA], present: [morganA.id], assignments: ["S1": morganA.id])
        try second.save(added: [morganB], present: [morganB.id], assignments: ["S2": morganB.id])

        let morgans = try store.load().filter { $0.name == "Morgan" }
        XCTAssertEqual(morgans.map(\.id), [morganA.id])
        XCTAssertEqual(morgans.first?.voiceprints.map(\.meetingID), ["a", "b"])
        XCTAssertEqual(second.record.speakers["S2"], .some(morganA.id))
        XCTAssertTrue(second.record.present.contains(morganA.id))
    }

    func testSameNameWithAnotherEmailIsAnotherPerson() throws {
        var review = try MeetingReview(folder: try meeting("A", id: "a"), store: store)
        try store.update { $0.append(Person(id: "sam1", name: "Sam", email: "sam@one.com")) }
        let otherSam = Person(name: "Sam", email: "sam@two.com")
        try review.save(added: [otherSam], present: [otherSam.id], assignments: [:])
        XCTAssertEqual(try store.load().filter { $0.name == "Sam" }.count, 2)
    }

    func testReviewingAgainMovesTheVoiceInsteadOfCopyingIt() throws {
        let folder = try meeting("Sync", id: "m1")
        var review = try MeetingReview(folder: folder, store: store)
        let bob = Person(id: "bob", name: "Bob")
        let carol = Person(id: "carol", name: "Carol")
        try review.save(added: [bob, carol], present: ["bob", "carol"], assignments: ["S1": "bob"])
        try review.save(added: [], present: ["bob", "carol"], assignments: ["S1": "bob"])
        try review.save(added: [], present: ["bob", "carol"], assignments: ["S1": "carol"])
        let people = try store.load()
        XCTAssertEqual(people.first { $0.id == "bob" }?.voiceprints, [])
        XCTAssertEqual(people.first { $0.id == "carol" }?.voiceprints, [vp([1, 0], "m1")])
    }
}

final class TranscriptAssemblyTests: XCTestCase {
    private func words(_ count: Int, from start: TimeInterval) -> [TimedWord] {
        (0..<count).map { TimedWord(text: "w\($0)", start: start + Double($0) * 0.4, end: start + Double($0) * 0.4 + 0.3) }
    }

    private let me = Person(id: Person.meID, name: "Alex", voiceprints: [vp([1, 0, 0])])
    private let newcomer = Person(id: Person.meID, name: "Alex")
    private let sam = Person(id: "sam", name: "Sam", voiceprints: [vp([0, 1, 0])])

    private let twoVoices = SeparatedTrack(
        turns: [SpeakerTurn(speaker: "9", start: 10, end: 13), SpeakerTurn(speaker: "4", start: 13, end: 16)],
        embeddings: ["9": [0, 0.95, 0.05], "4": [0, 0, 1]]
    )

    func testCallSuggestsSystemVoicesAndAsksAboutEveryOne() {
        let micSeparation = SeparatedTrack(
            turns: [SpeakerTurn(speaker: "a", start: 0, end: 5), SpeakerTurn(speaker: "b", start: 5, end: 6)],
            embeddings: ["a": [1, 0.1, 0], "b": [0, 0, 1]]
        )
        let output = TranscriptAssembly.assemble(
            kind: .call, mic: words(5, from: 0), system: words(15, from: 10),
            micSeparation: micSeparation, systemSeparation: twoVoices, people: [me, sam]
        )
        XCTAssertEqual(output.segments.map(\.speaker), ["me", "S1", "S2"])
        XCTAssertEqual(output.speakers, ["S1": "sam", "S2": nil])
        XCTAssertFalse(MeetingReview.speakersToName(in: output.segments, micIsShared: false).isEmpty)
        XCTAssertEqual(output.meVoiceprint, [1, 0.1, 0], "the mic's main voice matches mine, so it reinforces mine")
    }

    func testCallNeverEnrollsMeFromAMicVoiceThatIsNotMine() {
        let echo = SeparatedTrack(turns: [SpeakerTurn(speaker: "a", start: 0, end: 5)], embeddings: ["a": [0, 1, 0]])
        let matched = TranscriptAssembly.assemble(
            kind: .call, mic: words(5, from: 0), system: words(15, from: 10),
            micSeparation: echo, systemSeparation: twoVoices, people: [me, sam]
        )
        XCTAssertNil(matched.meVoiceprint)
        let first = TranscriptAssembly.assemble(
            kind: .call, mic: words(5, from: 0), system: words(15, from: 10),
            micSeparation: echo, systemSeparation: twoVoices, people: [newcomer]
        )
        XCTAssertNil(first.meVoiceprint, "a call is not a clean source for a first voiceprint")
    }

    func testCallWithoutSeparationKeepsOthersAndNeedsNoNames() {
        let output = TranscriptAssembly.assemble(
            kind: .call, mic: words(3, from: 0), system: words(3, from: 5),
            micSeparation: nil, systemSeparation: nil, people: [me]
        )
        XCTAssertEqual(output.segments.map(\.speaker), ["me", "others"])
        XCTAssertEqual(output.speakers, [:])
        XCTAssertTrue(MeetingReview.speakersToName(in: output.segments, micIsShared: false).isEmpty)
    }

    func testInPersonAsksAboutEveryVoiceWithMeSuggested() {
        let room = SeparatedTrack(
            turns: [SpeakerTurn(speaker: "x", start: 0, end: 4), SpeakerTurn(speaker: "y", start: 4, end: 8)],
            embeddings: ["x": [0, 0.9, 0.1], "y": [0.97, 0, 0.03]]
        )
        let output = TranscriptAssembly.assemble(
            kind: .inPerson, mic: words(20, from: 0), system: [words(1, from: 3)[0]],
            micSeparation: room, systemSeparation: nil, people: [me, sam]
        )
        XCTAssertEqual(output.segments.map(\.speaker), ["S1", "others", "S2"])
        XCTAssertEqual(output.speakers, ["S1": "sam", "S2": Person.meID])
        XCTAssertFalse(MeetingReview.speakersToName(in: output.segments, micIsShared: false).isEmpty)
        XCTAssertNil(output.meVoiceprint)
    }

    func testAVoiceWithWordsButNoEmbeddingIsStillAsked() {
        let partial = SeparatedTrack(
            turns: [SpeakerTurn(speaker: "x", start: 0, end: 4), SpeakerTurn(speaker: "y", start: 4, end: 8)],
            embeddings: ["x": [0, 1, 0]]
        )
        let output = TranscriptAssembly.assemble(
            kind: .inPerson, mic: words(20, from: 0), system: [],
            micSeparation: partial, systemSeparation: nil, people: [me, sam]
        )
        XCTAssertEqual(output.speakers, ["S1": "sam", "S2": nil])
    }

    func testAVoiceNoteIsMeAndEnrollsMyFirstVoiceprint() {
        let alone = SeparatedTrack(turns: [SpeakerTurn(speaker: "x", start: 0, end: 4)], embeddings: ["x": [0.5, 0.5, 0]])
        let first = TranscriptAssembly.assemble(
            kind: .note, mic: words(8, from: 0), system: [], micSeparation: alone, systemSeparation: nil, people: [newcomer]
        )
        XCTAssertEqual(first.segments.map(\.speaker), ["me"])
        XCTAssertEqual(first.meVoiceprint, [0.5, 0.5, 0])
        XCTAssertTrue(MeetingReview.speakersToName(in: first.segments, micIsShared: false).isEmpty)

        let stranger = SeparatedTrack(turns: [SpeakerTurn(speaker: "x", start: 0, end: 4)], embeddings: ["x": [0, 1, 0]])
        let someoneElse = TranscriptAssembly.assemble(
            kind: .note, mic: words(8, from: 0), system: [], micSeparation: stranger, systemSeparation: nil, people: [me]
        )
        XCTAssertNil(someoneElse.meVoiceprint, "a note in a voice that isn't mine doesn't change my voiceprint")
    }
}
