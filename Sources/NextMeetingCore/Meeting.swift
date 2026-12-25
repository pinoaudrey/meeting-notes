import Foundation

public enum MeetingKind: String, Codable, Sendable, CaseIterable {
    case call
    case inPerson = "in-person"
    case note

    /// A call records the other side from system audio; the rest are mic only.
    public var recordsSystemAudio: Bool { self == .call }
}

/// Where a meeting is, from the recording to its notes.
public enum MeetingStatus: String, Codable, Sendable {
    case recording
    case transcribing
    case needsPeople = "needs-people"
    case ready
    case notesDone = "notes-done"
    case failed

    /// Transcribing again resets the voice names and sets the status back to
    /// ready or needs-people. A meeting with notes keeps them instead, since
    /// its notes would no longer match its names.
    public var canTranscribeAgain: Bool { self != .notesDone }
}

public struct Attendee: Codable, Equatable, Sendable {
    public let name: String?
    public let email: String?

    public init(name: String?, email: String?) {
        self.name = name
        self.email = email
    }

    public var displayName: String {
        name ?? email ?? "Unknown"
    }
}

/// The contents of `meeting.json`.
public struct MeetingRecord: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date?
    public var kind: MeetingKind
    public var calendarEventID: String?
    public var attendees: [Attendee]
    public var present: [String]
    public var speakers: [String: String?]
    public var status: MeetingStatus
    /// Set with `failed`: what went wrong and how to retry.
    public var problem: String?
    /// More than one person spoke into your mic. Nil until you set it:
    /// then an in-person recording counts as shared and a call does not.
    public var sharedMic: Bool?

    /// Mic turns show as "In the room", not as you or as voices to name,
    /// because one mic can't tell the people around it apart.
    public var micIsShared: Bool { sharedMic ?? (kind == .inPerson) }

    public init(
        id: String = UUID().uuidString,
        title: String,
        start: Date,
        end: Date? = nil,
        kind: MeetingKind,
        calendarEventID: String? = nil,
        attendees: [Attendee] = [],
        present: [String] = [],
        speakers: [String: String?] = [:],
        status: MeetingStatus = .recording,
        problem: String? = nil,
        sharedMic: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.kind = kind
        self.calendarEventID = calendarEventID
        self.attendees = attendees
        self.present = present
        self.speakers = speakers
        self.status = status
        self.problem = problem
        self.sharedMic = sharedMic
    }
}
