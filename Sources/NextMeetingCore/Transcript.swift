import Foundation

public enum Track: String, Codable, Sendable, CaseIterable {
    /// The local microphone: you, or the whole room in person.
    case mic
    /// Everything the Mac plays: the other side of a call.
    case system

    /// The speaker id a track gets before speaker separation names anyone.
    public var defaultSpeaker: String {
        switch self {
        case .mic: TranscriptSegment.me
        case .system: TranscriptSegment.others
        }
    }
}

/// One recognized word with its time in the recording, in seconds.
public struct TimedWord: Equatable, Sendable {
    public let text: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(text: String, start: TimeInterval, end: TimeInterval) {
        self.text = text
        self.start = start
        self.end = end
    }
}

public struct TranscriptSegment: Codable, Equatable, Sendable {
    public static let me = "me"
    public static let others = "others"
    /// Every voice on a shared mic.
    public static let room = "room"

    public var start: TimeInterval
    public var end: TimeInterval
    public var track: Track
    /// `me`, `others` (system audio not yet separated), or `S1`, `S2`, ...
    public var speaker: String
    public var text: String

    public init(start: TimeInterval, end: TimeInterval, track: Track, speaker: String, text: String) {
        self.start = start
        self.end = end
        self.track = track
        self.speaker = speaker
        self.text = text
    }

    public var duration: TimeInterval { end - start }
}

public enum Segmenter {
    /// Silence that always starts a new segment.
    public static let pauseThreshold: TimeInterval = 1.0
    /// Past this length a segment ends at the next sentence end.
    public static let softMaxDuration: TimeInterval = 20
    /// Past this length a segment ends at the next word.
    public static let hardMaxDuration: TimeInterval = 45

    public static func segments(from words: [TimedWord], track: Track) -> [TranscriptSegment] {
        segments(from: words, track: track, speakers: words.map { _ in track.defaultSpeaker })
    }

    /// `speakers` holds one speaker id for each word. A change of speaker
    /// always starts a new segment.
    public static func segments(from words: [TimedWord], track: Track, speakers: [String]) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var current: [TimedWord] = []
        var currentSpeaker = track.defaultSpeaker

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let text = current.map(\.text).joined(separator: " ")
            segments.append(TranscriptSegment(
                start: first.start, end: last.end, track: track, speaker: currentSpeaker, text: text
            ))
            current.removeAll()
        }

        for (index, word) in words.enumerated() where !word.text.isEmpty {
            let speaker = index < speakers.count ? speakers[index] : track.defaultSpeaker
            if let first = current.first, let last = current.last {
                let length = last.end - first.start
                let paused = word.start - last.end >= pauseThreshold
                let sentenceDone = length >= softMaxDuration && endsSentence(last.text)
                if speaker != currentSpeaker || paused || sentenceDone || length >= hardMaxDuration { flush() }
            }
            currentSpeaker = speaker
            current.append(word)
        }
        flush()
        return segments
    }

    /// Both tracks in time order. A tie keeps the mic segment first.
    public static func merge(_ tracks: [[TranscriptSegment]]) -> [TranscriptSegment] {
        tracks.joined().enumerated()
            .sorted { lhs, rhs in
                if lhs.element.start != rhs.element.start { return lhs.element.start < rhs.element.start }
                if lhs.element.track != rhs.element.track { return lhs.element.track == .mic }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func endsSentence(_ word: String) -> Bool {
        guard let last = word.last else { return false }
        return ".?!".contains(last)
    }
}
