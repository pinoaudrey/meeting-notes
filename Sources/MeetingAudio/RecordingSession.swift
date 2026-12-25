import Foundation
import NextMeetingCore

/// One recording in progress: the meeting folder, its `meeting.json`, and
/// a recorder for each track.
public final class RecordingSession {
    public let folder: MeetingFolder
    public private(set) var record: MeetingRecord
    private let micWriter: TrackWriter
    private let micRecorder: MicRecorder
    private let systemWriter: TrackWriter?
    private let systemRecorder: SystemAudioRecorder?

    /// Creates the folder and starts every track. On failure nothing keeps
    /// recording and the empty folder is removed.
    public init(
        root: URL = MeetingFolder.defaultRoot,
        title: String,
        kind: MeetingKind,
        calendarEventID: String? = nil,
        attendees: [Attendee] = [],
        recordSystemAudio: Bool? = nil,
        start: Date = Date(),
        onMicFailure: @escaping (Error) -> Void
    ) throws {
        folder = try MeetingFolder.create(root: root, start: start, title: title)
        record = MeetingRecord(
            title: title, start: start, kind: kind,
            calendarEventID: calendarEventID, attendees: attendees, status: .recording
        )
        do {
            micWriter = try TrackWriter(url: folder.rawAudio(.mic), label: "mic")
            micRecorder = MicRecorder(writer: micWriter, onFailure: onMicFailure)
            if recordSystemAudio ?? kind.recordsSystemAudio {
                let writer = try TrackWriter(url: folder.rawAudio(.system), label: "system")
                systemWriter = writer
                systemRecorder = SystemAudioRecorder(writer: writer)
            } else {
                systemWriter = nil
                systemRecorder = nil
            }
            try folder.writeRecord(record)
            try micRecorder.start()
            do {
                try systemRecorder?.start()
            } catch {
                micRecorder.stop()
                throw error
            }
        } catch {
            try? FileManager.default.removeItem(at: folder.url)
            throw error
        }
    }

    public var recordsSystemAudio: Bool { systemRecorder != nil }

    /// Peak levels since the last call, 0...1. `system` is nil for a mic-only recording.
    public func takeLevels() -> (mic: Float, system: Float?) {
        (micWriter.takePeak(), systemWriter?.takePeak())
    }

    public func setPaused(_ paused: Bool) {
        micRecorder.setPaused(paused)
        systemRecorder?.setPaused(paused)
        micWriter.setPaused(paused)
        systemWriter?.setPaused(paused)
    }

    /// Stops every track, flushes the files, and records the end time.
    /// Returns the seconds written for each track.
    @discardableResult
    public func stop(at end: Date = Date()) throws -> [Track: TimeInterval] {
        micRecorder.stop()
        systemRecorder?.stop()
        var seconds: [Track: TimeInterval] = [:]
        var firstError: Error?
        let writers: [(Track, TrackWriter?)] = [(.mic, micWriter), (.system, systemWriter)]
        for case let (track, writer?) in writers {
            do {
                seconds[track] = try writer.finish()
            } catch {
                firstError = firstError ?? error
            }
        }
        record.end = end
        try folder.writeRecord(record)
        if let firstError { throw firstError }
        return seconds
    }
}
