import AVFoundation
import Foundation
import NextMeetingCore

/// The review sheet's state: who was there, and who each speaker is.
@MainActor
final class ReviewModel: ObservableObject {
    @Published private(set) var people: [Person]
    @Published var present: Set<String>
    @Published var assignments: [String: String?]
    @Published var newPersonName = ""
    @Published private(set) var playing: String?
    @Published private(set) var problem: String?

    let speakers: [String]
    private var review: MeetingReview
    private var invited = Set<String>()
    private var player: AVAudioPlayer?
    private var stopTimer: Timer?

    init(review: MeetingReview) {
        self.review = review
        speakers = review.speakers
        var people = review.people
        var present = Set<String>()
        var invited = Set<String>()
        for attendee in review.record.attendees {
            let person = people.match(attendee)
                ?? Person(name: attendee.name ?? attendee.email ?? "Unknown", email: attendee.email)
            if !people.contains(where: { $0.id == person.id }) { people.append(person) }
            invited.insert(person.id)
            present.insert(person.id)
        }
        present.formUnion(review.record.present)
        // Only voices the sheet shows: a shared mic hides its voices, and
        // their entries can be unconfirmed suggestions.
        for speaker in review.speakers {
            if case let personID?? = review.record.speakers[speaker] { present.insert(personID) }
        }
        self.people = people
        self.present = present
        self.invited = invited
        assignments = Dictionary(uniqueKeysWithValues: review.speakers.map { ($0, review.record.speakers[$0] ?? nil) })
    }

    var title: String { review.record.title.isEmpty ? "Untitled" : review.record.title }
    var date: Date { review.record.start }

    /// Everyone the sheet lists under "There": invitees, people marked
    /// there, and anyone already named, with you left out.
    var listed: [Person] {
        let named = Set(assignments.values.compactMap { $0 })
        return people.filter { $0.id != Person.meID && (present.contains($0.id) || named.contains($0.id) || invited.contains($0.id)) }
            .sorted { $0.name < $1.name }
    }

    /// The names a voice can take: the people marked there, plus anyone a
    /// voice is already named for.
    var pickable: [Person] {
        let named = Set(assignments.values.compactMap { $0 })
        return listed.filter { present.contains($0.id) || named.contains($0.id) }
    }

    var meName: String { people.first { $0.id == Person.meID }?.name ?? "Me" }

    func samples(of speaker: String) -> [TranscriptSegment] {
        review.samples(of: speaker)
    }

    func togglePresent(_ id: String) {
        if present.contains(id) { present.remove(id) } else { present.insert(id) }
    }

    func addPerson() {
        let name = newPersonName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let existing = people.first(where: { $0.name.lowercased() == name.lowercased() }) {
            present.insert(existing.id)
        } else {
            let person = Person(name: name)
            people.append(person)
            present.insert(person.id)
        }
        newPersonName = ""
    }

    /// Plays 5 seconds from the start of the speaker's longest line.
    func play(_ speaker: String) {
        stop()
        guard let line = review.samples(of: speaker, count: 1).first else { return }
        let url = [review.folder.audio(line.track), review.folder.rawAudio(line.track)]
            .first { FileManager.default.fileExists(atPath: $0.path) }
        guard let url, let player = try? AVAudioPlayer(contentsOf: url) else {
            problem = "This meeting's audio is missing, so the clip can't play. Name the speaker from the lines shown."
            return
        }
        player.currentTime = line.start
        player.play()
        self.player = player
        playing = speaker
        stopTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func stop() {
        stopTimer?.invalidate()
        stopTimer = nil
        player?.stop()
        player = nil
        playing = nil
    }

    /// Writes the review. Only people marked there or named are saved, so
    /// an unchecked invitee never joins `people.json`. Returns false and sets
    /// `problem` when the save fails.
    func save() -> Bool {
        stop()
        let presentIDs = people.map(\.id).filter { present.contains($0) }
        let kept = Set(presentIDs).union(assignments.values.compactMap { $0 })
        let saved = Set(review.people.map(\.id))
        let added = people.filter { !saved.contains($0.id) && kept.contains($0.id) }
        do {
            try review.save(added: added, present: presentIDs, assignments: assignments)
            return true
        } catch {
            problem = "Couldn't save: \(error.localizedDescription) Your choices are still here. "
                + "Check that \(MeetingFolder.defaultRoot.path) and people.json are yours and writable, then press Save again."
            return false
        }
    }
}
