import AVFoundation
import CoreAudio
import Foundation

/// Records everything the Mac plays (the other side of a call) through a
/// Core Audio process tap on all output, minus this app's own audio.
///
/// macOS asks for "System Audio Recording" permission the first time the
/// aggregate device starts. The app's Info.plist must carry
/// `NSAudioCaptureUsageDescription`, or the request fails with no prompt.
public final class SystemAudioRecorder {
    /// One stable aggregate UID, with one fallback, so a crash cannot leave a
    /// trail of private aggregate devices in the audio server's settings.
    private static let aggregateUIDs = [
        "local.next-meeting-recorder.system-tap",
        "local.next-meeting-recorder.system-tap-fallback",
    ]

    private let writer: TrackWriter
    private let ioQueue = DispatchQueue(label: "next-meeting.system-audio.io", qos: .userInitiated)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var tapUID = ""
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var format: AVAudioFormat?
    private let pauseLock = NSLock()
    private var isPaused = false

    public init(writer: TrackWriter) {
        self.writer = writer
    }

    public func start() throws {
        do {
            try createTap()
            try createAggregate()
            try startDevice()
        } catch {
            stop()
            throw error
        }
    }

    public func setPaused(_ paused: Bool) {
        pauseLock.lock()
        isPaused = paused
        pauseLock.unlock()
    }

    public func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        procID = nil
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func createTap() throws {
        let ownProcess = Self.ownProcessObject().map { [$0] } ?? []
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: ownProcess)
        description.name = "Next Meeting system audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var id = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &id), "create the audio tap")
        tapID = id
        tapUID = description.uuid.uuidString

        var streamDescription = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        try check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &streamDescription), "read the tap format")
        guard let tapFormat = AVAudioFormat(streamDescription: &streamDescription) else {
            throw RecorderError.formatUnavailable
        }
        format = tapFormat
    }

    private func createAggregate() throws {
        var lastStatus: OSStatus = noErr
        for uid in Self.aggregateUIDs {
            let description: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Next Meeting system audio",
                kAudioAggregateDeviceUIDKey: uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapListKey: [
                    [kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true],
                ],
                // Start on AudioDeviceStart even while nothing plays, so the
                // recording never waits on the call app to produce sound.
                kAudioAggregateDeviceTapAutoStartKey: false,
            ]
            var id = AudioObjectID(kAudioObjectUnknown)
            lastStatus = AudioHardwareCreateAggregateDevice(description as CFDictionary, &id)
            if lastStatus == noErr, id != kAudioObjectUnknown {
                aggregateID = id
                return
            }
        }
        throw RecorderError.systemAudio("create the aggregate device", lastStatus)
    }

    private func startDevice() throws {
        guard let format else { throw RecorderError.formatUnavailable }
        let writer = writer
        var id: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&id, aggregateID, ioQueue) { [weak self] _, input, inputTime, _, _ in
            guard let self, !self.paused else { return }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil) else { return }
            let time = inputTime.pointee
            let hostTimeValid = time.mFlags.contains(.hostTimeValid)
            writer.append(buffer, hostTime: hostTimeValid ? time.mHostTime : nil)
        }, "create the audio callback")
        procID = id
        guard let id else { throw RecorderError.systemAudio("create the audio callback", kAudioHardwareUnspecifiedError) }
        try check(AudioDeviceStart(aggregateID, id), "start recording")
    }

    private var paused: Bool {
        pauseLock.lock()
        defer { pauseLock.unlock() }
        return isPaused
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { throw RecorderError.systemAudio(step, status) }
    }

    private static func ownProcessObject() -> AudioObjectID? {
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }
}
