import Foundation

/// The notes in `notes.md`, read back into sections for the meetings
/// window. `NotesDraft.instructions` sets the form: a summary, then bullet
/// lists whose items end with a `[mm:ss]` or `[h:mm:ss]` timestamp.
public struct MeetingNotes: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let text: String
        /// Seconds from the start of the recording, when the item names a moment.
        public let time: TimeInterval?

        init(text: String, time: TimeInterval?) {
            self.text = text
            self.time = time
        }
    }

    public struct Section: Equatable, Sendable {
        public let title: String
        /// Prose under the heading, such as the summary.
        public let body: String
        public let items: [Item]

        init(title: String, body: String, items: [Item]) {
            self.title = title
            self.body = body
            self.items = items
        }
    }

    public let sections: [Section]

    /// Sections in file order. Nil when the file has no `##` heading, so the
    /// window can show the file as plain text instead.
    public static func parse(_ markdown: String) -> MeetingNotes? {
        var sections: [Section] = []
        var title: String?
        var body: [String] = []
        var items: [Item] = []

        func flush() {
            guard let title else { return }
            let prose = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            sections.append(Section(title: title, body: prose == "None." ? "" : prose, items: items))
        }

        for rawLine in markdown.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush()
                title = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                body = []
                items = []
            } else if title != nil, line.hasPrefix("- ") || line.hasPrefix("* ") {
                items.append(item(String(line.dropFirst(2))))
            } else if title != nil, !line.hasPrefix("# ") {
                body.append(line)
            }
        }
        flush()
        return sections.isEmpty ? nil : MeetingNotes(sections: sections)
    }

    /// Splits a trailing `[mm:ss]` or `[h:mm:ss]` off an item.
    static func item(_ text: String) -> Item {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("]"), let open = trimmed.lastIndex(of: "[") else {
            return Item(text: trimmed, time: nil)
        }
        let stamp = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
        guard let time = seconds(String(stamp)) else { return Item(text: trimmed, time: nil) }
        let rest = trimmed[..<open].trimmingCharacters(in: .whitespaces)
        return Item(text: rest, time: time)
    }

    static func seconds(_ stamp: String) -> TimeInterval? {
        let parts = stamp.split(separator: ":").map { Int($0) }
        guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        let values = parts.compactMap { $0 }
        guard values.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        return TimeInterval(values.reduce(0) { $0 * 60 + $1 })
    }
}
