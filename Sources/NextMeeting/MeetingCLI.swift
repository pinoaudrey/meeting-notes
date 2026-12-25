import Foundation
import MeetingAudio
import NextMeetingCore

/// Headless checks of the recorder, for evidence without opening a window.
///
/// `--transcribe <meeting folder>` runs the transcription pipeline.
///
/// `--record-check <seconds> <output dir>` records a call into the output
/// dir and writes `report.txt` there. It exists only in a build made with
/// `make-app.sh --record-check`: in the installed app, any local process
/// could start it and record with no visible sign. Launch it with `open`
/// from the .app bundle, so macOS checks the app's own grants.
enum MeetingCLI {
    static let maxRecordCheckSeconds: TimeInterval = 60

    static func run(arguments: [String]) -> Int32? {
        if let folder = value(after: "--transcribe", in: arguments) {
            return transcribe(MeetingFolder(url: URL(fileURLWithPath: folder)))
        }
        #if RECORD_CHECK
        if let seconds = value(after: "--record-check", in: arguments).flatMap(TimeInterval.init),
           let output = value(after: "--record-check", in: arguments, offset: 2) {
            guard seconds.isFinite, seconds > 0, seconds <= maxRecordCheckSeconds else {
                print("--record-check takes 1 to \(Int(maxRecordCheckSeconds)) seconds, for example: --record-check 10 /tmp/check")
                return 2
            }
            return recordCheck(seconds: seconds, output: URL(fileURLWithPath: output))
        }
        #endif
        return nil
    }

    private static func transcribe(_ folder: MeetingFolder) -> Int32 {
        blocking {
            do {
                try await MeetingPipeline.process(folder)
                print("Wrote \(folder.transcriptMarkdownURL.path)")
                return 0
            } catch {
                print("Transcription failed: \(error.localizedDescription)")
                print("Fix the cause, then run: MeetingNotes --transcribe \(folder.url.path)")
                return 1
            }
        }
    }

    #if RECORD_CHECK
    private static func recordCheck(seconds: TimeInterval, output: URL) -> Int32 {
        var lines: [String] = []
        let status: Int32 = blocking {
            if MicRecorder.permission == .notDetermined { _ = await MicRecorder.requestPermission() }
            do {
                let session = try RecordingSession(
                    root: output, title: "Record check", kind: .call, onMicFailure: { lines.append("mic failure: \($0)") }
                )
                var micPeak: Float = 0
                var systemPeak: Float = 0
                let deadline = Date().addingTimeInterval(seconds)
                while Date() < deadline {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    let levels = session.takeLevels()
                    micPeak = max(micPeak, levels.mic)
                    systemPeak = max(systemPeak, levels.system ?? 0)
                }
                let written = try session.stop()
                lines.append("folder: \(session.folder.url.path)")
                lines.append("mic peak: \(micPeak) seconds: \(written[.mic] ?? 0)")
                lines.append("system peak: \(systemPeak) seconds: \(written[.system] ?? 0)")
                return 0
            } catch {
                lines.append("record check failed: \(error.localizedDescription)")
                lines.append("Fix: allow Microphone and Screen & System Audio Recording for Meeting Notes in "
                    + "System Settings › Privacy & Security, then run the check again.")
                return 1
            }
        }
        let report = lines.joined(separator: "\n") + "\n"
        print(report, terminator: "")
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try? Data(report.utf8).write(to: output.appendingPathComponent("report.txt"))
        return status
    }
    #endif

    private static func value(after flag: String, in arguments: [String], offset: Int = 1) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + offset) else { return nil }
        return arguments[index + offset]
    }

    /// Runs async work to completion from the synchronous entry point while
    /// the main run loop keeps spinning (the mic tap delivers on it).
    private static func blocking(_ work: @escaping () async -> Int32) -> Int32 {
        var result: Int32?
        Task { result = await work() }
        while result == nil {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return result ?? 1
    }
}
