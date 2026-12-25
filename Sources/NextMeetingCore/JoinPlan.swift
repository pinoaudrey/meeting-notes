import Foundation

/// What a Join control does with a meeting that has a link.
public enum JoinPlan: Equatable, Sendable {
    /// Open the link and start a recording of the event.
    case joinAndRecord
    /// Open the link only.
    case joinOnly

    /// Join records too only when you want a recording and Join can
    /// start a new one: the event is known, it has not ended, it has no
    /// recording yet, and nothing else records.
    public static func choose(
        for event: CalendarEvent?, now: Date, isRecording: Bool, hasRecording: Bool, record: Bool = true
    ) -> JoinPlan {
        guard record, let event, event.end > now, !isRecording, !hasRecording else { return .joinOnly }
        return .joinAndRecord
    }
}

/// The join actions of a reminder notification.
public enum ReminderJoinAction {
    /// The id from the build where Join only opened the link, so a reminder
    /// that build delivered still joins.
    public static let joinAndRecord = "JOIN"
    public static let joinOnly = "JOIN_ONLY"

    /// True to join and record, false to join only, and nil for a response
    /// that does not join. A click on the reminder itself joins and records.
    public static func records(_ actionIdentifier: String, defaultAction: String) -> Bool? {
        switch actionIdentifier {
        case joinAndRecord, defaultAction: true
        case joinOnly: false
        default: nil
        }
    }
}
