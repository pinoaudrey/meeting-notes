import FluidAudio
import Foundation
import NextMeetingCore

/// On-device speech to text with Parakeet TDT v3 through FluidAudio. The
/// model downloads on first use, then loads from FluidAudio's cache.
/// Speech to text for one audio file. `Transcriber` is the real one.
public protocol WordTranscribing: Sendable {
    func words(in audio: URL) async throws -> [TimedWord]
}

public actor Transcriber: WordTranscribing {
    public static let shared = Transcriber()

    /// The reviewed commit of the model repo. FluidAudio otherwise follows
    /// `main`, so a change to that repo would reach this app unreviewed.
    public static let modelRepo = "FluidInference/parakeet-tdt-0.6b-v3-coreml"
    public static let modelRevision = "7dd20fe6b1797d35f5e3307e8b1732d9a178edfe"

    private var loading: Task<AsrManager, Error>?

    /// Downloads and loads the model once. Later and concurrent callers wait
    /// on the same load. `progress` reports the first-run download, 0...1.
    @discardableResult
    public func prepare(progress: (@Sendable (Double) -> Void)? = nil) async throws -> AsrManager {
        if let loading { return try await loading.value }
        ModelRegistry.revisionOverrides[Self.modelRepo] = Self.modelRevision
        let task = Task {
            let models = try await AsrModels.downloadAndLoad(version: .v3) { update in
                progress?(update.fractionCompleted)
            }
            return AsrManager(config: .default, models: models)
        }
        loading = task
        do {
            return try await task.value
        } catch {
            loading = nil
            throw error
        }
    }

    public func words(in audio: URL) async throws -> [TimedWord] {
        let manager = try await prepare()
        var state = try TdtDecoderState()
        let result: ASRResult
        do {
            result = try await manager.transcribe(audio, decoderState: &state)
        } catch ASRError.invalidAudioData {
            // Shorter than the model's minimum: nothing to transcribe.
            return []
        }
        return buildWordTimings(from: result.tokenTimings ?? []).map {
            TimedWord(text: $0.word, start: $0.startTime, end: $0.endTime)
        }
    }
}
