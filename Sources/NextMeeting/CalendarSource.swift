import AppKit
import EventKit
import NextMeetingCore

struct CalendarInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let account: String
    let color: NSColor
}

/// The one place that touches EventKit. Everything downstream works on
/// `CalendarEvent` values.
final class CalendarSource {
    private(set) var store = EKEventStore()
    private var eventsByID: [String: EKEvent] = [:]

    var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    var accessUndetermined: Bool {
        EKEventStore.authorizationStatus(for: .event) == .notDetermined
    }

    func requestAccess() async -> Bool {
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        // A store created before the grant can keep serving an empty view.
        if granted { store = EKEventStore() }
        return granted
    }

    func calendars() -> [CalendarInfo] {
        guard hasAccess else { return [] }
        return store.calendars(for: .event)
            .map {
                CalendarInfo(
                    id: $0.calendarIdentifier,
                    title: $0.title,
                    account: $0.source?.title ?? "Other",
                    color: $0.color
                )
            }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
    }

    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        guard hasAccess else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let ekEvents = store.events(matching: predicate)
        let events = ekEvents.map(Self.calendarEvent)
        eventsByID = Dictionary(zip(events.map(\.id), ekEvents), uniquingKeysWith: { first, _ in first })
        return events
    }

    /// The people invited, without you, rooms, resources, or group lists,
    /// for a recording's `meeting.json`.
    func attendees(for event: CalendarEvent) -> [Attendee] {
        eventsByID[event.id].map(Self.attendees(of:)) ?? []
    }

    private static func attendees(of event: EKEvent) -> [Attendee] {
        guard let participants = event.attendees else { return [] }
        return participants
            .filter { !$0.isCurrentUser && ![.room, .resource, .group].contains($0.participantType) }
            .map { participant in
                let address = participant.url.absoluteString
                let email = address.lowercased().hasPrefix("mailto:") ? String(address.dropFirst(7)) : nil
                return Attendee(name: participant.name, email: email)
            }
    }

    /// Calendar.app's own deep link. Recurring occurrences need the
    /// occurrence date in the path, or Calendar opens the first instance.
    func calendarAppURL(for event: CalendarEvent) -> URL? {
        guard let ekEvent = eventsByID[event.id] else { return nil }
        let identifier = ekEvent.calendarItemIdentifier
        guard ekEvent.hasRecurrenceRules else {
            return URL(string: "ical://ekevent/\(identifier)?method=show&options=more")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let occurrence = formatter.string(from: ekEvent.startDate)
        return URL(string: "ical://ekevent/\(occurrence)/\(identifier)?method=show&options=more")
    }

    private static func calendarEvent(_ event: EKEvent) -> CalendarEvent {
        CalendarEvent(
            eventIdentifier: event.eventIdentifier ?? event.calendarItemIdentifier,
            title: event.title ?? "",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            calendarID: event.calendar?.calendarIdentifier ?? "",
            calendarTitle: event.calendar?.title ?? "",
            url: event.url,
            location: event.location,
            notes: event.notes,
            declined: event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined,
            isFree: event.availability == .free,
            isCanceled: event.status == .canceled
        )
    }
}
