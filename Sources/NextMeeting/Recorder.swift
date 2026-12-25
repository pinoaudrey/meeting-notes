import AppKit
import AVFoundation
import Foundation
import MeetingAudio
import NextMeetingCore

/// The app's one recording at a time, plus the meetings that need a next step:
/// one still transcribing, one that failed, or one just finished.
@MainActor
final class Recorder: ObservableObject {
    enum Phase: Equatable {
        case idle
        case recording(title: String, started: Date)
    }

    /// A message that always carries its fix as one or more actions.
    struct Notice: Identifiable, Equatable {
        enum Action: Equatable {
            case openMicrophoneSettings
            case openSystemAudioSettings
            case recordMicOnly(Request)
            case retry(URL)
            case tryAgain(Request)
            case review(URL)
            case openTranscript(URL)
            case showInFinder(URL)
            case writeNotes(URL)
            case openNotes(URL)
        }

        /// What a notice is about, so one event clears only its own notices.
        enum Topic: Equatable {
            case starting
            case recording
            case meeting
        }

        let id = UUID()
        let topic: Topic
        let message: String
        let isProblem: Bool
        let actions: [Action]
    }

    struct Transcription: Identifiable, Equatable {
        let id: URL
        let title: String
    }

    struct Request: Equatable {
        let title: String
        let kind: MeetingKind
        let calendarEventID: String?
        let attendees: [Attendee]
        var recordSystemAudio: Bool? = nil
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var isPaused = false
    @Published private(set) var elapsedSeconds = 0
    /// Meetings being transcribed, oldest first. Recording can start again
    /// while these run.
    @Published private(set) var transcribing: [Transcription] = []
    @Published private(set) var modelProgress: Double?
    @Published private(set) var notices: [Notice] = []
    /// The Transcripts list: today's meetings, plus older ones that still
    /// wait, newest first.
    @Published private(set) var todaysMeetings: [MeetingSummary] = []
    /// Every meeting under the root, newest first, for the meetings window.
    @Published private(set) var allMeetings: [MeetingSummary] = []
    /// Meetings whose notes Claude is drafting now.
    @Published private(set) var writingNotes: Set<URL> = []
    /// A `--render-panel` recorder keeps its made-up meetings: a reread
    /// from its empty folder would clear them.
    private var isSnapshot = false
    private let index = MeetingIndex()
    private var observers: [NSObjectProtocol] = []

    let root: URL
    private weak var labelModel: LabelModel?
    private weak var reminders: Reminders?
    private var session: RecordingSession?
    private var clockTimer: Timer?
    private var pausedSeconds: TimeInterval = 0
    private var pauseStarted: Date?
    private var isStarting = false

