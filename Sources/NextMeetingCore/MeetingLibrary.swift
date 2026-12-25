import Foundation

/// Every recorded meeting, for the meetings window: grouping by day, and
/// search over titles, notes, and transcripts.
public enum MeetingLibrary {
    public struct Day: Equatable, Identifiable, Sendable {
        public let start: Date
        public let meetings: [MeetingSummary]
        public var id: Date { start }
    }

    /// A meeting's length for its header: "under a minute", "12 min",
    /// "1 hr", or "1 hr 5 min".
    public static func lengthText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }

    /// Days newest first, each with its meetings newest first.
    public static func days(_ meetings: [MeetingSummary], calendar: Calendar = .current) -> [Day] {
        Dictionary(grouping: meetings) { calendar.startOfDay(for: $0.record.start) }
            .map { Day(start: $0.key, meetings: $0.value.sorted { $0.record.start > $1.record.start }) }
            .sorted { $0.start > $1.start }
    }
}

/// Text search over meetings. It keeps each meeting's searchable text
/// (title, notes, transcript) with the files' modification dates, and reads
/// a meeting again only when one of its files changed. Build it off the main
/// thread: the first pass reads every transcript once.
public final class MeetingSearchIndex: @unchecked Sendable {
    private struct Entry {
        let title: String
        let modified: [Date?]
        /// Lowercased UTF-8, searched as bytes: Swift's Unicode-aware
        /// String.contains was about 20 times slower on 30 MB of transcripts.
        let text: Data
    }

    private let lock = NSLock()
    private let updateLock = NSLock()
    private var entries: [URL: Entry] = [:]

    public init() {}

    /// Reads what changed since the last call, and drops meetings that are gone.
    public func update(_ meetings: [MeetingSummary]) {
        updateLock.lock()
        defer { updateLock.unlock() }
        let previous = lock.withLock { entries }
        var next: [URL: Entry] = [:]
        for meeting in meetings {
            let files = [meeting.folder.notesURL, meeting.folder.transcriptMarkdownURL]
            let modified = files.map(Self.modified)
            if let cached = previous[meeting.id], cached.title == meeting.record.title, cached.modified == modified {
                next[meeting.id] = cached
                continue
            }
            let body = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
            next[meeting.id] = Entry(
                title: meeting.record.title, modified: modified, text: Data("\(meeting.record.title)\n\(body)".lowercased().utf8)
            )
        }
        lock.withLock { entries = next }
    }

    /// The meetings whose title, notes, or transcript holds every word of
    /// `query`, case ignored. An empty query matches nothing.
    public func matches(_ query: String) -> Set<URL> {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map { Data($0.utf8) }
        guard !words.isEmpty else { return [] }
        let snapshot = lock.withLock { entries }
        return Set(snapshot.compactMap { url, entry in
            words.allSatisfy { Self.contains(entry.text, $0) } ? url : nil
        })
    }

    private static func contains(_ haystack: Data, _ needle: Data) -> Bool {
        haystack.withUnsafeBytes { hay in
            needle.withUnsafeBytes { word in
                guard let hayBase = hay.baseAddress, let wordBase = word.baseAddress else { return word.isEmpty }
                return memmem(hayBase, hay.count, wordBase, word.count) != nil
            }
        }
    }

    private static func modified(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}
