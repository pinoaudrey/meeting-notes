import NextMeetingCore
import SwiftUI

/// The menu bar panel: the day, the next meeting or the recording, today's
/// meetings and recordings in one list, and New recording.
struct AgendaView: View {
    @ObservedObject var agenda: Agenda
    @ObservedObject var recorder: Recorder
    @State private var choosingKind: Bool

    /// More rows than this scroll, so a busy day can't push the panel off
    /// the screen.
    private static let rowsBeforeScrolling = 10
    /// About ten two-line rows.
    private static let scrollHeight: CGFloat = 420

    init(agenda: Agenda, recorder: Recorder, choosingKind: Bool = false) {
        self.agenda = agenda
        self.recorder = recorder
        _choosingKind = State(initialValue: choosingKind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)
            VStack(alignment: .leading, spacing: 8) {
                ModelDownloadCard(recorder: recorder)
                if !recorder.notices.isEmpty { NoticeList(recorder: recorder) }
                topCard
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
            if agenda.hasAccess { todaySection }
            footer
        }
        .frame(width: 340)
        .background(Theme.surface)
        // The MenuBarExtra window grows to fit its content but never
        // shrinks, so a collapse would leave the panel centered in a frame
        // that is too tall.
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { fitPanelWindow(toHeight: $0) }
        .onAppear { recorder.refreshMeetings() }
        // The MenuBarExtra keeps this view alive, so onAppear fires once.
        // Each open makes the panel key, and that rereads the meetings.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let window = note.object as? NSWindow, Self.isPanelWindow(window) else { return }
            recorder.refreshMeetings()
        }
        // The MenuBarExtra keeps this view alive between opens, so @State
        // would carry the kind choice into the next open without this.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            guard let window = note.object as? NSWindow, Self.isPanelWindow(window) else { return }
            choosingKind = false
        }
    }

    private static func isPanelWindow(_ window: NSWindow) -> Bool {
        String(describing: type(of: window)).hasPrefix("MenuBarExtraWindow")
    }

    private func fitPanelWindow(toHeight height: CGFloat) {
        guard let window = NSApp?.windows.first(where: Self.isPanelWindow),
              let content = window.contentView else { return }
        let delta = height - content.frame.height
        guard abs(delta) >= 0.5 else { return }
        var frame = window.frame
        frame.size.height += delta
        frame.origin.y -= delta
        window.setFrame(frame, display: true)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 2) {
            VStack(alignment: .leading, spacing: 1) {
                Text(agenda.now.formatted(.dateTime.weekday(.wide)))
                    .font(Theme.Font.panelTitle)
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(Theme.Font.detail)
                    .foregroundStyle(Theme.text2)
            }
            Spacer(minLength: 8)
            Button {
                MeetingsWindow.show(recorder: recorder)
            } label: {
                Image(systemName: "rectangle.stack")
            }
            .buttonStyle(IconButtonStyle())
            .help("Meetings: every recording with its notes and transcript")
            .accessibilityLabel("Open Meetings")
            Button {
                SettingsWindow.show(agenda: agenda)
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(IconButtonStyle())
            .help("Settings")
            .accessibilityLabel("Open Settings")
        }
    }

    private var subtitle: String {
        let date = agenda.now.formatted(.dateTime.month(.wide).day())
        guard agenda.hasAccess else { return date }
        let count = agenda.today.count
        return "\(date) · \(count) \(count == 1 ? "meeting" : "meetings")"
    }

    // MARK: Top card

    @ViewBuilder
    private var topCard: some View {
        if recorder.isRecording {
            RecordingCard(recorder: recorder)
        } else if !agenda.hasAccess {
            accessCard
        } else if let focus = agenda.focus {
            NextMeetingCard(focus: focus, agenda: agenda, recorder: recorder)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text("You're clear")
                    .font(Theme.Font.cardTitle)
                    .foregroundStyle(Theme.text)
                Text("Nothing in the next \(LabelFormat.duration(agenda.lookahead))")
                    .font(Theme.Font.detail)
                    .foregroundStyle(Theme.text2)
            }
            .themeCard(Theme.group)
        }
    }

    private var accessCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Meeting Notes needs access to your calendars")
                .font(Theme.Font.cardTitle)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("It reads the accounts in macOS Calendar. Add Google accounts in System Settings › Internet Accounts.")
                .font(Theme.Font.body)
                .foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            if agenda.accessUndetermined {
                Button("Allow calendar access") { Task { await agenda.requestAccess() } }
                    .buttonStyle(ThemeButtonStyle(.primary))
            } else {
                Button("Open Privacy Settings") { agenda.openPrivacySettings() }
                    .buttonStyle(ThemeButtonStyle(.secondary))
            }
        }
        .themeCard(Theme.group)
    }

    // MARK: Today

    private var todaySection: some View {
        let rows = PanelDay.rows(events: agenda.today, meetings: recorder.todaysMeetings)
        return VStack(alignment: .leading, spacing: 0) {
            Text("Today")
                .font(Theme.Font.heading)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 4)
            if rows.isEmpty {
                Text("No meetings today")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.text2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
            } else if rows.count > Self.rowsBeforeScrolling {
                ScrollViewReader { proxy in
                    ScrollView {
                        rowList(rows)
                    }
                    .frame(height: Self.scrollHeight)
                    .onAppear { scrollToNow(rows, proxy) }
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                        guard let window = note.object as? NSWindow, Self.isPanelWindow(window) else { return }
                        scrollToNow(rows, proxy)
                    }
                }
            } else {
                rowList(rows)
            }
        }
        .padding(.bottom, 8)
    }

    /// Brings the recording, else the next meeting, else the first row still
    /// to come, into view in the scrolling list.
    private func scrollToNow(_ rows: [PanelRow], _ proxy: ScrollViewProxy) {
        let target = rows.first { $0.recording.map(recorder.status(of:)) == .recording }
            ?? rows.first { if case .event(let event, _) = $0 { return event.id == agenda.focus?.event.id } else { return false } }
            ?? rows.first { $0.start >= agenda.now }
        guard let target else { return }
        proxy.scrollTo(target.id, anchor: .center)
    }

    private func rowList(_ rows: [PanelRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { DayRow(row: $0, agenda: agenda, recorder: recorder) }
        }
        .padding(.horizontal, 8)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: 8) {
            if choosingKind && !recorder.isRecording {
                HStack(spacing: 6) {
                    kindButton("Call", .call)
                    kindButton("In person", .inPerson, title: "In-person conversation")
                    kindButton("Voice note", .note)
                }
            }
            HStack(spacing: 8) {
                Button {
                    choosingKind.toggle()
                } label: {
                    Label("New recording", systemImage: "mic")
                }
                .buttonStyle(ThemeButtonStyle(.secondary, fillsWidth: true))
                .disabled(recorder.isRecording)
                .help(recorder.isRecording
                    ? "Stop the current recording to start another"
                    : "Record without a calendar event: a call, an in-person talk, or a voice note")
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(ThemeButtonStyle(.secondary))
                    .help("Quit Meeting Notes")
            }
        }
        .padding(10)
        .background(Theme.group)
        .overlay(alignment: .top) { ThemeSeparator() }
    }

    private func kindButton(_ label: String, _ kind: MeetingKind, title: String? = nil) -> some View {
        Button(label) {
            choosingKind = false
            Task { await recorder.start(Recorder.Request(title: title ?? label, kind: kind, calendarEventID: nil, attendees: [])) }
        }
        .buttonStyle(ThemeButtonStyle(.secondary, fillsWidth: true))
    }
}

