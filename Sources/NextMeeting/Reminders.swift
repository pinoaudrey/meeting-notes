import AppKit
import NextMeetingCore
import UserNotifications

/// Posts the "starting in a minute" notification for each upcoming event.
/// When the event has a meeting link, a click or Join & record joins and
/// records it, and Join only opens the link.
final class Reminders: NSObject, UNUserNotificationCenterDelegate {
    private static let joinableCategory = "JOINABLE"
    private static let plainCategory = "PLAIN"
    private static let joinURLKey = "joinURL"
    private static let endKey = "end"
    private static let reviewFolderKey = "reviewFolder"
    private static let joinProblemKey = "joinProblem"

    /// Runs on the main queue when you click a "Who was in…" notification,
    /// with the meeting folder's name (never a path).
    var onOpenReview: ((String) -> Void)?
    /// Runs on the main queue when you join from a reminder, with the
    /// event's id, its link, and whether to record too.
    var onJoin: ((_ eventID: String, _ link: URL, _ record: Bool) -> Void)?
    /// Runs on the main queue when you click a "Not recording…"
    /// notification.
    var onOpenJoinProblem: (() -> Void)?

    private let center = UNUserNotificationCenter.current()
    private var lastScheduled: [Reminder]?

    override init() {
        super.init()
        center.delegate = self
        let joinAndRecord = UNNotificationAction(identifier: ReminderJoinAction.joinAndRecord, title: "Join & record", options: [])
        let joinOnly = UNNotificationAction(identifier: ReminderJoinAction.joinOnly, title: "Join only", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.joinableCategory, actions: [joinAndRecord, joinOnly], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.plainCategory, actions: [], intentIdentifiers: []),
        ])
    }

    func requestAuthorization() {
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Replaces every pending reminder with `reminders`. Cheap at a day's
    /// volume, and it drops reminders for events that moved or vanished.
    func schedule(_ reminders: [Reminder]) {
        guard reminders != lastScheduled else { return }
        lastScheduled = reminders
        center.removeAllPendingNotificationRequests()
        for reminder in reminders {
            center.add(request(for: reminder))
        }
    }

    func cancelAll() {
        lastScheduled = nil
        center.removeAllPendingNotificationRequests()
    }

    /// Alerts stay on screen until dismissed, so an alert for a meeting that
    /// already ended would linger. This takes those off the screen.
    func clearEnded(now: Date) {
        center.getDeliveredNotifications { [center] delivered in
            let ended = delivered.filter { notification in
                guard let end = notification.request.content.userInfo[Self.endKey] as? TimeInterval else { return false }
                return Date(timeIntervalSince1970: end) <= now
            }
            guard !ended.isEmpty else { return }
            center.removeDeliveredNotifications(withIdentifiers: ended.map(\.request.identifier))
        }
    }

    /// True when macOS shows reminders as alerts, which stay until dismissed.
    /// Banners leave after a few seconds. Only the person can change this,
    /// in System Settings.
    func staysOnScreen(_ completion: @escaping (Bool) -> Void) {
        center.getNotificationSettings { settings in
            completion(settings.alertStyle == .alert)
        }
    }

    private func request(for reminder: Reminder) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        let start = reminder.start.formatted(date: .omitted, time: .shortened)
        let end = reminder.end.formatted(date: .omitted, time: .shortened)
        content.body = "\(start) – \(end)"
        content.sound = .default
        // Meetings that start together stack as one group.
        content.threadIdentifier = String(Int(reminder.start.timeIntervalSince1970))
        content.userInfo = [Self.endKey: reminder.end.timeIntervalSince1970]
        if let joinURL = reminder.joinURL {
            content.categoryIdentifier = Self.joinableCategory
            content.userInfo[Self.joinURLKey] = joinURL.absoluteString
        } else {
            content.categoryIdentifier = Self.plainCategory
        }
        // A calendar trigger follows the wall clock across sleep; an
        // interval trigger would drift by however long the Mac slept.
        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: reminder.fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: reminder.eventID, content: content, trigger: trigger)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    /// Asks who was in a meeting, right away. A click opens the review sheet.
    func askWhoWasThere(title: String, folder: URL) {
        let content = UNMutableNotificationContent()
        content.title = "Who was in \(title)?"
        content.body = "Mark who was there so the notes can say who owns each item."
        content.categoryIdentifier = Self.plainCategory
        content.userInfo = [Self.reviewFolderKey: folder.lastPathComponent]
        center.add(UNNotificationRequest(identifier: "review:\(folder.lastPathComponent)", content: content, trigger: nil))
    }

    /// Says that a join started no recording, with the problem and its fix,
    /// since the panel closed when the meeting opened. A click opens the
    /// Meetings window, which lists the problem with its fix controls.
    func reportJoinProblem(title: String, message: String) {
        let content = UNMutableNotificationContent()
        content.title = "Not recording \(title)"
        // The start messages say "press Record". For a linked event, Record
        // is on the event's row in the panel, not on the card.
        content.body = "\(message) To find Record, point at the meeting's row in the menu bar panel."
        content.sound = .default
        content.categoryIdentifier = Self.plainCategory
        content.userInfo = [Self.joinProblemKey: true]
        center.add(UNNotificationRequest(identifier: "join-problem:\(title)", content: content, trigger: nil))
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let name = response.notification.request.content.userInfo[Self.reviewFolderKey] as? String {
            DispatchQueue.main.async { [weak self] in self?.onOpenReview?(name) }
            completionHandler()
            return
        }
        if response.notification.request.content.userInfo[Self.joinProblemKey] != nil {
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                DispatchQueue.main.async { [weak self] in self?.onOpenJoinProblem?() }
            }
            completionHandler()
            return
        }
        guard let record = ReminderJoinAction.records(
            response.actionIdentifier, defaultAction: UNNotificationDefaultActionIdentifier
        ) else {
            completionHandler()
            return
        }
        let request = response.notification.request
        if let link = request.content.userInfo[Self.joinURLKey] as? String, let url = URL(string: link) {
            DispatchQueue.main.async { [weak self] in
                if let onJoin = self?.onJoin {
                    onJoin(request.identifier, url, record)
                } else {
                    NSWorkspace.shared.open(url)
                }
            }
        }
        completionHandler()
    }
}
