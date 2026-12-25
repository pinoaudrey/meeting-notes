import Foundation

public enum EventFilter {
    /// Drops all-day, declined, and canceled events, and events whose calendarID is not in
    /// `includedCalendarIDs` when that set is non-nil. Drops free (transparent) events too,
    /// except from the calendars in `freeEventCalendarIDs`: a subscribed calendar such as a
    /// sports team marks its events free, and you may still want to see them.
    /// Result sorted by start, then end, then title.
    public static func relevant(
        _ events: [CalendarEvent],
        includedCalendarIDs: Set<String>?,
        freeEventCalendarIDs: Set<String> = []
    ) -> [CalendarEvent] {
        events.filter { event in
            guard !event.isAllDay && !event.declined && !event.isCanceled else { return false }
            guard !event.isFree || freeEventCalendarIDs.contains(event.calendarID) else { return false }
            return includedCalendarIDs.map { $0.contains(event.calendarID) } ?? true
        }
        .sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.title < rhs.title
        }
    }

    /// Events that overlap the calendar day containing `now` (start < endOfDay && end > startOfDay), order preserved.
    public static func onDay(of now: Date, _ events: [CalendarEvent], calendar: Calendar) -> [CalendarEvent] {
        guard let day = calendar.dateInterval(of: .day, for: now) else { return [] }
        return events.filter { $0.start < day.end && $0.end > day.start }
    }
}
