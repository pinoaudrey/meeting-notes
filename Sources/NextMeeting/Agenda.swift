import AppKit
import Combine
import EventKit
import Foundation
import NextMeetingCore
import ServiceManagement

/// The menu bar label's only observable state, separate from Agenda so a
/// label change re-renders just the label view.
final class LabelModel: ObservableObject {
    @Published var image = MenuBarLabel.image(title: nil, time: nil, urgency: .calm)
    /// Set while recording; it replaces the calendar label.
    @Published var recordingImage: NSImage?
}

final class Agenda: ObservableObject {
    static let lookaheadChoices: [TimeInterval] = [3600, 2 * 3600, 4 * 3600, 8 * 3600, 24 * 3600]
    private static let tickInterval: TimeInterval = 15
    private static let refetchInterval: TimeInterval = 300

    let labelModel = LabelModel()
    let source = CalendarSource()
    /// Lazy, so a snapshot agenda never asks for the notification center.
    private(set) lazy var reminders = Reminders()

    @Published private(set) var now = Date()
    @Published private(set) var focus: Focus?
    @Published private(set) var today: [CalendarEvent] = []
    @Published private(set) var calendars: [CalendarInfo] = []
    @Published private(set) var hasAccess = false
    @Published private(set) var accessUndetermined = false
    @Published private(set) var remindersStayOnScreen = true
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    @Published var lookahead: TimeInterval = Agenda.storedLookahead() {
        didSet {
            UserDefaults.standard.set(lookahead, forKey: "lookahead")
            tick()
        }
    }
    @Published var remindersEnabled = UserDefaults.standard.object(forKey: "remindersEnabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(remindersEnabled, forKey: "remindersEnabled")
            if remindersEnabled { reminders.requestAuthorization() }
            scheduleReminders()
        }
    }
    @Published var compactLabel = UserDefaults.standard.bool(forKey: "compactLabel") {
        didSet {
            UserDefaults.standard.set(compactLabel, forKey: "compactLabel")
            if compactLabel { autoCompact = AutoCompactMachine() }
            probeGate = ProbeGate()
            refreshLabel()
        }
    }
    /// Stored as exclusions so a newly added calendar shows up by default.
    @Published private(set) var excludedCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: "excludedCalendarIDs") ?? [])
    /// Calendars whose free events count like meetings. Off for every
    /// calendar until you turn it on.
    @Published private(set) var freeEventCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: "freeEventCalendarIDs") ?? [])

    private var fetched: [CalendarEvent] = []
    private var relevant: [CalendarEvent] = []
    private var autoCompact = AutoCompactMachine()
    private var probeGate = ProbeGate()
    private var lastLabel: LabelState?
    private var timers: [Timer] = []
    private var observers: [NSObjectProtocol] = []

    private struct LabelState: Equatable {
        let title: String?
        let time: String?
        let urgency: LabelUrgency
    }

    init() {
        refreshAccessState()
        refetch()
        if remindersEnabled { reminders.requestAuthorization() }
        if accessUndetermined { Task { await requestAccess() } }

        schedule(every: Self.tickInterval, tolerance: 2) { [weak self] in self?.tick() }
        schedule(every: Self.refetchInterval, tolerance: 30) { [weak self] in self?.refetch() }
        // Re-expansion is deliberately rare: a topology change or this slow
        // timer, never every tick (see AutoCompactMachine).
        schedule(every: 300, tolerance: 30) { [weak self] in self?.retryFullLabel() }

        observe(.EKEventStoreChanged, center: .default) { [weak self] in self?.refetch() }
        observe(.NSCalendarDayChanged, center: .default) { [weak self] in self?.refetch() }
        observe(NSWorkspace.didWakeNotification, center: NSWorkspace.shared.notificationCenter) { [weak self] in self?.refetch() }
        observe(NSApplication.didChangeScreenParametersNotification, center: .default) { [weak self] in self?.retryFullLabel() }
    }

    /// Attendee names for `--render-panel`, keyed by event identifier. The
    /// live app reads them from the calendar.
    private var sampleAttendees: [String: [String]]?

    /// A filled agenda for `--render-panel`: no calendar read, no timers.
    static func snapshot(
        events: [CalendarEvent], now: Date, attendees: [String: [String]] = [:],
        calendars: [CalendarInfo] = [], hasAccess: Bool = true
    ) -> Agenda {
        let agenda = Agenda(snapshot: ())
        agenda.hasAccess = hasAccess
        agenda.accessUndetermined = !hasAccess
        agenda.now = now
        agenda.today = EventFilter.onDay(of: now, events, calendar: .current)
        agenda.focus = NextEvent.focus(in: events, now: now, lookahead: agenda.lookahead)
        agenda.calendars = calendars
        agenda.sampleAttendees = attendees
        return agenda
    }

    private init(snapshot: Void) {}

    deinit {
        timers.forEach { $0.invalidate() }
        observers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
    }

    @MainActor
    func requestAccess() async {
        _ = await source.requestAccess()
        refreshAccessState()
        refetch()
    }

    func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let pane = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    func openPrivacySettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }

    func setFreeEvents(_ id: String, included: Bool) {
        if included { freeEventCalendarIDs.insert(id) } else { freeEventCalendarIDs.remove(id) }
        UserDefaults.standard.set(Array(freeEventCalendarIDs), forKey: "freeEventCalendarIDs")
        applyFilter()
    }

    func setCalendar(_ id: String, included: Bool) {
        if included { excludedCalendarIDs.remove(id) } else { excludedCalendarIDs.insert(id) }
        UserDefaults.standard.set(Array(excludedCalendarIDs), forKey: "excludedCalendarIDs")
        applyFilter()
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Opens the meeting link and records the event. The panel closes when
    /// the meeting opens, so a recording that fails to start also posts a
    /// notification with the problem and its fix.
    @MainActor
    func joinAndRecord(_ event: CalendarEvent, link: URL, recorder: Recorder) {
        open(link)
        let request = recordingRequest(for: event)
        Task { @MainActor in
            let earlier = Set(recorder.notices.map(\.id))
            await recorder.start(request)
            guard !recorder.isRecording,
                  let problem = recorder.notices.last(where: {
                      $0.isProblem && $0.topic == .starting && !earlier.contains($0.id)
                  })
            else { return }
            reminders.reportJoinProblem(title: request.title, message: problem.message)
        }
    }

    /// A reminder's Join: it records too when `record` is set and that
    /// starts a new recording. An event that left the calendar, or a
    /// recording already under way, only opens the link.
    @MainActor
    func joinFromReminder(eventID: String, link: URL, record: Bool, recorder: Recorder) {
        let event = relevant.first { $0.id == eventID }
        let plan = JoinPlan.choose(
            for: event, now: Date(), isRecording: recorder.isRecording,
            hasRecording: event.flatMap(recorder.meeting(forEvent:)) != nil, record: record
        )
        if plan == .joinAndRecord, let event {
            joinAndRecord(event, link: link, recorder: recorder)
        } else {
            open(link)
        }
    }

    /// A call when the event has a meeting link, else in-person. Either way
    /// it records system audio too: a phone bridge, a huddle, or a link the
    /// detector misses would otherwise lose the other side.
    func recordingRequest(for event: CalendarEvent) -> Recorder.Request {
        Recorder.Request(
            title: event.title.isEmpty ? "Untitled" : event.title,
            kind: MeetingLink.find(in: event) == nil ? .inPerson : .call,
            calendarEventID: event.eventIdentifier,
            attendees: source.attendees(for: event),
            recordSystemAudio: true
        )
    }

    /// The people invited, besides you, by name.
    func attendeeNames(for event: CalendarEvent) -> [String] {
        sampleAttendees?[event.eventIdentifier] ?? source.attendees(for: event).map(\.displayName)
    }

    func openInCalendar(_ event: CalendarEvent) {
        guard let url = source.calendarAppURL(for: event) else { return }
        NSWorkspace.shared.open(url)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Registration only works from a real .app bundle; revert to actual state.
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func refreshAccessState() {
        hasAccess = source.hasAccess
        accessUndetermined = source.accessUndetermined
    }

    /// Reads the store. Runs on change notifications and a slow timer, not
    /// every tick: a fetch walks recurrence expansion for the whole window.
    private func refetch() {
        let now = Date()
        let startOfDay = Calendar.current.startOfDay(for: now)
        let horizon = now.addingTimeInterval(max(Self.lookaheadChoices.max() ?? 0, ReminderPlan.defaultHorizon))
        fetched = source.events(from: startOfDay, to: horizon)
        calendars = source.calendars()
        applyFilter()
    }

    private func applyFilter() {
        let included = excludedCalendarIDs.isEmpty
            ? nil
            : Set(calendars.map(\.id)).subtracting(excludedCalendarIDs)
        relevant = EventFilter.relevant(fetched, includedCalendarIDs: included, freeEventCalendarIDs: freeEventCalendarIDs)
        scheduleReminders()
        tick()
    }

    private func tick() {
        now = Date()
        focus = NextEvent.focus(in: relevant, now: now, lookahead: lookahead)
        today = EventFilter.onDay(of: now, relevant, calendar: .current)
        probeIfNeeded()
        refreshLabel()
        reminders.clearEnded(now: now)
        reminders.staysOnScreen { [weak self] stays in
            DispatchQueue.main.async {
                guard let self, self.remindersStayOnScreen != stays else { return }
                self.remindersStayOnScreen = stays
            }
        }
    }

    private func scheduleReminders() {
        guard remindersEnabled else {
            reminders.cancelAll()
            return
        }
        reminders.schedule(ReminderPlan.reminders(for: relevant, now: Date()))
    }

    private var effectiveCompact: Bool {
        compactLabel || autoCompact.isCompact
    }

    private func refreshLabel() {
        let state = LabelState(
            title: focus.map { LabelFormat.title(for: $0, now: now, compact: effectiveCompact) },
            time: focus.map { LabelFormat.timeText(for: $0, now: now) },
            urgency: LabelUrgency.of(focus, now: now)
        )
        guard state != lastLabel else { return }
        lastLabel = state
        labelModel.image = MenuBarLabel.image(title: state.title, time: state.time, urgency: state.urgency)
    }

    private func probeIfNeeded() {
        guard !compactLabel, focus != nil, autoCompact.needsProbe else { return }
        guard let width = StatusItemProbe.labelWidth() else { return }
        let retrying = autoCompact.phase == .retrying
        guard probeGate.shouldProbe(width: Double(width), retrying: retrying, now: now) else { return }
        guard let hidden = StatusItemProbe.isHidden(width: width) else {
            probeGate.probeFailed()
            return
        }
        autoCompact.recordProbe(hidden: hidden)
    }

    private func retryFullLabel() {
        guard !compactLabel else { return }
        autoCompact.beginRetry(at: Date())
        refreshLabel()
    }

    private static func storedLookahead() -> TimeInterval {
        let stored = UserDefaults.standard.double(forKey: "lookahead")
        return lookaheadChoices.contains(stored) ? stored : 2 * 3600
    }

    private func schedule(every interval: TimeInterval, tolerance: TimeInterval, _ action: @escaping () -> Void) {
        let timer = Timer(timeInterval: interval, repeats: true) { _ in action() }
        timer.tolerance = tolerance
        RunLoop.main.add(timer, forMode: .common)
        timers.append(timer)
    }

    private func observe(_ name: Notification.Name, center: NotificationCenter, _ action: @escaping () -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in action() })
    }
}
