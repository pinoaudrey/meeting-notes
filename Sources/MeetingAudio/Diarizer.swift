import FluidAudio
import Foundation
import NextMeetingCore

/// On-device speaker separation through FluidAudio's offline pipeline
/// (pyannote community-1 segmentation, embeddings, VBx clustering). The
/// models download on first use. FluidAudio pins their repo to a commit.
/// Speaker separation for one audio file. `Diarizer` is the real one.
public protocol SpeakerSeparating: Sendable {
    func separate(_ audio: URL) async throws -> SeparatedTrack
}

public actor Diarizer: SpeakerSeparating {
    public static let shared = Diarizer()

    private var manager: OfflineDiarizerManager?

    /// The offline pipeline always fills `speakerDatabase` with one
    /// embedding per speaker.
    public func separate(_ audio: URL) async throws -> SeparatedTrack {
        let manager = try await prepared()
        let result = try await manager.process(audio)
        let turns = result.segments.map {
            SpeakerTurn(speaker: $0.speakerId, start: TimeInterval($0.startTimeSeconds), end: TimeInterval($0.endTimeSeconds))
        }
        return SeparatedTrack(turns: turns, embeddings: result.speakerDatabase ?? [:])
    }

    private func prepared() async throws -> OfflineDiarizerManager {
        if let manager { return manager }
        let manager = OfflineDiarizerManager(config: .default)
        try await manager.prepareModels()
        // An actor call can interleave at the await; keep the first one loaded.
        if let existing = self.manager { return existing }
        self.manager = manager
        return manager
    }
}
