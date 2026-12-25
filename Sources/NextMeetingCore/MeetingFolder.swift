import Foundation

/// One meeting on disk: `~/Meetings/<YYYY-MM-DD>-<HHmm>-<slug>/`.
public struct MeetingFolder: Equatable, Sendable {
    public static let recordFile = "meeting.json"
    public static let transcriptJSONFile = "transcript.json"
    public static let transcriptMarkdownFile = "transcript.md"
    public static let speakersFile = "speakers.json"
    public static let notesFile = "notes.md"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static var defaultRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Meetings", isDirectory: true)
    }

    /// The raw capture, kept until transcription succeeds so a crash or a
    /// failed run can retry.
    public func rawAudio(_ track: Track) -> URL {
        url.appendingPathComponent("\(track.rawValue).caf")
    }

    /// The compressed copy kept for playback.
    public func audio(_ track: Track) -> URL {
        url.appendingPathComponent("\(track.rawValue).m4a")
    }

    public var recordURL: URL { url.appendingPathComponent(Self.recordFile) }
    /// One voice embedding per speaker id. Biometric data: owner-only, local.
    public var speakersURL: URL { url.appendingPathComponent(Self.speakersFile) }
    public var transcriptJSONURL: URL { url.appendingPathComponent(Self.transcriptJSONFile) }
    public var transcriptMarkdownURL: URL { url.appendingPathComponent(Self.transcriptMarkdownFile) }
    /// Claude's draft, as the person may have edited it.
    public var notesURL: URL { url.appendingPathComponent(Self.notesFile) }

    // MARK: Naming

    public static func name(start: Date, title: String, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
        let stamp = String(
            format: "%04d-%02d-%02d-%02d%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0
        )
        return "\(stamp)-\(slug(title))"
    }

    /// Lowercase ASCII letters and digits joined by single hyphens, at most
    /// `maxLength` characters, or "untitled".
    public static func slug(_ title: String, maxLength: Int = 40) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var words: [String] = []
        var current = ""
        for scalar in folded.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }

        var slug = ""
        for word in words {
            let next = slug.isEmpty ? word : "\(slug)-\(word)"
            if next.count > maxLength { break }
            slug = next
        }
        if slug.isEmpty, let first = words.first { slug = String(first.prefix(maxLength)) }
        return slug.isEmpty ? "untitled" : slug.lowercased()
    }

    /// Owner-only: transcripts can hold private conversations.
    public static let folderPermissions = 0o700
    /// Creates the root owner-only, and tightens an existing one.
    public static func prepareRoot(_ root: URL) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: folderPermissions]
        )
        try fileManager.setAttributes([.posixPermissions: folderPermissions], ofItemAtPath: root.path)
    }

    /// Creates a new, empty, owner-only folder under `root`. A name that is
    /// taken gets "-2", "-3", and so on.
    public static func create(root: URL, start: Date, title: String, calendar: Calendar = .current) throws -> MeetingFolder {
        let fileManager = FileManager.default
        try prepareRoot(root)
        let base = name(start: start, title: title, calendar: calendar)
        var candidate = base
        var counter = 2
        while fileManager.fileExists(atPath: root.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(counter)"
            counter += 1
        }
        let url = root.appendingPathComponent(candidate, isDirectory: true)
        try fileManager.createDirectory(
            at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: folderPermissions]
        )
        return MeetingFolder(url: url)
    }

    // MARK: Files

    public func readRecord() throws -> MeetingRecord {
        try Self.decoder.decode(MeetingRecord.self, from: Data(contentsOf: recordURL))
    }

    public func writeRecord(_ record: MeetingRecord) throws {
        try Self.encoder.encode(record).write(to: recordURL, options: .atomic)
    }

    public func readTranscript() throws -> [TranscriptSegment] {
        try Self.decoder.decode(TranscriptFile.self, from: Data(contentsOf: transcriptJSONURL)).segments
    }

    public func writeTranscript(_ segments: [TranscriptSegment]) throws {
        try Self.encoder.encode(TranscriptFile(segments: segments)).write(to: transcriptJSONURL, options: .atomic)
    }

    public func readSpeakerEmbeddings() throws -> [String: [Float]] {
        guard FileManager.default.fileExists(atPath: speakersURL.path) else { return [:] }
        return try Self.decoder.decode([String: [Float]].self, from: Data(contentsOf: speakersURL))
    }

    public func writeSpeakerEmbeddings(_ embeddings: [String: [Float]]) throws {
        try Self.encoder.encode(embeddings).write(to: speakersURL, options: .atomic)
    }

    public func writeTranscriptMarkdown(_ markdown: String) throws {
        try Data(markdown.utf8).write(to: transcriptMarkdownURL, options: .atomic)
    }

    /// Writes `notes.md` and marks a transcribed meeting notes-done. The
    /// record is read fresh, because the names can change during a draft.
    public func saveNotes(_ notes: String) throws {
        try Data(notes.utf8).write(to: notesURL, options: .atomic)
        var record = try readRecord()
        guard [.ready, .needsPeople].contains(record.status) else { return }
        record.status = .notesDone
        try writeRecord(record)
    }

    /// The meeting folder named `name` directly inside `root`, or nil for a
    /// name that could point anywhere else or a folder with no meeting.
    public static func child(named name: String, in root: URL) -> MeetingFolder? {
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), name != ".." else { return nil }
        let folder = MeetingFolder(url: root.appendingPathComponent(name, isDirectory: true))
        guard FileManager.default.fileExists(atPath: folder.recordURL.path) else { return nil }
        return folder
    }

    /// Every meeting folder under `root` that has a `meeting.json`.
    public static func all(in root: URL) -> [MeetingFolder] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        return entries
            .map(MeetingFolder.init(url:))
            .filter { FileManager.default.fileExists(atPath: $0.recordURL.path) }
            .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
    }

    private struct TranscriptFile: Codable {
        let segments: [TranscriptSegment]
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
