import Foundation

/// The diarizer's output for one track.
public struct SeparatedTrack: Equatable, Sendable {
    public let turns: [SpeakerTurn]
    public let embeddings: [String: [Float]]

    public init(turns: [SpeakerTurn], embeddings: [String: [Float]]) {
        self.turns = turns
        self.embeddings = embeddings
    }

    /// The speaker who talks longest.
    public var mainSpeaker: String? {
        Dictionary(grouping: turns, by: \.speaker)
            .mapValues { $0.reduce(0) { $0 + $1.end - $1.start } }
            .max { $0.value < $1.value }?.key
    }
}

/// Puts the words of both tracks and the speaker separation together into
/// the transcript, the voices to name, and the suggestions for them.
public enum TranscriptAssembly {
    /// Fewer system-track words than this are a stray sound (a chime, a
    /// video), not the other side of a call.
    public static let minimumCallWords = 5

    public struct Output: Equatable {
        public let segments: [TranscriptSegment]
        /// One embedding per `S` speaker that has one, for `speakers.json`.
        public let embeddings: [String: [Float]]
        /// Every `S` speaker in the transcript, with a suggested person id or nil.
        public let speakers: [String: String?]
        /// A voiceprint of you that is safe to learn from this meeting.
        public let meVoiceprint: [Float]?

        /// Suggestions come from a threshold, so you confirm every voice.
    }

    public static func assemble(
        kind: MeetingKind,
        mic: [TimedWord],
        system: [TimedWord],
        micSeparation: SeparatedTrack?,
        systemSeparation: SeparatedTrack?,
        people: [Person]
    ) -> Output {
        let me = people.me
        let micMain = micSeparation.flatMap { separation in separation.mainSpeaker.flatMap { separation.embeddings[$0] } }

        let isCall = kind == .call || (kind == .inPerson && system.count >= minimumCallWords)
        if kind == .note {
            // A voice note is you alone: the one clean source to enroll your voice.
            let learn = micMain.flatMap { vector in
                (me?.voiceprints.isEmpty ?? true) || isMe(vector, me: me) ? vector : nil
            }
            return Output(segments: Segmenter.segments(from: mic, track: .mic), embeddings: [:], speakers: [:], meVoiceprint: learn)
        }

        if isCall {
            // The mic is you; the system track is everyone else. The mic's
            // main voice reinforces your voiceprint only when it already
            // matches it, because call audio through speakers reaches the mic.
            let (systemSegments, embeddings) = label(system, track: .system, separation: systemSeparation)
            let others = people.filter { $0.id != Person.meID }
            return Output(
                segments: Segmenter.merge([Segmenter.segments(from: mic, track: .mic), systemSegments]),
                embeddings: embeddings,
                speakers: suggestions(for: systemSegments, embeddings: embeddings, among: others),
                meVoiceprint: micMain.flatMap { isMe($0, me: me) ? $0 : nil }
            )
        }

        // In person, the mic holds the whole room, you included. Every
        // voice goes to the review, with you suggested where your
        // voiceprint matches. A stray system sound stays "others".
        let (micSegments, embeddings) = label(mic, track: .mic, separation: micSeparation)
        let stray = Segmenter.segments(from: system, track: .system)
        return Output(
            segments: Segmenter.merge([micSegments, stray]),
            embeddings: embeddings,
            speakers: suggestions(for: micSegments, embeddings: embeddings, among: people),
            meVoiceprint: nil
        )
    }

    /// Segments with `S` speakers when the track was separated, else with the
    /// track's default speaker.
    private static func label(
        _ words: [TimedWord], track: Track, separation: SeparatedTrack?
    ) -> ([TranscriptSegment], [String: [Float]]) {
        guard let separation, !separation.turns.isEmpty else {
            return (Segmenter.segments(from: words, track: track), [:])
        }
        let (turns, ids) = SpeakerTurns.normalized(separation.turns)
        let speakers = SpeakerTurns.speakers(of: words, turns: turns, fallback: track.defaultSpeaker)
        var embeddings: [String: [Float]] = [:]
        for (raw, id) in ids where speakers.contains(id) {
            embeddings[id] = separation.embeddings[raw]
        }
        return (Segmenter.segments(from: words, track: track, speakers: speakers), embeddings)
    }

    private static func isMe(_ vector: [Float], me: Person?) -> Bool {
        guard let me, !me.voiceprints.isEmpty else { return false }
        return SpeakerMatch.distance(vector, to: me) <= SpeakerMatch.maxDistance
    }

    /// Every `S` speaker with words, matched where a voiceprint is close. A
    /// speaker with no embedding still appears, unnamed, so the review asks.
    private static func suggestions(
        for segments: [TranscriptSegment], embeddings: [String: [Float]], among people: [Person]
    ) -> [String: String?] {
        let matched = SpeakerMatch.suggestions(for: embeddings, among: people)
        let speakers = Set(segments.map(\.speaker).filter { $0.hasPrefix("S") })
        return Dictionary(uniqueKeysWithValues: speakers.map { ($0, matched[$0]) })
    }
}
