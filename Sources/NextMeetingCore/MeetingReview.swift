import Foundation

/// The "who was there, who spoke" step after a meeting: what the review
/// sheet shows, and what Save writes.
public struct MeetingReview {
    public let folder: MeetingFolder
    public private(set) var record: MeetingRecord
    public let segments: [TranscriptSegment]
    public private(set) var embeddings: [String: [Float]]
    /// People as saved when the sheet opened. Save reads the file again.
    public private(set) var people: [Person]
    private let store: PeopleStore

    public init(folder: MeetingFolder, store: PeopleStore) throws {
        self.folder = folder
        self.store = store
        record = try folder.readRecord()
        segments = try folder.readTranscript()
        embeddings = try folder.readSpeakerEmbeddings()
        people = try store.load()
    }

    /// The separated speakers (`S1`, `S2`, ...) to name, in order of first
    /// speech.
    public var speakers: [String] {
        Self.speakersToName(in: segments, micIsShared: record.micIsShared)
    }

    /// The separated speakers in order of first speech. A shared mic's
    /// voices are the room, so they are not named.
    public static func speakersToName(in segments: [TranscriptSegment], micIsShared: Bool) -> [String] {
        var seen = Set<String>()
        return segments
            .filter { !(micIsShared && $0.track == .mic) }
            .map(\.speaker)
            .filter { $0.hasPrefix("S") && seen.insert($0).inserted }
    }

    /// A meeting waits on you while it has voices to name, or, in person,
    /// until you mark who was there: the notes need the people present to
    /// give action items an owner.
    public static func waitsOnPeople(_ record: MeetingRecord, segments: [TranscriptSegment]) -> Bool {
        !speakersToName(in: segments, micIsShared: record.micIsShared).isEmpty
            || (record.kind == .inPerson && record.present.isEmpty)
    }

    /// Marks the mic as shared or not, and writes `transcript.md` again with
    /// the new labels. A meeting that waited only on the room's voices is
    /// ready once the mic is shared. Nothing is transcribed again. The
    /// transcript is written before the record, as in the pipeline, so a
    /// ready record never sits over an old transcript.
    public mutating func setMicShared(_ shared: Bool) throws {
        record.sharedMic = shared
        if record.status == .needsPeople && !Self.waitsOnPeople(record, segments: segments) { record.status = .ready }
        let attendedNames = record.present.compactMap { id in people.first { $0.id == id }?.name }
        try folder.writeTranscriptMarkdown(TranscriptMarkdown.render(
            record: record, segments: segments, names: Self.names(for: record, people: people), attended: attendedNames
        ))
        try folder.writeRecord(record)
    }

    /// The longest lines of a speaker, in time order, for the sheet to show.
    public func samples(of speaker: String, count: Int = 2) -> [TranscriptSegment] {
        Array(segments.filter { $0.speaker == speaker }.sorted { $0.duration > $1.duration }.prefix(count))
            .sorted { $0.start < $1.start }
    }

    /// Saves the review.
    /// - `added`: people the sheet created (new attendees, typed names) that
    ///   are present or named. Saved people with the same id are kept as is.
    /// - `present`: person ids marked there. You are always there: it is
    ///   your recording.
    /// - `assignments`: each speaker's person id, or nil for "not sure".
    ///
    /// Each named speaker's embedding replaces any voiceprint this meeting
    /// gave before, so a second review corrects the first. The embeddings of
    /// unnamed speakers are deleted: nobody asked to keep those voices.
    ///
    /// The sheet asks only about `speakers`. A voice that a shared mic hides
    /// stays as it is on disk: its entry in `record.speakers` (a name you
    /// confirmed, or the pipeline's unconfirmed suggestion) and its
    /// embedding. It keeps a voiceprint only when it already gave one, which
    /// shows an earlier review confirmed it. It never adds a person to who
    /// was there. So turning the switch off brings the voices back as they
    /// were.
    public mutating func save(added: [Person], present: [String], assignments asked: [String: String?]) throws {
        let hidden = Set(Self.speakersToName(in: segments, micIsShared: false)).subtracting(speakers)
        let hiddenEntries = record.speakers.filter { hidden.contains($0.key) }
        let meetingID = record.id
        let embeddings = embeddings
        // A person this sheet created may have been saved by another sheet
        // since it opened. Such a person keeps the saved id.
        var savedID: [String: String] = [:]
        let people = try store.update { people in
            for person in added where !people.contains(where: { $0.id == person.id }) {
                // With an email, only the same email is the same person; two
                // colleagues can share a name.
                let saved = person.email.map { email in people.first { $0.email?.lowercased() == email.lowercased() } }
                    ?? people.first { $0.name.lowercased() == person.name.lowercased() }
                if let saved {
                    savedID[person.id] = saved.id
                } else {
                    people.append(person)
                }
            }
            let confirmedHidden: [(index: Int, vector: [Float])] = hiddenEntries.compactMap { speaker, personID in
                guard let personID, let vector = embeddings[speaker],
                      let index = people.firstIndex(where: { $0.id == personID }),
                      people[index].voiceprints.contains(Voiceprint(meetingID: meetingID, vector: vector)) else { return nil }
                return (index, vector)
            }
            for index in people.indices {
                people[index].removeVoiceprints(from: meetingID)
            }
            for kept in confirmedHidden {
                people[kept.index].addVoiceprint(kept.vector, from: meetingID)
            }
            for (speaker, personID) in asked {
                guard let personID, let vector = embeddings[speaker],
                      let index = people.firstIndex(where: { $0.id == (savedID[personID] ?? personID) }) else { continue }
                people[index].addVoiceprint(vector, from: meetingID)
            }
        }
        let assignments = asked.mapValues { $0.map { savedID[$0] ?? $0 } }
        let present = present.map { savedID[$0] ?? $0 }

        var attended = [Person.meID]
        for id in present + assignments.values.compactMap({ $0 }) where !attended.contains(id) {
            attended.append(id)
        }
        let named = embeddings.filter { speaker, _ in hidden.contains(speaker) || (assignments[speaker] ?? nil) != nil }
        try folder.writeSpeakerEmbeddings(named)

        record.present = attended
        record.speakers = assignments.merging(hiddenEntries) { asked, _ in asked }
        // A meeting with notes stays notes-done: naming its voices keeps them.
        if record.status != .notesDone { record.status = .ready }
        try folder.writeRecord(record)
        let attendedNames = attended.compactMap { id in people.first { $0.id == id }?.name }
        try folder.writeTranscriptMarkdown(TranscriptMarkdown.render(
            record: record, segments: segments, names: Self.names(for: record, people: people), attended: attendedNames
        ))
        self.embeddings = named
        self.people = people
    }

    /// Display names for `transcript.md`: your own name for `me`, and the
    /// assigned person for each speaker. Unnamed speakers stay "Speaker N".
    public static func names(for record: MeetingRecord, people: [Person]) -> [String: String] {
        var names: [String: String] = [:]
        if let me = people.me { names[TranscriptSegment.me] = me.name }
        for (speaker, personID) in record.speakers {
            guard let personID, let person = people.first(where: { $0.id == personID }) else { continue }
            names[speaker] = person.name
        }
        return names
    }
}
