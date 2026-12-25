import AVFoundation
import Foundation

/// Records the default input device into a `TrackWriter`. Follows a device
/// change (headphones plugged in, AirPods connecting) by restarting the tap.
public final class MicRecorder {
    private let engine = AVAudioEngine()
    private let writer: TrackWriter
    private let onFailure: (Error) -> Void
    private var configurationObserver: NSObjectProtocol?
    private let pauseLock = NSLock()
    private var isPaused = false

    /// `onFailure` runs on the main queue when the mic stops after a device
    /// change and cannot restart.
    public init(writer: TrackWriter, onFailure: @escaping (Error) -> Void) {
        self.writer = writer
        self.onFailure = onFailure
    }

    public static var permission: AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: .audio)
    }

    public static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func start() throws {
        guard Self.permission == .authorized else { throw RecorderError.microphoneDenied }
        installTap()
        try engine.start()
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in self?.restartAfterDeviceChange() }
    }

    public func setPaused(_ paused: Bool) {
        pauseLock.lock()
        isPaused = paused
        pauseLock.unlock()
    }

    public func stop() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private var paused: Bool {
        pauseLock.lock()
        defer { pauseLock.unlock() }
        return isPaused
    }

    private func installTap() {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, when in
            guard let self, !self.paused else { return }
            self.writer.append(buffer, hostTime: when.isHostTimeValid ? when.hostTime : nil)
        }
    }

    private func restartAfterDeviceChange() {
        engine.inputNode.removeTap(onBus: 0)
        installTap()
        do {
            try engine.start()
        } catch {
            onFailure(error)
        }
    }
}
