import Foundation

public enum Focus: Equatable, Sendable {
    case upcoming(CalendarEvent)
    case inProgress(CalendarEvent)

    public var event: CalendarEvent {
        switch self {
        case .upcoming(let event), .inProgress(let event): event
        }
    }
}

public enum NextEvent {
    public static let defaultHandoff: TimeInterval = 5 * 60

    /// What the menu bar shows. `events` are already filtered. Rules, in order:
    /// - upcoming = earliest event with start > now (stable: first in input order on ties).
    /// - current = in-progress event (start <= now < end) with the latest start (ties: earliest end).
    /// 1. If upcoming exists and upcoming.start - now <= handoff -> .upcoming(upcoming)
    /// 2. else if upcoming starts before current ends and upcoming.start - now <= lookahead -> .upcoming(upcoming)
    ///    (a short meeting inside a long block must not hide behind the block)
    /// 3. else if current exists -> .inProgress(current)
    /// 4. else if upcoming exists and upcoming.start - now <= lookahead -> .upcoming(upcoming)
    /// 5. else nil
    public static func focus(
        in events: [CalendarEvent],
        now: Date,
        lookahead: TimeInterval,
        handoff: TimeInterval = defaultHandoff
    ) -> Focus? {
        var upcoming: CalendarEvent?
        var current: CalendarEvent?

        for event in events {
            if event.start > now {
                if upcoming.map({ event.start < $0.start }) ?? true { upcoming = event }
            } else if event.isInProgress(at: now) {
                if current.map({ event.start > $0.start || (event.start == $0.start && event.end < $0.end) }) ?? true {
                    current = event
                }
            }
        }

        let untilUpcoming = upcoming.map { $0.start.timeIntervalSince(now) }
        if let upcoming, let untilUpcoming, untilUpcoming <= handoff { return .upcoming(upcoming) }
        if let upcoming, let untilUpcoming, let current, upcoming.start < current.end, untilUpcoming <= lookahead {
            return .upcoming(upcoming)
        }
        if let current { return .inProgress(current) }
        if let upcoming, let untilUpcoming, untilUpcoming <= lookahead { return .upcoming(upcoming) }
        return nil
    }
}
