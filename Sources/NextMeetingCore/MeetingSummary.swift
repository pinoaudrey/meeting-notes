import Foundation

/// One recorded meeting as the panel lists it.
public struct MeetingSummary: Equatable, Identifiable, Sendable {
    public let folder: MeetingFolder
    public let record: MeetingRecord

    public init(folder: MeetingFolder, record: MeetingRecord) {
        self.folder = folder
        self.record = record
    }

    public var id: URL { folder.url }

    public var title: String { record.title.isEmpty ? "Untitled" : record.title }

    /// The state to show. A running transcription shows as transcribing
    /// before the pipeline writes that status. A saved `transcribing` with no
    /// run behind it was cut off by a quit or crash, so it shows as failed,
    /// which offers Retry.
    public static func status(of meeting: MeetingSummary, transcribing: Set<URL>) -> MeetingStatus {
        if transcribing.contains(meeting.id) { return .transcribing }
        return meeting.record.status == .transcribing ? .failed : meeting.record.status
    }

    /// Statuses that wait on you or on the app.
    public static func waits(_ status: MeetingStatus) -> Bool {
        [.recording, .transcribing, .needsPeople, .failed].contains(status)
    }

    /// The panel's list: every meeting that started on `day`, plus any
    /// meeting from an earlier day that still waits, so a meeting that
    /// needs names never drops out of reach at midnight. Newest first.
    public static func panelList(from meetings: [MeetingSummary], day: Date, calendar: Calendar = .current) -> [MeetingSummary] {
        meetings
            .filter { calendar.isDate($0.record.start, inSameDayAs: day) || waits($0.record.status) }
            .sorted { $0.record.start > $1.record.start }
    }

    /// The recording of an event: the same calendar event, started on the
    /// event's day. A recurring series shares one event id, so the day
    /// tells the occurrences apart; Record can be pressed any time before.
    public static func recording(
        of event: CalendarEvent, in meetings: [MeetingSummary], calendar: Calendar = .current
    ) -> MeetingSummary? {
        meetings.first {
            $0.record.calendarEventID == event.eventIdentifier && calendar.isDate($0.record.start, inSameDayAs: event.start)
        }
    }
}

/// Every meeting under the root, read from `meeting.json` files. It keeps
/// each record with the file's modification date and decodes a file again
/// only when that date changes, so a panel open stays fast as the folder
/// grows to thousands of meetings.
public final class MeetingIndex {
    private var cache: [URL: (modified: Date, record: MeetingRecord)] = [:]
    private let read: (MeetingFolder) throws -> MeetingRecord

    public init(read: @escaping (MeetingFolder) throws -> MeetingRecord = { try $0.readRecord() }) {
        self.read = read
    }

    public func all(in root: URL) -> [MeetingSummary] {
        var fresh: [URL: (modified: Date, record: MeetingRecord)] = [:]
        var meetings: [MeetingSummary] = []
        for folder in MeetingFolder.all(in: root) {
            guard let modified = try? FileManager.default.attributesOfItem(atPath: folder.recordURL.path)[.modificationDate] as? Date
            else { continue }
            let record: MeetingRecord
            if let cached = cache[folder.url], cached.modified == modified {
                record = cached.record
            } else if let fresh = try? read(folder) {
                record = fresh
            } else {
                continue
            }
            fresh[folder.url] = (modified, record)
            meetings.append(MeetingSummary(folder: folder, record: record))
        }
        cache = fresh
        return meetings
    }
}
