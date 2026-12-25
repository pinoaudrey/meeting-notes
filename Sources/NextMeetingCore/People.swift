import Foundation

/// One voice sample of a person, with the meeting it came from, so a
/// second review of that meeting replaces it instead of adding a copy.
public struct Voiceprint: Codable, Equatable, Sendable {
    public let meetingID: String
    public let vector: [Float]

    public init(meetingID: String, vector: [Float]) {
        self.meetingID = meetingID
        self.vector = vector
    }
}

/// Someone you have named in a meeting, with the voiceprints the app
/// learned from those meetings. `Person.meID` is you.
public struct Person: Codable, Equatable, Identifiable, Sendable {
    public static let meID = "me"
    /// Recent voiceprints only: voices drift with microphones and rooms.
    public static let maxVoiceprints = 5

    public var id: String
    public var name: String
    public var email: String?
    /// Newest last. Biometric data: it stays on this Mac.
    public var voiceprints: [Voiceprint]

    public init(id: String = UUID().uuidString, name: String, email: String? = nil, voiceprints: [Voiceprint] = []) {
        self.id = id
        self.name = name
        self.email = email
        self.voiceprints = voiceprints
    }

    /// Adds a voiceprint from a meeting, replacing any earlier one from it.
    public mutating func addVoiceprint(_ vector: [Float], from meetingID: String) {
        guard !vector.isEmpty else { return }
        removeVoiceprints(from: meetingID)
        voiceprints.append(Voiceprint(meetingID: meetingID, vector: vector))
        if voiceprints.count > Self.maxVoiceprints {
            voiceprints.removeFirst(voiceprints.count - Self.maxVoiceprints)
        }
    }

    public mutating func removeVoiceprints(from meetingID: String) {
        voiceprints.removeAll { $0.meetingID == meetingID }
    }

    /// The key of a voiceprint the pipeline learned from your own mic.
    /// It differs from the meeting id, so a review Save leaves it alone.
    public static func micSource(_ meetingID: String) -> String {
        "\(meetingID)#mic"
    }
}

/// `~/Meetings/people.json`. Every change goes through `update`, which
/// holds a file lock and reads the file fresh, so two writers (two review
/// sheets, or a sheet and a transcription) cannot drop each other's changes.
public struct PeopleStore: Sendable {
    public static let fileName = "people.json"

    public let url: URL

    public init(root: URL = MeetingFolder.defaultRoot) {
        url = root.appendingPathComponent(Self.fileName)
    }

    /// Everyone saved, with your own entry first. A missing file is an
    /// empty list plus you. A file that can't be read throws, so no
    /// caller overwrites it.
    public func load(meName: String = NSFullUserName()) throws -> [Person] {
        var people: [Person] = []
        if FileManager.default.fileExists(atPath: url.path) {
            people = try JSONDecoder().decode([Person].self, from: Data(contentsOf: url))
        }
        if !people.contains(where: { $0.id == Person.meID }) {
            people.insert(Person(id: Person.meID, name: meName.isEmpty ? "Me" : meName), at: 0)
        }
        return people
    }

    /// Reads the file, applies `change`, and writes it back, under a lock
    /// that other threads and processes also take. Returns the saved list.
    @discardableResult
    public func update(meName: String = NSFullUserName(), _ change: (inout [Person]) throws -> Void) throws -> [Person] {
        try MeetingFolder.prepareRoot(url.deletingLastPathComponent())
        let lockPath = url.path + ".lock"
        let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: lockPath]) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw CocoaError(.fileLocking, userInfo: [NSFilePathErrorKey: lockPath]) }
        defer { flock(descriptor, LOCK_UN) }

        var people = try load(meName: meName)
        try change(&people)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(people).write(to: url, options: .atomic)
        return people
    }
}

extension Array where Element == Person {
    /// The saved person for a calendar attendee: same email, else same name.
    public func match(_ attendee: Attendee) -> Person? {
        if let email = attendee.email?.lowercased(),
           let person = first(where: { $0.email?.lowercased() == email }) {
            return person
        }
        guard let name = attendee.name?.lowercased() else { return nil }
        return first { $0.name.lowercased() == name }
    }

    public var me: Person? { first { $0.id == Person.meID } }
}
