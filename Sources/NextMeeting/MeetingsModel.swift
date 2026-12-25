import AVFoundation
import Combine
import Foundation
import NextMeetingCore

/// One meeting, read for the window: its speaker turns with names and
/// colors, and its notes when they exist.
struct MeetingDetail {
    let meeting: MeetingSummary
    let turns: [TranscriptMarkdown.Turn]
    let names: [String: String]
    /// Speakers in order of first speech, for the header chips and colors.
    let speakers: [String]
    let notes: MeetingNotes?
    /// `notes.md` as written, when it has no sections to parse.
    let rawNotes: String?
    /// Why `transcript.json` couldn't be read, when it exists but is broken.
    let transcriptProblem: String?
    /// The meeting has been transcribed.
    let hasTranscript: Bool

    func name(of speaker: String) -> String {
        TranscriptMarkdown.displayName(speaker, names: names)
    }

    func colorIndex(of speaker: String) -> Int {
        speakers.firstIndex(of: speaker) ?? 0
    }

    static func load(_ meeting: MeetingSummary, root: URL) -> MeetingDetail {
        var segments: [TranscriptSegment] = []
        var transcriptProblem: String?
        if FileManager.default.fileExists(atPath: meeting.folder.transcriptJSONURL.path) {
            do {
                segments = try meeting.folder.readTranscript()
            } catch {
                transcriptProblem = error.localizedDescription
            }
        }
        let people = (try? PeopleStore(root: root).load()) ?? []
        let turns = TranscriptMarkdown.turns(
            from: TranscriptMarkdown.attributed(segments, micIsShared: meeting.record.micIsShared)
        )
        var speakers: [String] = []
        for turn in turns where !speakers.contains(turn.speaker) { speakers.append(turn.speaker) }
        let text = try? String(contentsOf: meeting.folder.notesURL, encoding: .utf8)
        let notes = text.flatMap(MeetingNotes.parse)
        return MeetingDetail(
            meeting: meeting,
            turns: turns,
            names: MeetingReview.names(for: meeting.record, people: people),
            speakers: speakers,
            notes: notes,
            rawNotes: notes == nil ? text : nil,
            transcriptProblem: transcriptProblem,
            hasTranscript: FileManager.default.fileExists(atPath: meeting.folder.transcriptJSONURL.path)
        )
    }
}

@MainActor
final class MeetingsModel: ObservableObject {
    enum Tab: Hashable { case notes, transcript }

    @Published var query = "" {
        didSet { scheduleSearch() }
    }
    @Published private(set) var days: [MeetingLibrary.Day] = []
    @Published var selection: URL? {
        didSet { loadSelection() }
    }
    @Published private(set) var detail: MeetingDetail?
    @Published var tab: Tab = .notes
    /// The turn to scroll to and mark, after a notes timestamp or a play.
    @Published var focusedTurn: Int?
    @Published private(set) var playingTurn: Int?
    @Published private(set) var isPlaying = false
    /// Why a turn didn't play or a setting didn't save, shown in the window
    /// with its fix.
    @Published var problem: String?

    let recorder: Recorder
    private var all: [MeetingSummary] = []
    private var matches: Set<URL>?
    private let searchIndex = MeetingSearchIndex()
    private var searchTask: Task<Void, Never>?
    private var subscriptions: [AnyCancellable] = []
    private var drafting: Set<URL> = []
    private var player: AVAudioPlayer?
    private var playTimer: Timer?

    init(recorder: Recorder) {
        self.recorder = recorder
        subscriptions = [
            recorder.$allMeetings.sink { [weak self] meetings in
                Task { @MainActor in self?.receive(meetings) }
            },
            recorder.$writingNotes.sink { [weak self] writing in
                Task { @MainActor in self?.receiveDrafting(writing) }
            },
        ]
    }

    var hasMeetings: Bool { !all.isEmpty }
    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    // MARK: List and search

    private func receive(_ meetings: [MeetingSummary]) {
        all = meetings
        rebuildDays()
        if let selection, !meetings.contains(where: { $0.id == selection }) {
            self.selection = meetings.first?.id
        } else if selection == nil {
            selection = meetings.first?.id
        } else if let selection, let fresh = meetings.first(where: { $0.id == selection }), fresh != detail?.meeting {
            loadSelection()
        }
        scheduleSearch()
    }

    private func rebuildDays() {
        let shown = matches.map { found in all.filter { found.contains($0.id) } } ?? all
        days = MeetingLibrary.days(shown)
    }