/// The next or current meeting: when, what, who, and Join and Record.
private struct NextMeetingCard: View {
    let focus: Focus
    @ObservedObject var agenda: Agenda
    @ObservedObject var recorder: Recorder

    var body: some View {
        let event = focus.event
        let link = MeetingLink.find(in: event)
        let recording = recorder.meeting(forEvent: event)
        let names = agenda.attendeeNames(for: event)
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(whenText)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                Text(event.title.isEmpty ? "Untitled" : event.title)
                    .font(Theme.Font.cardTitle)
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detailText(event, link: link))
                    .font(Theme.Font.detail.monospacedDigit())
                    .foregroundStyle(Theme.text2)
            }
            if !names.isEmpty {
                HStack(spacing: 6) {
                    ForEach(names.prefix(3), id: \.self) { NameChip(name: $0) }
                    if names.count > 3 {
                        Text("+\(names.count - 3)").font(.system(size: 11)).foregroundStyle(Theme.text2)
                    }
                }
                .help(names.joined(separator: ", "))
            }
            if let recording {
                let status = recorder.status(of: recording)
                Text(status.word)
                    .font(Theme.Font.small)
                    .foregroundStyle(status.color)
            }
            let join = link.map { _ in
                JoinPlan.choose(for: event, now: agenda.now, isRecording: recorder.isRecording, hasRecording: recording != nil)
            }
            HStack(spacing: 8) {
                if let link, let join {
                    switch join {
                    case .joinAndRecord:
                        ThemeSplitButton(
                            title: "Join & record", systemImage: "video.fill", arrowLabel: "More ways to join",
                            shortcut: .defaultAction,
                            action: { agenda.joinAndRecord(event, link: link, recorder: recorder) },
                            menu: { Button("Join only") { agenda.open(link) } }
                        )
                        .help("Join the meeting and record it")
                    case .joinOnly:
                        Button {
                            agenda.open(link)
                        } label: {
                            Label("Join", systemImage: "video.fill")
                        }
                        .buttonStyle(ThemeButtonStyle(.primary, fillsWidth: true))
                        .keyboardShortcut(.defaultAction)
                    }
                }
                if let recording {
                    let status = recorder.status(of: recording)
                    if let step = nextStep(for: status) {
                        Button {
                            if status == .ready { recorder.writeNotes(recording.id) } else { recorder.act(on: recording) }
                        } label: {
                            Label(step.title, systemImage: step.icon)
                        }
                        .buttonStyle(ThemeButtonStyle(.secondary, fillsWidth: true))
                        .disabled(recorder.writingNotes.contains(recording.id))
                    }
                } else if join != .joinAndRecord {
                    Button {
                        Task { await recorder.start(agenda.recordingRequest(for: event)) }
                    } label: {
                        Label("Record", systemImage: "record.circle")
                    }
                    .buttonStyle(ThemeButtonStyle(.secondary, fillsWidth: true))
                    .help("Record this meeting")
                }
            }
        }
        .themeCard(Theme.accentTint)
    }

    /// The card's one step for a recording in this state.
    private func nextStep(for status: MeetingStatus) -> (title: String, icon: String)? {
        switch status {
        case .needsPeople: ("Mark who was there", "person.2")
        case .failed: ("Retry", "arrow.clockwise")
        case .ready: ("Draft notes", "square.and.pencil")
        case .notesDone: ("Open notes", "note.text")
        case .recording, .transcribing: nil
        }
    }

    private var whenText: String {
        switch focus {
        case .upcoming(let event):
            "In \(LabelFormat.duration(event.start.timeIntervalSince(agenda.now)))"
        case .inProgress(let event):
            "Now · \(LabelFormat.duration(event.end.timeIntervalSince(agenda.now))) left"
        }
    }

    private func detailText(_ event: CalendarEvent, link: URL?) -> String {
        var parts = [
            event.start.formatted(date: .omitted, time: .shortened),
            MeetingLibrary.lengthText(event.end.timeIntervalSince(event.start)),
        ]
        if let link { parts.append(MeetingLink.serviceName(for: link)) }
        return parts.joined(separator: " · ")
    }
}

