import Foundation

/// One stretch of time that the diarizer gave to one speaker.
public struct SpeakerTurn: Equatable, Sendable {
    public let speaker: String
    public let start: TimeInterval
    public let end: TimeInterval

    public init(speaker: String, start: TimeInterval, end: TimeInterval) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

public enum SpeakerTurns {
    /// Renames the diarizer's ids to `S1`, `S2`, ... in order of first speech.
    public static func normalized(_ turns: [SpeakerTurn]) -> (turns: [SpeakerTurn], ids: [String: String]) {
        var ids: [String: String] = [:]
        let ordered = turns.sorted { $0.start < $1.start }
        for turn in ordered where ids[turn.speaker] == nil {
            ids[turn.speaker] = "S\(ids.count + 1)"
        }
        return (ordered.map { SpeakerTurn(speaker: ids[$0.speaker] ?? $0.speaker, start: $0.start, end: $0.end) }, ids)
    }

    /// The speaker of each word: the turn that holds the word's midpoint,
    /// else the nearest turn. With no turns, every word gets `fallback`.
    public static func speakers(of words: [TimedWord], turns: [SpeakerTurn], fallback: String) -> [String] {
        guard !turns.isEmpty else { return words.map { _ in fallback } }
        return words.map { word in
            let middle = (word.start + word.end) / 2
            if let turn = turns.first(where: { $0.start <= middle && middle < $0.end }) {
                return turn.speaker
            }
            let nearest = turns.min { distance(middle, $0) < distance(middle, $1) }
            return nearest?.speaker ?? fallback
        }
    }

    private static func distance(_ time: TimeInterval, _ turn: SpeakerTurn) -> TimeInterval {
        time < turn.start ? turn.start - time : max(0, time - turn.end)
    }
}

/// Suggests who each unnamed speaker is from saved voiceprints.
public enum SpeakerMatch {
    /// The largest cosine distance that still counts as the same voice.
    /// Tight on purpose: a wrong name is worse than a blank one, and the
    /// review sheet lets you fill the blank.
    public static let maxDistance: Float = 0.45

    public static func cosineDistance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 2 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for index in a.indices {
            dot += a[index] * b[index]
            normA += a[index] * a[index]
            normB += b[index] * b[index]
        }
        guard normA > 0, normB > 0 else { return 2 }
        return 1 - dot / (normA.squareRoot() * normB.squareRoot())
    }

    /// The closest voiceprint of a person, as a distance.
    public static func distance(_ embedding: [Float], to person: Person) -> Float {
        person.voiceprints.map { cosineDistance(embedding, $0.vector) }.min() ?? 2
    }

    /// Speaker id to person id, for the confident matches only. Each person
    /// goes to at most one speaker, closest pair first.
    public static func suggestions(for speakers: [String: [Float]], among people: [Person]) -> [String: String] {
        var pairs: [(speaker: String, person: String, distance: Float)] = []
        for (speaker, embedding) in speakers {
            for person in people {
                let distance = distance(embedding, to: person)
                if distance <= maxDistance { pairs.append((speaker, person.id, distance)) }
            }
        }
        var result: [String: String] = [:]
        var taken = Set<String>()
        for pair in pairs.sorted(by: { ($0.distance, $0.speaker) < ($1.distance, $1.speaker) })
        where result[pair.speaker] == nil && !taken.contains(pair.person) {
            result[pair.speaker] = pair.person
            taken.insert(pair.person)
        }
        return result
    }
}
