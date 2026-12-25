import Foundation

/// Drops mic words that are the call's own audio picked up by the mic,
/// which happens when the call plays through speakers, not headphones.
///
/// It works on words, before segmenting, so an echo that the mic track
/// splits or partly misses still matches word by word.
public enum EchoFilter {
    /// A mic word matches a system word with the same text this close in time.
    public static let wordWindow: TimeInterval = 1.0
    /// An echo is a run of matching words. Shorter runs are you repeating
    /// a word or two over the other speaker, so they stay.
    public static let minimumRun = 3

    public static func removingEcho(mic: [TimedWord], system: [TimedWord]) -> [TimedWord] {
        let systemByText = Dictionary(grouping: system.filter { !normalized($0.text).isEmpty }) { normalized($0.text) }
        let matches = mic.map { word in
            systemByText[normalized(word.text)]?.contains { abs($0.start - word.start) <= wordWindow } ?? false
        }

        var kept: [TimedWord] = []
        var index = 0
        while index < mic.count {
            guard matches[index] else {
                kept.append(mic[index])
                index += 1
                continue
            }
            var runEnd = index
            while runEnd < mic.count, matches[runEnd] { runEnd += 1 }
            if runEnd - index < minimumRun { kept.append(contentsOf: mic[index..<runEnd]) }
            index = runEnd
        }
        return kept
    }

    static func normalized(_ word: String) -> String {
        word.lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }
}
