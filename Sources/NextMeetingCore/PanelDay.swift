import Foundation

/// One line in the panel's Today list: a calendar event with its recording,
/// if one exists, or a recording that no listed event owns.
public enum PanelRow: Equatable, Identifiable, Sendable {
    case event(CalendarEvent, recording: MeetingSummary?)
    case recording(MeetingSummary)

    public var id: String {
        switch self {
        case .event(let event, _): "event-\(event.id)"
        case .recording(let meeting): "recording-\(meeting.id.path)"
        }
    }

    public var start: Date {
        switch self {
        case .event(let event, _): event.start
        case .recording(let meeting): meeting.record.start
        }
    }

    public var recording: MeetingSummary? {
        switch self {
        case .event(_, let recording): recording
        case .recording(let meeting): meeting
        }
    }
}

public enum PanelDay {
    /// Today's events and the panel's recordings in one list, earliest
    /// first. A recording joins the row of the event it recorded. Every
    /// other recording gets a row of its own: one made with no event, one
    /// whose event is not listed, and an earlier day's meeting that still
    /// waits.
    public static func rows(events: [CalendarEvent], meetings: [MeetingSummary], calendar: Calendar = .current) -> [PanelRow] {
        var claimed = Set<URL>()
        var rows: [PanelRow] = events.map { event in
            let recording = MeetingSummary.recording(of: event, in: meetings, calendar: calendar)
            if let recording { claimed.insert(recording.id) }
            return .event(event, recording: recording)
        }
        rows += meetings.filter { !claimed.contains($0.id) }.map(PanelRow.recording)
        return rows.enumerated()
            .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
            .map(\.element)
    }
}

public extension MeetingStatus {
    /// The word the panel list and the Meetings sidebar show for a status.
    var word: String {
        switch self {
        case .recording: "Recording now"
        case .transcribing: "Transcribing"
        case .needsPeople: "Mark who was there"
        case .failed: "Failed · Retry"
        case .ready: "Ready for notes"
        case .notesDone: "Notes ready"
        }
    }
}
