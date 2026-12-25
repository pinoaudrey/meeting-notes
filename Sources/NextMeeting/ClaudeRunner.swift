import AppKit
import Foundation
import NextMeetingCore

/// Runs `claude -p` off the main thread, with the limits and environment
/// that NotesDraft sets.
enum ClaudeRunner {
    enum Outcome {
        case finished(reply: String)
        case failed(reason: String)
    }

    /// A run that takes longer than this stops, so a stuck session can't
    /// hold the button forever.
    static let timeLimit: TimeInterval = 10 * 60
    /// How long a stopped run gets to exit before it is killed.
    private static let gracePeriod: TimeInterval = 10

    /// Runs still going, so a quit stops them instead of leaving them
    /// behind with no app to report to.
    private static let running = RunningProcesses()

    static func run(input: String) async -> Outcome {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let claude = NotesDraft.claudePath(home: home) else {
            return .failed(reason: "Claude Code isn't installed where Meeting Notes looks (\(NotesDraft.candidates(home: home)[0]))")
        }
        running.stopAllWhenTheAppQuits()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(claude: claude, input: input, home: home))
            }
        }
    }

    private static func runBlocking(claude: String, input: String, home: URL) -> Outcome {
        // An empty folder of the app's own, not the meetings root: Claude
        // Code reads project files from its working folder.
        let workFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Meeting Notes/claude-run")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("meeting-notes-\(UUID().uuidString)")
        let inputURL = scratch.appendingPathExtension("in")
        let outputURL = scratch.appendingPathExtension("out")
        let errorURL = scratch.appendingPathExtension("err")
        let ownerOnly: [FileAttributeKey: Any] = [.posixPermissions: 0o600]
        var handles: [FileHandle] = []
        defer {
            handles.forEach { try? $0.close() }
            for url in [inputURL, outputURL, errorURL] { try? FileManager.default.removeItem(at: url) }
        }
        do {
            try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return .failed(reason: "Meeting Notes couldn't make \(workFolder.path) (\(error.localizedDescription))")
        }
        // Files, not pipes: a long transcript or reply can fill a pipe's
        // buffer and stall the run.
        guard FileManager.default.createFile(atPath: inputURL.path, contents: Data(input.utf8), attributes: ownerOnly),
              FileManager.default.createFile(atPath: outputURL.path, contents: nil, attributes: ownerOnly),
              FileManager.default.createFile(atPath: errorURL.path, contents: nil, attributes: ownerOnly),
              let source = try? FileHandle(forReadingFrom: inputURL),
              let output = try? FileHandle(forWritingTo: outputURL),
              let errors = try? FileHandle(forWritingTo: errorURL) else {
            return .failed(reason: "Meeting Notes couldn't make a scratch file in \(scratch.deletingLastPathComponent().path)")
        }
        handles = [source, output, errors]

        let process = Process()
        process.executableURL = URL(fileURLWithPath: claude)
        process.arguments = NotesDraft.arguments
        process.currentDirectoryURL = workFolder
        process.environment = NotesDraft.environment(from: ProcessInfo.processInfo.environment, home: home)
        process.standardInput = source
        process.standardOutput = output
        process.standardError = errors

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return .failed(reason: "Claude Code didn't start (\(error.localizedDescription))")
        }
        running.add(process)
        defer { running.remove(process) }
        if done.wait(timeout: .now() + timeLimit) == .timedOut {
            stop(process, done: done)
            return .failed(reason: "Claude took more than \(Int(timeLimit / 60)) minutes, so Meeting Notes stopped the run")
        }
        let reply = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""
        guard process.terminationStatus == 0 else {
            let errorText = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
            let words = errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? reply : errorText
            return .failed(reason: NotesDraft.reason(exitCode: process.terminationStatus, errorOutput: words))
        }
        return .finished(reply: reply)
    }

    /// Asks a run to stop, and kills it when it doesn't within the grace
    /// period.
    private static func stop(_ process: Process, done: DispatchSemaphore) {
        process.terminate()
        if done.wait(timeout: .now() + gracePeriod) == .timedOut, process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }
}

/// The runs in progress, so the app can stop them when it quits.
private final class RunningProcesses: @unchecked Sendable {
    private let lock = NSLock()
    private var processes: [ObjectIdentifier: Process] = [:]
    private var observer: NSObjectProtocol?

    func add(_ process: Process) {
        lock.withLock { processes[ObjectIdentifier(process)] = process }
    }

    func remove(_ process: Process) {
        _ = lock.withLock { processes.removeValue(forKey: ObjectIdentifier(process)) }
    }

    func stopAllWhenTheAppQuits() {
        lock.withLock {
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: nil
            ) { [weak self] _ in
                guard let self else { return }
                let all = self.lock.withLock { Array(self.processes.values) }
                for process in all where process.isRunning {
                    process.terminate()
                }
            }
        }
    }
}
