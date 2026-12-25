import AVFoundation
import Foundation
import XCTest
@testable import MeetingAudio
@testable import NextMeetingCore

final class TrackWriterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testLateBufferIsPaddedOntoTheSharedTimeline() throws {
        let writer = try TrackWriter(url: directory.appendingPathComponent("system.caf"), label: "test")
        writer.append(try tone(seconds: 0.5), hostTime: hostTime(secondsFromNow: 1.0))
        let written = try writer.finish()
        XCTAssertEqual(written, 1.5, accuracy: 0.1)
    }

    func testSmallJitterIsNotPadded() throws {
        let writer = try TrackWriter(url: directory.appendingPathComponent("mic.caf"), label: "test")
        writer.append(try tone(seconds: 0.5), hostTime: hostTime(secondsFromNow: 0.1))
        XCTAssertEqual(try writer.finish(), 0.5, accuracy: 0.05)
    }

    func testPauseAddsNoSilence() throws {
        let writer = try TrackWriter(url: directory.appendingPathComponent("mic.caf"), label: "test")
        writer.append(try tone(seconds: 0.5), hostTime: hostTime(secondsFromNow: 0))
        writer.setPaused(true)
        Thread.sleep(forTimeInterval: 1.0)
        writer.setPaused(false)
        writer.append(try tone(seconds: 0.5), hostTime: hostTime(secondsFromNow: 0))
        XCTAssertEqual(try writer.finish(), 1.0, accuracy: 0.1)
    }

    func testFinishClosesAFileThatReadsBack() throws {
        let url = directory.appendingPathComponent("mic.caf")
        let writer = try TrackWriter(url: url, label: "test")
        writer.append(try tone(seconds: 1), hostTime: nil)
        _ = try writer.finish()
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 16_000)
        XCTAssertEqual(Double(file.length), 16_000, accuracy: 200)
    }
}

final class MeetingPipelineCompressionTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testCompressionReplacesRawWithAACAndLeavesNoPartials() throws {
        let folder = try MeetingFolder.create(root: root, start: Date(), title: "t")
        try writeRaw(.mic, in: folder, seconds: 2)
        try writeRaw(.system, in: folder, seconds: 2)

        try MeetingPipeline.compressAudio(in: folder)

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.url.path).sorted()
        XCTAssertEqual(names, ["mic.m4a", "system.m4a"])
        let compressed = try AVAudioFile(forReading: folder.audio(.mic))
        XCTAssertEqual(Double(compressed.length) / compressed.fileFormat.sampleRate, 2, accuracy: 0.2)
    }

    func testCompressionReplacesAnOlderCopyAndIsSafeToRepeat() throws {
        let folder = try MeetingFolder.create(root: root, start: Date(), title: "t")
        try Data("stale".utf8).write(to: folder.audio(.mic))
        try writeRaw(.mic, in: folder, seconds: 1)

        try MeetingPipeline.compressAudio(in: folder)
        try MeetingPipeline.compressAudio(in: folder)

        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.rawAudio(.mic).path))
        XCTAssertNoThrow(try AVAudioFile(forReading: folder.audio(.mic)))
    }

    private func writeRaw(_ track: Track, in folder: MeetingFolder, seconds: Double) throws {
        let writer = try TrackWriter(url: folder.rawAudio(track), label: track.rawValue)
        writer.append(try tone(seconds: seconds), hostTime: nil)
        _ = try writer.finish()
    }
}

private func hostTime(secondsFromNow seconds: TimeInterval) -> UInt64 {
    AVAudioTime.hostTime(forSeconds: AVAudioTime.seconds(forHostTime: mach_absolute_time()) + seconds)
}

/// A 440 Hz tone at 48 kHz stereo, the shape the system tap delivers.
private func tone(seconds: Double) throws -> AVAudioPCMBuffer {
    let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
    let frames = AVAudioFrameCount(seconds * 48_000)
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    buffer.frameLength = frames
    for channel in 0..<2 {
        let samples = try XCTUnwrap(buffer.floatChannelData?[channel])
        for index in 0..<Int(frames) {
            samples[index] = 0.2 * sin(2 * .pi * 440 * Float(index) / 48_000)
        }
    }
    return buffer
}


final class MeetingPipelineSpeakerFailureTests: XCTestCase {
    private struct Words: WordTranscribing {
        func words(in audio: URL) async throws -> [TimedWord] {
            let start: TimeInterval = audio.lastPathComponent.hasPrefix("system") ? 10 : 0
            return (0..<8).map { TimedWord(text: "w\($0)", start: start + Double($0) * 0.4, end: start + Double($0) * 0.4 + 0.3) }
        }
    }

    private struct BrokenDiarizer: SpeakerSeparating {
        struct Failure: LocalizedError { var errorDescription: String? { "no speech detected" } }
        func separate(_ audio: URL) async throws -> SeparatedTrack { throw Failure() }
    }

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func call() throws -> MeetingFolder {
        let folder = try MeetingFolder.create(root: root, start: Date(), title: "Call")
        try folder.writeRecord(MeetingRecord(title: "Call", start: Date(), kind: .call))
        for track in Track.allCases {
            let writer = try TrackWriter(url: folder.rawAudio(track), label: track.rawValue)
            writer.append(try tone(seconds: 1), hostTime: nil)
            _ = try writer.finish()
        }
        return folder
    }

    func testAFailedSeparationStillWritesTheTranscript() async throws {
        let folder = try call()
        let problem = try await MeetingPipeline.process(folder, transcriber: Words(), diarizer: BrokenDiarizer())
        XCTAssertTrue(problem?.contains("The call's voices weren't separated (no speech detected)") ?? false, problem ?? "nil")
        XCTAssertEqual(try folder.readRecord().status, .ready)
        XCTAssertEqual(Set(try folder.readTranscript().map(\.speaker)), ["me", "others"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.audio(.mic).path))
    }

    func testAnUnreadablePeopleFileStillWritesTheTranscriptAndIsLeftAlone() async throws {
        let folder = try call()
        let peopleFile = PeopleStore(root: root).url
        try Data("not json".utf8).write(to: peopleFile)
        let problem = try await MeetingPipeline.process(folder, transcriber: Words(), diarizer: BrokenDiarizer())
        XCTAssertTrue(problem?.contains("can't be read") ?? false, problem ?? "nil")
        XCTAssertFalse(try folder.readTranscript().isEmpty)
        XCTAssertEqual(try String(contentsOf: peopleFile, encoding: .utf8), "not json")
    }
}