/// One line of the Today list: the time, the title, and a status line.
/// Click opens a recording's next step, or the event in Calendar. Hover
/// shows Record and Join, or Draft notes for a transcribed recording. Join
/// records too while the row is recordable, and the right-click menu holds
/// Join only.
private struct DayRow: View {
    let row: PanelRow
    @ObservedObject var agenda: Agenda
    @ObservedObject var recorder: Recorder
    @State private var hovering = false

    var body: some View {
        let status = row.recording.map(recorder.status(of:))
        let focused = isFocus
        HStack(alignment: .center, spacing: 6) {
            Button(action: open) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(timeText)
                        .font(Theme.Font.detail.monospacedDigit())
                        .foregroundStyle(status == .recording ? Theme.dangerText : focused ? Theme.accentText : Theme.text2)
                        .frame(width: 58, alignment: .leading)
                        .lineLimit(1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 13, weight: focused || status == .recording ? .semibold : .regular))
                            .foregroundStyle(isDone ? Theme.text2 : Theme.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let line = statusLine(status) {
                            Text(line.text)
                                .font(Theme.Font.small)
                                .foregroundStyle(line.color)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(status.map(Recorder.describe) ?? "Open in Calendar")
            .accessibilityLabel("\(title), \(timeText)")
            .accessibilityValue(statusLine(status)?.text ?? "")
            // The hover buttons are not in the tree otherwise, so VoiceOver
            // and the keyboard reach them as actions on the row.
            .accessibilityActions {
                if let event = recordableEvent {
                    Button("Record") { Task { await recorder.start(agenda.recordingRequest(for: event)) } }
                }
                if let link = joinLink {
                    if recordableEvent != nil {
                        Button("Join and record") { join(link) }
                        Button("Join only") { agenda.open(link) }
                    } else {
                        Button("Join") { join(link) }
                    }
                }
                if let meeting = draftable {
                    Button("Draft notes with Claude") { recorder.writeNotes(meeting.id) }
                }
            }
            if hovering { hoverActions }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.surface).fill(fill(status: status, focused: focused)))
        .onHover { hovering = $0 }
        .contextMenu { rowMenu(status) }
    }

