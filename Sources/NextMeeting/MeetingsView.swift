import AppKit
import NextMeetingCore
import SwiftUI

/// All recorded meetings: a list grouped by day, and one meeting's notes
/// and transcript.
struct MeetingsView: View {
    @ObservedObject var model: MeetingsModel

    var body: some View {
        NavigationSplitView {
            MeetingList(model: model)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        } detail: {
            Group {
                if let detail = model.detail {
                    MeetingDetailView(model: model, recorder: model.recorder, detail: detail)
                } else {
                    emptyDetail
                }
            }
            .background(Theme.surface)
            .toolbarBackground(.hidden, for: .windowToolbar)
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: "Search meetings and transcripts")
        .frame(minWidth: 720, minHeight: 440)
    }

    private var emptyDetail: some View {
        VStack(spacing: 6) {
            Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.tertiary)
            Text(model.hasMeetings ? "Choose a meeting" : "No recordings yet")
                .font(.headline)
            if !model.hasMeetings {
                Text("Press Record in the Meeting Notes menu bar panel to record your first meeting.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - List

private struct MeetingList: View {
    @ObservedObject var model: MeetingsModel
    @FocusState private var listFocused: Bool

    var body: some View {
        // Rows draw their own selection, in place of the system's selection
        // color. The list is one tab stop, and the arrow keys move the
        // selection and keep it in view.
        ScrollViewReader { proxy in
            List {
                ForEach(model.days) { day in
                    Section(Self.dayTitle(day.start)) {
                        ForEach(day.meetings) { meeting in
                            row(meeting).id(meeting.id)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.group)
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onMoveCommand(perform: moveSelection)
            .onChange(of: model.selection) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
        .overlay {
            if model.isSearching && model.days.isEmpty {
                Text("No meetings match \u{201C}\(model.query)\u{201D}.")
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    /// The selected row: the accent tint, a bar in the accent color at the
    /// leading edge (the tint alone is too faint on the sidebar), and a
    /// semibold title.
    private func row(_ meeting: MeetingSummary) -> some View {
        let selected = model.selection == meeting.id
        return Button {
            model.selection = meeting.id
            listFocused = true
        } label: {
            MeetingRow(meeting: meeting, recorder: model.recorder, selected: selected)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.surface)
                        .fill(selected ? Theme.accentTint : .clear)
                )
                .overlay(alignment: .leading) {
                    if selected {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Theme.accent)
                            .frame(width: 3)
                            .padding(.vertical, 8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
        .listRowBackground(Color.clear)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        let ids = model.days.flatMap(\.meetings).map(\.id)
        guard !ids.isEmpty else { return }
        let index = model.selection.flatMap(ids.firstIndex(of:))
        switch direction {
        case .up: model.selection = ids[max(0, (index ?? 0) - 1)]
        case .down: model.selection = ids[min(ids.count - 1, (index ?? -1) + 1)]
        default: break
        }
    }

    static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        let sameYear = calendar.isDate(day, equalTo: Date(), toGranularity: .year)
        return day.formatted(sameYear
            ? .dateTime.weekday(.abbreviated).month(.abbreviated).day()
            : .dateTime.month(.abbreviated).day().year())
    }
}

private struct MeetingRow: View {
    let meeting: MeetingSummary
    @ObservedObject var recorder: Recorder
    let selected: Bool

    var body: some View {
        let status = recorder.status(of: meeting)
        VStack(alignment: .leading, spacing: 2) {
            Text(meeting.title)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            HStack(spacing: 0) {
                Text("\(meeting.record.start.formatted(date: .omitted, time: .shortened)) · ")
                    .foregroundStyle(Theme.text2)
                Text(status.word).fontWeight(.medium).foregroundStyle(status.color)
            }
            .font(.system(size: 11).monospacedDigit())
        }
        .padding(.vertical, 2)
        .help(Recorder.describe(status))
        .accessibilityElement(children: .combine)
        .accessibilityValue(Recorder.describe(status))
    }
}

// MARK: - Detail

private struct MeetingDetailView: View {
    @ObservedObject var model: MeetingsModel
    /// Observed so the header follows status changes, such as a Retry.
    @ObservedObject var recorder: Recorder
    let detail: MeetingDetail
    @State private var confirmingRedraft = false

    private var problems: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = model.problem {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                    Text(problem).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([detail.meeting.folder.url])
                    }
                    .buttonStyle(ThemeButtonStyle(.secondary))
                }
                .themeCard(Theme.group)
            }
            NoticeList(recorder: recorder, problemsOnly: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if recorder.notices.contains(where: \.isProblem) || model.problem != nil {
                problems
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
            }
            header
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 14)
            actionRow
                .padding(.horizontal, 28)
                .padding(.bottom, 12)
            ThemeSeparator()
            switch model.tab {
            case .notes: NotesView(model: model, recorder: recorder, detail: detail)
            case .transcript: TranscriptView(model: model, recorder: recorder, detail: detail)
            }
            if model.playingTurn != nil { PlaybackBar(model: model) }
        }
    }

    private var header: some View {
        let meeting = detail.meeting
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(meeting.title).font(Theme.Font.windowTitle).foregroundStyle(Theme.text).textSelection(.enabled)
                Text(whenText(meeting.record)).font(Theme.Font.body.monospacedDigit()).foregroundStyle(Theme.text2)
            }
            if !detail.speakers.isEmpty || !meeting.record.attendees.isEmpty {
                HStack(spacing: 6) {
                    ForEach(detail.speakers, id: \.self) { speaker in
                        NameChip(name: detail.name(of: speaker), dot: SpeakerPalette.color(detail.colorIndex(of: speaker)))
                    }
                    if !meeting.record.attendees.isEmpty {
                        Text("\(meeting.record.attendees.count) invited")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.text2)
                            .help(meeting.record.attendees.map(\.displayName).joined(separator: ", "))
                    }
                }
            }
        }
    }

    private var actionRow: some View {
        let meeting = detail.meeting
        let status = recorder.status(of: meeting)
        return HStack(spacing: 10) {
            ThemeSegmented(selection: $model.tab, options: [
                .init(label: "Notes", value: .notes),
                .init(label: "Transcript", value: .transcript),
            ])
            Spacer(minLength: 8)
            if meeting.record.kind != .note && detail.hasTranscript {
                Toggle("Shared mic", isOn: Binding(
                    get: { meeting.record.micIsShared },
                    set: { model.setSharedMic($0) }
                ))
                .toggleStyle(.checkbox)
                .font(Theme.Font.body)
                .foregroundStyle(Theme.text)
                .disabled(![MeetingStatus.ready, .needsPeople, .notesDone].contains(status))
                .help("More than one person spoke into your mic. Its turns show as In the room, "
                    + "and only the call side gets names. Nothing is transcribed again.")
            }
            if status == .failed {
                Button {
                    recorder.retry(meeting.folder.url)
                } label: {
                    Label("Retry", systemImage: "arrow.clockwise")
                }
                .buttonStyle(ThemeButtonStyle(.primary))
            }
            if status == .needsPeople {
                Button {
                    recorder.openReview(meeting.folder.url)
                } label: {
                    Label("Mark who was there", systemImage: "person.2")
                }
                .buttonStyle(ThemeButtonStyle(.primary))
            }
            if status == .ready && model.tab == .transcript {
                Button {
                    model.draftNotes()
                } label: {
                    Label("Draft notes", systemImage: "square.and.pencil")
                }
                .buttonStyle(ThemeButtonStyle(.primary))
                .disabled(recorder.writingNotes.contains(meeting.id))
                .help(DraftNotes.help)
            }
            if status == .ready || status == .notesDone {
                // Icons, so the row keeps room for its labels at the
                // default window width.
                if meeting.record.kind != .note && detail.hasTranscript {
                    Button {
                        recorder.openReview(meeting.folder.url)
                    } label: {
                        Image(systemName: "person.2")
                    }
                    .buttonStyle(IconButtonStyle())
                    .help("Change who was there and who each voice is")
                    .accessibilityLabel("Change who was there")
                }
            }
            if status == .notesDone && (detail.notes != nil || detail.rawNotes != nil) {
                Button {
                    confirmingRedraft = true
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(IconButtonStyle())
                .disabled(recorder.writingNotes.contains(meeting.id))
                .help("Draft the notes again, for example after you name the voices")
                .accessibilityLabel("Draft the notes again")
                .confirmationDialog("Draft the notes again?", isPresented: $confirmingRedraft) {
                    Button("Replace the notes", role: .destructive) { model.draftNotes() }
                } message: {
                    Text("Claude writes new notes from the transcript. They replace the notes here and any changes you made to them.")
                }
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([meeting.folder.url])
            } label: {
                Label("Show in Finder", systemImage: "folder")
            }
            .buttonStyle(ThemeButtonStyle(.secondary))
        }
    }

    private func whenText(_ record: MeetingRecord) -> String {
        var parts = [
            record.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
            record.start.formatted(date: .omitted, time: .shortened),
        ]
        if let end = record.end {
            parts.append(MeetingLibrary.lengthText(end.timeIntervalSince(record.start)))
        }
        let kind: String = switch record.kind {
        case .call: "Call"
        case .inPerson: "In person"
        case .note: "Voice note"
        }
        parts.append(kind)
        return parts.joined(separator: " · ")
    }
}

/// Speaker colors: distinct hues with at least 4.5:1 contrast as text on
/// the window background and on a marked turn's accent fill, dark shades in
/// light mode and light in dark.
enum SpeakerPalette {
    private static let colors: [Color] = [
        Theme.color(light: 0x1A59BF, dark: 0x73B3FF),
        Theme.color(light: 0x944200, dark: 0xFFA64D),
        Theme.color(light: 0x006B6B, dark: 0x4DD9CC),
        Theme.color(light: 0x7333B3, dark: 0xC79EFF),
        Theme.color(light: 0xB32666, dark: 0xFF8CBF),
        Theme.color(light: 0x804D1A, dark: 0xD9A673),
        Theme.color(light: 0x4D40B3, dark: 0xA6A6FF),
        Theme.color(light: 0x1F661F, dark: 0x73D973),
    ]

    static func color(_ index: Int) -> Color {
        colors[index % colors.count]
    }
}

// MARK: - Notes

private enum DraftNotes {
    static let help = "Sends this transcript to Claude through Claude Code, and saves the notes in the meeting folder"
}

private struct NotesView: View {
    @ObservedObject var model: MeetingsModel
    @ObservedObject var recorder: Recorder
    let detail: MeetingDetail

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let notes = detail.notes {
                    if writing { redrafting }
                    ForEach(Array(notes.sections.enumerated()), id: \.offset) { _, section in
                        sectionView(section)
                    }
                } else if let raw = detail.rawNotes {
                    if writing { redrafting }
                    Text(raw).textSelection(.enabled)
                } else {
                    noNotes
                }
            }
            .frame(maxWidth: ReadingWidth.max, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func sectionView(_ section: MeetingNotes.Section) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(section.title).font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
            if !section.body.isEmpty {
                Text(section.body).font(Theme.Font.body).lineSpacing(4).foregroundStyle(Theme.text).textSelection(.enabled)
            }
            ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    if let time = item.time {
                        Button(TranscriptMarkdown.timestamp(time)) { model.jump(to: time) }
                            .buttonStyle(.plain)
                            .font(Theme.Font.detail.monospacedDigit())
                            .foregroundStyle(Theme.accentText)
                            .frame(width: 52, alignment: .leading)
                            .help("Show this moment in the transcript")
                    } else {
                        Text("").frame(width: 52)
                    }
                    Text(item.text).font(Theme.Font.body).lineSpacing(4).foregroundStyle(Theme.text).textSelection(.enabled)
                }
            }
            if section.body.isEmpty && section.items.isEmpty {
                Text("None").font(Theme.Font.body).foregroundStyle(Theme.text2)
            }
        }
    }

    private var writing: Bool {
        recorder.writingNotes.contains(detail.meeting.id)
    }

    private var redrafting: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Claude is drafting new notes…").font(Theme.Font.detail).foregroundStyle(Theme.text2)
        }
    }

    private var noNotes: some View {
        let status = recorder.status(of: detail.meeting)
        return VStack(alignment: .leading, spacing: 4) {
            Text("No notes yet").font(Theme.Font.cardTitle).foregroundStyle(Theme.text)
            Text(writing ? "Claude is drafting the notes. They show here when they are done, usually within a minute." : noNotesReason)
                .font(Theme.Font.body)
                .foregroundStyle(Theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if [.ready, .needsPeople, .notesDone].contains(status) {
                    Button {
                        model.draftNotes()
                    } label: {
                        if writing {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Drafting notes…")
                            }
                        } else {
                            Label("Draft notes with Claude", systemImage: "square.and.pencil")
                        }
                    }
                    .buttonStyle(ThemeButtonStyle(.primary))
                    .disabled(writing)
                    .help(DraftNotes.help)
                }
                Button("Read the transcript") { model.tab = .transcript }
                    .buttonStyle(ThemeButtonStyle(.secondary))
            }
            .padding(.top, 6)
        }
    }

    private var noNotesReason: String {
        switch recorder.status(of: detail.meeting) {
        case .needsPeople: "Mark who was there first, and the notes can use names. Or draft them now, with labels such as Speaker 2."
        case .ready: "Claude drafts them from the transcript, through Claude Code on this Mac and your Claude account."
        case .notesDone: "This meeting's notes file is missing. Claude can draft the notes again."
        case .recording, .transcribing: "The notes come after the transcript is ready."
        case .failed: "The transcript failed. Press Retry, then draft the notes."
        }
    }
}

