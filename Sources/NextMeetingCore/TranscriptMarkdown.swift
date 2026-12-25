import Foundation

/// Renders `transcript.md`: a short header, then one block per speaker turn.
public enum TranscriptMarkdown {
    public static func render(
        record: MeetingRecord,
        segments: [TranscriptSegment],
        names: [String: String] = [:],
        attended: [String] = [],
        timeZone: TimeZone = .current
    ) -> String {
        var lines = ["# \(record.title.isEmpty ? "Untitled" : record.title)", ""]
        lines.append("- **When:** \(when(record, timeZone: timeZone))")
        lines.append("- **Kind:** \(record.kind.rawValue)")
        if !record.attendees.isEmpty {
            lines.append("- **Invited:** \(record.attendees.map(\.displayName).joined(separator: ", "))")
        }
        if !attended.isEmpty {
            lines.append("- **Present:** \(attended.joined(separator: ", "))")
        }
        lines.append("")

        let turns = turns(from: attributed(segments, micIsShared: record.micIsShared))
        if turns.isEmpty {
            lines.append("_No speech was recognized._")
        }
        for turn in turns {
            lines.append("**\(displayName(turn.speaker, names: names))** · \(timestamp(turn.start))")
            lines.append("")
            lines.append(turn.text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public static func displayName(_ speaker: String, names: [String: String]) -> String {
        if let name = names[speaker] { return name }
        switch speaker {
        case TranscriptSegment.me: return "Me"
        case TranscriptSegment.others: return "Others"
        case TranscriptSegment.room: return "In the room"
        default:
            if speaker.hasPrefix("S"), let number = Int(speaker.dropFirst()) { return "Speaker \(number)" }
            return speaker
        }
    }

    /// The segments as the transcript shows them: on a shared mic, every
    /// mic segment is the room, so its voices merge into one turn.
    public static func attributed(_ segments: [TranscriptSegment], micIsShared: Bool) -> [TranscriptSegment] {
        guard micIsShared else { return segments }
        return segments.map { segment in
            guard segment.track == .mic else { return segment }
            var room = segment
            room.speaker = TranscriptSegment.room
            return room
        }
    }

    /// "04:07" under an hour, "1:02:03" past it.
    public static func timestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// One speaker's run of consecutive segments, for the transcript view
    /// and for `transcript.md`.
    public struct Turn: Equatable, Sendable {
        public let speaker: String
        public let start: TimeInterval
        /// The track to play this turn from.
        public let track: Track
        public let text: String

        init(speaker: String, start: TimeInterval, track: Track, text: String) {
            self.speaker = speaker
            self.start = start
            self.track = track
            self.text = text
        }
    }

    /// The turn a notes timestamp names. Timestamps round down to the
    /// second, so a turn that starts within that second counts as at it.
    public static func turnIndex(in turns: [Turn], at time: TimeInterval) -> Int? {
        guard !turns.isEmpty else { return nil }
        return turns.lastIndex { $0.start < time + 1 } ?? 0
    }

    /// Consecutive segments from one speaker on one track become one turn.
    public static func turns(from segments: [TranscriptSegment]) -> [Turn] {
        var turns: [Turn] = []
        for segment in segments {
            if let last = turns.last, last.speaker == segment.speaker, last.track == segment.track {
                turns[turns.count - 1] = Turn(
                    speaker: last.speaker, start: last.start, track: last.track, text: "\(last.text) \(segment.text)"
                )
            } else {
                turns.append(Turn(speaker: segment.speaker, start: segment.start, track: segment.track, text: segment.text))
            }
        }
        return turns
    }

    private static func when(_ record: MeetingRecord, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let start = formatter.string(from: record.start)
        guard let end = record.end else { return start }
        formatter.dateFormat = "HH:mm"
        return "\(start) to \(formatter.string(from: end))"
    }
}
