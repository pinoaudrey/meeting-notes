import Foundation

public struct Reminder: Equatable, Sendable {
    public let eventID: String
    public let fireDate: Date
    public let title: String
    public let start: Date
    public let end: Date
    public let joinURL: URL?

    public init(eventID: String, fireDate: Date, title: String, start: Date, end: Date, joinURL: URL?) {
        self.eventID = eventID
        self.fireDate = fireDate
        self.title = title
        self.start = start
        self.end = end
        self.joinURL = joinURL
    }
}

public enum ReminderPlan {
    public static let defaultLeadTime: TimeInterval = 60
    public static let defaultHorizon: TimeInterval = 24 * 3600

    /// One reminder per event with fireDate = start - leadTime, keeping only events where fireDate > now
    /// and start <= now + horizon. `events` are already filtered. Sorted by fireDate.
    public static func reminders(
        for events: [CalendarEvent],
        now: Date,
        leadTime: TimeInterval = defaultLeadTime,
        horizon: TimeInterval = defaultHorizon
    ) -> [Reminder] {
        events.compactMap { event in
            let fireDate = event.start.addingTimeInterval(-leadTime)
            guard fireDate > now, event.start <= now.addingTimeInterval(horizon) else { return nil }
            return Reminder(
                eventID: event.id,
                fireDate: fireDate,
                title: LabelFormat.shortTitle(event.title, maxLength: 60),
                start: event.start,
                end: event.end,
                joinURL: MeetingLink.find(in: event)
            )
        }
        .sorted { $0.fireDate < $1.fireDate }
    }
}