    /// Waits for typing to pause, then searches off the main thread.
    private func scheduleSearch() {
        searchTask?.cancel()
        let query = query
        guard isSearching else {
            matches = nil
            rebuildDays()
            return
        }
        let meetings = all
        let index = searchIndex
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .userInitiated) {
                index.update(meetings)
                return index.matches(query)
            }.value
            guard !Task.isCancelled else { return }
            self?.matches = found
            self?.rebuildDays()
        }
    }

    // MARK: Notes

    /// Drafts the open meeting's notes, and shows the Notes tab, which holds
    /// the progress and then the notes.
    func draftNotes() {
        guard let meeting = detail?.meeting else { return }
        tab = .notes
        recorder.writeNotes(meeting.folder.url)
    }

    /// Reads the open meeting again when its draft ends. A second draft
    /// changes only `notes.md`, which the meetings list doesn't watch.
    private func receiveDrafting(_ writing: Set<URL>) {
        let ended = drafting.subtracting(writing)
        drafting = writing
        if let id = detail?.meeting.id, ended.contains(id) { loadSelection() }
    }

    // MARK: Detail

    private func loadSelection() {
        stop()
        problem = nil
        focusedTurn = nil
        guard let selection, let meeting = all.first(where: { $0.id == selection }) else {
            detail = nil
            return
        }
        let loaded = MeetingDetail.load(meeting, root: recorder.root)
        if detail?.meeting.id != loaded.meeting.id {
            tab = loaded.notes != nil || loaded.rawNotes != nil ? .notes : .transcript
        }
        detail = loaded
    }

    /// Shows one meeting, on the given tab. A search that hides the meeting
    /// is cleared first.
    func open(_ meeting: URL, tab: Tab) {
        query = ""
        selection = meeting
        self.tab = tab
    }

    /// Marks the selected meeting's mic as shared or not. The transcript's
    /// labels change; nothing is transcribed again.
    func setSharedMic(_ shared: Bool) {
        guard let meeting = detail?.meeting else { return }
        problem = nil
        do {
            var review = try MeetingReview(folder: meeting.folder, store: PeopleStore(root: recorder.root))
            try review.setMicShared(shared)
        } catch {
            // The writes are atomic, so a failure is the folder's write
            // permission or a full disk; a read fails on a damaged file.
            let path = (error as NSError).userInfo[NSFilePathErrorKey] as? String
            problem = "The shared mic setting wasn't saved (\(error.localizedDescription))"
                + (path.map { ": \($0)" } ?? "")
                + ". Show in Finder and check that you can write to the meeting folder and that the disk has space. "
                + "If the error names a file that can't be read, fix or move that file. Then change the switch again."
        }
        // Also after a failure: a partial write shows as it is on disk.
        recorder.refreshMeetings()
    }

    func jump(to time: TimeInterval) {
        guard let turns = detail?.turns, let index = TranscriptMarkdown.turnIndex(in: turns, at: time) else { return }
        tab = .transcript
        focusedTurn = index
    }

    // MARK: Playback

    /// Plays a turn's track from the turn's start, until paused.
    func play(turn index: Int) {
        guard let detail, detail.turns.indices.contains(index) else { return }
        let turn = detail.turns[index]
        let folder = detail.meeting.folder
        let url = [folder.audio(turn.track), folder.rawAudio(turn.track)]
            .first { FileManager.default.fileExists(atPath: $0.path) }
        stop()
        problem = nil
        guard let url else {
            problem = "This meeting's \(turn.track == .mic ? "mic" : "call") audio is missing, so this line can't play. "
                + "Show in Finder to check the folder."
            return
        }
        let player: AVAudioPlayer
        do {
            player = try AVAudioPlayer(contentsOf: url)
        } catch {
            problem = "The audio didn't open (\(error.localizedDescription)). Show in Finder to check the file."
            return
        }
        player.currentTime = turn.start
        player.play()
        self.player = player
        playingTurn = index
        focusedTurn = index
        isPlaying = true
        playTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.followPlayback() }
        }
    }

    func togglePause() {
        guard let player else { return }
        if player.isPlaying { player.pause() } else { player.play() }
        isPlaying = player.isPlaying
    }

    func stop() {
        playTimer?.invalidate()
        playTimer = nil
        player?.stop()
        player = nil
        playingTurn = nil
        isPlaying = false
    }

    var playbackTime: String {
        TranscriptMarkdown.timestamp(player?.currentTime ?? 0)
    }

    /// Moves the playing mark to the turn the audio has reached. Turns on the
    /// other track are skipped: this track does not hold their speech.
    private func followPlayback() {
        guard let player, let detail, let playing = playingTurn else { return }
        // At the end of the file the player stops and rewinds to 0 by itself.
        if isPlaying, !player.isPlaying {
            stop()
            return
        }
        let track = detail.turns[playing].track
        let now = player.currentTime
        if let next = detail.turns.indices.last(where: { detail.turns[$0].track == track && detail.turns[$0].start <= now }),
           next != playing {
            playingTurn = next
        }
        objectWillChange.send()
    }
}