// MARK: - Transcript

private struct TranscriptView: View {
    @ObservedObject var model: MeetingsModel
    @ObservedObject var recorder: Recorder
    let detail: MeetingDetail

    var body: some View {
        if detail.turns.isEmpty {
            // In a scroll view, so the wrapped text sets no minimum height
            // on the window.
            ScrollView {
                status
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(detail.turns.enumerated()), id: \.offset) { index, turn in
                            TurnRow(model: model, detail: detail, index: index, turn: turn).id(index)
                        }
                    }
                    .frame(maxWidth: ReadingWidth.max + TurnRow.leadingWidth, alignment: .leading)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: model.focusedTurn) { _, turn in
                    guard let turn else { return }
                    withAnimation { proxy.scrollTo(turn, anchor: .center) }
                }
                .onAppear {
                    if let turn = model.focusedTurn { proxy.scrollTo(turn, anchor: .center) }
                }
            }
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(emptyText).font(Theme.Font.body).foregroundStyle(Theme.text2)
            if recorder.status(of: detail.meeting) == .failed {
                Button("Retry") { recorder.retry(detail.meeting.folder.url) }
                    .buttonStyle(ThemeButtonStyle(.primary))
            } else if detail.transcriptProblem != nil {
                Button("Open transcript") {
                    NSWorkspace.shared.open(detail.meeting.folder.transcriptMarkdownURL)
                }
                .buttonStyle(ThemeButtonStyle(.secondary))
            }
        }
    }

    /// Why there is no transcript to show, by the meeting's state.
    private var emptyText: String {
        if let problem = detail.transcriptProblem {
            if recorder.status(of: detail.meeting) == .failed {
                return "The transcript file can't be read (\(problem)). Press Retry to rebuild it from the recording."
            }
            return "The transcript file can't be read (\(problem)). transcript.md in the meeting folder still holds "
                + "the text: press Open transcript to read it."
        }
        switch recorder.status(of: detail.meeting) {
        case .recording: return "This meeting is still recording. The transcript comes after you press Stop."
        case .transcribing: return "This meeting is being transcribed. The transcript shows here when it's done."
        case .failed: return "Transcription failed. The recording is kept. Press Retry."
        case .needsPeople, .ready, .notesDone: return "No speech was recognized in this recording."
        }
    }
}