    @ViewBuilder
    private var hoverActions: some View {
        if let meeting = draftable {
            Button {
                recorder.writeNotes(meeting.id)
            } label: {
                Image(systemName: "square.and.pencil").foregroundStyle(Theme.accentText)
            }
            .buttonStyle(IconButtonStyle())
            .help("Draft notes: sends this transcript to Claude")
            .accessibilityLabel("Draft notes for \(title)")
        }
        if let event = recordableEvent {
            Button {
                Task { await recorder.start(agenda.recordingRequest(for: event)) }
            } label: {
                Image(systemName: "record.circle")
            }
            .buttonStyle(IconButtonStyle())
            .help("Record")
            .accessibilityLabel("Record \(title)")
        }
        if let link = joinLink {
            let records = recordableEvent != nil
            Button {
                join(link)
            } label: {
                Image(systemName: "video.fill").foregroundStyle(Theme.accentText)
            }
            .buttonStyle(IconButtonStyle())
            .help(records ? "Join and record" : "Join")
            .accessibilityLabel(records ? "Join and record \(title)" : "Join \(title)")
        }
    }

    /// Opens the link, and records the event too while the row is
    /// recordable.
    private func join(_ link: URL) {
        if let event = recordableEvent {
            agenda.joinAndRecord(event, link: link, recorder: recorder)
        } else {
            agenda.open(link)
        }
    }

    /// The event, when Join would record it: it is still to come or
    /// running, it has no recording, and nothing else records.
    private var recordableEvent: CalendarEvent? {
        guard case .event(let event, let recording) = row,
              JoinPlan.choose(
                  for: event, now: agenda.now, isRecording: recorder.isRecording, hasRecording: recording != nil
              ) == .joinAndRecord
        else { return nil }
        return event
    }

    /// The row's recording, when it is transcribed and has no notes yet.
    private var draftable: MeetingSummary? {
        guard let meeting = row.recording, !recorder.writingNotes.contains(meeting.id),
              [.ready, .needsPeople].contains(recorder.status(of: meeting)) else { return nil }
        return meeting
    }

    private var joinLink: URL? {
        guard case .event(let event, _) = row, event.end > agenda.now else { return nil }
        return MeetingLink.find(in: event)
    }

    @ViewBuilder
    private func rowMenu(_ status: MeetingStatus?) -> some View {
        if let link = joinLink, recordableEvent != nil {
            Button("Join only") { agenda.open(link) }
        }
        if let meeting = row.recording, let status {
            Button("Open in Meetings") { MeetingsWindow.show(recorder: recorder, meeting: meeting.id) }
            if draftable != nil { Button("Draft notes with Claude") { recorder.writeNotes(meeting.id) } }
            Button("Mark who was there") { recorder.openReview(meeting.folder.url) }
                .disabled(status == .recording || status == .transcribing || status == .failed)
            if status == .failed { Button("Retry") { recorder.retry(meeting.folder.url) } }
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([meeting.folder.url]) }
        }
    }

    private func open() {
        if let meeting = row.recording {
            recorder.act(on: meeting)
        } else if case .event(let event, _) = row {
            agenda.openInCalendar(event)
        }
    }

    private var title: String {
        switch row {
        case .event(let event, _): event.title.isEmpty ? "Untitled" : event.title
        case .recording(let meeting): meeting.title
        }
    }

    /// The next or current meeting, marked while nothing records. A
    /// recording takes the mark to its own row.
    private var isFocus: Bool {
        guard case .event(let event, _) = row, !recorder.isRecording else { return false }
        return agenda.focus?.event.id == event.id
    }

    /// A past event, or a recording with nothing left to do, reads quieter.
    private var isDone: Bool {
        switch row {
        case .event(let event, _): event.end <= agenda.now
        case .recording(let meeting): [.ready, .notesDone].contains(recorder.status(of: meeting))
        }
    }

    /// The time for today, the weekday within the past week, and the date
    /// before that, all in the same column.
    private var timeText: String {
        let start = row.start
        if Calendar.current.isDate(start, inSameDayAs: agenda.now) { return start.formatted(date: .omitted, time: .shortened) }
        let weekAgo = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: agenda.now)) ?? start
        return start >= weekAgo
            ? start.formatted(.dateTime.weekday(.abbreviated))
            : start.formatted(.dateTime.month(.abbreviated).day())
    }

    private func statusLine(_ status: MeetingStatus?) -> (text: String, color: Color)? {
        if let meeting = row.recording, recorder.writingNotes.contains(meeting.id) { return ("Drafting notes", Theme.text2) }
        if let status { return (status.word, status.color) }
        guard case .event(let event, _) = row else { return nil }
        let service = MeetingLink.find(in: event).map(MeetingLink.serviceName(for:))
        guard isFocus else { return service.map { ($0, Theme.text2) } }
        let when = event.isInProgress(at: agenda.now) ? "now" : "next"
        return (service.map { "\($0) · \(when)" } ?? when.capitalized, Theme.accentText)
    }

    private func fill(status: MeetingStatus?, focused: Bool) -> Color {
        if status == .recording { return Theme.dangerTint }
        if focused { return Theme.accentTint }
        return hovering ? Theme.text.opacity(0.05) : .clear
    }
}
