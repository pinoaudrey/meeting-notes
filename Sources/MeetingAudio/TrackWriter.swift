import AVFoundation
import Foundation

/// Writes one track as 16 kHz mono 16-bit PCM, the rate the speech models
/// use. Callers hand over buffers from audio callbacks; conversion and disk
/// writes run on the writer's own queue.
///
/// Frame N of the file is N / 16 kHz after the writer was created. When a
/// buffer arrives later than that (the system track starts late, or the mic
/// restarts after a device change), the writer fills the gap with silence,
/// so the mic and system tracks share one timeline.
public final class TrackWriter: @unchecked Sendable {
    public static let sampleRate: Double = 16_000
    /// Gaps shorter than this are capture jitter, not missing audio.
    static let gapThreshold: TimeInterval = 0.25

    private let queue: DispatchQueue
    private var file: AVAudioFile?
    private let outputFormat: AVAudioFormat
    private var converter: AVAudioConverter?
    private var converterInput: AVAudioFormat?
    private let levelLock = NSLock()
    private var peak: Float = 0
    private var framesWritten: AVAudioFramePosition = 0
    private var writeError: Error?
    /// Host seconds of frame 0, moved later by each pause so a pause adds no silence.
    private var startSeconds = AVAudioTime.seconds(forHostTime: mach_absolute_time())
    private var pausedAt: TimeInterval?

    public init(url: URL, label: String) throws {
        queue = DispatchQueue(label: "meeting-notes.track.\(label)")
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate, channels: 1, interleaved: false
        ) else { throw RecorderError.formatUnavailable }
        outputFormat = format
        file = try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: Self.sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
            ],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
    }

    /// Copies the buffer, so the caller may reuse it as soon as this returns.
    /// `hostTime` is when the buffer's first sample was captured.
    public func append(_ buffer: AVAudioPCMBuffer, hostTime: UInt64?) {
        guard buffer.frameLength > 0, let copy = buffer.copy() as? AVAudioPCMBuffer else { return }
        recordPeak(of: copy)
        let captured = hostTime.map(AVAudioTime.seconds(forHostTime:))
        queue.async { [self] in write(copy, at: captured.map { $0 - startSeconds }) }
    }

    /// Call when the recorder stops or resumes delivering buffers for a pause.
    public func setPaused(_ paused: Bool) {
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time())
        queue.async { [self] in
            if paused {
                pausedAt = pausedAt ?? now
            } else if let pausedAt {
                startSeconds += now - pausedAt
                self.pausedAt = nil
            }
        }
    }

    /// The loudest sample since the last call, from 0 to 1.
    public func takePeak() -> Float {
        levelLock.lock()
        defer { levelLock.unlock() }
        let value = peak
        peak = 0
        return value
    }

    /// Waits for queued buffers, closes the file, and reports how much
    /// audio was written. Buffers appended after this are dropped.
    public func finish() throws -> TimeInterval {
        try queue.sync {
            if writeError == nil, let file { drainConverter(into: file) }
            file = nil
            if let writeError { throw writeError }
            return Double(framesWritten) / Self.sampleRate
        }
    }

    private func write(_ buffer: AVAudioPCMBuffer, at offset: TimeInterval?) {
        guard writeError == nil, let file else { return }
        do {
            if let offset { try padSilence(upTo: offset, in: file) }
            let converted = try convert(buffer)
            guard converted.frameLength > 0 else { return }
            try file.write(from: converted)
            framesWritten += AVAudioFramePosition(converted.frameLength)
        } catch {
            writeError = error
        }
    }

    /// The resampler holds back its last few milliseconds until it sees the
    /// end of the stream.
    private func drainConverter(into file: AVAudioFile) {
        guard let converter,
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: 4_096) else { return }
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            inputStatus.pointee = .endOfStream
            return nil
        }
        do {
            if status == .error { throw conversionError ?? RecorderError.formatUnavailable }
            guard output.frameLength > 0 else { return }
            try file.write(from: output)
            framesWritten += AVAudioFramePosition(output.frameLength)
        } catch {
            writeError = error
        }
    }

    private func padSilence(upTo offset: TimeInterval, in file: AVAudioFile) throws {
        let expected = AVAudioFramePosition(offset * Self.sampleRate)
        var missing = expected - framesWritten
        guard Double(missing) >= Self.gapThreshold * Self.sampleRate else { return }
        let chunk: AVAudioFrameCount = 16_000
        guard let silence = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: chunk) else {
            throw RecorderError.formatUnavailable
        }
        while missing > 0 {
            let frames = AVAudioFrameCount(min(AVAudioFramePosition(chunk), missing))
            silence.frameLength = frames
            if let channel = silence.floatChannelData?[0] { channel.update(repeating: 0, count: Int(frames)) }
            try file.write(from: silence)
            framesWritten += AVAudioFramePosition(frames)
            missing -= AVAudioFramePosition(frames)
        }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if converterInput != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: outputFormat)
            converterInput = buffer.format
        }
        guard let converter else { throw RecorderError.formatUnavailable }
        let ratio = outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else {
            throw RecorderError.formatUnavailable
        }
        var supplied = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error { throw conversionError ?? RecorderError.formatUnavailable }
        return output
    }

    private func recordPeak(of buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let stride = buffer.stride
        let frames = Int(buffer.frameLength)
        var loudest: Float = 0
        for channel in 0..<(buffer.format.isInterleaved ? 1 : Int(buffer.format.channelCount)) {
            let samples = channels[channel]
            for index in Swift.stride(from: 0, to: frames * stride, by: 1) {
                loudest = max(loudest, abs(samples[index]))
            }
        }
        levelLock.lock()
        peak = max(peak, min(loudest, 1))
        levelLock.unlock()
    }
}

public enum RecorderError: LocalizedError {
    case formatUnavailable
    case microphoneDenied
    case systemAudio(String, OSStatus)

    public var errorDescription: String? {
        switch self {
        case .formatUnavailable:
            "The audio format is unavailable."
        case .microphoneDenied:
            "Meeting Notes can't use the microphone."
        case .systemAudio(let step, let status):
            "Meeting Notes can't record system audio (\(step) failed, status \(status))."
        }
    }
}
