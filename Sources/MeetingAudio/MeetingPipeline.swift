import AVFoundation
import Foundation
import NextMeetingCore

/// Turns a stopped recording into `transcript.json` and `transcript.md`,
/// separates the speakers and suggests who they are, compresses the audio,
/// and marks the meeting `needs-people` or `ready`.
public enum MeetingPipeline {
    /// Speaker separation needs a little speech to work with.
    static let minimumWordsToSeparate = 5

    /// Runs every step. Safe to run again on a meeting that failed or was
    /// cut off: the raw `.caf` tracks stay until the transcript is written.
    ///
    /// Speaker separation is best effort. When it or `people.json` fails,
    /// the transcript is still written, and the returned text says what went
    /// wrong and how to fix it.
    @discardableResult
    public static func process(
        _ folder: MeetingFolder,
        transcriber: any WordTranscribing = Transcriber.shared,
        diarizer: any SpeakerSeparating = Diarizer.shared
    ) async throws -> String? {
        var record = try folder.readRecord()
        record.status = .transcribing
        record.problem = nil
        if record.end == nil { record.end = lastWrite(in: folder) }
        try folder.writeRecord(record)

        do {
            let store = PeopleStore(root: folder.url.deletingLastPathComponent())
            var speakerProblems: [String] = []
            let people: [Person]
            do {
                people = try store.load()
            } catch {
                people = []
                speakerProblems.append(
                    "\(store.url.path) can't be read (\(error.localizedDescription)), so no voices were matched. "
                        + "Fix or move that file, then press Retry."
                )
            }
            let (output, separationProblem) = try await assemble(
                folder, kind: record.kind, people: people, transcriber: transcriber, diarizer: diarizer
            )
            if let separationProblem { speakerProblems.append(separationProblem) }
            if let voiceprint = output.meVoiceprint, !people.isEmpty {
                let meetingID = record.id
                do {
                    try store.update { people in
                        guard let index = people.firstIndex(where: { $0.id == Person.meID }) else { return }
                        people[index].addVoiceprint(voiceprint, from: Person.micSource(meetingID))
                    }
                } catch {
                    speakerProblems.append(
                        "Your voiceprint wasn't saved: \(error.localizedDescription). It is learned again from the next meeting."
                    )
                }
            }
            record.speakers = output.speakers
            record.status = MeetingReview.waitsOnPeople(record, segments: output.segments) ? .needsPeople : .ready
            try folder.writeTranscript(output.segments)
            try folder.writeSpeakerEmbeddings(output.embeddings)
            try folder.writeTranscriptMarkdown(TranscriptMarkdown.render(
                record: record, segments: output.segments, names: MeetingReview.names(for: record, people: people)
            ))
            try compressAudio(in: folder)
            try folder.writeRecord(record)
            return speakerProblems.isEmpty ? nil : speakerProblems.joined(separator: " ")
        } catch {
            record.status = .failed
            record.problem = "Transcription failed: \(error.localizedDescription) "
                + "The recording is kept. Choose Retry in the Meeting Notes panel."
            try? folder.writeRecord(record)
            throw error
        }
    }

    static func assemble(
        _ folder: MeetingFolder,
        kind: MeetingKind,
        people: [Person],
        transcriber: any WordTranscribing,
        diarizer: any SpeakerSeparating
    ) async throws -> (TranscriptAssembly.Output, problem: String?) {
        var words: [Track: [TimedWord]] = [:]
        var audio: [Track: URL] = [:]
        for track in Track.allCases {
            guard let url = existingAudio(folder, track) else { continue }
            audio[track] = url
            words[track] = try await transcriber.words(in: url)
        }
        let system = words[.system] ?? []
        let mic = EchoFilter.removingEcho(mic: words[.mic] ?? [], system: system)

        var problems: [String] = []
        func separate(_ track: Track, _ trackWords: [TimedWord]) async -> SeparatedTrack? {
            guard trackWords.count >= minimumWordsToSeparate, let url = audio[track] else { return nil }
            do {
                return try await diarizer.separate(url)
            } catch {
                problems.append(separationProblem(track: track, kind: kind, error: error))
                return nil
            }
        }
        let micSeparation = await separate(.mic, mic)
        let systemSeparation = kind == .note ? nil : await separate(.system, system)
        let output = TranscriptAssembly.assemble(
            kind: kind, mic: mic, system: system,
            micSeparation: micSeparation, systemSeparation: systemSeparation, people: people
        )
        return (output, problems.isEmpty ? nil : problems.joined(separator: " "))
    }

    /// What a failed separation costs depends on the track: the call's
    /// voices, the room's voices, or only a check of your voiceprint.
    static func separationProblem(track: Track, kind: MeetingKind, error: Error) -> String {
        let retry = "Press Retry to try again. If it fails again, check the network for the first model download."
        if track == .system {
            return "The call's voices weren't separated (\(error.localizedDescription)), so no one on the call is named. \(retry)"
        }
        if kind == .inPerson {
            return "The room's voices weren't separated (\(error.localizedDescription)), so no one is named. \(retry)"
        }
        return "Your voiceprint wasn't checked (\(error.localizedDescription)). The transcript is complete; "
            + "the next meeting or voice note checks it again."
    }

    private static func existingAudio(_ folder: MeetingFolder, _ track: Track) -> URL? {
        [folder.rawAudio(track), folder.audio(track)].first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// AAC at 32 kbps keeps an hour of one track near 15 MB. The raw file
    /// goes only after the compressed copy is complete. Each run encodes to
    /// its own partial file, so two runs on one folder cannot clobber each
    /// other's output.
    static func compressAudio(in folder: MeetingFolder) throws {
        for track in Track.allCases {
            let raw = folder.rawAudio(track)
            guard FileManager.default.fileExists(atPath: raw.path) else { continue }
            let compressed = folder.audio(track)
            let partial = folder.url.appendingPathComponent(".\(track.rawValue)-\(UUID().uuidString).partial.m4a")
            defer { try? FileManager.default.removeItem(at: partial) }

            try encodeAAC(from: raw, to: partial)
            _ = try FileManager.default.replaceItemAt(compressed, withItemAt: partial)
            do {
                try FileManager.default.removeItem(at: raw)
            } catch CocoaError.fileNoSuchFile {
                // Another run finished first; the compressed copy is in place.
            }
        }
    }

    /// Kept in its own scope: AVAudioFile finishes the file when released.
    private static func encodeAAC(from raw: URL, to destination: URL) throws {
        let input = try AVAudioFile(forReading: raw)
        let output = try AVAudioFile(
            forWriting: destination,
            settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: input.fileFormat.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32_000,
            ],
            commonFormat: input.processingFormat.commonFormat,
            interleaved: input.processingFormat.isInterleaved
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 32_768) else {
            throw RecorderError.formatUnavailable
        }
        while input.framePosition < input.length {
            try input.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try output.write(from: buffer)
        }
    }

    private static func lastWrite(in folder: MeetingFolder) -> Date? {
        Track.allCases
            .compactMap { try? FileManager.default.attributesOfItem(atPath: folder.rawAudio($0).path)[.modificationDate] as? Date }
            .max()
    }
}
