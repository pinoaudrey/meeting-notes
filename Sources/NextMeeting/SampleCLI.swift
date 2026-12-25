import Foundation
import NextMeetingCore
import UserNotifications

/// `MeetingNotes --sample` prints the label and today's agenda headlessly,
/// so the real calendar data can be checked without opening the panel.
enum SampleCLI {
    static func run() {
        let source = CalendarSource()
        guard source.hasAccess else {
            print("No calendar access. Launch Meeting Notes.app once and allow access.")
            exit(1)
        }
        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        let events = EventFilter.relevant(
            source.events(from: startOfDay, to: now.addingTimeInterval(ReminderPlan.defaultHorizon)),
            includedCalendarIDs: nil
        )
        let calendars = source.calendars()
        print("Accounts: \(Set(calendars.map(\.account)).sorted().joined(separator: ", "))")
        print("Calendars: \(calendars.count)")

        let focus = NextEvent.focus(in: events, now: now, lookahead: 2 * 3600)
        print("Label: \(focus.map { LabelFormat.title(for: $0, now: now, compact: false) } ?? "(icon only)")")
        print("Compact: \(focus.map { LabelFormat.title(for: $0, now: now, compact: true) } ?? "(icon only)")")

        print("Today:")
        for event in EventFilter.onDay(of: now, events, calendar: .current) {
            let time = event.start.formatted(date: .omitted, time: .shortened)
            let join = MeetingLink.find(in: event).map { "  [join: \($0.host ?? "")]" } ?? ""
            print("  \(time)  \(event.title)\(join)")
        }
        print("Reminders scheduled: \(ReminderPlan.reminders(for: events, now: now).count)")
        print("Reminder style: \(reminderStyle())")
    }

    private static func reminderStyle() -> String {
        let done = DispatchSemaphore(value: 0)
        var style = "unknown"
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.alertStyle {
            case .alert: style = "alert (stays on screen)"
            case .banner: style = "banner (leaves after a few seconds)"
            default: style = "none"
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return style
    }
}