private struct TurnRow: View {
    @ObservedObject var model: MeetingsModel
    let detail: MeetingDetail
    let index: Int
    let turn: TranscriptMarkdown.Turn
    @State private var hovering = false

    static let timestampWidth: CGFloat = 58
    static let spacing: CGFloat = 12
    static let horizontalPadding: CGFloat = 10
    /// Everything in a row besides the turn's text, so the text keeps the
    /// reading width.
    static let leadingWidth = timestampWidth + spacing + 2 * horizontalPadding

    var body: some View {
        let playing = model.playingTurn == index
        let marked = playing || (model.playingTurn == nil && model.focusedTurn == index)
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            Button {
                model.play(turn: index)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: playing ? "speaker.wave.2.fill" : "play.fill")
                        .font(.system(size: 8))
                        .opacity(hovering || marked ? 1 : 0)
                    Text(TranscriptMarkdown.timestamp(turn.start)).monospacedDigit()
                }
                .font(Theme.Font.detail)
                .foregroundStyle(Theme.text2)
                .frame(width: Self.timestampWidth, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help("Play from here")
            .accessibilityLabel("Play from \(TranscriptMarkdown.timestamp(turn.start))")
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.name(of: turn.speaker))
                    .font(Theme.Font.heading)
                    .foregroundStyle(SpeakerPalette.color(detail.colorIndex(of: turn.speaker)))
                Text(turn.text).font(Theme.Font.body).lineSpacing(4).foregroundStyle(Theme.text).textSelection(.enabled)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, Self.horizontalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .background(RoundedRectangle(cornerRadius: Theme.Radius.surface).fill(marked ? Theme.accentTint : .clear))
    }
}