    init(root: URL = MeetingFolder.defaultRoot, labelModel: LabelModel? = nil, reminders: Reminders? = nil, resume: Bool = true) {
        self.root = root
        self.labelModel = labelModel
        self.reminders = reminders
        reminders?.onOpenReview = { [weak self] name in
            guard let self, let folder = MeetingFolder.child(named: name, in: root) else { return }
            openReview(folder.url)
        }
        if resume { resumeInterrupted() }
        refreshMeetings()
        observers.append(NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshMeetings() }
        })
    }

    var isRecording: Bool {
        if case .recording = phase { return true }
        return false
    }

    // MARK: Recording

    func start(_ request: Request) async {
        guard phase == .idle, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        guard await microphoneAllowed() else {
            post(Notice(
                topic: .starting,
                message: "Meeting Notes can't use the microphone. Allow it in Privacy & Security, then press Record again.",
                isProblem: true, actions: [.openMicrophoneSettings]
            ))
            return
        }
        do {
            let session = try RecordingSession(
                root: root, title: request.title, kind: request.kind,
                calendarEventID: request.calendarEventID, attendees: request.attendees,
                recordSystemAudio: request.recordSystemAudio,
                onMicFailure: { [weak self] error in
                    Task { @MainActor in self?.micStopped(error) }
                }
            )
            self.session = session
            notices.removeAll { $0.topic == .starting || $0.topic == .recording }
            isPaused = false
            pausedSeconds = 0
            phase = .recording(title: request.title, started: session.record.start)
            refreshMeetings()
            elapsedSeconds = 0
            refreshLabel()
            startClock()
        } catch RecorderError.systemAudio {
            var micOnly = request
            micOnly.recordSystemAudio = false
            post(Notice(
                topic: .starting,
                message: "Meeting Notes can't record the call audio. Allow it under Screen & System Audio Recording, "
                    + "then press Record again. Or record your mic only.",
                isProblem: true, actions: [.openSystemAudioSettings, .recordMicOnly(micOnly)]
            ))
        } catch {
            post(Notice(
                topic: .starting,
                message: "Recording didn't start: \(error.localizedDescription) "
                    + "Press Try again. If it fails again, quit and reopen Meeting Notes.",
                isProblem: true, actions: [.tryAgain(request)]
            ))
        }
    }

    func togglePause() {
        guard let session else { return }
        isPaused.toggle()
        defer { refreshLabel() }
        session.setPaused(isPaused)
        if isPaused {
            pauseStarted = Date()
        } else if let pauseStarted {
            pausedSeconds += Date().timeIntervalSince(pauseStarted)
            self.pauseStarted = nil
        }
    }

    func stop() {
        guard let session, case .recording(let title, _) = phase else { return }
        clockTimer?.invalidate()
        clockTimer = nil
        self.session = nil
        phase = .idle
        refreshLabel()
        do {
            try session.stop()
        } catch {
            post(Notice(
                topic: .meeting,
                message: "The last seconds of \(title) may be missing: \(error.localizedDescription) "
                    + "The rest is saved and is being transcribed. Show in Finder to check the audio.",
                isProblem: true, actions: [.showInFinder(session.folder.url)]
            ))
        }
        transcribe(session.folder, title: title)
    }

    // MARK: Transcription

    func retry(_ folderURL: URL) {
        let folder = MeetingFolder(url: folderURL)
        let record = try? folder.readRecord()
        let title = record?.title ?? folderURL.lastPathComponent
        notices.removeAll { $0.actions.contains(.retry(folderURL)) }
        if let record, !record.status.canTranscribeAgain {
            post(Notice(
                topic: .meeting,
                message: "\(title) already has notes, so it isn't transcribed again: that would reset its names "
                    + "and notes. Open the transcript to check it.",
                isProblem: false,
                actions: [.openTranscript(folder.transcriptMarkdownURL)]
            ))
            return
        }
        transcribe(folder, title: title)
    }

    /// One run per folder at a time: two runs on one folder would race on
    /// its files.
    private func transcribe(_ folder: MeetingFolder, title: String) {
        guard !transcribing.contains(where: { $0.id == folder.url }) else { return }
        transcribing.append(Transcription(id: folder.url, title: title))
        // The task keeps the recorder until the run ends, so the progress
        // callback holds it too.
        Task {
            do {
                try await Transcriber.shared.prepare { fraction in
                    Task { @MainActor in self.modelProgress = fraction < 1 ? fraction : nil }
                }
                modelProgress = nil
                let speakerProblem = try await MeetingPipeline.process(folder)
                if let speakerProblem {
                    post(Notice(
                        topic: .meeting,
                        message: "\(title): \(speakerProblem)",
                        isProblem: true,
                        actions: [.retry(folder.url), .openTranscript(folder.transcriptMarkdownURL)]
                    ))
                }
                if (try? folder.readRecord().status) == .needsPeople {
                    reminders?.askWhoWasThere(title: title, folder: folder.url)
                }
            } catch {
                modelProgress = nil
                post(Notice(
                    topic: .meeting,
                    message: "Transcription failed for \(title): \(error.localizedDescription) "
                        + "The recording is kept. Press Retry.",
                    isProblem: true, actions: [.retry(folder.url), .showInFinder(folder.url)]
                ))
            }
            transcribing.removeAll { $0.id == folder.url }
            refreshMeetings()
        }
    }

    /// Rereads the meetings. The index decodes only `meeting.json` files
    /// that changed since the last read.
    func refreshMeetings(now: Date = Date()) {
        guard !isSnapshot else { return }
        let all = index.all(in: root).sorted { $0.record.start > $1.record.start }
        if all != allMeetings { allMeetings = all }
        let meetings = MeetingSummary.panelList(from: all, day: now)
        if meetings != todaysMeetings { todaysMeetings = meetings }
    }

    func status(of meeting: MeetingSummary) -> MeetingStatus {
        MeetingSummary.status(of: meeting, transcribing: Set(transcribing.map(\.id)))
    }

    func meeting(forEvent event: CalendarEvent) -> MeetingSummary? {
        MeetingSummary.recording(of: event, in: todaysMeetings)
    }

    /// The next step for a recorded meeting: name its voices, retry it, or
    /// show it in the Meetings window. Nothing while it records or
    /// transcribes.
    func act(on meeting: MeetingSummary) {
        switch status(of: meeting) {
        case .needsPeople: openReview(meeting.folder.url)
        case .failed: retry(meeting.folder.url)
        case .ready: MeetingsWindow.show(recorder: self, meeting: meeting.id, tab: .notes)
        case .notesDone: MeetingsWindow.show(recorder: self, meeting: meeting.id, tab: .notes)
        case .recording, .transcribing: break
        }
    }

    /// The words for a status, for tooltips and VoiceOver.
    static func describe(_ status: MeetingStatus) -> String {
        switch status {
        case .recording: "Recording"
        case .transcribing: "Transcribing"
        case .needsPeople: "Transcribed. Mark who was there and name any voices"
        case .failed: "Transcription failed. Retry; the recording is kept"
        case .ready: "Transcribed. Open it to draft the notes"
        case .notesDone: "Notes drafted. Open them"
        }
    }

    /// Transcribes a meeting that a quit or crash cut off while recording.
    /// A meeting cut off while transcribing, or one that failed, gets a
    /// Retry notice instead: if transcription itself crashed, an automatic
    /// run would crash the app at every launch.
    private func resumeInterrupted() {
        for folder in MeetingFolder.all(in: root) {
            guard let record = try? folder.readRecord() else { continue }
            switch record.status {
            case .recording:
                transcribe(folder, title: record.title)
            case .transcribing, .failed:
                post(Notice(
                    topic: .meeting,
                    message: "Transcription of \(record.title) didn't finish. The recording is kept. Press Retry.",
                    isProblem: true, actions: [.retry(folder.url), .showInFinder(folder.url)]
                ))
            case .needsPeople, .ready, .notesDone:
                break
            }
        }
    }

    // MARK: Actions

    func perform(_ action: Notice.Action, from notice: Notice) {
        switch action {
        case .openMicrophoneSettings:
            openPrivacyPane("Privacy_Microphone")
        case .openSystemAudioSettings:
            openPrivacyPane("Privacy_ScreenCapture")
        case .recordMicOnly(let request), .tryAgain(let request):
            dismiss(notice)
            Task { await start(request) }
        case .retry(let url):
            dismiss(notice)
            retry(url)
        case .review(let url):
            openReview(url)
        case .openTranscript(let url):
            MeetingsWindow.show(recorder: self, meeting: url.deletingLastPathComponent(), tab: .transcript)
        case .showInFinder(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case .writeNotes(let url):
            dismiss(notice)
            writeNotes(url)
        case .openNotes(let url):
            MeetingsWindow.show(recorder: self, meeting: url, tab: .notes)
        }
    }

    /// Sends one meeting's transcript to Claude and saves the reply as its
    /// notes, in the background. It runs only when the person asks: this is
    /// the one place where meeting text leaves the Mac. A second draft
    /// replaces the first.
    func writeNotes(_ folderURL: URL) {
        guard !writingNotes.contains(folderURL) else { return }
        let folder = MeetingFolder(url: folderURL)
        let meeting = (try? folder.readRecord()).map { MeetingSummary(folder: folder, record: $0) }
        let title = meeting?.title ?? folderURL.lastPathComponent
        let status = meeting.map { self.status(of: $0) }
        notices.removeAll { $0.actions.contains(.writeNotes(folderURL)) }
        if let reason = NotesDraft.notReady(title: title, status: status) {
            let actions: [Notice.Action] = switch status {
            case .failed: [.retry(folderURL)]
            case nil: [.showInFinder(folderURL)]
            default: []
            }
            post(Notice(topic: .meeting, message: reason, isProblem: !actions.isEmpty, actions: actions))
            return
        }
        guard let segments = try? folder.readTranscript(),
              let transcript = try? String(contentsOf: folder.transcriptMarkdownURL, encoding: .utf8) else {
            post(Notice(
                topic: .meeting,
                message: "The transcript of \(title) can't be read, so there is nothing to send to Claude. "
                    + "Show in Finder to check transcript.json and transcript.md.",
                isProblem: true, actions: [.showInFinder(folderURL)]
            ))
            return
        }
        guard !segments.isEmpty else {
            post(Notice(
                topic: .meeting, message: "No speech was recognized in \(title), so there is nothing to draft notes from.",
                isProblem: false, actions: []
            ))
            return
        }
        writingNotes.insert(folderURL)
        Task {
            let outcome = await ClaudeRunner.run(input: NotesDraft.input(transcript: transcript))
            let notice = notesNotice(outcome, title: title, folder: folder)
            refreshMeetings()
            writingNotes.remove(folderURL)
            post(notice)
        }
    }

    /// Saves the notes of a finished run, and says how the run went.
    private func notesNotice(_ outcome: ClaudeRunner.Outcome, title: String, folder: MeetingFolder) -> Notice {
        func problem(_ message: String) -> Notice {
            Notice(topic: .meeting, message: message, isProblem: true, actions: [.writeNotes(folder.url)])
        }
        switch outcome {
        case .failed(let reason):
            return problem("Claude didn't draft the notes for \(title): \(reason). \(NotesDraft.fix(for: reason))")
        case .finished(let reply):
            guard let notes = NotesDraft.notes(from: reply, title: title) else {
                return problem("Claude's reply for \(title) wasn't meeting notes, so nothing was saved. Press Try again.")
            }
            do {
                try folder.saveNotes(notes)
            } catch {
                return problem("The notes for \(title) weren't saved (\(error.localizedDescription)). "
                    + "Check that the disk has space, then press Try again.")
            }
            return Notice(
                topic: .meeting, message: "Claude drafted the notes for \(title). Check them before you share them.",
                isProblem: false, actions: [.openNotes(folder.url)]
            )
        }
    }

    func openReview(_ folderURL: URL) {
        let title = (try? MeetingFolder(url: folderURL).readRecord().title) ?? folderURL.lastPathComponent
        let problem = ReviewWindow.open(folderURL, root: root) { [weak self] saved in
            guard let self, saved else { return }
            notices.removeAll { $0.actions.contains(.review(folderURL)) }
            refreshMeetings()
        }
        switch problem {
        case nil:
            break
        case .notAMeeting:
            post(Notice(
                topic: .meeting,
                message: "\(folderURL.lastPathComponent) isn't a meeting in \(root.path), so it can't be reviewed. "
                    + "Move its folder back into \(root.path), then open it from Transcripts.",
                isProblem: true,
                actions: [.showInFinder(root)]
            ))
        case .peopleFile(let url, let reason):
            post(Notice(
                topic: .meeting,
                message: "Can't open \(title) for review: people.json can't be read (\(reason)). "
                    + "Fix or move that file, then press Mark who was there again.",
                isProblem: true,
                actions: [.showInFinder(url), .review(folderURL)]
            ))
        case .meetingFiles(let reason):
            post(Notice(
                topic: .meeting,
                message: "Can't open \(title) for review: its files can't be read (\(reason)). "
                    + "Press Retry to rebuild its transcript; you then name the voices again.",
                isProblem: true,
                actions: [.retry(folderURL), .showInFinder(folderURL)]
            ))
        }
    }

    func dismiss(_ notice: Notice) {
        notices.removeAll { $0.id == notice.id }
    }

    // MARK: Private

    private func microphoneAllowed() async -> Bool {
        switch MicRecorder.permission {
        case .authorized: true
        case .notDetermined: await MicRecorder.requestPermission()
        default: false
        }
    }

    private func micStopped(_ error: Error) {
        post(Notice(
            topic: .recording,
            message: "The microphone stopped after a device change: \(error.localizedDescription) "
                + "Stop and start a new recording to keep recording your voice.",
            isProblem: true, actions: []
        ))
    }

    private func startClock() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateElapsed() }
        }
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func updateElapsed() {
        guard case .recording(_, let started) = phase else { return }
        let paused = pausedSeconds + (pauseStarted.map { Date().timeIntervalSince($0) } ?? 0)
        let elapsed = Int(Date().timeIntervalSince(started) - paused)
        if elapsed != elapsedSeconds {
            elapsedSeconds = elapsed
            refreshLabel()
        }
    }

    private func refreshLabel() {
        labelModel?.recordingImage = isRecording
            ? MenuBarLabel.recordingImage(time: TranscriptMarkdown.timestamp(TimeInterval(elapsedSeconds)), paused: isPaused)
            : nil
    }

    private func post(_ notice: Notice) {
        notices.removeAll { $0.message == notice.message }
        notices.append(notice)
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

extension Recorder {
    /// A recorder fixed in one state, for `--render-panel` snapshots.
    static func snapshot(
        recording: Bool, transcribing: [String], modelProgress: Double?, notices: [Notice], meetings: [MeetingSummary] = [],
        recordingTitle: String = "Product sync"
    ) -> Recorder {
        let recorder = Recorder(root: FileManager.default.temporaryDirectory.appendingPathComponent("meeting-notes-snapshot"), resume: false)
        recorder.isSnapshot = true
        if recording {
            recorder.phase = .recording(title: recordingTitle, started: Date())
            recorder.elapsedSeconds = 754
        }
        recorder.transcribing = transcribing.map { Transcription(id: URL(fileURLWithPath: "/tmp/\($0)"), title: $0) }
        recorder.modelProgress = modelProgress
        recorder.notices = notices
        recorder.todaysMeetings = meetings
        recorder.allMeetings = meetings
        return recorder
    }
}
