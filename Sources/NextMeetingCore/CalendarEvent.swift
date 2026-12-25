import Foundation

/// An EventKit event reduced to what the app reads, so the selection and
/// formatting logic stays testable without a calendar store.
public struct CalendarEvent: Equatable, Identifiable, Sendable {
    /// Unique per occurrence: a recurring series shares its EventKit
    /// identifier across occurrences, so the start date is folded in.
    public let id: String
    public let eventIdentifier: String
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let calendarID: String
    public let calendarTitle: String
    public let url: URL?
    public let location: String?
    public let notes: String?
    public let declined: Bool
    public let isFree: Bool
    public let isCanceled: Bool

    public init(
        eventIdentifier: String,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        calendarID: String = "default",
        calendarTitle: String = "Calendar",
        url: URL? = nil,
        location: String? = nil,
        notes: String? = nil,
        declined: Bool = false,
        isFree: Bool = false,
        isCanceled: Bool = false
    ) {
        self.id = "\(eventIdentifier)@\(Int(start.timeIntervalSince1970))"
        self.eventIdentifier = eventIdentifier
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarID = calendarID
        self.calendarTitle = calendarTitle
        self.url = url
        self.location = location
        self.notes = notes
        self.declined = declined
        self.isFree = isFree
        self.isCanceled = isCanceled
    }

    public func isInProgress(at now: Date) -> Bool {
        start <= now && now < end
    }
}