private struct PlaybackBar: View {
    @ObservedObject var model: MeetingsModel

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.togglePause()
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(IconButtonStyle())
            .help(model.isPlaying ? "Pause" : "Play")
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            Text(model.playbackTime).font(Theme.Font.detail.monospacedDigit()).foregroundStyle(Theme.text2)
            Spacer()
            Button("Stop") { model.stop() }
                .buttonStyle(ThemeButtonStyle(.secondary))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.group)
        .overlay(alignment: .top) { ThemeSeparator() }
    }
}

/// The longest line the notes and transcript use, for easy reading on a
/// wide window.
private enum ReadingWidth {
    static let max: CGFloat = 680
}

// MARK: - Window

/// The one meetings window. A menu bar app has no main window, so this
/// activates the app to bring it to the front.
@MainActor
enum MeetingsWindow {
    private static var window: NSWindow?
    private static var model: MeetingsModel?

    /// The window's look, shared with the `--render-meetings` snapshot.
    static func makeWindow(contentRect: NSRect) -> NSWindow {
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = "Meetings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        return window
    }

    /// Opens the window, on one meeting and tab when given.
    static func show(recorder: Recorder, meeting: URL? = nil, tab: MeetingsModel.Tab = .transcript) {
        recorder.refreshMeetings()
        if let window, let model {
            if let meeting { model.open(meeting, tab: tab) }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let model = MeetingsModel(recorder: recorder)
        let window = makeWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600))
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MeetingsView(model: model))
        window.setFrameAutosaveName("Meetings")
        if !window.setFrameUsingName("Meetings") { window.center() }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            Task { @MainActor in model.stop() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in
            Task { @MainActor in recorder.refreshMeetings() }
        }
        self.window = window
        self.model = model
        if let meeting { model.open(meeting, tab: tab) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
